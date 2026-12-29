use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{env, error::Error, fs, path::Path};

#[path = "../originals.rs"]
mod originals;

type Result<T> = std::result::Result<T, Box<dyn Error>>;

#[derive(Deserialize)]
struct Manifest {
    format: u8,
    workspace: bool,
    packages: Vec<Member>,
}

#[derive(Deserialize)]
struct Member {
    path: String,
    programs: Vec<Value>,
    profile: Option<String>,
    reader: Option<String>,
    reader_sha256: Option<String>,
    #[serde(flatten)]
    package: Package,
}

#[derive(Deserialize, Serialize)]
struct Package {
    jurisdiction: String,
    name: String,
    version: String,
}

#[derive(Deserialize)]
struct Warning {
    reason: String,
    message: String,
}

#[derive(Deserialize)]
struct Report {
    warnings: Vec<Warning>,
}

fn supports_restore(help: &str) -> Result<bool> {
    let has = |name| {
        help.lines()
            .any(|line| line.split_whitespace().next() == Some(name))
    };
    if !has("build-package") {
        return Err("unrecognised source-core commands".into());
    }
    match (
        has("restore-plan"),
        has("restore-check"),
        has("restore-verify"),
    ) {
        (true, true, true) => Ok(true),
        (false, false, false) => Ok(false),
        _ => Err("incomplete source-core restore commands".into()),
    }
}

fn plan(manifest: &Manifest, files: &str, restore: bool, allow_programs: bool) -> Result<Value> {
    let members = &manifest.packages;
    if manifest.format != 1 || members.is_empty() || (!manifest.workspace && members.len() != 1) {
        return Err("invalid package list".into());
    }
    let mut unlisted = Vec::new();
    let mut hashes = vec![Sha256::new(); members.len()];
    // Git supplies the committed blob digests in tree order, before any reader runs.
    for line in files.lines() {
        let (_, path) = line.split_once("  ").ok_or("missing blob digest")?;
        if (path.ends_with("/Source.toml")
            || path.starts_with("datasets/") && path.ends_with("/Dataset.toml"))
            && !members.iter().any(|m| {
                path.rsplit_once('/')
                    .is_some_and(|(folder, _)| folder == m.path)
            })
        {
            unlisted.push(path);
        }
        let inside = |m: &Member| {
            m.path == "."
                || path
                    .strip_prefix(&m.path)
                    .is_some_and(|p| p.starts_with('/'))
        };
        for (m, hash) in members.iter().zip(&mut hashes) {
            if m.programs.is_empty() {
                if inside(m) {
                    let own = if m.path == "." {
                        path
                    } else {
                        &path[m.path.len() + 1..]
                    };
                    if own.starts_with("inputs/") || own.starts_with("tests/") {
                        continue;
                    }
                } else if members.iter().any(inside) {
                    continue;
                }
            }
            hash.update(line);
            hash.update(b"\n");
        }
    }
    let packages: Vec<_> = members.iter().zip(hashes).map(|(m, hash)| {
        let refusal = if m.programs.is_empty() { None }
            else if !allow_programs { Some("this check only accepts readers that Source.toml describes, not one in [reader.programs]") }
            else if !m.programs.iter().any(|p| p["use"] == "inputs") { Some("a Source that reads with a program also needs a program for inputs, to check its files against the publisher") }
            else { None };
        json!({
            "folder": m.path,
            "relation": m.profile.as_deref() == Some("relation") && m.reader.as_deref() == Some("described"),
            "reader_sha256": m.reader_sha256.as_ref().filter(|_| m.programs.is_empty() && m.reader.as_deref() == Some("described")).cloned().unwrap_or_else(||format!("{:x}", hash.finalize())),
            "refusal": refusal,
            "restore": m.programs.is_empty() && restore
        })
    }).collect();
    Ok(json!({"packages":packages,"unlisted":unlisted}))
}

// Preserve the original labels and order. Dates need their context in the artifact too.
fn advice(report: Report) -> Vec<(String, String)> {
    let mut labels = Vec::new();
    let mut unread = Vec::new();
    let mut dates = Vec::new();
    for w in report.warnings {
        let line = |text: &str| text.replace(['\r', '\n'], " ").replace('\t', ": ");
        let label = match w.reason.as_str() {
            "no_ground_for_the_rights" => "no ground for the rights",
            "own_check_not_reviewed" => "own check, not reviewed",
            "no_check_of_its_own" => "no check of its own",
            "edition_not_read" => {
                let detail = w
                    .message
                    .split_once('\t')
                    .map_or(w.message.as_str(), |(_, rest)| rest);
                unread.push((w.reason, format!("edition_not_read: {}", line(detail))));
                continue;
            }
            "first_day_not_compared_with_the_file" | "dates_differ" => {
                let detail = format!("{}: {}", w.reason, w.message);
                dates.push((detail.clone(), line(&detail)));
                continue;
            }
            _ => continue,
        };
        labels.push((label.into(), line(&w.message)));
    }
    labels.extend(unread);
    labels.extend(dates);
    labels
}

fn finish(
    room: &Path,
    manifest: Manifest,
    results: &Path,
    commit: &str,
    core: &str,
    tree: &str,
) -> Result<Value> {
    let plan: Value = serde_json::from_slice(&fs::read(room.join("plan"))?)?;
    let mut packages = Vec::new();
    let mut annotations = Vec::new();
    let mut passed = Vec::new();
    let mut failures = 0;
    for (i, m) in manifest.packages.into_iter().enumerate() {
        let mut warnings = Vec::new();
        let prefix = if m.path == "." {
            String::new()
        } else {
            format!("{}: ", m.path)
        };
        let failure = room.join(format!("failed{i}"));
        let pin = if failure.exists() {
            failures += 1;
            None
        } else {
            let report = serde_json::from_slice(&fs::read(room.join(format!("reply{i}")))?)?;
            for (label, annotation) in advice(report) {
                warnings.push(label);
                annotations.push(format!("{prefix}{annotation}"));
            }
            let bytes = fs::read(
                room.join(format!("package{i}"))
                    .join(&m.path)
                    .join("source.json"),
            )?;
            let built: Value = serde_json::from_slice(&bytes)?;
            let pin = format!("{:x}", Sha256::digest(bytes));
            let p = &m.package;
            if built["jurisdiction"] != p.jurisdiction
                || built["package"]["name"] != p.name
                || built["package"]["version"] != p.version
            {
                return Err(format!("{}: package identity differs from manifest", m.path).into());
            }
            passed.push(format!(
                "{}-{}@{} sha256:{pin}",
                p.jurisdiction, p.name, p.version
            ));
            Some(pin)
        };
        packages.push(json!({
            "folder": m.path, "package": m.package,
            "result": if pin.is_some() { "passed" } else { "failed" },
            "manifest_sha256": pin,
            "reader_sha256": plan["packages"][i]["reader_sha256"],
            "warnings": warnings
        }));
    }
    let env = |key| env::var(key).unwrap_or_default();
    let repository = env("GITHUB_REPOSITORY");
    let workflow = env("WORKFLOW_SHA");
    if manifest.workspace {
        let report = json!({
            "format": "checkablelaw.source-check-workspace/1",
            "result": if failures == 0 { "passed" } else { "failed" },
            "source": {"repository": repository, "commit": commit, "tree": tree},
            "core": core, "workflow": workflow,
            "run": {"id": env("GITHUB_RUN_ID"), "attempt": env("GITHUB_RUN_ATTEMPT")},
            "packages": packages
        });
        let bytes = format!("{report:#}\n");
        let kind = if failures == 0 { "workspace" } else { "failed" };
        let digest = Sha256::digest(bytes.as_bytes());
        fs::write(
            results.join(format!("source-check-{kind}.{core}.{digest:x}.json")),
            bytes,
        )?;
    } else if failures == 0 {
        let p = &packages[0];
        let pin = p["manifest_sha256"]
            .as_str()
            .ok_or("missing package digest")?;
        let report = json!({
            "format": "checkablelaw.source-check/1",
            "source": {"repository": repository, "commit": commit, "folder": p["folder"]},
            "package": p["package"], "manifest_sha256": pin,
            "core": core, "workflow": workflow, "warnings": p["warnings"]
        });
        fs::write(
            results.join(format!("source-check.{core}.{pin}.json")),
            format!("{report:#}\n"),
        )?;
    }
    Ok(json!({"passed":passed,"annotations":annotations,"failures":failures}))
}

fn main() -> Result<()> {
    let args: Vec<_> = env::args().skip(1).collect();
    let room = Path::new(&args[1]);
    let manifest = serde_json::from_slice(&fs::read(room.join("manifest"))?)?;
    let output = match args[0].as_str() {
        "plan" => originals::attach(
            room,
            plan(
                &manifest,
                &fs::read_to_string(room.join("files"))?,
                supports_restore(&fs::read_to_string(room.join("commands"))?)?,
                args[2] == "yes",
            )?,
        )?,
        "archive" => return originals::stage(room, args[2].parse()?),
        "finish" => finish(
            room,
            manifest,
            Path::new(&args[2]),
            &args[3],
            &args[4],
            &args[5],
        )?,
        _ => return Err("expected plan, archive or finish".into()),
    };
    println!("{output}");
    Ok(())
}

#[test]
fn advice_uses_codes_and_keeps_each_explanation_together() {
    let report = serde_json::from_value(json!({"warnings":[
        {"reason":"dates_differ","message":"Conflict\tX\tissued_on 2099-05-01,\n2099-05-02"},
        {"reason":"edition_not_read","message":"Skipped\tX"},
        {"reason":"other","message":"no check of its own"},
        {"reason":"no_check_of_its_own","message":"Compare these inputs"},
        {"reason":"first_day_not_compared_with_the_file","message":"Check A and B"}
    ]}))
    .unwrap();
    let rows = advice(report);
    assert_eq!(rows.len(), 4);
    assert_eq!(rows[0].0, "no check of its own");
    assert_eq!(rows[1].0, "edition_not_read");
    assert_eq!(
        rows[2].0,
        "dates_differ: Conflict\tX\tissued_on 2099-05-01,\n2099-05-02"
    );
    assert_eq!(
        rows[2].1,
        "dates_differ: Conflict: X: issued_on 2099-05-01, 2099-05-02"
    );
    assert_eq!(
        rows[3].0,
        "first_day_not_compared_with_the_file: Check A and B"
    );
}

#[test]
fn restore_needs_all_three_commands() {
    let old = "  build-package <empty-folder>";
    assert!(!supports_restore(old).unwrap());
    let partial = format!("{old}\n  restore-plan --json\n  restore-verify --id <path>");
    assert!(supports_restore(&partial).is_err());
    assert!(supports_restore(&format!("{partial}\n  restore-check")).unwrap());
    assert!(supports_restore("").is_err());
}

#[test]
fn described_datasets_use_the_resolved_digest_only_without_programs() {
    let hash = "a".repeat(64);
    let mut manifest: Manifest = serde_json::from_value(json!({"format":1,"workspace":true,"packages":[{
        "path":"datasets/a", "dataset":"a", "programs":[],"reader":"described", "reader_sha256":hash,
        "name":"a","jurisdiction":"xx","version":"0.1.0"
    }]})).unwrap();
    let run = |m: &Manifest, files| plan(m, files, true, true).unwrap()["packages"][0].clone();
    let changed = "1  datasets/b/Dataset.toml";
    assert_eq!(run(&manifest, changed)["reader_sha256"], hash);
    assert_eq!(run(&manifest, changed)["restore"], true);
    manifest.packages[0].programs.push(json!({"use":"inputs"}));
    assert_ne!(
        run(&manifest, changed)["reader_sha256"],
        run(&manifest, "")["reader_sha256"]
    );
    assert_eq!(run(&manifest, changed)["restore"], false);
}

#[test]
fn empty_workspace_cannot_pass() {
    let empty = Manifest {
        format: 1,
        workspace: true,
        packages: vec![],
    };
    assert!(plan(&empty, "", false, false).is_err());
}
