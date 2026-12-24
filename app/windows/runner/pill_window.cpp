#include "pill_window.h"

#include <shellscalingapi.h>
#include <windowsx.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <utility>

namespace {

// Above the taskbar, at 100%.
constexpr float kBelow = 18;

double Now() {
  return std::chrono::duration<double>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

}  // namespace

PillWindow::PillWindow(Send send) : send_(std::move(send)) {
  WNDCLASSW type{};
  type.lpszClassName = L"OffhandPill";
  type.lpfnWndProc = [](HWND window, UINT message, WPARAM wparam,
                        LPARAM lparam) -> LRESULT {
    const auto self =
        reinterpret_cast<PillWindow*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    return self ? self->Handle(message, wparam, lparam)
                : DefWindowProcW(window, message, wparam, lparam);
  };
  type.hInstance = GetModuleHandleW(nullptr);
  type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  RegisterClassW(&type);
  window_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
      type.lpszClassName, L"Offhand", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr,
      type.hInstance, nullptr);
  winrt::check_bool(window_ != nullptr);
  SetWindowLongPtrW(window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
}

void PillWindow::Present(PillState next) {
  const double now = Now();
  if (!model_.Apply(std::move(next), now)) return;
  if (model_.state.Hidden()) return Hide();
  // The timer draws it from then on.
  if (IsWindowVisible(window_)) return;
  shown_ = now;
  drawing_.Reset();
  Settle();
  Draw();
  ShowWindow(window_, SW_SHOWNOACTIVATE);
  SetTimer(window_, 1, 30, nullptr);
}

void PillWindow::ShowIssue(const std::wstring& reason) {
  model_.issue = reason;
}

void PillWindow::Hide() {
  KillTimer(window_, 1);
  ShowWindow(window_, SW_HIDE);
  moment_ = {};
  pressed_ = PillButton::kNone;
}

LRESULT PillWindow::Handle(UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_TIMER:
      // The pointer can go to another display, whose scaling can differ, and
      // another window can come to the top.
      if (Now() - settled_ > 0.4) Settle();
      Draw();
      return 0;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_MOUSEMOVE: {
      TRACKMOUSEEVENT leaving{sizeof(leaving), TME_LEAVE, window_, 0};
      TrackMouseEvent(&leaving);
      moment_.hovering = true;
      moment_.hovered = ButtonAt(lparam);
      return 0;
    }
    case WM_MOUSELEAVE:
      moment_.hovering = false;
      moment_.hovered = PillButton::kNone;
      return 0;
    case WM_LBUTTONDOWN:
      pressed_ = ButtonAt(lparam);
      return 0;
    case WM_LBUTTONUP:
      if (pressed_ == ButtonAt(lparam)) Press(pressed_);
      pressed_ = PillButton::kNone;
      return 0;
    // It takes its size from the display by itself.
    case WM_DPICHANGED:
      return 0;
  }
  return DefWindowProcW(window_, message, wparam, lparam);
}

// Bottom center on the display with the pointer, above every other window.
void PillWindow::Settle() {
  settled_ = Now();
  moment_.animated = settings_.AnimationsEnabled();

  POINT pointer{};
  GetCursorPos(&pointer);
  const HMONITOR display = MonitorFromPoint(pointer, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{sizeof(info)};
  GetMonitorInfoW(display, &info);
  const RECT& area = info.rcWork;
  UINT dpi = 96, same = 96;
  GetDpiForMonitor(display, MDT_EFFECTIVE_DPI, &dpi, &same);

  // The text size of Windows makes all of it larger, as far as it fits.
  constexpr D2D1_SIZE_F room = PillDrawing::kSize;
  scale_ =
      std::min({dpi / 96.0f * static_cast<float>(settings_.TextScaleFactor()),
                (area.right - area.left) / room.width,
                (area.bottom - area.top) / (room.height + kBelow)});
  const SIZE size{std::lround(room.width * scale_),
                  std::lround(room.height * scale_)};
  position_ = {(area.left + area.right - size.cx) / 2,
               area.bottom - size.cy - std::lround(kBelow * scale_)};
  if (!canvas_ || canvas_->size.cx != size.cx || canvas_->size.cy != size.cy) {
    canvas_ = std::make_unique<Canvas>(size);
  }
  SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

void PillWindow::Draw() {
  moment_.now = Now();
  drawing_.Draw(canvas_->context, canvas_->size, scale_, model_, moment_);
  const double fade =
      moment_.animated ? std::min(0.4 + (moment_.now - shown_) * 4, 1.0) : 1;
  BLENDFUNCTION blend{AC_SRC_OVER, 0, static_cast<BYTE>(fade * 255),
                      AC_SRC_ALPHA};
  SIZE size = canvas_->size;
  POINT origin{};
  // Size, place and picture change together, so no display shows a frame that
  // was made for another.
  UpdateLayeredWindow(window_, nullptr, &position_, &size, canvas_->context,
                      &origin, 0, &blend, ULW_ALPHA);

  // For screen readers.
  const std::wstring label = model_.state.Label();
  wchar_t name[256]{};
  GetWindowTextW(window_, name, ARRAYSIZE(name));
  if (label != name) SetWindowTextW(window_, label.c_str());
}

PillButton PillWindow::ButtonAt(LPARAM place) const {
  return drawing_.ButtonAt(
      {GET_X_LPARAM(place) / scale_, GET_Y_LPARAM(place) / scale_});
}

POINT PillWindow::CenterOf(PillButton button) const {
  const D2D1_POINT_2F center = drawing_.CenterOf(button);
  return {position_.x + std::lround(center.x * scale_),
          position_.y + std::lround(center.y * scale_)};
}

void PillWindow::Press(PillButton button) {
  if (button == PillButton::kNone) return;
  model_.issue.clear();
  const char* action = button == PillButton::kStop ? "stop"
                       : model_.state.Over()       ? "dismiss"
                                                   : "cancel";
  send_(action, model_.state.turn);
}

PillWindow::Canvas::Canvas(SIZE pixels)
    : size(pixels), context(CreateCompatibleDC(nullptr)) {
  BITMAPINFO info{};
  info.bmiHeader = {sizeof(BITMAPINFOHEADER), size.cx, -size.cy, 1, 32, BI_RGB};
  void* bits = nullptr;
  bitmap = CreateDIBSection(context, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  winrt::check_bool(bitmap != nullptr);
  SelectObject(context, bitmap);
}

PillWindow::Canvas::~Canvas() {
  DeleteDC(context);
  DeleteObject(bitmap);
}
