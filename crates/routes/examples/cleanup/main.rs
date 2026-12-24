//! Compares cleanup prompts on the AI services saved in Offhand. Requests go
//! through the same code as in the app. See "Testing the cleanup prompts" in
//! the README.
mod score;
mod texts;

use futures_util::{future::join_all, stream, StreamExt};
use offhand_routes::{writing, AiProfile};
use rusqlite::{Connection, OpenFlags};
use score::{score, Tally};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::BTreeMap,
    fs,
    io::Write,
    path::PathBuf,
    sync::atomic::{AtomicUsize, Ordering},
    time::{Duration, Instant, SystemTime},
};
use texts::Text;

const STYLES: [&str; 4] = ["light", "clean", "organized", "coding"];
/// Requests in flight per service.
const LIMIT: usize = 8;
const HELP: &str = "\
Compares cleanup prompts on your AI services.

  --services LIST    deepseek,openrouter,... as set up in Offhand (default: the active one)
  --styles LIST      light,clean,organized,coding, or current for your own style
                     (default: the four built-in ones)
  --languages LIST   Languages of the built-in prompts: en,zh-CN (default: both)
  --prompt FILE      Also test this prompt, scored like the one style in --styles
  --dictations N     Texts from History; multiples of 18 spread evenly (default: 18)
  --repeats N        Runs of each text (default: 2)
  --save             Keep every result in target/cleanup-bench to read locally
  --show-held-out    Also list and save single held-out texts
  --dry-run          Only count the requests";

type Failure = Box<dyn std::error::Error>;

struct Options {
    services: Vec<String>,
    styles: Vec<String>,
    languages: Vec<String>,
    prompt: Option<PathBuf>,
    dictations: usize,
    repeats: usize,
    save: bool,
    show_held_out: bool,
    dry_run: bool,
}

impl Options {
    fn parse(mut args: impl Iterator<Item = String>) -> Result<Self, Failure> {
        let list = |s: &str| s.split(',').map(str::to_owned).collect::<Vec<_>>();
        let mut options = Self {
            services: vec![String::new()],
            styles: STYLES.map(str::to_owned).to_vec(),
            languages: list("en,zh-CN"),
            prompt: None,
            dictations: 18,
            repeats: 2,
            save: false,
            show_held_out: false,
            dry_run: false,
        };
        while let Some(name) = args.next() {
            let mut value = || args.next().ok_or(format!("{name} needs a value"));
            match name.as_str() {
                "--services" => options.services = list(&value()?),
                "--styles" => options.styles = list(&value()?),
                "--languages" => options.languages = list(&value()?),
                "--prompt" => options.prompt = Some(value()?.into()),
                "--dictations" => options.dictations = value()?.parse()?,
                "--repeats" => options.repeats = value()?.parse()?,
                "--save" => options.save = true,
                "--show-held-out" => options.show_held_out = true,
                "--dry-run" => options.dry_run = true,
                _ => return Err(format!("Unknown option {name}\n\n{HELP}").into()),
            }
        }
        let known = |s: &String| s == "current" || STYLES.contains(&s.as_str());
        if let Some(style) = options.styles.iter().find(|s| !known(s)) {
            return Err(format!("Unknown style {style}").into());
        }
        if options.prompt.is_some() && (options.styles.len() != 1 || options.styles[0] == "current")
        {
            return Err(
                "--prompt needs one built-in style to compare with, such as --styles clean".into(),
            );
        }
        Ok(options)
    }
}

struct Prompt {
    name: String,
    /// The built-in style whose rules decide what counts as a failure.
    style: String,
    system: String,
}

fn builtin(library: &Value, language: &str, style: &str) -> Result<Prompt, Failure> {
    let system = library["presets"][language]
        .as_array()
        .into_iter()
        .flatten()
        .find(|p| p["id"] == style)
        .and_then(|p| p["systemPrompt"].as_str())
        .ok_or(format!("No built-in {style} prompt in {language}"))?;
    Ok(Prompt {
        name: format!("{style} {language}"),
        style: style.into(),
        system: system.trim().into(),
    })
}

/// The style selected in the app, without its word list, added instructions
/// or rules for single apps. A style of the user's own is scored like Clean.
fn current(library: &Value, settings: &Value) -> Result<Prompt, Failure> {
    let id = settings["activePresetId"].as_str().unwrap_or("clean");
    let own = settings["promptPresets"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|p| p["id"] == id)
        .and_then(|p| p["systemPrompt"].as_str())
        .filter(|s| !s.trim().is_empty());
    let prompt = match own {
        Some(system) => Prompt {
            name: String::new(),
            style: "clean".into(),
            system: system.trim().into(),
        },
        None => {
            let language = settings["ai.builtinPromptLanguage"].as_str();
            builtin(library, language.unwrap_or("zh-CN"), id)?
        }
    };
    Ok(Prompt {
        name: "current".into(),
        ..prompt
    })
}

fn prompts(options: &Options, settings: &Value) -> Result<Vec<Prompt>, Failure> {
    let library = include_str!("../../../../desktop/content/library.json");
    let library: Value = serde_json::from_str(library)?;
    let mut prompts = Vec::new();
    for style in &options.styles {
        if style == "current" {
            prompts.push(current(&library, settings)?);
            continue;
        }
        for language in &options.languages {
            prompts.push(builtin(&library, language, style)?);
        }
    }
    if let Some(path) = &options.prompt {
        prompts.push(Prompt {
            name: "candidate".into(),
            style: options.styles[0].clone(),
            system: fs::read_to_string(path)?.trim().into(),
        });
    }
    Ok(prompts)
}

fn service(settings: &Value, provider: &str) -> Result<AiProfile, Failure> {
    let rows = settings["cloudAi.profiles"].as_array();
    let active = &settings["cloudAi.activeProfileId"];
    let mut rows: Vec<_> = rows.into_iter().flatten().collect();
    rows.sort_by_key(|row| row["id"] != *active);
    rows.into_iter()
        .find(|row| provider.is_empty() || row["provider"] == provider)
        .and_then(|row| AiProfile::deserialize(row).ok())
        .filter(writing::configured)
        .ok_or_else(|| format!("Set up {provider} under AI providers in Offhand first").into())
}

/// Settings and dictations from the app's profile. The app may be running, so
/// the database is only ever opened for reading.
fn profile(options: &Options) -> Result<(Value, Vec<String>), Failure> {
    let (root, folder) = if cfg!(windows) {
        ("APPDATA", "")
    } else {
        ("HOME", "Library/Application Support")
    };
    let path = PathBuf::from(std::env::var_os(root).ok_or(format!("{root} is not set"))?)
        .join(folder)
        .join("io.github.samuelhe52.offhand/profile.sqlite3");
    let db = Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY)
        .map_err(|_| "Cannot open Offhand's profile. Set up an AI service in the app first.")?;
    db.busy_timeout(Duration::from_secs(5))?;
    let settings: String = db.query_row("SELECT data FROM kv WHERE name='settings'", [], |r| {
        r.get(0)
    })?;
    let dictations = match options.dictations {
        0 => Vec::new(),
        _ => texts::dictations(&db)?,
    };
    Ok((serde_json::from_str(&settings)?, dictations))
}

struct Run<'a> {
    prompt: &'a Prompt,
    text: &'a Text,
    millis: u128,
    /// The output and the checks it failed, or why there is no answer.
    result: Result<(String, Vec<&'static str>), String>,
}

/// Every prompt gets a text at about the same time, so that a slow minute at
/// the service does not count against a single prompt.
fn plan<'a>(
    prompts: &'a [Prompt],
    texts: &'a [Text],
    repeats: usize,
) -> impl Iterator<Item = (&'a Prompt, &'a Text)> {
    (0..repeats)
        .flat_map(move |_| texts)
        .flat_map(move |text| prompts.iter().map(move |prompt| (prompt, text)))
        .filter(|(prompt, text)| text.applies_to(&prompt.style))
}

#[tokio::main]
async fn main() -> Result<(), Failure> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.iter().any(|a| a == "--help") {
        println!("{HELP}");
        return Ok(());
    }
    let options = Options::parse(args.into_iter())?;
    let (settings, dictations) = profile(&options)?;
    let prompts = prompts(&options, &settings)?;
    let services = options.services.iter().map(|s| service(&settings, s));
    let services = services.collect::<Result<Vec<_>, _>>()?;
    let mut texts = texts::cases();
    let written = texts.len();
    texts.extend(texts::sample(dictations, options.dictations));

    let each = plan(&prompts, &texts, options.repeats).count();
    let total = each * services.len();
    println!(
        "Texts: {written} written, {} dictations. Prompts: {}. Repeats: {}. Services: {}.\n{total} requests. Some written cases fit only some styles.",
        texts.len() - written,
        prompts.len(),
        options.repeats,
        services.len()
    );
    if options.dry_run {
        return Ok(());
    }

    let done = AtomicUsize::new(0);
    let results = join_all(services.iter().map(|service| {
        let done = &done;
        stream::iter(plan(&prompts, &texts, options.repeats))
            .map(move |(prompt, text)| async move {
                let started = Instant::now();
                let result = writing::generate(service, &prompt.system, &text.text, None).await;
                let millis = started.elapsed().as_millis();
                let count = done.fetch_add(1, Ordering::Relaxed) + 1;
                if count.is_multiple_of(200) {
                    eprintln!("{count} of {total}");
                }
                let result = result.map(|output| {
                    let failed = score(text, &prompt.style, &output);
                    (output, failed)
                });
                Run {
                    prompt,
                    text,
                    millis,
                    result,
                }
            })
            .buffer_unordered(LIMIT)
            .collect::<Vec<_>>()
    }))
    .await;

    for (service, runs) in services.iter().zip(&results) {
        println!("\n{} · {}", service.provider, service.model);
        report(&prompts, runs, false, true);
        report(&prompts, runs, true, options.show_held_out);
    }
    if options.save {
        save(&services, &results, options.show_held_out)?;
    }
    Ok(())
}

fn report(prompts: &[Prompt], runs: &[Run], held_out: bool, details: bool) {
    println!(
        "\n{:<17} {:>12} {:>12} {:>6} {:>7} {:>7}  Failed checks",
        if held_out { "Held out" } else { "Tuning" },
        "Texts failed",
        "Runs failed",
        "Errors",
        "Median",
        "90%"
    );
    let mut list = String::new();
    let mut errors = BTreeMap::new();
    for prompt in prompts {
        let mut tally = Tally::default();
        let of_prompt = runs
            .iter()
            .filter(|r| std::ptr::eq(r.prompt, prompt) && r.text.held_out == held_out);
        for run in of_prompt.clone() {
            let failed = run.result.as_ref().ok().map(|(_, failed)| failed.clone());
            tally.add(&run.text.id, run.millis, failed);
            if let Err(why) = &run.result {
                *errors.entry(why).or_insert(0) += 1;
            }
        }
        let time = |percent| {
            let millis = tally.millis(percent);
            millis.map_or("-".into(), |ms| format!("{:.2} s", ms as f64 / 1000.0))
        };
        let checks = tally.checks().into_iter();
        let checks: Vec<_> = checks
            .map(|(name, (runs, texts))| format!("{name} {runs} in {texts}"))
            .collect();
        println!(
            "{:<17} {:>12} {:>12} {:>6} {:>7} {:>7}  {}",
            prompt.name,
            format!("{} of {}", tally.failed_texts(), tally.texts.len()),
            format!("{} of {}", tally.failed_runs, tally.runs),
            tally.errors,
            time(50),
            time(90),
            checks.join(", ")
        );
        for (id, (count, failed)) in tally.texts.iter().filter(|(_, t)| !t.1.is_empty()) {
            let mut names = failed.concat();
            names.sort_unstable();
            names.dedup();
            let (failed, names) = (failed.len(), names.join(", "));
            // Written cases are invented, so their results can be shown.
            let shown = of_prompt.clone().find_map(|run| {
                let (output, failed) = run.result.as_ref().ok()?;
                let case = run.text.case.as_ref()?;
                (case.id == *id && !failed.is_empty()).then_some((&case.tests, output))
            });
            let about = shown.map_or(String::new(), |(tests, _)| format!(" ({tests})"));
            list += &format!(
                "  {}, {id}{about}: {failed} of {count}, {names}\n",
                prompt.name
            );
            if let Some((_, output)) = shown {
                list += &format!("      {}\n", output.replace('\n', " / "));
            }
        }
    }
    for (why, count) in errors {
        println!("{count} errors: {why}");
    }
    if details && !list.is_empty() {
        print!("\nFailed texts, with failed runs and checks:\n{list}");
    }
}

/// Dictations are private, so only the owner can read the file, and it is
/// inside a folder that Git ignores.
fn save(services: &[AiProfile], results: &[Vec<Run>], held_out: bool) -> Result<(), Failure> {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../target/cleanup-bench");
    let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH)?;
    let path = PathBuf::from(folder).join(format!("{}.jsonl", now.as_secs()));
    let mut folder = fs::DirBuilder::new();
    let mut file = fs::OpenOptions::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
        folder.mode(0o700);
        file.mode(0o600);
    }
    folder.recursive(true).create(path.parent().unwrap())?;
    let mut file = file.write(true).create_new(true).open(&path)?;
    for (service, runs) in services.iter().zip(results) {
        for run in runs.iter().filter(|r| held_out || !r.text.held_out) {
            let mut row = json!({
                "service": service.provider, "prompt": run.prompt.name, "id": run.text.id,
                "heldOut": run.text.held_out, "ms": run.millis, "text": run.text.text,
            });
            match &run.result {
                Ok((output, failed)) => {
                    row["output"] = json!(output);
                    row["failed"] = json!(failed);
                }
                Err(why) => row["error"] = json!(why),
            }
            writeln!(file, "{row}")?;
        }
    }
    let path = fs::canonicalize(path)?;
    println!(
        "\nSaved with full texts, readable only by you: {}",
        path.display()
    );
    println!("It contains your dictations. Delete it when you are done.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn options(args: &str) -> Result<Options, Failure> {
        Options::parse(args.split_whitespace().map(str::to_owned))
    }

    #[test]
    fn choices_are_checked_before_any_request() {
        assert!(options("--styles light,current --repeats 3").is_ok());
        for wrong in [
            "--styles fancy",
            "--repeats",
            "--repeats x",
            "--prompt p.txt",
            "--what",
        ] {
            assert!(options(wrong).is_err(), "{wrong}");
        }
        assert!(prompts(&options("--languages de").unwrap(), &Value::Null).is_err());
    }

    #[test]
    fn built_in_and_current_prompts_come_from_the_app() {
        let all = prompts(&options("").unwrap(), &Value::Null).unwrap();
        assert_eq!(all.len(), 8);
        assert!(all.iter().all(|p| p.system.contains("<asr_text>")));

        let selected = |settings| {
            let only = options("--styles current").unwrap();
            prompts(&only, &settings).unwrap().remove(0)
        };
        let light = selected(json!({"activePresetId":"light", "ai.builtinPromptLanguage":"en"}));
        assert_eq!(light.system, all[0].system);
        assert_eq!(
            (light.name.as_str(), light.style.as_str()),
            ("current", "light")
        );
        let own = selected(json!({
            "activePresetId":"mine", "promptPresets":[{"id":"mine", "systemPrompt":" Tidy up. "}]
        }));
        assert_eq!(
            (own.system.as_str(), own.style.as_str()),
            ("Tidy up.", "clean")
        );
    }

    #[test]
    fn the_active_service_is_preferred() {
        let row = |id| json!({"id":id, "provider":"openrouter", "model":"m", "apiKey":"k"});
        let settings = json!({
            "cloudAi.activeProfileId":"b", "cloudAi.profiles":[row("a"), row("b")]
        });
        assert_eq!(service(&settings, "").unwrap().id, "b");
        assert_eq!(service(&settings, "openrouter").unwrap().id, "b");
        assert!(service(&settings, "deepseek").is_err());
    }
}
