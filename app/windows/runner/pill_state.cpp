#include "pill_state.h"

#include <icu.h>

#include <algorithm>
#include <cmath>
#include <cwchar>
#include <utility>

using winrt::Windows::Data::Json::JsonValue;
using winrt::Windows::Data::Json::JsonValueType;

namespace {

using Kind = PillState::Kind;

JsonValue Field(const JsonObject& object, const wchar_t* name) {
  if (!object.HasKey(name)) throw UnreadableFrame{name};
  return object.GetNamedValue(name);
}

JsonValue Field(const JsonObject& object, const wchar_t* name,
                JsonValueType type) {
  const JsonValue value = Field(object, name);
  if (value.ValueType() != type) throw UnreadableFrame{name};
  return value;
}

std::wstring String(const JsonObject& object, const wchar_t* name) {
  return std::wstring(Field(object, name, JsonValueType::String).GetString());
}

double Number(const JsonObject& object, const wchar_t* name) {
  return Field(object, name, JsonValueType::Number).GetNumber();
}

bool Boolean(const JsonObject& object, const wchar_t* name) {
  return Field(object, name, JsonValueType::Boolean).GetBoolean();
}

Kind KindOf(const std::wstring& name) {
  for (const auto& [known, kind] : {
           std::pair{L"hidden", Kind::kHidden},
           std::pair{L"preparing", Kind::kPreparing},
           std::pair{L"recording", Kind::kRecording},
           std::pair{L"working", Kind::kWorking},
           std::pair{L"notice", Kind::kNotice},
           std::pair{L"warning", Kind::kWarning},
           std::pair{L"failure", Kind::kFailure},
           std::pair{L"result", Kind::kResult},
       }) {
    if (name == known) return kind;
  }
  throw UnreadableFrame{L"kind"};
}

uint32_t Color(const std::wstring& hex) {
  return std::wcstoul(hex.c_str() + 1, nullptr, 16);
}

// In the language of the app, which can differ from that of Windows. Empty if
// it is not the code of a language.
std::wstring LanguageName(const std::wstring& code) {
  UChar name[128];
  UErrorCode status = U_ZERO_ERROR;
  const int length =
      uloc_getDisplayName(Utf8(code).c_str(), InChinese() ? "zh-Hans" : "en",
                          name, ARRAYSIZE(name), &status);
  if (U_FAILURE(status)) return {};
  const std::wstring found(name, name + length);
  return found == code ? std::wstring() : found;
}

}  // namespace

PillState::PillState(const JsonObject& view)
    : kind(KindOf(String(view, L"kind"))),
      busy(Boolean(view, L"busy")),
      phase(String(view, L"phase")),
      turn(static_cast<uint64_t>(Number(view, L"turn"))),
      action(String(view, L"action")),
      detail(String(view, L"detail")),
      caption(String(view, L"caption")),
      text(String(view, L"text")),
      elapsed_ms(static_cast<uint64_t>(Number(view, L"elapsedMs"))),
      seconds_left(static_cast<int>(Number(view, L"secondsLeft"))),
      remaining(static_cast<int>(Number(view, L"remaining"))),
      level(static_cast<float>(Number(view, L"level"))),
      thinking(Boolean(view, L"thinking")),
      cancel_hint(Boolean(view, L"cancelHint")),
      show_time(Boolean(view, L"showTime")) {
  // It is null while nobody has chosen.
  const JsonValue chosen = Field(view, L"cleanup");
  cleanup = chosen.ValueType() == JsonValueType::Boolean && chosen.GetBoolean();
  for (const auto& source :
       Field(view, L"sources", JsonValueType::Array).GetArray()) {
    sources.emplace_back(source.GetString());
  }
  Field(view, L"palette", JsonValueType::Object);
  const JsonObject palette = view.GetNamedObject(L"palette");
  for (const auto& bar :
       Field(palette, L"bars", JsonValueType::Array).GetArray()) {
    bars.push_back(Color(std::wstring(bar.GetString())));
  }
  timer = Color(String(palette, L"timer"));
  progress = Color(String(palette, L"progress"));
}

std::wstring PillState::Label() const {
  if (phase == L"preparing") return Text(L"overlay.preparing");
  if (phase == L"recording") return Text(L"overlay.listening");
  if (phase == L"processing") {
    if (action == L"ask") return Text(L"overlay.asking");
    if (action == L"translate") return Text(L"overlay.translating");
    return Text(detail == L"ai" ? L"overlay.processingAi"
                                : L"overlay.processing");
  }
  if (phase == L"grace") {
    std::wstring label = Text(L"overlay.awaitingLateResult");
    if (remaining > 0) {
      label += L" · " +
               Text(L"recording.remainingSeconds", std::to_wstring(remaining));
    }
    return label;
  }
  if (phase == L"muted") return Text(L"overlay.warnMicMuted");
  if (phase == L"empty") {
    return Text(detail == L"formatted" ? L"overlay.toastNoOutput"
                                       : L"overlay.toastNoText");
  }
  if (phase == L"interrupted") return Text(L"overlay.interrupted");
  if (phase == L"timeout") return Text(L"recorder.processingTimeoutTitle");
  if (phase == L"error") {
    if (action != L"ask") return Text(L"recorder.recognitionFailedTitle");
    return Text(detail == L"ask_no_ai" ? L"recorder.askNoAiTitle"
                                       : L"recorder.askFailedTitle");
  }
  return {};
}

std::wstring PillState::Time() const {
  if (!Recording() || !show_time) return {};
  return seconds_left > 60 ? std::to_wstring(elapsed_ms / 1000) + L"s"
                           : Text(L"recording.remainingSeconds",
                                  std::to_wstring(seconds_left));
}

std::wstring PillState::Mode() const {
  if (cancel_hint) return Text(L"overlay.cancelHint");
  if (!Recording() && !Working()) return {};
  if (action == L"ask") return Text(L"overlay.modeAsk");
  if (action != L"translate") return {};
  const std::wstring language = LanguageName(detail);
  return language.empty() ? Text(L"voiceActions.translate.title")
                          : Text(L"overlay.modeTranslate", language);
}

std::wstring PillState::Reason() const {
  if (phase == L"timeout") return Text(L"recorder.processingTimeoutDetail");
  if (phase != L"error") return {};
  return detail == L"ask_no_ai" ? Text(L"recorder.askNoAiDetail") : detail;
}

bool PillModel::Apply(PillState next, double now) {
  if (next.turn < state.turn) return false;
  if (next.turn != state.turn) recorded_ = false;
  if (next.turn != state.turn || next.phase != state.phase) issue.clear();
  // Some frames only bring a new caption.
  if (next.Recording() && (!recorded_ || next.elapsed_ms != state.elapsed_ms)) {
    const float level = std::tanh(next.level * 1.7f);
    if (!recorded_) levels.fill(level);
    std::rotate(levels.begin(), levels.begin() + 1, levels.end());
    levels.back() = level;
    recorded_ = true;
  }
  if (next.Working() && !state.Working()) working_since = now;
  state = std::move(next);
  return true;
}
