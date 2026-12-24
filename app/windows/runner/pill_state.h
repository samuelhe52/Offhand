// What the recording pill shows. PanelController.swift has the Mac's version.
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <vector>

#include "texts.h"

// One frame of a dictation: `View` in crates/app/src/view.rs, with its colors.
struct PillState {
  PillState() = default;
  explicit PillState(const JsonObject& view);

  std::wstring phase = L"idle";
  uint64_t turn = 0;
  std::wstring action;
  std::wstring detail;
  std::wstring caption;
  uint64_t elapsed_ms = 0;
  int remaining = 0;
  float level = 0;
  bool cleanup = false;
  bool show_time = true;

  // As 0xRRGGBB.
  std::vector<uint32_t> bars;
  uint32_t timer = 0xffffff;
  uint32_t progress = 0xffffff;

  // The pill leaves before the text is typed, so that it cannot cover the
  // field. The main window shows results.
  bool Hidden() const;
  bool Recording() const { return phase == L"recording"; }
  bool Working() const { return phase == L"processing" || phase == L"grace"; }
  bool Failed() const { return phase == L"error" || phase == L"timeout"; }
  bool Warning() const;
  // Something that is over, so its button closes it and does not cancel.
  bool Notice() const;
  // The AI is at work, not only the voice engine.
  bool Thinking() const;

  // A recording stops by itself after five minutes.
  int SecondsLeft() const;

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
