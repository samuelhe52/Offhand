#include "result_window.h"

#include <dwmapi.h>
#include <uxtheme.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <utility>

#include "core.h"
#include "display.h"

using winrt::Windows::Data::Json::JsonValue;

namespace {

// All sizes are for 100%.
constexpr float kWidth = 440;
constexpr float kMostHeight = 360;
constexpr float kBelow = 18;
constexpr float kPadding = 16;
constexpr float kGap = 8;
constexpr float kButton = 32;
constexpr float kSourceLine = 18;

constexpr COLORREF kPanel = RGB(0x0b, 0x0b, 0x0c);
constexpr COLORREF kField = RGB(0x13, 0x13, 0x14);
constexpr COLORREF kHover = RGB(0x38, 0x38, 0x38);
constexpr COLORREF kWhite = RGB(0xff, 0xff, 0xff);
constexpr COLORREF kQuiet = RGB(0x99, 0x99, 0x99);
constexpr COLORREF kWarning = RGB(0xf8, 0x71, 0x71);
constexpr COLORREF kDone = RGB(0xa7, 0xf3, 0xd0);

constexpr UINT kWrapped = DT_WORDBREAK | DT_NOPREFIX;
constexpr UINT kOneLine = DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX;

constexpr UINT_PTR kStayOnTop = 1;
constexpr UINT_PTR kCopied = 2;
constexpr UINT_PTR kSelected = 3;

HFONT Font(int height, int weight, const wchar_t* family) {
  return CreateFontW(-height, 0, 0, 0, weight, FALSE, FALSE, FALSE,
                     DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                     CLEARTYPE_QUALITY, DEFAULT_PITCH, family);
}

void Replace(HFONT& font, HFONT next) {
  if (font) DeleteObject(font);
  font = next;
}

// An edit control only breaks lines at these two together.
std::wstring WithReturns(const std::wstring& text) {
  std::wstring result;
  for (const wchar_t unit : text) {
    if (unit == L'\r') continue;
    if (unit == L'\n') result += L'\r';
    result += unit;
  }
  return result;
}

std::wstring Title(const PillState& state) {
  return Text(state.phase == L"answer" ? L"overlay.answerTitle"
                                       : L"overlay.recognizedText");
}

// Why the text is in a card and not in the document.
std::wstring Hint(const PillState& state) {
  if (state.phase == L"translation_error") {
    return Text(state.detail == L"translate_no_ai"
                    ? L"overlay.translateNoAiHint"
                    : L"overlay.translateFailedHint");
  }
  for (const auto& [detail, key] : {
           std::pair{L"selection_error", L"overlay.selectionHint"},
           std::pair{L"copy_failed", L"overlay.copyFailedHint"},
           std::pair{L"blocked", L"overlay.blockedHint"},
       }) {
    if (state.detail == detail) return Text(key);
  }
  return Text(L"overlay.pasteHint");
}

// Whether a mouse button is down, or was since the last call. A tap on a
// trackpad is over before a timer can see it.
bool Clicked() {
  const SHORT left = GetAsyncKeyState(VK_LBUTTON);
  const SHORT right = GetAsyncKeyState(VK_RBUTTON);
  return left != 0 || right != 0;
}

}  // namespace

ResultWindow::ResultWindow(Ask ask)
    : ask_(std::move(ask)), field_brush_(CreateSolidBrush(kField)) {
  BufferedPaintInit();
  const HINSTANCE app = GetModuleHandleW(nullptr);
  WNDCLASSW type{};
  type.style = CS_DROPSHADOW;
  type.lpszClassName = L"OffhandResult";
  type.lpfnWndProc = [](HWND window, UINT message, WPARAM wparam,
                        LPARAM lparam) -> LRESULT {
    const auto self = reinterpret_cast<ResultWindow*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    return self ? self->Handle(message, wparam, lparam)
                : DefWindowProcW(window, message, wparam, lparam);
  };
  type.hInstance = app;
  type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  RegisterClassW(&type);
  window_ = CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                            type.lpszClassName, L"Offhand",
                            WS_POPUP | WS_CLIPCHILDREN, 0, 0, 0, 0, nullptr,
                            nullptr, app, nullptr);
  winrt::check_bool(window_ != nullptr);
  SetWindowLongPtrW(window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  // Windows 10 has no round corners.
  const DWM_WINDOW_CORNER_PREFERENCE corners = DWMWCP_ROUND;
  DwmSetWindowAttribute(window_, DWMWA_WINDOW_CORNER_PREFERENCE, &corners,
                        sizeof(corners));

  // Text to read, select and scroll.
  text_ = CreateWindowExW(0, L"EDIT", L"",
                          WS_CHILD | WS_VISIBLE | WS_VSCROLL | ES_MULTILINE |
                              ES_READONLY | ES_NOHIDESEL,
                          0, 0, 0, 0, window_, nullptr, app, nullptr);
  winrt::check_bool(text_ != nullptr);
  SetWindowTheme(text_, L"DarkMode_Explorer", nullptr);
  SetWindowLongPtrW(text_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  const WNDPROC handle = [](HWND text, UINT message, WPARAM wparam,
                            LPARAM lparam) -> LRESULT {
    return reinterpret_cast<ResultWindow*>(
               GetWindowLongPtrW(text, GWLP_USERDATA))
        ->HandleText(message, wparam, lparam);
  };
  edit_ = reinterpret_cast<WNDPROC>(GetWindowLongPtrW(text_, GWLP_WNDPROC));
  SetWindowLongPtrW(text_, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(handle));
}

void ResultWindow::Present(const PillState& state) {
  if (state.turn < state_.turn) return;
  if (state.kind != PillState::Kind::kResult) {
    if (!IsWindowVisible(window_)) return;
    KillTimer(window_, kStayOnTop);
    KillTimer(window_, kSelected);
    ShowWindow(window_, SW_HIDE);
    SetWindowTextW(text_, L"");
    state_ = {};
    state_.turn = state.turn;
    return;
  }
  if (IsWindowVisible(window_) && state.turn == state_.turn &&
      state.phase == state_.phase) {
    // Only Ctrl+C sends another, when the clipboard did not take the text.
    if (!state_.text.empty()) Say(L"overlay.copyFailedHint")({});
    return;
  }
  state_ = state;
  // For screen readers.
  SetWindowTextW(window_, Title(state).c_str());
  issue_.clear();
  copied_ = over_ = false;
  hovered_ = pressed_ = kNone;
  KillTimer(window_, kSelected);
  SetWindowTextW(text_, WithReturns(state.text.empty() ? Text(L"overlay.noText")
                                                       : state.text)
                            .c_str());
  Lay();
  ShowWindow(window_, SW_SHOWNOACTIVATE);
  // An open result has Esc, and often Ctrl+C, in every app. So it must stay in
  // sight, also when another window that wants to be on top opens later.
  SetTimer(window_, kStayOnTop, 400, nullptr);
}

LRESULT ResultWindow::HandleText(UINT message, WPARAM wparam, LPARAM lparam) {
  // Its menu would stay open, because this window is never the one in use.
  if (message == WM_CONTEXTMENU) return 0;
  // Every click on the text asks for the keyboard, and gets it while another
  // window of this app is in use. So it goes back after the click. WM_SETFOCUS
  // comes too late to ask who had it: the card itself gets it in between.
  if (message == WM_LBUTTONDOWN && GetFocus() != text_) typing_ = GetFocus();
  const LRESULT result = CallWindowProcW(edit_, text_, message, wparam, lparam);
  if (message == WM_SETFOCUS) {
    HideCaret(text_);
  } else if (message == WM_LBUTTONUP) {
    if (GetFocus() == text_) SetFocus(typing_);
    Select();
  }
  return result;
}

LRESULT ResultWindow::Handle(UINT message, WPARAM wparam, LPARAM lparam) {
  const POINT place{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
  const auto hover = [this](size_t target) {
    if (target == hovered_) return;
    hovered_ = target;
    InvalidateRect(window_, nullptr, FALSE);
  };
  switch (message) {
    case WM_PAINT: {
      PAINTSTRUCT paint;
      const HDC screen = BeginPaint(window_, &paint);
      RECT area;
      GetClientRect(window_, &area);
      HDC canvas = nullptr;
      const HPAINTBUFFER buffer = BeginBufferedPaint(
          screen, &area, BPBF_COMPATIBLEBITMAP, nullptr, &canvas);
      if (!buffer) canvas = screen;
      // Otherwise the fonts stay in use and cannot be deleted.
      const int before = SaveDC(canvas);
      Paint(canvas);
      RestoreDC(canvas, before);
      if (buffer) EndBufferedPaint(buffer, TRUE);
      EndPaint(window_, &paint);
      return 0;
    }
    case WM_ERASEBKGND:
      return 1;
    case WM_CTLCOLORSTATIC:
      SetTextColor(reinterpret_cast<HDC>(wparam), kWhite);
      SetBkColor(reinterpret_cast<HDC>(wparam), kField);
      return reinterpret_cast<LRESULT>(field_brush_);
    case WM_TIMER:
      if (wparam == kCopied) {
        KillTimer(window_, kCopied);
        copied_ = false;
        InvalidateRect(window_, nullptr, FALSE);
      } else if (wparam == kSelected) {
        // After a click elsewhere, Ctrl+C is for what is selected there. While
        // the text has the mouse, the person is only dragging outside.
        POINT pointer;
        if (Clicked() && GetCapture() != text_ && GetCursorPos(&pointer) &&
            GetAncestor(WindowFromPoint(pointer), GA_ROOT) != window_) {
          SendMessageW(text_, EM_SETSEL, static_cast<WPARAM>(-1), 0);
          Select();
        }
      } else {
        SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        Hover();
      }
      return 0;
    // Only the core closes the card. Otherwise the window would be gone.
    case WM_CLOSE:
      return 0;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_SETCURSOR:
      if (hovered_ != kNone && hovered_ >= kSources) {
        SetCursor(LoadCursorW(nullptr, IDC_HAND));
        return TRUE;
      }
      break;
    case WM_MOUSEMOVE: {
      TRACKMOUSEEVENT leaving{sizeof(leaving), TME_LEAVE, window_, 0};
      TrackMouseEvent(&leaving);
      hover(TargetAt(place));
      return 0;
    }
    case WM_MOUSELEAVE:
      hover(kNone);
      return 0;
    case WM_LBUTTONDOWN:
      pressed_ = TargetAt(place);
      return 0;
    case WM_LBUTTONUP: {
      const size_t pressed = std::exchange(pressed_, kNone);
      if (pressed == TargetAt(place)) Press(pressed);
      return 0;
    }
    case WM_DISPLAYCHANGE:
    case WM_DPICHANGED:
      if (IsWindowVisible(window_)) Lay();
      return 0;
  }
  return DefWindowProcW(window_, message, wparam, lparam);
}

POINT ResultWindow::CenterOf(size_t target) const {
  const RECT& area = targets_.at(target).area;
  POINT center{(area.left + area.right) / 2, (area.top + area.bottom) / 2};
  ClientToScreen(window_, &center);
  return center;
}

int ResultWindow::Scaled(float size) const {
  return static_cast<int>(std::lround(size * scale_));
}

// Adds text to paint, and answers where it ends.
int ResultWindow::Add(const std::wstring& text, HFONT font, COLORREF color,
                      UINT format, int left, int top, int width) {
  RECT area{left, top, left + width, top};
  const HDC canvas = GetDC(window_);
  const HGDIOBJ old = SelectObject(canvas, font);
  DrawTextW(canvas, text.c_str(), -1, &area, format | DT_CALCRECT);
  SelectObject(canvas, old);
  ReleaseDC(window_, canvas);
  area.right = left + width;
  lines_.push_back({text, area, font, color, format});
  return area.bottom;
}

// Bottom center on the display in use, and as high as its text needs.
void ResultWindow::Lay() {
  const Display display = DisplayInUse();
  const auto wide = static_cast<float>(display.area.right - display.area.left);
  const auto high = static_cast<float>(display.area.bottom - display.area.top);
  scale_ =
      std::min({display.scale, wide / kWidth, high / (kMostHeight + kBelow)});

  const auto family = InChinese() ? L"Microsoft YaHei UI" : L"Segoe UI";
  Replace(small_, Font(Scaled(12), FW_NORMAL, family));
  Replace(strong_, Font(Scaled(12), FW_SEMIBOLD, family));
  Replace(large_, Font(Scaled(14), FW_NORMAL, family));
  Replace(glyphs_, Font(Scaled(13), FW_NORMAL, L"Segoe MDL2 Assets"));

  const int width = Scaled(kWidth);
  const int left = Scaled(kPadding);
  const int inner = width - 2 * left;
  const int button = Scaled(kButton);
  const int gap = Scaled(kGap);
  const int top = left;
  const RECT close{width - left - button, top, width - left, top + button};
  RECT copy = close;
  OffsetRect(&copy, -button - gap, 0);

  lines_.clear();
  targets_ = {{copy, {}}, {close, {}}};
  const bool answer = state_.phase == L"answer";
  const int beside = copy.left - gap - left;
  int y = Add(Title(state_), strong_, answer ? kQuiet : kWhite, kOneLine, left,
              top, beside);
  y += Scaled(4);
  if (!answer) {
    y = Add(Hint(state_), small_, kQuiet, kWrapped, left, y, beside);
  } else if (!state_.detail.empty()) {
    y = Add(Text(L"overlay.answerQuestion", state_.detail), small_, kQuiet,
            kOneLine, left, y, beside);
  }
  y = std::max<int>(y, copy.bottom);
  if (!issue_.empty()) {
    y = Add(issue_, small_, kWarning, kWrapped, left, y + gap, inner);
  }
  y += gap;

  // The text gets the height that everything else leaves.
  const int source = Scaled(kSourceLine);
  const int sources =
      !answer || state_.sources.empty()
          ? 0
          : gap + source * (1 + static_cast<int>(state_.sources.size()));
  const int inset = Scaled(10);
  SendMessageW(text_, WM_SETFONT, reinterpret_cast<WPARAM>(large_), FALSE);
  SendMessageW(text_, EM_SETMARGINS, EC_LEFTMARGIN | EC_RIGHTMARGIN, 0);
  const HDC canvas = GetDC(text_);
  const HGDIOBJ old = SelectObject(canvas, large_);
  TEXTMETRICW metrics{};
  GetTextMetricsW(canvas, &metrics);
  SelectObject(canvas, old);
  ReleaseDC(text_, canvas);
  const int line = std::max<int>(metrics.tmHeight, 1);
  const int room = (Scaled(kMostHeight) - y - 2 * inset - sources - top) / line;
  ShowScrollBar(text_, SB_VERT, FALSE);
  MoveWindow(text_, left + inset, y + inset, inner - 2 * inset, line, FALSE);
  const int needed =
      static_cast<int>(SendMessageW(text_, EM_GETLINECOUNT, 0, 0));
  const int shown = std::clamp(needed, 1, std::max(room, 3));
  ShowScrollBar(text_, SB_VERT, needed > shown);
  // The scroll bar goes to the edge of the field.
  MoveWindow(text_, left + inset, y + inset,
             inner - (needed > shown ? 1 : 2) * inset, shown * line, TRUE);
  field_ = {left, y, left + inner, y + 2 * inset + shown * line};
  y = field_.bottom;

  if (sources) {
    y += gap;
    Add(Text(L"overlay.answerSources"), small_, kQuiet, kOneLine, left, y,
        inner);
    for (size_t index = 0; index < state_.sources.size(); ++index) {
      y += source;
      const std::wstring& address = state_.sources[index];
      // The core opens no others.
      const bool opens = _wcsnicmp(address.c_str(), L"https://", 8) == 0;
      Add(std::to_wstring(index + 1) + L". " + address, small_,
          opens ? kWhite : kQuiet, kOneLine, left, y, inner);
      if (opens) {
        targets_.push_back({{left, y, left + inner, y + source}, address});
      }
    }
    y += source;
  }

  const int height = y + top;
  SetWindowPos(window_, HWND_TOPMOST,
               (display.area.left + display.area.right - width) / 2,
               display.area.bottom - height - Scaled(kBelow), width, height,
               SWP_NOACTIVATE);
  InvalidateRect(window_, nullptr, FALSE);
}

void ResultWindow::Paint(HDC canvas) {
  RECT area;
  GetClientRect(window_, &area);
  const HBRUSH panel = CreateSolidBrush(kPanel);
  FillRect(canvas, &area, panel);
  DeleteObject(panel);
  FillRect(canvas, &field_, field_brush_);
  SetBkMode(canvas, TRANSPARENT);
  for (const Line& line : lines_) {
    SelectObject(canvas, line.font);
    SetTextColor(canvas, line.color);
    RECT place = line.area;
    DrawTextW(canvas, line.text.c_str(), -1, &place, line.format);
  }
  if (hovered_ != kNone && hovered_ >= kSources) {
    RECT under = targets_[hovered_].area;
    under.top = under.bottom - Scaled(1);
    const HBRUSH line = CreateSolidBrush(kQuiet);
    FillRect(canvas, &under, line);
    DeleteObject(line);
  }
  if (!state_.text.empty()) {
    PaintButton(canvas, kCopy, copied_ ? L"\uE73E" : L"\uE8C8",
                copied_ ? kDone : kWhite);
  }
  PaintButton(canvas, kClose, L"\uE711", kWhite);
}

void ResultWindow::PaintButton(HDC canvas, size_t target, const wchar_t* glyph,
                               COLORREF color) {
  RECT area = targets_[target].area;
  SelectObject(canvas, GetStockObject(DC_BRUSH));
  SelectObject(canvas, GetStockObject(NULL_PEN));
  SetDCBrushColor(canvas, target == hovered_ ? kHover : kField);
  RoundRect(canvas, area.left, area.top, area.right, area.bottom, Scaled(12),
            Scaled(12));
  SelectObject(canvas, glyphs_);
  SetTextColor(canvas, color);
  DrawTextW(canvas, glyph, 1, &area,
            DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
}

size_t ResultWindow::TargetAt(POINT place) const {
  for (size_t target = 0; target < targets_.size(); ++target) {
    if (!PtInRect(&targets_[target].area, place)) continue;
    return target == kCopy && state_.text.empty() ? kNone : target;
  }
  return kNone;
}

void ResultWindow::Press(size_t target) {
  if (target == kNone) return;
  if (!issue_.empty()) {
    issue_.clear();
    Lay();
  }
  if (target == kCopy) return Copy();
  if (target == kClose) {
    return ask_("command", Command("dismiss", state_.turn), Say(nullptr));
  }
  JsonObject arguments;
  arguments.SetNamedValue(
      L"url", JsonValue::CreateStringValue(targets_[target].address));
  ask_("open_link", Utf8(arguments.Stringify()), Say(L"overlay.linkFailed"));
}

void ResultWindow::Select() {
  DWORD from = 0, to = 0;
  SendMessageW(text_, EM_GETSEL, reinterpret_cast<WPARAM>(&from),
               reinterpret_cast<LPARAM>(&to));
  std::wstring all(GetWindowTextLengthW(text_) + 1, L'\0');
  all.resize(GetWindowTextW(text_, all.data(), static_cast<int>(all.size())));
  const auto text = JsonValue::CreateStringValue(all.substr(from, to - from));
  // The core refuses only when the card is about to leave.
  ask_("select_result",
       "{\"turn\":" + std::to_string(state_.turn) +
           ",\"text\":" + Utf8(text.Stringify()) + "}",
       [](const std::wstring&) {});
  if (from == to) {
    KillTimer(window_, kSelected);
  } else {
    // The click that selected the text does not count.
    Clicked();
    SetTimer(window_, kSelected, 30, nullptr);
  }
}

// The core copies what is selected, or else everything and closes the card.
void ResultWindow::Copy() {
  ask_("copy_result", "{\"turn\":" + std::to_string(state_.turn) + "}",
       Say(L"overlay.copyFailedHint"));
  copied_ = true;
  SetTimer(window_, kCopied, 1200, nullptr);
  InvalidateRect(window_, nullptr, FALSE);
}

// Asks where the pointer is, because the text is a window of its own and moving
// onto it counts as leaving this one.
void ResultWindow::Hover() {
  POINT pointer;
  const bool over =
      GetCapture() == text_ ||
      (GetCursorPos(&pointer) &&
       GetAncestor(WindowFromPoint(pointer), GA_ROOT) == window_);
  if (over == over_) return;
  over_ = over;
  ask_("hover_result",
       "{\"turn\":" + std::to_string(state_.turn) +
           ",\"over\":" + (over ? "true" : "false") + "}",
       [](const std::wstring&) {});
}

// Shows this text, or else the core's own reason.
ResultWindow::Refused ResultWindow::Say(const wchar_t* key) {
  return [this, key, turn = state_.turn](const std::wstring& reason) {
    if (turn != state_.turn || !IsWindowVisible(window_)) return;
    issue_ = key ? Text(key) : reason;
    copied_ = false;
    Lay();
  };
}
