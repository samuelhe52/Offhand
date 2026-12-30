//! Every request an interface can make, by name, with JSON in and out.
use crate::{backup, models, records, reports, services, system, tasks, webdav, App};
use serde::{de::DeserializeOwned, Serialize};
use serde_json::Value;

type Reply = Result<Value, String>;

/// A missing argument reads as null, which only an optional one accepts.
fn arg<T: DeserializeOwned>(args: &Value, name: &str) -> Result<T, String> {
    serde_json::from_value(args.get(name).cloned().unwrap_or(Value::Null))
        .map_err(|error| format!("{name}: {error}"))
}

fn value(result: Result<impl Serialize, String>) -> Reply {
    serde_json::to_value(result?).map_err(|error| error.to_string())
}

/// The recording panel shows other people's words, such as web search answers,
/// so it may only control the turn on screen.
pub fn panel_may(name: &str, args: &Value) -> bool {
    match name {
        "copy_result" | "select_result" | "hover_result" | "open_link" => true,
        "command" => {
            matches!(args["action"].as_str(), Some("cancel" | "dismiss" | "stop"))
                && args["turn"].is_u64()
        }
        _ => false,
    }
}

impl App {
    /// Quick commands reply before this returns, so two of them cannot change
    /// places. Slow ones reply later, from another thread.
    pub fn call(&self, name: &str, args: Value, reply: impl FnOnce(Reply) + Send + 'static) {
        match self.quick(name, &args) {
            Some(result) => reply(result),
            None => {
                let (app, name) = (self.clone(), name.to_owned());
                let work = tasks::spawn(async move { app.slow(&name, args).await });
                tasks::spawn(async move { reply(outcome(work).await) });
            }
        }
    }

    fn quick(&self, name: &str, args: &Value) -> Option<Reply> {
        Some(match name {
            "preferences" => value(self.preferences()),
            "configure" => value(arg(args, "patch").and_then(|patch| self.configure(patch))),
            "session" => value(Ok(self.session())),
            "command" => value(
                arg::<String>(args, "action")
                    .and_then(|action| self.command(&action, arg(args, "turn")?)),
            ),
            "copy_result" => value(arg(args, "turn").and_then(|turn| self.copy_result(turn))),
            "select_result" => value(
                arg(args, "turn").and_then(|turn| self.select_result(turn, arg(args, "text")?)),
            ),
            "hover_result" => value(
                arg(args, "turn").and_then(|turn| self.hover_result(turn, arg(args, "over")?)),
            ),
            "copy_text" => value(arg(args, "text").and_then(|text| self.shell.copy(text))),
            "shortcut_edit" => value(arg(args, "paused").map(|on| self.pause_shortcuts(on))),
            #[cfg(windows)]
            "own_field" => value(arg(args, "focused").map(offhand_platform::own_field)),
            "health" => value(self.health()),
            "interface_error" => {
                reports::log(self, "error", "interface_error");
                Ok(Value::Null)
            }
            "weights" => value(Ok(self.core.models.list())),
            "remove_record" => value(arg::<String>(args, "id").and_then(|id| self.remove(&id))),
            "open_link" => {
                value(arg::<String>(args, "url").and_then(|url| system::open_link(self, &url)))
            }
            "reveal_file_in_folder" => value(
                arg::<std::path::PathBuf>(args, "filePath")
                    .and_then(|path| self.shell.reveal(&path)),
            ),
            "read_words" => value(arg(args, "path").and_then(system::read_words)),
            "write_words" => value(
                arg(args, "path").and_then(|path| system::write_words(path, arg(args, "text")?)),
            ),
            "library" => Ok(system::content().clone()),
            "catalog" => Ok(system::catalog()),
            "active_model" => value(services::active_model(self)),
            "search_options" => {
                value(arg(args, "profileId").and_then(|id| services::search_options(self, id)))
            }
            "webdav_progress" => value(Ok(webdav::current(self))),
            _ => return None,
        })
    }

    async fn slow(&self, name: &str, args: Value) -> Reply {
        let a = &args;
        match name {
            "devices" => value(blocking(offhand_input::devices).await?),
            "accelerators" => value(blocking(offhand_speech::devices).await),
            "model" => value(models::act(self, arg(a, "action")?, arg(a, "id")?).await),
            "model_folder" => value(models::folder(self, arg(a, "action")?, arg(a, "path")?).await),
            "grant" => value(system::grant(self, arg(a, "kind")?).await),
            "test_microphone" => value(system::test_microphone(self).await),
            "active_app" => value(system::active_app().await),
            "test_service" => value(
                services::test_service(
                    self,
                    arg(a, "kind")?,
                    arg(a, "profileId")?,
                    arg(a, "language")?,
                )
                .await,
            ),
            "test_search" => {
                value(services::test_search(self, arg(a, "key")?, arg(a, "profileId")?).await)
            }
            "query_history" => value(
                records::query_history(
                    self,
                    arg(a, "limit")?,
                    arg(a, "offset")?,
                    arg(a, "keyword")?,
                    arg(a, "favoriteOnly")?,
                    arg::<Option<bool>>(a, "canceledOnly")?.unwrap_or(false),
                )
                .await,
            ),
            "statistics" => value(records::statistics(self, arg(a, "since")?).await),
            "edit_record" => {
                value(records::edit_record(self, arg(a, "id")?, arg(a, "patch")?).await)
            }
            "retry_record" => value(records::retry_record(self, arg(a, "id")?).await),
            "export_records" => value(
                records::export_records(
                    self,
                    arg(a, "path")?,
                    arg(a, "format")?,
                    arg(a, "id")?,
                    arg(a, "keyword")?,
                    arg(a, "favoriteOnly")?,
                )
                .await,
            ),
            "diagnostic_log" => value(reports::recent(self).await),
            "open_log_folder" => value(reports::open_folder(self).await),
            "diagnostic_preview" => value(reports::preview(self, arg(a, "occurrence")?).await),
            "backup_export" => {
                value(backup::export_to(self, arg(a, "path")?, arg(a, "selection")?).await)
            }
            "backup_inspect" => value(backup::inspect_file(self, arg(a, "path")?).await),
            "backup_apply" => value(backup::apply(self, arg(a, "token")?, arg(a, "mic")?).await),
            "backup_cancel" => value(backup::cancel(self, arg(a, "token")?).await),
            "backup_open_folder" => value(backup::open_folder(self, arg(a, "folder")?).await),
            "webdav_configure" => value(webdav::configure(self, arg(a, "settings")?).await),
            "webdav_list" => value(webdav::list(self, arg(a, "login")?).await),
            "webdav_restore" => value(
                webdav::restore(self, arg(a, "login")?, arg(a, "name")?, arg(a, "size")?).await,
            ),
            "webdav_backup_now" => value(webdav::run(self, false).await),
            _ => Err(format!("Unknown command: {name}")),
        }
    }
}

/// Without an answer to a crashed request, the page would wait forever. What
/// the crash says can hold dictated words, so it stays out.
async fn outcome(work: tokio::task::JoinHandle<Reply>) -> Reply {
    work.await
        .unwrap_or_else(|_| Err("Offhand could not finish this. Please try again.".into()))
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> T + Send + 'static,
) -> Result<T, String> {
    tasks::spawn_blocking(work)
        .await
        .map_err(|error| error.to_string())
}

#[test]
fn a_crashed_request_is_answered() {
    let work = tasks::spawn(async { panic!("dictated words") });
    let reply = tasks::runtime().block_on(outcome(work));
    assert!(!reply.unwrap_err().contains("dictated"));
}

#[test]
fn the_panel_controls_only_the_turn_on_screen() {
    use serde_json::json;
    assert!(panel_may("command", &json!({"action":"cancel","turn":3})));
    assert!(panel_may("copy_result", &json!({"turn":3})));
    assert!(panel_may("hover_result", &json!({"turn":3,"over":true})));
    assert!(panel_may("select_result", &json!({"turn":3,"text":"a"})));
    for (name, args) in [
        ("command", json!({"action":"toggle","turn":3})),
        ("command", json!({"action":"cancel"})),
        ("preferences", json!({})),
        ("configure", json!({"patch":{}})),
        ("copy_text", json!({"text":"a"})),
        ("recording", json!({"id":"a"})),
    ] {
        assert!(!panel_may(name, &args), "{name}");
    }
}
