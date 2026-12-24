// The window of the recording pill. It floats above everything and never takes
// the keyboard from the app that the person is dictating into.
#pragma once

#include <windows.h>

#include <winrt/Windows.UI.ViewManagement.h>

#include <functional>
#include <memory>
#include <string>

#include "pill_drawing.h"
#include "pill_state.h"

class PillWindow {
 public:
  // Gets what a button asks for: cancel, dismiss or stop.
  using Send = std::function<void(const char* action, uint64_t turn)>;

  explicit PillWindow(Send send);

  void Present(PillState next);
  void ShowIssue(const std::wstring& reason);

  HWND handle() const { return window_; }
  // Where a button is on the screen while the pointer is on the pill.
  POINT CenterOf(PillButton button) const;

 private:
  // The bitmap that Windows puts on the screen.
  struct Canvas {
    explicit Canvas(SIZE pixels);
    ~Canvas();
    const SIZE size;
    const HDC context;
    HBITMAP bitmap;
  };

  LRESULT Handle(UINT message, WPARAM wparam, LPARAM lparam);
  void Settle();
  void Draw();
  void Hide();
  PillButton ButtonAt(LPARAM place) const;
  void Press(PillButton button);

  const Send send_;
  HWND window_ = nullptr;
  winrt::Windows::UI::ViewManagement::UISettings settings_;
  PillModel model_;
  PillDrawing drawing_;
  PillDrawing::Moment moment_;
  std::unique_ptr<Canvas> canvas_;

  POINT position_{};
  float scale_ = 1;
  double shown_ = 0;
  double settled_ = 0;
  PillButton pressed_ = PillButton::kNone;
};
