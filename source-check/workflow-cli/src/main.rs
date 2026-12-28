use std::{error::Error, fs, process::Command};

const MANIFEST: &str = "check/source-check/cli.json";

// Check the one two-line download step we ship. A different step shape needs review.
fn selects_manifest(workflow: &str) -> bool {
    let mut lines = workflow
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty() && !line.starts_with('#'));
    let step = "- name: Get the command line tool";
    let command = format!("run: check/source-check/cli.sh check-tool {MANIFEST}");
    for line in lines.by_ref() {
        if line == step {
            return lines.next() == Some(command.as_str())
                && lines.next() == Some("- name: Check every package of the Source")
                && !lines.any(|line| line == step || line.contains("cli.sh"));
        }
        if line.contains("cli.sh") {
            return false;
        }
    }
    false
}

#[test]
fn only_the_active_command_selects_the_manifest() {
    let workflow = include_str!("../../../.github/workflows/source-check.yml");
    let indented = workflow.replace('\n', "\n  ");
    assert!(selects_manifest(&format!("  {indented}")));
    let wrong = workflow.replace(MANIFEST, "check/source-check/cli-law229.json");
    assert!(!selects_manifest(&wrong));
    let decoy = format!("# run: check/source-check/cli.sh check-tool {MANIFEST}\n{wrong}");
    assert!(!selects_manifest(&decoy));
}

fn main() -> Result<(), Box<dyn Error>> {
    if !selects_manifest(&fs::read_to_string(
        "check/.github/workflows/source-check.yml",
    )?) {
        return Err(format!("Source check must select {MANIFEST} in its CLI step").into());
    }
    let pin: serde_json::Value = serde_json::from_slice(&fs::read(MANIFEST)?)?;
    let version = pin["version"].as_str().ok_or("missing CLI version")?;
    if !Command::new("check/source-check/cli.sh")
        .args(["workflow-tool", MANIFEST])
        .status()?
        .success()
    {
        return Err("workflow CLI download or digest check failed".into());
    }
    let tool = Command::new("./workflow-tool").arg("--version").output()?;
    if !tool.status.success() || str::from_utf8(&tool.stdout)?.trim() != format!("check {version}")
    {
        return Err(format!("expected check {version} from {MANIFEST}").into());
    }
    if !Command::new("check/source-check/test.sh")
        .args(["workflow-tool", "release", "template"])
        .status()?
        .success()
    {
        return Err("Source tests failed with the workflow CLI".into());
    }
    Ok(())
}
