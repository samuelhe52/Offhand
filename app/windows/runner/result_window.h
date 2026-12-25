// The card for an answer, and for text that could not be typed or translated.
// Like the pill, it floats above everything and leaves the keyboard to the app
// in use. ResultCard.swift has the Mac's version.
#pragma once

#include <windows.h>

#include <functional>
#include <string>
#include <vector>

#include "pill_state.h"

class ResultWindow {
 public:
  // Asks the core for something. `refused` hears why nothing happened.
  using Refused = std::function<void(const std::wstring& reason)>;
  using Ask = std::function<void(const char* name, const std::string& arguments,
                                 Refused refused)>;

  explicit ResultWindow(Ask ask);

  void Present(const PillState& state);

  HWND handle() const { return window_; }
  HWND text() const { return text_; }
  // Where these are on the screen.
  POINT CenterOf(size_t target) const;

  // What a click can mean. After these two come the sources that open.
  static constexpr size_t kCopy = 0;
  static constexpr size_t kClose = 1;
  static constexpr size_t kSources = 2;

 private:
  struct Line {
    std::wstring text;
    RECT area;
    HFONT font;
    COLORREF color;
    UINT format;
  };
  struct Target {
    RECT area;
    // Of a source.
    std::wstring address;
  };
  static constexpr size_t kNone = static_cast<size_t>(-1);

  LRESULT HandleText(UINT message, WPARAM wparam, LPARAM lparam);
  LRESULT Handle(UINT message, WPARAM wparam, LPARAM lparam);
  int Scaled(float size) const;
  void Lay();
  int Add(const std::wstring& text, HFONT font, COLORREF color, UINT format,
          int left, int top, int width);
  void Paint(HDC canvas);
  void PaintButton(HDC canvas, size_t target, const wchar_t* glyph,
                   COLORREF color);
  size_t TargetAt(POINT place) const;
  void Press(size_t target);
  // Tells the core what is selected.
  void Select();
  void Copy();
  // Tells the core when the pointer comes or goes: a failed paste waits for it.
  void Hover();
  Refused Say(const wchar_t* key);

  const Ask ask_;
  HWND window_ = nullptr;
  HWND text_ = nullptr;
  // What Windows does with messages to the text.
  WNDPROC edit_ = nullptr;
  const HBRUSH field_brush_;
  HFONT small_ = nullptr;
  HFONT strong_ = nullptr;
  HFONT large_ = nullptr;
  HFONT glyphs_ = nullptr;

  PillState state_;
  std::vector<Line> lines_;
  std::vector<Target> targets_;
  RECT field_{};
  float scale_ = 1;

  size_t hovered_ = kNone;
  size_t pressed_ = kNone;
  bool copied_ = false;
  bool over_ = false;
  // Why the last button did nothing.
  std::wstring issue_;
  // What had the keyboard in this app before a click on the text.
  HWND typing_ = nullptr;
};
