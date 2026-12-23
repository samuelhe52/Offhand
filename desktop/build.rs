use std::path::{Path, PathBuf};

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
        let src = PathBuf::from(
            std::env::var_os("DEP_OFFHAND_SPEECH_RUNTIME_DIR").expect("Missing speech runtime"),
        );
        println!("cargo:rerun-if-changed={}", src.display());
        let dst = Path::new("transcribe-libs");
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
        if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
            copy_vc_runtime(dst);
        }
    }
    tauri_build::build();
}

/// The speech DLLs need a VC++ runtime no older than the tools that built them.
/// Without it the app fails before it has a window or a log, and a per-user
/// installer cannot install it for the system, so ship it beside the executable.
fn copy_vc_runtime(dst: &Path) {
    println!("cargo:rerun-if-env-changed=VCToolsRedistDir");
    let files: Vec<PathBuf> = vc_runtime()
        .into_iter()
        .flat_map(|dir| std::fs::read_dir(dir).into_iter().flatten().flatten())
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|s| s.eq_ignore_ascii_case("dll")))
        .collect();
    if files.is_empty() {
        let missing = "Cannot find the VC++ runtime to ship. Install the C++ build tools' \
            redistributable component, or set VCToolsRedistDir to VC\\Redist\\MSVC\\<version>";
        assert!(
            std::env::var("PROFILE").as_deref() != Ok("release"),
            "{missing}"
        );
        println!("cargo:warning={missing}");
    }
    for file in files {
        std::fs::copy(&file, dst.join(file.file_name().unwrap())).unwrap();
    }
}

fn vc_runtime() -> Option<PathBuf> {
    let root = std::env::var_os("VCToolsRedistDir")
        .map(PathBuf::from)
        .filter(|p| p.is_dir())
        .or_else(vc_redist)?;
    let arch = match std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() {
        Ok("aarch64") => "arm64",
        _ => "x64",
    };
    // Microsoft.VC143.CRT, or a later generation.
    std::fs::read_dir(root.join(arch))
        .ok()?
        .flatten()
        .map(|e| e.path())
        .filter(|p| {
            p.file_name()
                .and_then(|s| s.to_str())
                .is_some_and(|s| s.starts_with("Microsoft.VC") && s.ends_with(".CRT"))
        })
        .max()
}

// Only a developer prompt sets the variable. Otherwise ask the VS installer,
// and take the version that Visual Studio pairs with its compiler.
fn vc_redist() -> Option<PathBuf> {
    let programs = PathBuf::from(std::env::var_os("ProgramFiles(x86)")?);
    let output =
        std::process::Command::new(programs.join("Microsoft Visual Studio/Installer/vswhere.exe"))
            .args(["-latest", "-products", "*", "-property", "installationPath"])
            .output()
            .ok()?;
    let vc = Path::new(
        String::from_utf8_lossy(&output.stdout)
            .lines()
            .next()?
            .trim(),
    )
    .join("VC");
    let version =
        std::fs::read_to_string(vc.join("Auxiliary/Build/Microsoft.VCRedistVersion.default.txt"))
            .ok()?;
    Some(vc.join("Redist/MSVC").join(version.trim()))
}
