fn main() {
    println!("cargo:rerun-if-changed=native/platform.h");
    let mut cc = cc::Build::new();
    match std::env::var("CARGO_CFG_TARGET_OS").unwrap().as_str() {
        "macos" => {
            println!("cargo:rerun-if-changed=native/macos.m");
            println!("cargo:rerun-if-changed=native/input.m");
            cc.file("native/macos.m")
                .file("native/input.m")
                .flag("-fobjc-arc")
                .flag("-fblocks")
                .compile("offhand_platform");
            for framework in ["AppKit", "ApplicationServices", "Carbon", "CoreAudio"] {
                println!("cargo:rustc-link-lib=framework={framework}");
            }
        }
        "windows" => {
            println!("cargo:rerun-if-changed=native/windows.cpp");
            cc.cpp(true)
                .std("c++17")
                .flag_if_supported("/EHsc")
                .file("native/windows.cpp")
                .compile("offhand_platform");
            for lib in [
                "user32", "advapi32", "ole32", "oleaut32", "uuid", "gdi32", "shcore", "shlwapi",
                "winmm",
            ] {
                println!("cargo:rustc-link-lib={lib}");
            }
        }
        other => panic!("offhand-platform requires macOS or Windows, not {other}"),
    }
}
