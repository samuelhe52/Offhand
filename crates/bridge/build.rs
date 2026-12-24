//! On Windows, collects the DLLs of the speech runtime in
//! `target/<profile>/speech-runtime`, for `app/windows` to put beside the app.
use std::{env, fs, path::Path};

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    let from = env::var("DEP_OFFHAND_SPEECH_RUNTIME_DIR").expect("Missing speech runtime");
    println!("cargo:rerun-if-changed={from}");
    // OUT_DIR is target/<profile>/build/<package>/out.
    let out = env::var("OUT_DIR").unwrap();
    let to = Path::new(&out)
        .ancestors()
        .nth(3)
        .unwrap()
        .join("speech-runtime");
    // The runtime loads every backend it finds, so none may stay from before.
    let _ = fs::remove_dir_all(&to);
    fs::create_dir_all(&to).unwrap();
    for file in fs::read_dir(from).unwrap().flatten() {
        if Path::new(&file.file_name())
            .extension()
            .is_some_and(|kind| kind.eq_ignore_ascii_case("dll"))
        {
            fs::copy(file.path(), to.join(file.file_name())).unwrap();
        }
    }
    assert!(
        to.join("transcribe.dll").is_file(),
        "The speech runtime has no transcribe.dll"
    );
}
