// Shows the real recording pill and result card in every state, in both
// languages, over a colorful window of another process. Saves a picture of
// each, and tries what a picture cannot show: who has the keyboard, and where
// clicks go. Then it tries the card while the main window is in use.
//
//   runner_test <folder for the pictures> <profile, with the welcome done>
//
// It has to lie next to Offhand.exe, because the window needs Flutter's files.

#include <objidl.h>
#include <offhand.h>
#include <shellscalingapi.h>
#include <windows.h>
#include <windowsx.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <functional>
#include <iostream>
#include <numbers>
#include <string>
#include <vector>

namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#pragma warning(push, 3)
#include <gdiplus.h>
#pragma warning(pop)

#include "pill_window.h"
#include "window.h"

namespace {

int failures = 0;

void Check(bool right, const std::string& what) {
  std::cout << (right ? "- " : "FAILED: ") << what << std::endl;
  if (!right) ++failures;
}

// ---- The window below, in a process of its own ----

constexpr wchar_t kBelow[] = L"BelowThePill";
constexpr UINT kCountClicks = WM_APP;

int RunWindowBelow() {
  static LRESULT clicks = 0;
  WNDCLASSW type{};
  type.lpszClassName = kBelow;
  type.hInstance = GetModuleHandleW(nullptr);
  type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  type.lpfnWndProc = [](HWND window, UINT message, WPARAM wparam,
                        LPARAM lparam) -> LRESULT {
    switch (message) {
      case WM_LBUTTONDOWN:
        ++clicks;
        return 0;
      case kCountClicks:
        return clicks;
      case WM_PAINT: {
        PAINTSTRUCT paint;
        const HDC canvas = BeginPaint(window, &paint);
        RECT area;
        GetClientRect(window, &area);
        const COLORREF colors[] = {RGB(255, 255, 255), RGB(236, 72, 153),
                                   RGB(20, 184, 166),  RGB(250, 204, 21),
                                   RGB(30, 30, 40),    RGB(99, 102, 241)};
        for (int at = 0; at < area.right; at += 60) {
          const RECT stripe{at, 0, at + 60, area.bottom};
          const HBRUSH brush = CreateSolidBrush(colors[at / 60 % 6]);
          FillRect(canvas, &stripe, brush);
          DeleteObject(brush);
        }
        EndPaint(window, &paint);
        return 0;
      }
      case WM_DISPLAYCHANGE:
        SetWindowPos(window, nullptr, 0, 0, LOWORD(lparam), HIWORD(lparam),
                     SWP_NOZORDER | SWP_NOACTIVATE);
        InvalidateRect(window, nullptr, FALSE);
        return 0;
      case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  };
  RegisterClassW(&type);
  const HWND window = CreateWindowExW(
      0, kBelow, L"Below", WS_POPUP | WS_VISIBLE, 0, 0,
      GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN), nullptr,
      nullptr, type.hInstance, nullptr);
  SetForegroundWindow(window);
  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) DispatchMessageW(&message);
  return 0;
}

// ---- The pill ----

void Pump(int milliseconds, const std::function<void()>& each = [] {}) {
  const auto end = std::chrono::steady_clock::now() +
                   std::chrono::milliseconds(milliseconds);
  while (std::chrono::steady_clock::now() < end) {
    MSG message;
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      DispatchMessageW(&message);
    }
    each();
    MsgWaitForMultipleObjects(0, nullptr, FALSE, 10, QS_ALLINPUT);
  }
}

// Frames of the core's view, as JSON. The others differ from the first one.
constexpr char kIdle[] = R"({"kind":"hidden","busy":false,"phase":"idle",
  "action":"dictate","detail":"","caption":"","elapsedMs":0,"secondsLeft":0,
  "remaining":0,"cleanup":null,"thinking":false,"showTime":true,"text":"",
  "cancelHint":false,"sources":[]})";
constexpr char kPreparing[] = R"({"kind":"preparing","phase":"preparing"})";
constexpr char kRecording[] = R"({"kind":"recording","phase":"recording",
  "elapsedMs":4200,"secondsLeft":296})";
constexpr char kWorking[] = R"({"kind":"working","phase":"processing",
  "elapsedMs":4200})";
constexpr char kNothingHeard[] = R"({"kind":"notice","phase":"empty"})";
constexpr char kMuted[] = R"({"kind":"warning","phase":"muted"})";
constexpr char kInterrupted[] = R"({"kind":"warning","phase":"interrupted"})";
constexpr char kError[] = R"({"kind":"failure","phase":"error"})";
constexpr char kTimeout[] = R"({"kind":"failure","phase":"timeout"})";
constexpr char kPaste[] = R"({"kind":"result","phase":"paste"})";
constexpr char kUntranslated[] =
    R"({"kind":"result","phase":"translation_error"})";
constexpr char kAnswer[] = R"({"kind":"result","phase":"answer"})";

struct Scene {
  std::wstring name;
  std::string wave = "black-rainbow";
  std::string width = "short";
  std::string frame = kIdle;
  // Fields that differ from the frame.
  std::string more = "";
  int milliseconds = 700;
  PillButton pointer = PillButton::kNone;
  std::wstring issue = L"";
};

const std::string kLong =
    "Could you move our call to Thursday afternoon, and send me the notes "
    "before then? I would like to read them on the train, and I will bring the "
    "drawings that we talked about last week, so please keep an hour free";
const std::string kLongChinese =
    "能不能把我们的电话改到周四下午，之前先把笔记发给我？我想在火车上看一遍，"
    "也会把上周说到的图纸带过来，所以请留出一个小时，另外把会议室也订好，"
    "再告诉大家不用准备午饭，我们结束以后一起出去吃，顺便聊聊下个月的安排";

std::vector<Scene> Scenes(bool chinese) {
  const std::string text = chinese ? kLongChinese : kLong;
  const std::string words = chinese ? "能不能改到周四" : "Could you move our";
  const std::string error =
      "HTTP 401: Incorrect API key provided. You can find your API key at "
      "https://example.com/account/keys.";
  std::string page;
  for (int line = 0; line < 12; ++line) page += error + " ";
  return {
      {L"01-preparing", "black-rainbow", "short", kPreparing},
      {L"02-recording-short", "black-rainbow", "short", kRecording},
      {L"03-recording-medium-cleanup", "black-blue", "medium", kRecording,
       R"("cleanup":true)"},
      {L"04-recording-long", "black-white", "long", kRecording},
      {L"05-recording-no-time", "custom", "long", kRecording,
       R"("showTime":false)"},
      {L"06-caption-short", "black-rainbow", "short", kRecording,
       R"("caption":")" + words + "\""},
      {L"07-caption-long", "black-blue", "medium", kRecording,
       R"("caption":")" + text + "\""},
      {L"08-countdown", "black-rainbow", "long", kRecording,
       R"("elapsedMs":251000,"secondsLeft":49)"},
      {L"09-last-seconds", "black-rainbow", "short", kRecording,
       R"("elapsedMs":293000,"secondsLeft":7)"},
      {L"10-translating-caption", "custom", "short", kRecording,
       R"("action":"translate","detail":"ja","caption":")" + words + "\""},
      {L"11-asking", "black-blue", "short", kRecording, R"("action":"ask")"},
      {L"12-processing", "black-rainbow", "short", kWorking},
      {L"13-ai-cleanup", "black-blue", "short", kWorking,
       R"("detail":"ai","thinking":true)", 1500},
      {L"14-translating", "custom", "short", kWorking,
       R"("action":"translate","detail":"ja","thinking":true)"},
      {L"15-asking-late", "black-white", "short", kWorking,
       R"("action":"ask","thinking":true)", 2900},
      {L"16-late-result", "black-rainbow", "short", kWorking,
       R"("phase":"grace","remaining":25)"},
      {L"17-nothing-heard", "black-rainbow", "short", kNothingHeard},
      {L"18-muted", "black-rainbow", "short", kMuted},
      {L"19-interrupted", "black-rainbow", "short", kInterrupted},
      {L"20-error", "black-rainbow", "short", kError,
       R"("detail":")" + error + "\""},
      {L"21-error-page", "black-rainbow", "short", kError,
       R"("detail":")" + page + "\""},
      {L"22-no-ai", "black-rainbow", "short", kError,
       R"("action":"ask","detail":"ask_no_ai")"},
      {L"23-timeout", "black-rainbow", "short", kTimeout},
      {L"24-buttons", "black-rainbow", "short", kRecording, "", 700,
       PillButton::kStop},
      {L"25-buttons-long", "black-rainbow", "long", kRecording, "", 700,
       PillButton::kCancel},
      {L"26-cancel", "black-rainbow", "short", kWorking, "", 700,
       PillButton::kCancel},
      {L"27-close", "black-rainbow", "short", kNothingHeard, "", 700,
       PillButton::kCancel},
      {L"28-refused", "black-rainbow", "short", kRecording,
       R"("action":"ask","caption":")" + text + "\"", 700, PillButton::kNone,
       L"This dictation is already over"},
      {L"29-cancel-hint", "black-rainbow", "short", kRecording,
       R"("cancelHint":true,"caption":")" + words + "\""},
      {L"30-cancel-working", "black-blue", "short", kWorking,
       R"("cancelHint":true,"action":"ask")"},
  };
}

PillState StateOf(const Scene& scene, uint64_t turn, float level) {
  const auto frame = JsonObject::Parse(Utf16(kIdle));
  for (const std::string& changes : {
           scene.frame,
           "{" + scene.more + "}",
           "{\"turn\":" + std::to_string(turn) +
               ",\"level\":" + std::to_string(level) + "}",
       }) {
    for (const auto& field : JsonObject::Parse(Utf16(changes))) {
      frame.SetNamedValue(field.Key(), field.Value());
    }
  }
  const std::string look =
      R"({"wave":")" + scene.wave + R"(","width":")" + scene.width + "\"}";
  frame.SetNamedValue(L"palette", TakeJson(oh_palette(look.c_str())));
  return PillState(frame);
}

void SaveArea(const RECT& area, const std::wstring& path) {
  const int width = area.right - area.left;
  const int height = area.bottom - area.top;
  const HDC screen = GetDC(nullptr);
  const HDC copy = CreateCompatibleDC(screen);
  const HBITMAP bitmap = CreateCompatibleBitmap(screen, width, height);
  const HGDIOBJ old = SelectObject(copy, bitmap);
  BitBlt(copy, 0, 0, width, height, screen, area.left, area.top,
         SRCCOPY | CAPTUREBLT);
  SelectObject(copy, old);
  const CLSID png{0x557cf406,
                  0x1a04,
                  0x11d3,
                  {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};
  Gdiplus::Bitmap(bitmap, nullptr).Save(path.c_str(), &png);
  DeleteObject(bitmap);
  DeleteDC(copy);
  ReleaseDC(nullptr, screen);
}

void SavePicture(const std::wstring& path) {
  const HMONITOR display = MonitorFromPoint({}, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{sizeof(info)};
  GetMonitorInfoW(display, &info);
  UINT dpi = 96, same = 96;
  GetDpiForMonitor(display, MDT_EFFECTIVE_DPI, &dpi, &same);
  const RECT& area = info.rcWork;
  const int width = std::min<int>(MulDiv(520, dpi, 96), area.right);
  const int height = std::min<int>(MulDiv(410, dpi, 96), area.bottom);
  const int left = (area.right - width) / 2;
  SaveArea({left, area.bottom - height, left + width, area.bottom}, path);
}

void MovePointer(POINT to) {
  SetCursorPos(to.x, to.y);
  // SetCursorPos alone sends no message to a window that did not move.
  INPUT nudge{INPUT_MOUSE};
  nudge.mi.dwFlags = MOUSEEVENTF_MOVE;
  SendInput(1, &nudge, sizeof(nudge));
}

void Click() {
  INPUT inputs[2]{{INPUT_MOUSE}, {INPUT_MOUSE}};
  inputs[0].mi.dwFlags = MOUSEEVENTF_LEFTDOWN;
  inputs[1].mi.dwFlags = MOUSEEVENTF_LEFTUP;
  SendInput(2, inputs, sizeof(INPUT));
}

class Test {
 public:
  Test(std::wstring folder, HWND below)
      : folder_(std::move(folder)),
        below_(below),
        pill_([this](const char* action, uint64_t turn) {
          sent_ = std::string(action) + " " + std::to_string(turn);
        }) {}

  // Plays the scene, leaves it on screen and saves a picture.
  void Play(const Scene& scene, const std::wstring& name) {
    ++turn_;
    double last = -1;
    const auto play = [&] {
      const double now =
          std::chrono::duration<double>(
              std::chrono::steady_clock::now().time_since_epoch())
              .count();
      if (now - last < 0.045) return;
      last = now;
      const auto wave = static_cast<float>(0.45 + 0.4 * std::sin(now * 9) *
                                                      std::cos(now * 23));
      PillState state = StateOf(scene, turn_, wave);
      // Levels only count when the time moves on.
      state.elapsed_ms += ++frames_ % 40;
      pill_.Present(std::move(state));
    };
    Pump(300, play);
    if (!scene.issue.empty()) pill_.ShowIssue(scene.issue);
    if (scene.pointer != PillButton::kNone) {
      MovePointer(Middle());
      Pump(100, play);
      MovePointer(pill_.CenterOf(scene.pointer));
    }
    Pump(scene.milliseconds, play);
    if (!name.empty()) SavePicture(folder_ + L"\\" + name + L".png");
    if (GetForegroundWindow() != below_) {
      Check(false, "the keyboard stays where it was: " + Utf8(name));
    }
  }

  void Hide() {
    pill_.Present(StateOf(Scene{}, turn_, 0));
    MovePointer({5, 5});
    Pump(100);
  }

  POINT Middle() const {
    const POINT left = pill_.CenterOf(PillButton::kCancel);
    const POINT right = pill_.CenterOf(PillButton::kStop);
    return {(left.x + right.x) / 2, left.y};
  }

  LRESULT ClicksBelow() const {
    return SendMessageW(below_, kCountClicks, 0, 0);
  }

  // Clicks for real, and says what the pill sent and whether the window below
  // got the click.
  std::string ClickAt(POINT place) {
    const LRESULT before = ClicksBelow();
    sent_.clear();
    MovePointer(place);
    Pump(200);
    Click();
    Pump(200);
    return sent_ + (ClicksBelow() > before ? "below" : "");
  }

  void Clicks() {
    const Scene recording{L"", "black-rainbow", "short", kRecording};
    const Scene notice{L"", "black-rainbow", "short", kNothingHeard};
    const auto on_button = [this](const Scene& scene, PillButton button,
                                  const char* action) {
      Play(scene, L"");
      MovePointer(Middle());
      Pump(200);
      const std::string sent = ClickAt(pill_.CenterOf(button));
      Check(sent == std::string(action) + " " + std::to_string(turn_),
            std::string("the button sends ") + action + " (" + sent + ")");
      Check(GetForegroundWindow() == below_, "the click takes no keyboard");
    };
    on_button(recording, PillButton::kStop, "stop");
    on_button(recording, PillButton::kCancel, "cancel");
    Check(ClickAt(Middle()).empty(), "a click on the pill itself does nothing");
    Hide();
    on_button(notice, PillButton::kCancel, "dismiss");
    Hide();

    Play(recording, L"");
    const POINT middle = Middle();
    const int away = middle.x - pill_.CenterOf(PillButton::kCancel).x;
    Check(ClickAt({middle.x - away - 40, middle.y}) == "below",
          "a click beside the pill reaches the window below");
    Check(ClickAt({middle.x, middle.y - 60}) == "below",
          "a click above the pill reaches the window below");
    RECT area;
    GetWindowRect(pill_.handle(), &area);
    Check(middle.x - away - 40 > area.left && middle.y - 60 > area.top,
          "both were inside the pill's window");
    Check(GetForegroundWindow() == below_, "the window below has the keyboard");

    SetWindowPos(below_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    Pump(700);
    Check(WindowFromPoint(middle) == pill_.handle(),
          "the pill returns above another topmost window");
    SetWindowPos(below_, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);

    Hide();
    Check(!IsWindowVisible(pill_.handle()), "the pill leaves when it is over");
    Check(ClickAt(middle) == "below", "nothing of it stays behind");
    const LONG_PTR style = GetWindowLongPtrW(pill_.handle(), GWL_EXSTYLE);
    Check((style & WS_EX_TOOLWINDOW) && !(style & WS_EX_APPWINDOW),
          "it is not in the taskbar or in Alt+Tab");
  }

 private:
  const std::wstring folder_;
  const HWND below_;
  PillWindow pill_;
  std::string sent_;
  uint64_t turn_ = 0;
  int frames_ = 0;
};

// ---- The result card ----

std::vector<Scene> CardScenes(bool chinese) {
  const std::string text = chinese ? kLongChinese : kLong;
  const std::string line = chinese ? "能不能改到周四？" : "Could we move it?";
  std::string page;
  for (int paragraph = 0; paragraph < 9; ++paragraph) page += text + "\\n\\n";
  const std::string sources =
      R"(,"sources":["https://example.com/a","http://example.com/b",)"
      R"("https://example.com/a-very-long-address/that-does-not-fit/)"
      R"(on-one-line/of-the-card/and-goes-on/for-a-while"])";
  std::string many = R"(,"sources":["https://example.com/1")";
  for (int index = 2; index <= 8; ++index) {
    many += ",\"https://example.com/" + std::to_string(index) + "\"";
  }
  many += "]";
  const auto scene = [](const wchar_t* name, const char* frame,
                        const std::string& words, const std::string& more) {
    return Scene{name, "black-rainbow", "short", frame,
                 "\"text\":\"" + words + "\"" + more};
  };
  return {
      scene(L"card-1-paste", kPaste, line, ""),
      scene(L"card-2-paste-page", kPaste, page, ""),
      scene(L"card-3-selection", kPaste, text,
            R"(,"detail":"selection_error")"),
      scene(L"card-4-blocked", kPaste, text, R"(,"detail":"blocked")"),
      scene(L"card-5-copy-failed", kPaste, text, R"(,"detail":"copy_failed")"),
      scene(L"card-6-no-ai", kUntranslated, text,
            R"(,"detail":"translate_no_ai")"),
      scene(L"card-7-answer", kAnswer, line, ",\"detail\":\"" + line + "\""),
      scene(L"card-8-answer-page", kAnswer, page,
            ",\"detail\":\"" + text + "\"" + sources),
      scene(L"card-9-many-sources", kAnswer, page,
            ",\"detail\":\"" + line + "\"" + many),
      scene(L"card-10-no-text", kPaste, "", ""),
  };
}

class CardTest {
 public:
  CardTest(std::wstring folder, HWND below)
      : folder_(std::move(folder)),
        below_(below),
        card_([this](const char* name, const std::string& arguments,
                     ResultWindow::Refused refused) {
          // It comes from a timer, between the others.
          if (std::string(name) == "hover_result") {
            hover_ = arguments;
            return;
          }
          sent_ = std::string(name) + " " + arguments;
          refused_ = std::move(refused);
        }) {}

  void Show(const Scene& scene, const std::wstring& name = L"") {
    card_.Present(StateOf(scene, ++turn_, 0));
    Pump(300);
    if (!name.empty()) SavePicture(folder_ + L"\\" + name + L".png");
    Check(IsWindowVisible(card_.handle()) && GetForegroundWindow() == below_,
          "the card opens, and the keyboard stays: " + Utf8(name));
  }

  void Hide() {
    card_.Present(StateOf(Scene{}, turn_, 0));
    MovePointer({5, 5});
    Pump(100);
    Check(!IsWindowVisible(card_.handle()), "the card leaves");
  }

  std::string ClickAt(POINT place) {
    sent_.clear();
    MovePointer(place);
    Pump(200);
    Click();
    Pump(200);
    return sent_;
  }

  POINT InText(int from_left, int from_top) const {
    RECT area;
    GetWindowRect(card_.text(), &area);
    return {area.left + from_left, area.top + from_top};
  }

  // Selects from one place to another, as a person does.
  void Drag(POINT from, POINT to) {
    INPUT button{INPUT_MOUSE};
    sent_.clear();
    MovePointer(from);
    Pump(100);
    button.mi.dwFlags = MOUSEEVENTF_LEFTDOWN;
    SendInput(1, &button, sizeof(button));
    Pump(100);
    MovePointer({(from.x + to.x) / 2, (from.y + to.y) / 2});
    Pump(100);
    MovePointer(to);
    Pump(100);
    button.mi.dwFlags = MOUSEEVENTF_LEFTUP;
    SendInput(1, &button, sizeof(button));
    Pump(100);
  }

  void Clicks() {
    const auto scenes = CardScenes(false);
    const Scene &paste = scenes[0], &page = scenes[1], &answer = scenes[7];
    const auto turn = [this] { return "\"turn\":" + std::to_string(turn_); };
    const auto copy = [this] { return card_.CenterOf(ResultWindow::kCopy); };
    const auto close = [this] { return card_.CenterOf(ResultWindow::kClose); };

    Show(paste);
    std::string sent = ClickAt(copy());
    Check(sent == "copy_result {" + turn() + "}", "copy: " + sent);
    refused_(L"in the core's words");
    Pump(100);
    SavePicture(folder_ + L"\\card-not-copied.png");
    sent = ClickAt(copy());
    Check(sent == "copy_result {" + turn() + "}", "it can try again: " + sent);
    Pump(200);
    SavePicture(folder_ + L"\\card-copied.png");
    sent = ClickAt(close());
    Check(sent == "command {\"action\":\"dismiss\"," + turn() + "}",
          "close: " + sent);
    MovePointer(InText(5, 5));
    Pump(600);
    Check(hover_ == "{" + turn() + ",\"over\":true}",
          "the text is part of the card: " + hover_);
    MovePointer({5, 5});
    Pump(600);
    Check(hover_ == "{" + turn() + ",\"over\":false}",
          "the core hears when the pointer leaves: " + hover_);
    const auto selected = [&](const std::string& text) {
      return "select_result {" + turn() + ",\"text\":\"" + text;
    };
    sent = ClickAt(InText(5, 5));
    Check(sent == selected("\"}"), "a click selects nothing: " + sent);
    Check(GetForegroundWindow() == below_, "no click takes the keyboard");
    const auto height = [this] {
      RECT area;
      GetWindowRect(card_.handle(), &area);
      return area.bottom - area.top;
    };
    const LONG before = height();
    PillState failed = StateOf(paste, turn_, 0);
    failed.detail = L"the clipboard is in use";
    card_.Present(failed);
    Pump(100);
    Check(height() > before, "it says so when Ctrl+C did not work");
    SendMessageW(card_.handle(), WM_CLOSE, 0, 0);
    Check(IsWindowVisible(card_.handle()), "only the core closes the card");
    Hide();

    Show({L"", "black-rainbow", "short", kPaste,
          R"("text":"The first line\nThe second line")"});
    RECT text;
    GetWindowRect(card_.text(), &text);
    const int line = (text.bottom - text.top) / 2;
    Drag(InText(1, line / 2), InText(line * 2, line + line / 2));
    Check(sent_.starts_with(selected("The first line\\r\\nT")) &&
              sent_.find("second line") == sent_.npos,
          "the core hears what is selected: " + sent_);
    Check(GetForegroundWindow() == below_, "selecting leaves the keyboard");
    sent = ClickAt(copy());
    Check(sent == "copy_result {" + turn() + "}",
          "the button copies it: " + sent);
    sent = ClickAt({text.left, text.top - 400});
    Check(sent == selected("\"}"), "a click elsewhere ends it: " + sent);
    DWORD from = 0, to = 0;
    SendMessageW(card_.text(), EM_GETSEL, reinterpret_cast<WPARAM>(&from),
                 reinterpret_cast<LPARAM>(&to));
    Check(from == to, "and the card shows that");
    MovePointer(InText(12, line / 2));
    Pump(100);
    sent_.clear();
    Click();
    Pump(60);
    Click();
    Pump(200);
    Check(
        sent_.starts_with(selected("The")) && sent_.find("first") == sent_.npos,
        "a double-click selects a word: " + sent_);
    Check(GetForegroundWindow() == below_, "and leaves the keyboard");
    Hide();

    Show(page);
    const auto first = [this] {
      return SendMessageW(card_.text(), EM_GETFIRSTVISIBLELINE, 0, 0);
    };
    Check(first() == 0, "a long text starts at its beginning");
    MovePointer(InText(40, 40));
    Pump(100);
    INPUT wheel{INPUT_MOUSE};
    wheel.mi.dwFlags = MOUSEEVENTF_WHEEL;
    wheel.mi.mouseData = static_cast<DWORD>(-WHEEL_DELTA);
    SendInput(1, &wheel, sizeof(wheel));
    Pump(200);
    Check(first() > 0, "the wheel scrolls it");
    SetWindowPos(below_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    Pump(1000);
    Check(GetAncestor(WindowFromPoint(close()), GA_ROOT) == card_.handle(),
          "the card returns above another topmost window");
    SetWindowPos(below_, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    Hide();

    Show(answer);
    sent = ClickAt(card_.CenterOf(ResultWindow::kSources));
    Check(sent == "open_link {\"url\":\"https://example.com/a\"}",
          "a source opens: " + sent);
    const POINT link = card_.CenterOf(ResultWindow::kSources);
    const POINT next = card_.CenterOf(ResultWindow::kSources + 1);
    sent = ClickAt({link.x, (link.y + next.y) / 2});
    Check(sent.empty(), "one without https does not: " + sent);
    Check(GetForegroundWindow() == below_, "and the keyboard stays");
    const LONG_PTR style = GetWindowLongPtrW(card_.handle(), GWL_EXSTYLE);
    Check((style & WS_EX_TOOLWINDOW) && !(style & WS_EX_APPWINDOW),
          "the card is not in the taskbar or in Alt+Tab");
    Hide();
  }

 private:
  const std::wstring folder_;
  const HWND below_;
  ResultWindow card_;
  ResultWindow::Refused refused_;
  std::string sent_;
  std::string hover_;
  uint64_t turn_ = 0;
};

// ---- The main window ----

void WithMainWindow(const std::wstring& folder, const std::wstring& profile,
                    HWND below) {
  // It stays until the process ends, like the app's own.
  const auto main = new MainWindow(profile, true);
  const HWND window = FindWindowW(L"OffhandWindow", nullptr);
  const HWND card = FindWindowW(L"OffhandResult", nullptr);
  const PillState result = StateOf(CardScenes(false)[0], 1, 0);
  const PillState idle = StateOf(Scene{}, 1, 0);
  Pump(500);
  Check(!IsWindowVisible(window), "the main window starts hidden");

  main->Present(result);
  Pump(500);
  Check(IsWindowVisible(card) && !IsWindowVisible(window),
        "a result opens its card, and not the main window");
  Check(GetForegroundWindow() == below, "the keyboard stays where it was");
  main->Present(idle);

  main->Reveal();
  for (int tries = 0; !IsWindowVisible(window) && tries < 300; ++tries) {
    Pump(100);
  }
  Pump(1000);
  Check(GetForegroundWindow() == window, "the menu opens the main window");
  const HWND page = GetFocus();
  Check(page && IsChild(window, page), "with the keyboard");
  main->Present(result);
  Pump(500);
  SaveArea({0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)},
           folder + L"\\card-over-the-main-window.png");
  RECT area;
  GetWindowRect(FindWindowExW(card, nullptr, L"EDIT", nullptr), &area);
  MovePointer({area.left + 20, area.top + 8});
  Pump(100);
  Click();
  Pump(300);
  Check(GetForegroundWindow() == window && GetFocus() == page,
        "a click on the card leaves the keyboard with the page");
  main->Present(idle);
  Pump(300);
  Check(!IsWindowVisible(card) && GetForegroundWindow() == window,
        "the card leaves, and the main window stays");

  SendMessageW(window, WM_CLOSE, 0, 0);
  Check(!IsWindowVisible(window), "closing hides the main window");
  SetForegroundWindow(below);
  Pump(500);
}

// ---- Settings of Windows ----

void Animate(bool on) {
  const auto value = reinterpret_cast<void*>(static_cast<INT_PTR>(on));
  Check(SystemParametersInfoW(SPI_SETCLIENTAREAANIMATION, 0, value,
                              SPIF_SENDCHANGE),
        on ? "animations are on" : "animations are off");
}

// Windows has no public call for this. The Settings app uses the same one.
bool SetScaling(int percent) {
  UINT32 paths = 0, modes = 0;
  GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &paths, &modes);
  std::vector<DISPLAYCONFIG_PATH_INFO> path(paths);
  std::vector<DISPLAYCONFIG_MODE_INFO> mode(modes);
  if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &paths, path.data(), &modes,
                         mode.data(), nullptr) != ERROR_SUCCESS ||
      paths == 0) {
    std::cout << "  Windows does not describe this display" << std::endl;
    return false;
  }
  struct {
    DISPLAYCONFIG_DEVICE_INFO_HEADER header;
    INT32 least, current, most;
  } range{};
  range.header.type = static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(-3);
  range.header.size = sizeof(range);
  range.header.adapterId = path[0].sourceInfo.adapterId;
  range.header.id = path[0].sourceInfo.id;
  LONG status = DisplayConfigGetDeviceInfo(&range.header);
  std::cout << "  scaling range: " << status << ", " << range.least << " to "
            << range.most << ", now " << range.current << std::endl;
  if (status != ERROR_SUCCESS) return false;
  // Steps of 25%, counted from the one that Windows recommends.
  struct {
    DISPLAYCONFIG_DEVICE_INFO_HEADER header;
    INT32 step;
  } wanted{};
  wanted.header = range.header;
  wanted.header.type = static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(-4);
  wanted.header.size = sizeof(wanted);
  wanted.step = range.least + (percent - 100) / 25;
  if (wanted.step > range.most) return false;
  status = DisplayConfigSetDeviceInfo(&wanted.header);
  return status == ERROR_SUCCESS;
}

int Dpi() {
  UINT dpi = 96, same = 96;
  GetDpiForMonitor(MonitorFromPoint({}, MONITOR_DEFAULTTOPRIMARY),
                   MDT_EFFECTIVE_DPI, &dpi, &same);
  return static_cast<int>(dpi);
}

}  // namespace

int wmain(int count, wchar_t** arguments) {
  if (count == 2 && arguments[1] == std::wstring(L"--below")) {
    return RunWindowBelow();
  }
  if (count != 3) return 2;
  const std::wstring folder = arguments[1];
  CreateDirectoryW(folder.c_str(), nullptr);
  winrt::init_apartment(winrt::apartment_type::single_threaded);
  ULONG_PTR images = 0;
  const Gdiplus::GdiplusStartupInput startup;
  Gdiplus::GdiplusStartup(&images, &startup, nullptr);

  std::wstring program(MAX_PATH, L'\0');
  program.resize(GetModuleFileNameW(nullptr, program.data(), MAX_PATH));
  std::wstring command = L"\"" + program + L"\" --below";
  STARTUPINFOW info{sizeof(info)};
  PROCESS_INFORMATION process{};
  winrt::check_bool(CreateProcessW(nullptr, command.data(), nullptr, nullptr,
                                   FALSE, 0, nullptr, nullptr, &info,
                                   &process));
  HWND below = nullptr;
  for (int tries = 0; !below && tries < 100; ++tries) {
    Pump(100);
    below = FindWindowW(kBelow, nullptr);
  }
  MovePointer({5, 5});
  Pump(500);
  // Windows lets no process take the keyboard before it had a click.
  Click();
  Pump(500);
  SetForegroundWindow(below);
  Pump(500);
  Check(below && GetForegroundWindow() == below,
        "the window below has the keyboard");

  {
    Animate(true);
    UseLanguage(false);
    Test test(folder, below);
    CardTest cards(folder, below);
    for (const bool chinese : {false, true}) {
      UseLanguage(chinese);
      for (const Scene& scene : Scenes(chinese)) {
        test.Play(scene, (chinese ? L"zh-" : L"en-") + scene.name);
        test.Hide();
      }
      for (const Scene& scene : CardScenes(chinese)) {
        cards.Show(scene, (chinese ? L"zh-" : L"en-") + scene.name);
        cards.Hide();
      }
    }
    UseLanguage(false);
    test.Clicks();
    cards.Clicks();
    WithMainWindow(folder, arguments[2], below);

    UseLanguage(false);
    const auto scenes = Scenes(false);
    Animate(false);
    for (const int index : {0, 14}) {
      test.Play(scenes[index], L"still-" + scenes[index].name);
      test.Hide();
    }
    Animate(true);
    // The scaling changes under a pill that is on screen.
    test.Play(scenes[6], L"");
    DEVMODEW large{};
    large.dmSize = sizeof(large);
    large.dmPelsWidth = 1920;
    large.dmPelsHeight = 1080;
    large.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
    std::cout << "  1920x1080: " << ChangeDisplaySettingsW(&large, 0)
              << std::endl;
    if (SetScaling(150)) {
      Pump(2000);
      std::cout << "  scaling is now " << Dpi() * 100 / 96 << "%" << std::endl;
      Check(Dpi() == 144, "the display is at 150%");
      for (const int index : {6, 7, 12, 19, 23}) {
        test.Play(scenes[index], L"150-" + scenes[index].name);
      }
      test.Clicks();
      test.Hide();
      for (const int index : {1, 7, 8}) {
        const Scene scene = CardScenes(false)[index];
        cards.Show(scene, L"150-" + scene.name);
        cards.Hide();
      }
      cards.Clicks();
      SetScaling(100);
    } else {
      std::cout << "NOT CHECKED: 150% scaling" << std::endl;
    }
    test.Hide();
  }

  DestroyWindow(below);
  TerminateProcess(process.hProcess, 0);
  std::cout << (failures ? "Something failed" : "All as it should be")
            << std::endl;
  // The app ends the same way.
  oh_stop();
  ExitProcess(failures ? 1 : 0);
}
