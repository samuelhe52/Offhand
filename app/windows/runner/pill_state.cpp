#include "pill_state.h"

#include <icu.h>

#include <algorithm>
#include <cmath>
#include <cwchar>

using winrt::Windows::Data::Json::JsonValueType;

namespace {

uint32_t Color(const winrt::hstring& hex) {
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
    : phase(view.GetNamedString(L"phase")),
      turn(static_cast<uint64_t>(view.GetNamedNumber(L"turn"))),
      action(view.GetNamedString(L"action", L"")),
      detail(view.GetNamedString(L"detail", L"")),
      caption(view.GetNamedString(L"caption", L"")),
      elapsed_ms(static_cast<uint64_t>(view.GetNamedNumber(L"elapsedMs", 0))),
      remaining(static_cast<int>(view.GetNamedNumber(L"remaining", 0))),
      level(static_cast<float>(view.GetNamedNumber(L"level", 0))),
      show_time(view.GetNamedBoolean(L"showTime", true)) {
  // It is null while nobody has chosen.
  const auto chosen = view.GetNamedValue(L"cleanup", nullptr);
  cleanup = chosen && chosen.ValueType() == JsonValueType::Boolean &&
            chosen.GetBoolean();
  const auto palette = view.GetNamedObject(L"palette");
  for (const auto& bar : palette.GetNamedArray(L"bars")) {
    bars.push_back(Color(bar.GetString()));
  }
  timer = Color(palette.GetNamedString(L"timer"));
  progress = Color(palette.GetNamedString(L"progress"));
}

bool PillState::Hidden() const {
  return !(phase == L"preparing" || Recording() || Working() || Notice());
}

bool PillState::Warning() const {
  return Failed() || phase == L"muted" || phase == L"interrupted";
}

bool PillState::Notice() const { return Warning() || phase == L"empty"; }

bool PillState::Thinking() const {
  return phase == L"processing" && (detail == L"ai" || action != L"dictate");
}

int PillState::SecondsLeft() const {
  return std::max(0, 300 - static_cast<int>(elapsed_ms / 1000));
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
      label += L" · " + Text(L"recording.remainingSeconds",
                             std::to_wstring(remaining));
    }
    return label;
  }
  if (phase == L"muted") return Text(L"overlay.warnMicMuted");
  if (phase == L"empty") return Text(L"overlay.toastNoText");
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
  const int left = SecondsLeft();
  return left > 60
             ? std::to_wstring(elapsed_ms / 1000) + L"s"
             : Text(L"recording.remainingSeconds", std::to_wstring(left));
}

std::wstring PillState::Mode() const {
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
