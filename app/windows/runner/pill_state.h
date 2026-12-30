// What the recording pill shows. PanelController.swift has the Mac's version.
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <vector>

#include "texts.h"

// A frame without this field, or with something unknown in it.
struct UnreadableFrame {
  std::wstring field;
};

// One frame of a dictation: `View` in crates/app/src/view.rs, with its colors.
struct PillState {
  // What to show. The core sorts every phase into one of these.
  enum class Kind {
    kHidden,
    kPreparing,
    kRecording,
    kWorking,
    kNotice,
    kWarning,
    kFailure,
    kResult,
  };

  PillState() = default;
  // Throws UnreadableFrame.
  explicit PillState(const JsonObject& view);

  Kind kind = Kind::kHidden;
  // A dictation is running, also while its text is typed and the pill is gone.
  bool busy = false;
  // Only for choosing the words.
  std::wstring phase = L"idle";
  uint64_t turn = 0;
  std::wstring action;
  std::wstring detail;
  std::wstring caption;
  // Of a result.
  std::wstring text;
  std::vector<std::wstring> sources;
  uint64_t elapsed_ms = 0;
  // Until a recording stops by itself.
  int seconds_left = 0;
  int remaining = 0;
  float level = 0;
  bool cleanup = false;
  // The AI is at work, not only the speech engine.
  bool thinking = false;
  bool cancel_hint = false;
  bool show_time = true;

  // As 0xRRGGBB.
  std::vector<uint32_t> bars;
  uint32_t timer = 0xffffff;
  uint32_t progress = 0xffffff;

  // ResultWindow shows results.
  bool Hidden() const { return kind == Kind::kHidden || kind == Kind::kResult; }
  bool Recording() const { return kind == Kind::kRecording; }
  bool Working() const { return kind == Kind::kWorking; }
  bool Warning() const {
    return kind == Kind::kWarning || kind == Kind::kFailure;
  }
  // Something that is over, so its button closes it and does not cancel.
  bool Over() const { return Warning() || kind == Kind::kNotice; }

  std::wstring Label() const;
  std::wstring Time() const;
  // What the words are for, if not for typing them.
  std::wstring Mode() const;
  // Why it failed.
  std::wstring Reason() const;
};

// The state with what the frames before it leave behind.
class PillModel {
 public:
  // False if the frame is older than the one on screen.
  bool Apply(PillState next, double now);

  PillState state;

  // The latest microphone levels, oldest first. A silent microphone stays flat.
  std::array<float, 24> levels{};

  // When the current processing began.
  double working_since = 0;

  // Why the last button did nothing.
  std::wstring issue;

 private:
  bool recorded_ = false;
};
