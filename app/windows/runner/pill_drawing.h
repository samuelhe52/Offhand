// How the recording pill looks. The Mac's is in Pill.swift and
// OverlayView.swift.
#pragma once

#include <windows.h>

#include <d2d1.h>
#include <dwrite.h>
#include <winrt/base.h>

#include <string>

#include "pill_state.h"

enum class PillButton { kNone, kCancel, kStop };

class PillDrawing {
 public:
  // Room for every state, at 100%. The pill is at its bottom.
  static constexpr D2D1_SIZE_F kSize{470, 230};

  PillDrawing();

  struct Moment {
    double now = 0;  // in seconds
    bool animated = true;
    // The pointer is on the pill, which brings out its buttons.
    bool hovering = false;
    PillButton hovered = PillButton::kNone;
  };

  // Draws on a bitmap that is `scale` times as large as kSize.
  void Draw(HDC canvas, SIZE pixels, float scale, const PillModel& model,
            const Moment& moment);

  // The next frame takes its own width at once. Others glide to theirs.
  void Reset() { width_ = 0; }

  // The button there in the last frame, and where a button was.
  PillButton ButtonAt(D2D1_POINT_2F point) const;
  D2D1_POINT_2F CenterOf(PillButton button) const;

 private:
  enum class Font { kText, kStrong, kTime, kCaption, kHeading };
  using Layout = winrt::com_ptr<IDWriteTextLayout>;

  Layout Lay(const std::wstring& text, Font font, float width = 2000) const;
  // The width of a line from Lay.
  static float WidthOf(const Layout& line);

  float Snap(float value) const;
  void Fill(const D2D1_RECT_F& area, float radius, D2D1_COLOR_F color);
  void Panel(const D2D1_RECT_F& area, float radius, D2D1_COLOR_F color);
  // Both are centered on `y`.
  void Write(const Layout& line, float x, float y, D2D1_COLOR_F color);
  void Sparkle(float x, float y, float size, D2D1_COLOR_F color);

  // Each returns how wide it is. Without `draw`, nothing is drawn.
  float Contents(float x, float y, bool draw);
  float Bars(float x, float y, bool draw);
  float Track(float x, float y, bool draw);
  float Dots(float x, float y, bool draw);

  void Buttons(const D2D1_RECT_F& pill);
  // What stands above the pill, from the bottom up. Each returns its top.
  float Caption(float bottom);
  float Reason(float bottom);
  float Mode(float bottom);
  float Issue(float bottom);

  winrt::com_ptr<ID2D1Factory> factory_;
  winrt::com_ptr<IDWriteFactory> writer_;
  winrt::com_ptr<ID2D1DCRenderTarget> target_;
  winrt::com_ptr<ID2D1SolidColorBrush> brush_;
  winrt::com_ptr<ID2D1StrokeStyle> round_;
  winrt::com_ptr<ID2D1PathGeometry> star_;

  // The frame being drawn.
  const PillModel* model_ = nullptr;
  Moment moment_;
  float scale_ = 1;

  float width_ = 0;
  double drawn_ = 0;
  D2D1_POINT_2F cancel_{};
  D2D1_POINT_2F stop_{};
};
