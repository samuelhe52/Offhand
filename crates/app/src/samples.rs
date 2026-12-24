use crate::{models::Models, preferences::Preferences, system};
use serde_json::json;
use std::fs;

const SAMPLES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../app/test/samples.json");

/// What a new profile answers, for the tests of the Flutter pages.
fn samples() -> String {
    let folder = tempfile::tempdir().unwrap();
    let models = Models::new(folder.path().to_owned()).unwrap().list();
    let samples = json!({
        "preferences": Preferences::default().visible(),
        "library": system::content(),
        "catalog": system::catalog(),
        "weights": models,
    });
    format!("{samples:#}\n")
}

#[test]
#[ignore = "writes app/test/samples.json"]
fn generate() {
    fs::write(SAMPLES, samples()).unwrap();
}

// The app's defaults and rules differ on Windows, where the Flutter tests do not run.
#[cfg(target_os = "macos")]
#[test]
fn flutter_samples_are_current() {
    assert!(
        fs::read_to_string(SAMPLES).unwrap() == samples(),
        "app/test/samples.json is stale; run make samples on a Mac"
    );
}
