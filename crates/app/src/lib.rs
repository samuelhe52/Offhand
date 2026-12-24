//! Offhand without its interface: dictation, History, settings and backups.
//! The app around it implements [`Shell`] and passes on requests to [`App::call`].
mod adopt;
mod app;
mod backup;
mod commands;
#[cfg(test)]
mod contracts;
mod credentials;
mod delivery;
mod models;
mod pipeline;
mod policy;
mod preferences;
mod recognition;
mod recorder;
mod records;
mod reports;
mod services;
mod shell;
mod store;
mod styles;
mod system;
mod tasks;
mod text;
mod view;
mod webdav;

pub(crate) use app::{chinese, Core};
pub use app::{App, Opened};
pub use commands::panel_may;
pub use reports::Report;
pub use shell::Shell;
pub use view::View;
