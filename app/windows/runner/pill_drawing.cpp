#include "pill_drawing.h"

#include <algorithm>
#include <cmath>
#include <numbers>

using D2D1::ColorF;
using D2D1::Point2F;
using D2D1::RectF;
using winrt::check_hresult;

namespace {

const D2D1_COLOR_F kPanel = ColorF(0x0b0b0c);
const D2D1_COLOR_F kHairline = ColorF(0xffffff, 0.1f);
const D2D1_COLOR_F kWhite = ColorF(0xffffff);
const D2D1_COLOR_F kQuiet = ColorF(0x999999);
const D2D1_COLOR_F kWarning = ColorF(0xf87171);

constexpr float kMiddle = PillDrawing::kSize.width / 2;
constexpr float kMargin = 8;
constexpr float kPillHeight = 38;
constexpr float kPadding = 16;
constexpr float kGap = 5;
constexpr float kButton = 26;
constexpr float kButtonGap = 4;
constexpr float kTrack = 48;
constexpr float kTextWidth = 400;
constexpr float kCaptionLine = 22;
constexpr float kReasonLine = 18;

float Pulse(double now, double seconds) {
  return static_cast<float>(
      0.5 + 0.5 * std::cos(now * 2 * std::numbers::pi / seconds));
}

float EaseOut(double part) {
  return static_cast<float>(1 - std::pow(1 - std::clamp(part, 0.0, 1.0), 3));
}

// How long the work usually takes, from how long the recording was.
double Estimate(uint64_t elapsed_ms) {
  const int seconds = static_cast<int>(elapsed_ms / 1000);
  if (seconds <= 5) return 2;
  if (seconds <= 15) return 3;
  if (seconds <= 30) return 4;
  if (seconds <= 60) return 5;
  return std::min(13, 3 + (seconds + 59) / 60 * 2);
}

}  // namespace

PillDrawing::PillDrawing() {
  check_hresult(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,
                                  factory_.put()));
  check_hresult(DWriteCreateFactory(
      DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown**>(writer_.put())));
  // In software: the picture is small, and a graphics card can go away.
  check_hresult(factory_->CreateDCRenderTarget(
      D2D1::RenderTargetProperties(
          D2D1_RENDER_TARGET_TYPE_SOFTWARE,
          D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
                            D2D1_ALPHA_MODE_PREMULTIPLIED)),
      target_.put()));
  // ClearType needs to know what is behind the text.
  target_->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  check_hresult(target_->CreateSolidColorBrush(kWhite, brush_.put()));
  check_hresult(factory_->CreateStrokeStyle(
      D2D1::StrokeStyleProperties(D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND),
      nullptr, 0, round_.put()));

  check_hresult(factory_->CreatePathGeometry(star_.put()));
  winrt::com_ptr<ID2D1GeometrySink> sink;
  check_hresult(star_->Open(sink.put()));
  sink->BeginFigure(Point2F(0, -1), D2D1_FIGURE_BEGIN_FILLED);
  for (const auto& [middle, end] :
       {std::pair{Point2F(0.15f, -0.15f), Point2F(1, 0)},
        std::pair{Point2F(0.15f, 0.15f), Point2F(0, 1)},
        std::pair{Point2F(-0.15f, 0.15f), Point2F(-1, 0)},
        std::pair{Point2F(-0.15f, -0.15f), Point2F(0, -1)}}) {
    sink->AddQuadraticBezier(D2D1::QuadraticBezierSegment(middle, end));
  }
  sink->EndFigure(D2D1_FIGURE_END_CLOSED);
  check_hresult(sink->Close());
}

void PillDrawing::Draw(HDC canvas, SIZE pixels, float scale,
                       const PillModel& model, const Moment& moment) {
  model_ = &model;
  moment_ = moment;
  scale_ = scale;
  const PillState& state = model.state;

  const RECT area{0, 0, pixels.cx, pixels.cy};
  check_hresult(target_->BindDC(canvas, &area));
  target_->SetDpi(96 * scale, 96 * scale);
  target_->BeginDraw();
  target_->Clear();

  const float left_padding =
      state.Recording() && state.cleanup ? 36 : kPadding;
  const float goal = left_padding + Contents(0, 0, false) + kPadding;
  if (width_ == 0 || !moment.animated) {
    width_ = goal;
  } else {
    const double passed = std::min(moment.now - drawn_, 0.1);
    width_ += (goal - width_) * static_cast<float>(1 - std::exp(-passed * 14));
  }
  drawn_ = moment.now;

  const float bottom = Snap(kSize.height - kMargin);
  const float left = Snap(kMiddle - width_ / 2);
  const D2D1_RECT_F pill =
      RectF(left, bottom - kPillHeight, Snap(left + width_), bottom);
  const float middle = bottom - kPillHeight / 2;

  Buttons(pill);
  Panel(pill, kPillHeight / 2, kPanel);
  target_->PushAxisAlignedClip(pill, D2D1_ANTIALIAS_MODE_ALIASED);
  if (left_padding != kPadding) {
    Sparkle(left + 21, middle, 13, ColorF(state.progress));
  }
  Contents(left + left_padding, middle, true);
  target_->PopAxisAlignedClip();

  float top = pill.top - kGap;
  if (state.Recording() && !state.caption.empty()) top = Caption(top) - kGap;
  if (!state.Reason().empty()) top = Reason(top) - kGap;
  if (!state.Mode().empty()) top = Mode(top) - kGap;
  if (!model.issue.empty()) Issue(top);
  target_->EndDraw();
}

PillButton PillDrawing::ButtonAt(D2D1_POINT_2F point) const {
  if (!moment_.hovering) return PillButton::kNone;
  const auto on = [&point](D2D1_POINT_2F center) {
    return std::hypot(point.x - center.x, point.y - center.y) <= kButton / 2;
  };
  if (on(cancel_)) return PillButton::kCancel;
  if (model_->state.Recording() && on(stop_)) return PillButton::kStop;
  return PillButton::kNone;
}

D2D1_POINT_2F PillDrawing::CenterOf(PillButton button) const {
  return button == PillButton::kStop ? stop_ : cancel_;
}

PillDrawing::Layout PillDrawing::Lay(const std::wstring& text, Font font,
                                     float width) const {
  const auto family = font == Font::kTime ? L"Consolas" : L"Segoe UI";
  const auto weight = font == Font::kStrong || font == Font::kHeading
                          ? DWRITE_FONT_WEIGHT_SEMI_BOLD
                          : DWRITE_FONT_WEIGHT_NORMAL;
  const float size = font == Font::kCaption   ? 14.0f
                     : font == Font::kHeading ? 10.0f
                                              : 12.0f;
  winrt::com_ptr<IDWriteTextFormat> format;
  // The language decides between the Chinese and Japanese shapes of characters.
  check_hresult(writer_->CreateTextFormat(
      family, nullptr, weight, DWRITE_FONT_STYLE_NORMAL,
      DWRITE_FONT_STRETCH_NORMAL, size, InChinese() ? L"zh-CN" : L"en-US",
      format.put()));
  Layout layout;
  check_hresult(writer_->CreateTextLayout(text.c_str(),
                                          static_cast<UINT32>(text.size()),
                                          format.get(), width, 2000,
                                          layout.put()));
  return layout;
}

float PillDrawing::WidthOf(const Layout& line) {
  DWRITE_TEXT_METRICS size;
  check_hresult(line->GetMetrics(&size));
  return size.widthIncludingTrailingWhitespace;
}

// To the nearest edge of a pixel, for sharp lines at every scaling.
float PillDrawing::Snap(float value) const {
  return std::round(value * scale_) / scale_;
}

void PillDrawing::Fill(const D2D1_RECT_F& area, float radius,
                       D2D1_COLOR_F color) {
  brush_->SetColor(color);
  target_->FillRoundedRectangle(D2D1::RoundedRect(area, radius, radius),
                                brush_.get());
}

void PillDrawing::Panel(const D2D1_RECT_F& area, float radius,
                        D2D1_COLOR_F color) {
  Fill(area, radius, color);
  const float line = std::max(1.0f, std::round(scale_)) / scale_;
  const float inset = line / 2;
  brush_->SetColor(kHairline);
  target_->DrawRoundedRectangle(
      D2D1::RoundedRect(RectF(area.left + inset, area.top + inset,
                              area.right - inset, area.bottom - inset),
                        radius - inset, radius - inset),
      brush_.get(), line);
}

void PillDrawing::Write(const Layout& line, float x, float y,
                        D2D1_COLOR_F color) {
  DWRITE_TEXT_METRICS size;
  check_hresult(line->GetMetrics(&size));
  brush_->SetColor(color);
  target_->DrawTextLayout(Point2F(x, y - size.height / 2), line.get(),
                          brush_.get());
}

void PillDrawing::Sparkle(float x, float y, float size, D2D1_COLOR_F color) {
  brush_->SetColor(color);
  const auto star = [&](float dx, float dy, float radius) {
    target_->SetTransform(
        D2D1::Matrix3x2F::Scale(radius * size, radius * size) *
        D2D1::Matrix3x2F::Translation(x + dx * size, y + dy * size));
    target_->FillGeometry(star_.get(), brush_.get());
  };
  star(-0.08f, 0.08f, 0.46f);
  star(0.36f, -0.34f, 0.2f);
  target_->SetTransform(D2D1::Matrix3x2F::Identity());
}

float PillDrawing::Contents(float x, float y, bool draw) {
  const PillState& state = model_->state;
  if (state.phase == L"preparing") return Dots(x, y, draw);
  if (state.Recording()) {
    float width = Bars(x, y, draw);
    if (const std::wstring time = state.Time(); !time.empty()) {
      const int left = state.SecondsLeft();
      const Layout line = Lay(time, Font::kTime);
      width += 6;
      if (draw) {
        Write(line, x + width, y,
              ColorF(left > 60   ? state.timer
                     : left > 10 ? 0xfb923c
                                 : 0xfbbf24));
      }
      width += WidthOf(line);
    }
    return width;
  }
  const Layout label = Lay(
      state.Label(), state.Warning() ? Font::kStrong : Font::kText);
  if (!state.Working()) {
    if (draw) Write(label, x, y, state.Warning() ? kWarning : kWhite);
    return WidthOf(label);
  }
  const D2D1_COLOR_F color = ColorF(state.progress);
  float width = Track(x, y, draw) + 8;
  if (state.Thinking()) {
    if (draw) {
      const float glow = moment_.animated ? Pulse(moment_.now, 1.8) : 1;
      Sparkle(x + width + 6, y, 10 + 2 * glow,
              ColorF(state.progress, 0.55f + 0.45f * glow));
    }
    width += 16;
  }
  if (draw) Write(label, x + width, y, color);
  return width + WidthOf(label);
}

float PillDrawing::Bars(float x, float y, bool draw) {
  const PillState& state = model_->state;
  int count = static_cast<int>(state.bars.size());
  // The countdown is wider than the timer, so it takes the place of some bars.
  if (state.show_time && state.SecondsLeft() <= 60) count = count * 2 / 3;
  if (count == 0) return 0;
  // Whole pixels, or every other bar would be blurred.
  const float bar = Snap(2.5f);
  const float step = Snap(4.5f);
  const auto* levels = model_->levels.data() + model_->levels.size() - count;
  for (int index = 0; draw && index < count; ++index) {
    const float side = std::abs(2.0f * index / std::max(count - 1, 1) - 1);
    const float height = std::max(3.0f, 18 * levels[index] * (1 - 0.15f * side));
    const float left = Snap(x) + step * index;
    Fill(RectF(left, y - height / 2, left + bar, y + height / 2), bar / 2,
         ColorF(state.bars[index], 0.7f + height / 60));
  }
  return step * count - (step - bar);
}

// Fills to 86% over the estimate, then creeps, with a sheen once it is late.
float PillDrawing::Track(float x, float y, bool draw) {
  if (!draw) return kTrack;
  const double elapsed = moment_.now - model_->working_since;
  const double estimate = Estimate(model_->state.elapsed_ms);
  const double late = std::max(0.0, elapsed - estimate);
  const float part = moment_.animated
                         ? 0.86f * EaseOut(elapsed / estimate) *
                               (1 + 0.15f * EaseOut(late / 45))
                         : 0.86f;
  const D2D1_RECT_F track = RectF(x, y - 2, x + kTrack, y + 2);
  Fill(track, 2, kHairline);
  Fill(RectF(x, y - 2, x + std::max(4.0f, kTrack * part), y + 2), 2,
       ColorF(model_->state.progress));
  if (late > 0 && moment_.animated) {
    const float width = kTrack * 0.4f;
    const float place = static_cast<float>(std::fmod(late / 1.6, 1.0));
    const float left = x - width + (kTrack + width) * place;
    target_->PushAxisAlignedClip(track, D2D1_ANTIALIAS_MODE_ALIASED);
    Fill(RectF(left, y - 2, left + width, y + 2), 2, ColorF(0xffffff, 0.45f));
    target_->PopAxisAlignedClip();
  }
  return kTrack;
}

float PillDrawing::Dots(float x, float y, bool draw) {
  for (int index = 0; draw && index < 3; ++index) {
    const float glow =
        moment_.animated ? Pulse(moment_.now - index * 0.11, 0.8) : 1;
    const float radius = 1.5f * (0.86f + 0.14f * glow);
    brush_->SetColor(ColorF(0x999999, 0.32f + 0.5f * glow));
    target_->FillEllipse(
        D2D1::Ellipse(Point2F(x + 2 + 6 * index, y), radius, radius),
        brush_.get());
  }
  return 16;
}

void PillDrawing::Buttons(const D2D1_RECT_F& pill) {
  const float away = kButtonGap + kButton / 2;
  const float y = (pill.top + pill.bottom) / 2;
  cancel_ = Point2F(pill.left - away, y);
  stop_ = Point2F(pill.right + away, y);
  if (!moment_.hovering) return;
  const bool stop = model_->state.Recording();

  // Windows gives clicks on empty pixels to the window below. This is as good
  // as empty, but keeps the pointer here on its way to a button.
  Fill(RectF(cancel_.x, pill.top, stop ? stop_.x : pill.right, pill.bottom), 0,
       ColorF(0, 1.0f / 255));

  const auto button = [this](D2D1_POINT_2F at, bool hovered) {
    const float half = kButton / 2;
    Panel(RectF(at.x - half, at.y - half, at.x + half, at.y + half), half,
          hovered ? D2D1_COLOR_F(ColorF(0x383838)) : kPanel);
    brush_->SetColor(kWhite);
  };
  button(cancel_, moment_.hovered == PillButton::kCancel);
  for (const float side : {-3.5f, 3.5f}) {
    target_->DrawLine(Point2F(cancel_.x - 3.5f, cancel_.y - side),
                      Point2F(cancel_.x + 3.5f, cancel_.y + side), brush_.get(),
                      1.6f, round_.get());
  }
  if (stop) {
    button(stop_, moment_.hovered == PillButton::kStop);
    Fill(RectF(stop_.x - 4, stop_.y - 4, stop_.x + 4, stop_.y + 4), 1.5f,
         kWhite);
  }
}

// The last three lines, newest at the bottom.
float PillDrawing::Caption(float bottom) {
  const std::wstring& text = model_->state.caption;
  const Layout heading = Lay(Text(L"overlay.liveCaption"), Font::kHeading);
  const Layout lines = Lay(text, Font::kCaption, kTextWidth);
  check_hresult(lines->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM,
                                      kCaptionLine, 16));
  DWRITE_TEXT_METRICS size;
  check_hresult(lines->GetMetrics(&size));
  const float height = std::min(size.height, 3 * kCaptionLine);
  // With room for the cursor after the text.
  const float width = std::max(size.width + 3, WidthOf(heading));
  const D2D1_RECT_F area =
      RectF(Snap(kMiddle - width / 2 - kPadding), Snap(bottom - height - 32),
            Snap(kMiddle + width / 2 + kPadding), bottom);
  Panel(area, 16, kPanel);

  winrt::com_ptr<ID2D1PathGeometry> tail;
  winrt::com_ptr<ID2D1GeometrySink> sink;
  check_hresult(factory_->CreatePathGeometry(tail.put()));
  check_hresult(tail->Open(sink.put()));
  sink->BeginFigure(Point2F(kMiddle - 7, bottom - 1), D2D1_FIGURE_BEGIN_FILLED);
  sink->AddLine(Point2F(kMiddle + 7, bottom - 1));
  sink->AddLine(Point2F(kMiddle, bottom + 5));
  sink->EndFigure(D2D1_FIGURE_END_CLOSED);
  check_hresult(sink->Close());
  brush_->SetColor(kPanel);
  target_->FillGeometry(tail.get(), brush_.get());

  Write(heading, kMiddle - WidthOf(heading) / 2, area.top + 14, kQuiet);
  const float left = kMiddle - width / 2;
  const float top = bottom - 8 - size.height;
  target_->PushAxisAlignedClip(
      RectF(left, bottom - 8 - height, left + width, bottom - 8),
      D2D1_ANTIALIAS_MODE_ALIASED);
  brush_->SetColor(kWhite);
  target_->DrawTextLayout(Point2F(left, top), lines.get(), brush_.get());
  float x, y;
  DWRITE_HIT_TEST_METRICS end;
  check_hresult(lines->HitTestTextPosition(static_cast<UINT32>(text.size()),
                                           FALSE, &x, &y, &end));
  Fill(RectF(left + x + 1, top + y + 4, left + x + 2.5f, top + y + 19), 0.5f,
       ColorF(0xffffff, moment_.animated ? Pulse(moment_.now, 1.1) : 1));
  target_->PopAxisAlignedClip();
  return area.top;
}

float PillDrawing::Reason(float bottom) {
  const Layout lines = Lay(model_->state.Reason(), Font::kText, kTextWidth);
  check_hresult(lines->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM,
                                      kReasonLine, 13));
  // Services can answer with whole pages.
  winrt::com_ptr<IDWriteInlineObject> dots;
  check_hresult(writer_->CreateEllipsisTrimmingSign(lines.get(), dots.put()));
  const DWRITE_TRIMMING trimming{DWRITE_TRIMMING_GRANULARITY_CHARACTER};
  check_hresult(lines->SetTrimming(&trimming, dots.get()));
  check_hresult(lines->SetMaxHeight(6 * kReasonLine));
  DWRITE_TEXT_METRICS size;
  check_hresult(lines->GetMetrics(&size));
  const float height = std::min(size.height, 6 * kReasonLine);
  const D2D1_RECT_F area = RectF(Snap(kMiddle - size.width / 2 - kPadding),
                                 Snap(bottom - height - 18),
                                 Snap(kMiddle + size.width / 2 + kPadding),
                                 bottom);
  Panel(area, 16, kPanel);
  target_->PushAxisAlignedClip(area, D2D1_ANTIALIAS_MODE_ALIASED);
  brush_->SetColor(kQuiet);
  target_->DrawTextLayout(Point2F(kMiddle - size.width / 2, area.top + 9),
                          lines.get(), brush_.get());
  target_->PopAxisAlignedClip();
  return area.top;
}

float PillDrawing::Mode(float bottom) {
  const Layout label = Lay(model_->state.Mode(), Font::kStrong);
  const float width = WidthOf(label) + 16;
  const float left = Snap(kMiddle - width / 2);
  const D2D1_RECT_F area = RectF(Snap(left - 10), Snap(bottom - 22),
                                 Snap(left + width + 10), bottom);
  Panel(area, 11, kPanel);
  const float middle = (area.top + area.bottom) / 2;
  Sparkle(left + 6, middle, 12, kWhite);
  Write(label, left + 16, middle, kWhite);
  return area.top;
}

float PillDrawing::Issue(float bottom) {
  const Layout lines = Lay(model_->issue, Font::kText, kTextWidth);
  DWRITE_TEXT_METRICS size;
  check_hresult(lines->GetMetrics(&size));
  const D2D1_RECT_F area =
      RectF(Snap(kMiddle - size.width / 2 - 8), Snap(bottom - size.height - 4),
            Snap(kMiddle + size.width / 2 + 8), bottom);
  Panel(area, 8, kPanel);
  Write(lines, kMiddle - size.width / 2, (area.top + area.bottom) / 2,
        ColorF(0xfca5a5));
  return area.top;
}
