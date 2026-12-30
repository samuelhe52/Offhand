use serde::{ser::SerializeStruct, Serialize, Serializer};

/// What a dictation is doing. The interfaces ask `kind` and `busy` what that
/// means for them, and need the phase itself only to choose their words.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Phase {
    #[default]
    Idle,
    Preparing,
    Recording,
    Processing,
    /// Waiting a little longer for a late result.
    Grace,
    Inserting,
    Empty,
    Muted,
    Interrupted,
    Error,
    Timeout,
    Paste,
    TranslationError,
    Answer,
}

impl Phase {
    fn name(self) -> &'static str {
        match self {
            Phase::Idle => "idle",
            Phase::Preparing => "preparing",
            Phase::Recording => "recording",
            Phase::Processing => "processing",
            Phase::Grace => "grace",
            Phase::Inserting => "inserting",
            Phase::Empty => "empty",
            Phase::Muted => "muted",
            Phase::Interrupted => "interrupted",
            Phase::Error => "error",
            Phase::Timeout => "timeout",
            Phase::Paste => "paste",
            Phase::TranslationError => "translation_error",
            Phase::Answer => "answer",
        }
    }

    /// What an interface shows for it.
    fn kind(self) -> &'static str {
        match self {
            // The Mac pill can stay visible without taking focus or clicks.
            Phase::Inserting if cfg!(target_os = "macos") => "working",
            Phase::Idle | Phase::Inserting => "hidden",
            Phase::Preparing => "preparing",
            Phase::Recording => "recording",
            Phase::Processing | Phase::Grace => "working",
            Phase::Empty => "notice",
            Phase::Muted | Phase::Interrupted => "warning",
            Phase::Error | Phase::Timeout => "failure",
            Phase::Paste | Phase::TranslationError | Phase::Answer => "result",
        }
    }

    /// Whether a dictation is running, so that nothing may get in its way.
    pub fn busy(self) -> bool {
        match self {
            Phase::Preparing
            | Phase::Recording
            | Phase::Processing
            | Phase::Grace
            | Phase::Inserting => true,
            Phase::Idle
            | Phase::Empty
            | Phase::Muted
            | Phase::Interrupted
            | Phase::Error
            | Phase::Timeout
            | Phase::Paste
            | Phase::TranslationError
            | Phase::Answer => false,
        }
    }
}

/// Three fields of `View`, which can therefore never disagree.
impl Serialize for Phase {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut fields = serializer.serialize_struct("Phase", 3)?;
        fields.serialize_field("phase", self.name())?;
        fields.serialize_field("kind", self.kind())?;
        fields.serialize_field("busy", &self.busy())?;
        fields.end()
    }
}

/// A result can appear before the main window has ever opened.
#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct CardAppearance {
    pub accent_color: String,
    pub color_style: String,
}

/// One frame of the recording panel.
#[derive(Clone, Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct View {
    #[serde(flatten)]
    pub phase: Phase,
    pub turn: u64,
    pub action: &'static str,
    pub elapsed_ms: u64,
    /// Until a recording stops by itself.
    pub seconds_left: u64,
    pub level: f32,
    pub cleanup: Option<bool>,
    /// The AI is at work, not only the speech engine.
    pub thinking: bool,
    pub cancel_hint: bool,
    pub detail: String,
    pub text: String,
    pub locale: String,
    pub wave: String,
    pub custom: serde_json::Value,
    pub width: String,
    pub show_time: bool,
    pub caption: String,
    pub remaining: u64,
    pub sources: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(crate) appearance: Option<CardAppearance>,
}

impl View {
    pub(crate) fn escape(&self) -> offhand_keys::Escape {
        use offhand_keys::Escape;
        match self.phase {
            Phase::Idle => Escape::Disabled,
            phase if phase.busy() => Escape::Confirm(self.turn),
            _ => Escape::Dismiss(self.turn),
        }
    }
}

#[test]
fn a_phase_says_what_it_means_beside_the_other_fields() {
    let view = View {
        phase: Phase::Timeout,
        turn: 3,
        ..View::default()
    };
    let frame = serde_json::to_value(view).unwrap();
    assert_eq!(frame["phase"], "timeout");
    assert_eq!(frame["kind"], "failure");
    assert_eq!(frame["busy"], false);
    assert_eq!(frame["turn"], 3);
}
