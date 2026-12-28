use std::{env, os::unix::process::CommandExt, process::Command};

fn main() -> std::io::Result<()> {
    // Read with the original Examplia declaration. The test declaration would call us again.
    let folder = env::current_exe()?.with_file_name("described");
    Err(Command::new(folder.join("core"))
        .current_dir(folder)
        .arg("read")
        .args(env::args_os().skip(1))
        .exec())
}
