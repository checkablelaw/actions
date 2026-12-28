use std::{env, fs};

fn commands(log: &str) {
    let mut stop = None;
    for line in log.lines().map(str::trim_start) {
        let command = line
            .strip_prefix("::")
            .and_then(|s| s.split_once("::"))
            .or_else(|| line.split_once("##[")?.1.split_once(']'));
        let Some((header, value)) = command else {
            continue;
        };
        let Some(name) = header.split_whitespace().next() else {
            continue;
        };
        if let Some(token) = stop {
            if token == name {
                stop = None;
            }
        } else if name == "stop-commands" {
            stop = Some(value);
        } else {
            println!("{name} {line}");
        }
    }
    println!("{}", if stop.is_none() { "closed" } else { "open" });
}

fn main() {
    let args: Vec<_> = env::args().skip(1).collect();
    match args[0].as_str() {
        "swap" => {
            let text = fs::read_to_string(&args[1]).unwrap();
            assert!(text.contains(&args[2]), "missing {}", args[2]);
            fs::write(&args[1], text.replacen(&args[2], &args[3], 1)).unwrap();
        }
        "commands" => commands(&String::from_utf8_lossy(&fs::read(&args[1]).unwrap())),
        "isolation" => {
            assert!(env::var_os("GITHUB_STEP_SUMMARY").is_none());
            let status = fs::read_to_string("/proc/self/status").unwrap();
            assert!(status.contains("NoNewPrivs:\t1\n"));
            assert!(status.contains("CapEff:\t0000000000000000\n"));
            use std::os::unix::fs::MetadataExt;
            assert!(fs::metadata("/proc/self").unwrap().uid() >= 100000);
            for path in ["/home", "/root", "/run", "/dev/shm"] {
                assert!(fs::read_dir(path).unwrap().next().is_none());
            }
            let mounts = fs::read_to_string("/proc/self/mountinfo").unwrap();
            for line in mounts.lines() {
                let fields: Vec<_> = line.split_whitespace().collect();
                if fields[4] != "/tmp" && !std::path::Path::new(fields[4]).starts_with("/proc") {
                    assert!(fields[5].split(',').any(|s| s == "ro"), "{}", fields[4]);
                }
            }
            for ns in ["net", "ipc", "pid", "mnt"] {
                let here = fs::read_link(format!("/proc/self/ns/{ns}")).unwrap();
                assert_ne!(
                    here.to_str().unwrap(),
                    fs::read_to_string(ns).unwrap().trim()
                );
            }
        }
        _ => panic!("unknown test operation"),
    }
}
