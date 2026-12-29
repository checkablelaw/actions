use super::{Deserialize, Digest, Result, Serialize, Sha256, Value};
use flate2::read::MultiGzDecoder;
use std::{
    env, fs,
    io::{self, Read},
    path::Path,
    process::Command,
};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Originals {
    format: u8,
    archives: Vec<Archive>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Archive {
    package: String,
    url: String,
    bytes: u64,
    sha256: String,
}

pub fn attach(room: &Path, mut plan: Value) -> Result<Value> {
    let file = room.join("source/Originals.toml");
    if !file.try_exists()? {
        return Ok(plan);
    }
    let originals: Originals = toml::from_str(&fs::read_to_string(file)?)?;
    if originals.format != 1 || originals.archives.is_empty() {
        return Err("expected Originals.toml format 1 with archives".into());
    }
    let repo = env::var("GITHUB_REPOSITORY")?;
    for pin in originals.archives {
        let member = plan["packages"]
            .as_array_mut()
            .unwrap()
            .iter_mut()
            .find(|p| p["folder"] == pin.package)
            .ok_or("unknown archive package")?;
        if member["restore"] != true || !member["archive"].is_null() {
            return Err("duplicate archive or reader cannot restore".into());
        }
        pin.validate(&repo)?;
        member["archive"] = serde_json::to_value(pin)?;
    }
    Ok(plan)
}

impl Archive {
    fn validate(&self, repo: &str) -> Result<()> {
        let prefix = format!("https://github.com/{repo}/releases/download/");
        let (tag, asset) = self
            .url
            .strip_prefix(&prefix)
            .and_then(|s| s.split_once('/'))
            .ok_or("expected a GitHub release in this repository")?;
        if !asset.ends_with(".tar.gz")
            || [tag, asset].iter().any(|s| {
                s.is_empty()
                    || matches!(*s, "." | "..")
                    || !s
                        .bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
            })
            || !(1..=512 * 1024 * 1024).contains(&self.bytes)
            || self.sha256.len() != 64
            || !self
                .sha256
                .bytes()
                .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
        {
            return Err("invalid release path, byte count or SHA-256".into());
        }
        Ok(())
    }
}

pub fn stage(room: &Path, index: usize) -> Result<()> {
    let mut plan: Value = serde_json::from_slice(&fs::read(room.join("plan"))?)?;
    let pin: Archive = serde_json::from_value(plan["packages"][index]["archive"].take())?;
    let path = if let Some(cache) = env::var_os("SOURCE_CHECK_ARCHIVES") {
        Path::new(&cache).join(&pin.sha256)
    } else {
        let path = room.join(format!("download{index}"));
        if !Command::new("curl")
            .args([
                "-q",
                "--fail",
                "--silent",
                "--show-error",
                "--location",
                "--proto",
                "=https",
                "--max-time",
                "300",
                "--max-filesize",
                &pin.bytes.to_string(),
                "--output",
            ])
            .arg(&path)
            .arg(&pin.url)
            .status()?
            .success()
        {
            return Err("release download failed".into());
        }
        path
    };
    let mut bytes = Vec::new();
    fs::File::open(path)?
        .take(pin.bytes + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() as u64 != pin.bytes || format!("{:x}", Sha256::digest(&bytes)) != pin.sha256 {
        return Err("archive size or SHA-256 differs from Originals.toml".into());
    }
    unpack(
        &bytes,
        &room.join(format!("archive{index}")),
        plan["packages"][index]["relation"] == true,
    )
}

fn unpack(bytes: &[u8], root: &Path, relation: bool) -> Result<()> {
    fs::create_dir(root)?;
    let mut has_wti = false;
    let mut input = MultiGzDecoder::new(bytes).take(2 * 1024 * 1024 * 1024 + 1);
    let mut tar = tar::Archive::new(&mut input);
    for (i, entry) in tar.entries()?.raw(true).enumerate() {
        let mut entry = entry?;
        if i >= 100_000 {
            return Err("too many archive entries".into());
        }
        if entry.header().entry_type().is_dir() && entry.size() == 0 {
            continue;
        }
        let name = entry.path_bytes();
        let name = std::str::from_utf8(&name)?;
        let allowed = if relation {
            let wti = name.starts_with("inputs/") && name.ends_with(".WTI");
            has_wti |= wti;
            wti || matches!(
                name,
                "inputs/retrieval.toml" | "inputs/PROVENANCE.md" | "records.json"
            )
        } else {
            name.starts_with("inputs/") || name.starts_with("editions/")
        };
        if !entry.header().entry_type().is_file()
            || !(name == "source.json" || allowed)
            || name.split('/').any(|part| {
                matches!(part, "" | "." | "..")
                    || part.contains('\\')
                    || part.chars().any(char::is_control)
            })
        {
            return Err("expected regular package files with relative paths".into());
        }
        let path = root.join(name);
        fs::create_dir_all(path.parent().unwrap())?;
        let mut file = fs::File::create_new(path)?;
        if io::copy(&mut entry, &mut file)? != entry.size() {
            return Err("short archive entry".into());
        }
    }
    // Read through the gzip checksum and reject a second tar after the end marker.
    let mut tail = [0; 8192];
    loop {
        let n = input.read(&mut tail)?;
        if n == 0 {
            break;
        }
        if tail[..n].iter().any(|&b| b != 0) {
            return Err("unexpected data after tar".into());
        }
    }
    if input.limit() == 0 || !root.join("source.json").is_file() {
        return Err("oversized or incomplete package".into());
    }
    if relation && (!has_wti || !root.join("records.json").is_file()) {
        return Err("expected WTI inputs and records.json".into());
    }
    Ok(())
}

#[test]
fn only_wti_relations_take_a_records_index() {
    use flate2::{Compression, write::GzEncoder};
    let root = env::temp_dir().join(format!("source-archives-{}", std::process::id()));
    fs::create_dir(&root).unwrap();
    for (i, (relation, original, index, expected)) in [
        (true, "inputs/one.WTI", "records.json", true),
        (false, "inputs/one.WTI", "records.json", false),
        (true, "inputs/one.json", "records.json", false),
        (true, "inputs/one.WTI", "editions/one.json", false),
        (false, "inputs/one.xml", "editions/one.json", true),
    ]
    .into_iter()
    .enumerate()
    {
        let mut tar = tar::Builder::new(GzEncoder::new(Vec::new(), Compression::fast()));
        for path in ["source.json", original, index] {
            let mut header = tar::Header::new_ustar();
            header.set_size(2);
            tar.append_data(&mut header, path, &b"{}"[..]).unwrap();
        }
        let bytes = tar.into_inner().unwrap().finish().unwrap();
        assert_eq!(
            unpack(&bytes, &root.join(i.to_string()), relation).is_ok(),
            expected,
            "{original}, {index}, relation={relation}"
        );
    }
    fs::remove_dir_all(root).unwrap();
}
