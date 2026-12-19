fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    // Cargo only passes native-link metadata to immediate dependents. The
    // desktop bundler needs the DLLs alongside its executable on Windows.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let dir = std::env::var("DEP_TRANSCRIBE_CPP_RUNTIME_DIR")
            .expect("transcribe-cpp must provide its Windows runtime directory");
        println!("cargo:runtime_dir={dir}");
    }
}
