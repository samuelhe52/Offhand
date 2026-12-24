mod archive;
mod journal;

use crate::{store::message as err, tasks::spawn_blocking, App};
use chrono::Local;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Occurrence {
    #[serde(rename = "within_1h")]
    Hour,
    Today,
    Older,
}

impl Occurrence {
    fn label(self) -> &'static str {
        match self {
            Self::Hour => "Within 1 hour",
            Self::Today => "Today",
            Self::Older => "Earlier",
        }
    }
}

fn log_dir(app: &App) -> PathBuf {
    app.dir.join("logs")
}

pub fn log(app: &App, level: &str, event: &str) {
    let Some(entry) = journal::Entry::new(Local::now(), level, event) else {
        return;
    };
    let app = app.clone();
    spawn_blocking(move || {
        let days = app
            .core
            .store
            .prefs()
            .as_ref()
            .map_or(30, journal::retention);
        // Diagnostics failures must not feed back into storage error logging.
        let _ = journal::append(&log_dir(&app), days, entry);
    });
}

pub async fn open_folder(app: &App) -> Result<(), String> {
    let app = app.clone();
    spawn_blocking(move || {
        let dir = log_dir(&app);
        journal::ensure_dir(&dir)?;
        app.shell.open_path(&dir)
    })
    .await
    .map_err(err)?
}

pub async fn recent(app: &App) -> Result<Value, String> {
    let app = app.clone();
    spawn_blocking(move || {
        let days = journal::retention(&app.core.store.prefs()?);
        let mut result = journal::recent(&log_dir(&app), days)?;
        result["memoryMb"] =
            json!(memory_stats::memory_stats().map(|m| m.physical_mem / (1024 * 1024)));
        Ok(result)
    })
    .await
    .map_err(err)?
}

pub async fn preview(app: &App, occurrence: Occurrence) -> Result<Value, String> {
    let app = app.clone();
    spawn_blocking(move || {
        let p = app.core.store.prefs()?;
        let mut result = journal::snapshot(
            &log_dir(&app),
            journal::retention(&p),
            occurrence,
            Local::now(),
        )?
        .summary;
        result["settings"] = archive::settings(&p);
        Ok(result)
    })
    .await
    .map_err(err)?
}

/// A problem report that has been checked and still needs a place to go.
pub struct Report {
    app: App,
    form: archive::Form,
    images: Vec<u8>,
}

impl App {
    /// Reads one line of JSON followed by the screenshots it describes.
    pub fn report(&self, raw: &[u8]) -> Result<Report, String> {
        let (form, images) = archive::parse(raw)?;
        Ok(Report {
            app: self.clone(),
            form,
            images: images.to_vec(),
        })
    }
}

impl Report {
    pub fn file_name() -> String {
        format!("offhand-diagnostics-{}.zip", Local::now().date_naive())
    }

    /// Blocks while it reads the log and writes the archive.
    pub fn save(self, path: &Path) -> Result<(), String> {
        if !path
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("zip"))
        {
            return Err("ZIP extension required".into());
        }
        let p = self.app.core.store.prefs()?;
        let view = journal::snapshot(
            &log_dir(&self.app),
            journal::retention(&p),
            self.form.occurrence,
            Local::now(),
        )?;
        let mut out = tempfile::NamedTempFile::new_in(path.parent().ok_or("Invalid destination")?)
            .map_err(err)?;
        archive::pack(&mut out, &p, &view, &self.form, &self.images)?;
        out.persist(path).map_err(err)?;
        Ok(())
    }
}
