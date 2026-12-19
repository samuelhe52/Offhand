fn main() {
    // transcribe.cpp uses @available for Metal. Cargo omits the Clang availability runtime.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        let output = std::process::Command::new("xcrun")
            .args(["clang", "-print-resource-dir"])
            .output()
            .expect("Clang is required");
        assert!(
            output.status.success(),
            "Cannot locate the Apple Clang runtime"
        );
        println!(
            "cargo:rustc-link-search=native={}/lib/darwin",
            String::from_utf8_lossy(&output.stdout).trim()
        );
        println!("cargo:rustc-link-lib=clang_rt.osx");
    }
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let src = std::path::PathBuf::from(
            std::env::var_os("DEP_SAYIT_SPEECH_RUNTIME_DIR").expect("Missing speech runtime"),
        );
        println!("cargo:rerun-if-changed={}", src.display());
        let dst = std::path::Path::new("transcribe-libs");
        std::fs::create_dir_all(dst).unwrap();
        for e in std::fs::read_dir(dst).unwrap().flatten() {
            if e.path()
                .extension()
                .is_some_and(|s| s.eq_ignore_ascii_case("dll"))
            {
                std::fs::remove_file(e.path()).unwrap();
            }
        }
        for e in std::fs::read_dir(src).unwrap().flatten() {
            if e.path()
                .extension()
                .is_some_and(|s| s.eq_ignore_ascii_case("dll"))
            {
                std::fs::copy(e.path(), dst.join(e.file_name())).unwrap();
            }
        }
        assert!(
            dst.join("transcribe.dll").is_file(),
            "speech runtime missing transcribe.dll"
        );
    }
    tauri_build::build();
}
