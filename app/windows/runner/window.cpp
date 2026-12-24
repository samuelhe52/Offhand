#include "window.h"

#include <dwmapi.h>
#include <windowsx.h>

#include <algorithm>
#include <utility>

#include "files.h"
#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

// The outer size of a window whose content is this large at 100%.
SIZE OuterSize(int width, int height, UINT dpi) {
  const int scale = static_cast<int>(dpi);
  RECT frame{0, 0, MulDiv(width, scale, 96), MulDiv(height, scale, 96)};
  AdjustWindowRectExForDpi(&frame, WS_OVERLAPPEDWINDOW, FALSE, 0, dpi);
  return {frame.right - frame.left, frame.bottom - frame.top};
}

HWND CreateHiddenWindow(WNDPROC handler) {
  const HINSTANCE app = GetModuleHandleW(nullptr);
  WNDCLASSW type{};
  type.lpszClassName = L"OffhandWindow";
  type.lpfnWndProc = handler;
  type.hInstance = app;
  type.hIcon = LoadIconW(app, MAKEINTRESOURCEW(IDI_APP_ICON));
  type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  RegisterClassW(&type);
  const HWND window =
      CreateWindowExW(0, type.lpszClassName, L"Offhand", WS_OVERLAPPEDWINDOW,
                      CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT,
                      CW_USEDEFAULT, nullptr, nullptr, app, nullptr);
  if (!window) Fail(L"Windows did not create the window.");

  MONITORINFO screen{sizeof(screen)};
  GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY), &screen);
  const RECT& area = screen.rcWork;
  const SIZE wanted = OuterSize(1120, 768, GetDpiForWindow(window));
  const int width = std::min(wanted.cx, area.right - area.left);
  const int height = std::min(wanted.cy, area.bottom - area.top);
  SetWindowPos(window, nullptr, (area.left + area.right - width) / 2,
               (area.top + area.bottom - height) / 2, width, height,
               SWP_NOZORDER | SWP_NOACTIVATE);
  return window;
}

}  // namespace

MainWindow::MainWindow(const std::wstring& folder, bool background) {
  window_ = CreateHiddenWindow([](HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam) -> LRESULT {
    const auto self =
        reinterpret_cast<MainWindow*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    return self ? self->Handle(message, wparam, lparam)
                : DefWindowProcW(window, message, wparam, lparam);
  });
  SetWindowLongPtrW(window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  ApplyTheme();
  const auto start = OpenCore(
      window_, folder, [this](const PillState& state) { Present(state); });
  tray_ = std::make_unique<Tray>(window_);
  pill_ =
      std::make_unique<PillWindow>([this](const char* action, uint64_t turn) {
        SendFromPill(action, turn, [this](const std::wstring& reason) {
          pill_->ShowIssue(reason);
        });
      });
  if (!start.GetNamedBoolean(L"mayHide") ||
      !(background || start.GetNamedBoolean(L"startHidden"))) {
    Reveal();
  }
}

void MainWindow::Reveal(bool activate) {
  if (activate) put_away_.reset();
  if (flutter_) return Show(activate);
  StartFlutter();
  // Showing it earlier would show an empty window first.
  flutter_->engine()->SetNextFrameCallback([this, activate] {
    // The card may be gone again by now.
    if (activate || card_) Show(activate);
  });
  flutter_->ForceRedraw();
}

void MainWindow::Show(bool activate) {
  if (activate) {
    ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(window_);
    return;
  }
  ShowWindow(window_, IsIconic(window_) ? SW_SHOWNOACTIVATE : SW_SHOWNA);
  SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

// An open result has Esc, and often Ctrl+C, in every app. It must not keep them
// once nobody can see it.
void MainWindow::Dismiss() {
  if (card_) SendFromPill("dismiss", turn_, [](const std::wstring&) {});
}

void MainWindow::StartFlutter() {
  RECT area;
  GetClientRect(window_, &area);
  flutter_ = std::make_unique<flutter::FlutterViewController>(
      area.right, area.bottom, flutter::DartProject(L"data"));
  if (!flutter_->engine() || !flutter_->view()) {
    Fail(L"The interface did not start.");
  }
  RegisterPlugins(flutter_->engine());
  const HWND view = flutter_->view()->GetNativeWindow();
  SetParent(view, window_);
  MoveWindow(view, 0, 0, area.right, area.bottom, TRUE);

  const auto messenger = flutter_->engine()->messenger();
  RegisterFiles(messenger, window_);
  player_ = std::make_unique<Player>(messenger);
  channel_ = std::make_unique<flutter::MethodChannel<>>(
      messenger, "offhand/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "appearance") {
      theme_ = std::get<std::string>(*call.arguments());
      ApplyTheme();
      result->Success();
    } else if (call.method_name() == "page") {
      // No menu here opens a page of its own.
      result->Success();
    } else if (call.method_name() == "keep") {
      put_away_.reset();
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

LRESULT MainWindow::Handle(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == taskbar_created_) {
    tray_->Add();
    return 0;
  }
  switch (message) {
    // Flutter would ask Dart first and then quit, so it does not see this.
    case WM_CLOSE:
      put_away_.reset();
      ShowWindow(window_, SW_HIDE);
      Dismiss();
      return 0;
    case WM_ENDSESSION:
      if (wparam) Quit();
      return 0;
    case WM_COMMAND:
      Run(LOWORD(wparam));
      return 0;
    case kRunMessage: {
      const std::unique_ptr<std::function<void()>> work(
          reinterpret_cast<std::function<void()>*>(lparam));
      (*work)();
      return 0;
    }
    case kTrayMessage:
      if (LOWORD(lparam) == NIN_SELECT || LOWORD(lparam) == NIN_KEYSELECT) {
        Reveal();
      } else if (LOWORD(lparam) == WM_CONTEXTMENU) {
        tray_->ShowMenu(GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
      }
      return 0;
    case WM_SYSCOMMAND:
      // Alt alone can be a shortcut, and must not open the window's menu while
      // the page records it.
      if ((wparam & 0xfff0) == SC_KEYMENU && !lparam) return 0;
      break;
    case WM_GETMINMAXINFO: {
      const SIZE least = OuterSize(800, 600, GetDpiForWindow(window_));
      reinterpret_cast<MINMAXINFO*>(lparam)->ptMinTrackSize = {least.cx,
                                                               least.cy};
      return 0;
    }
  }
  if (flutter_) {
    if (const auto handled = flutter_->HandleTopLevelWindowProc(
            window_, message, wparam, lparam)) {
      return *handled;
    }
  }
  switch (message) {
    case WM_ACTIVATE: {
      const bool active = LOWORD(wparam) != WA_INACTIVE;
      if (!active) {
        // The page pauses shortcuts while it records a new one. Leaving the
        // window must always give them back.
        oh_pause_shortcuts(false);
      } else if (flutter_) {
        SetFocus(flutter_->view()->GetNativeWindow());
      }
      if (channel_) {
        channel_->InvokeMethod(
            "focus", std::make_unique<flutter::EncodableValue>(active));
      }
      return 0;
    }
    case WM_SIZE:
      if (wparam == SIZE_MINIMIZED) Dismiss();
      if (flutter_) {
        MoveWindow(flutter_->view()->GetNativeWindow(), 0, 0, LOWORD(lparam),
                   HIWORD(lparam), TRUE);
      }
      return 0;
    case WM_DPICHANGED: {
      const auto area = reinterpret_cast<const RECT*>(lparam);
      SetWindowPos(window_, nullptr, area->left, area->top,
                   area->right - area->left, area->bottom - area->top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_SETTINGCHANGE:
      ApplyTheme();
      break;
    case WM_FONTCHANGE:
      if (flutter_) flutter_->engine()->ReloadSystemFonts();
      break;
  }
  return DefWindowProcW(window_, message, wparam, lparam);
}

// The pill and the tooltip show what is going on. A result opens the window,
// and puts it back as it was unless the person clicked beside the card.
void MainWindow::Present(const PillState& state) {
  using enum PillState::Kind;
  pill_->Present(state);
  std::wstring tooltip = L"Offhand";
  if (state.kind == kPreparing || state.kind == kRecording) {
    tooltip += L" – " + Text(L"overlay.listening");
  } else if (state.busy) {
    tooltip += L" – " + Text(L"overlay.processing");
  }
  tray_->SetTooltip(tooltip);

  // app/lib/result_card.dart shows it.
  const bool card = state.kind == kResult;
  turn_ = state.turn;
  if (card == card_) return;
  card_ = card;
  if (card) {
    if (!IsWindowVisible(window_)) {
      put_away_ = SW_HIDE;
    } else if (IsIconic(window_)) {
      put_away_ = SW_MINIMIZE;
    }
    return Reveal(false);
  }
  if (put_away_) ShowWindow(window_, *std::exchange(put_away_, std::nullopt));
  const auto place = [this](HWND after) {
    SetWindowPos(window_, after, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  };
  place(HWND_NOTOPMOST);
  // That is still above the window in use. Behind a topmost window it would
  // become one itself.
  const HWND used = GetForegroundWindow();
  if (used && used != window_ &&
      !(GetWindowLongPtrW(used, GWL_EXSTYLE) & WS_EX_TOPMOST)) {
    place(used);
  }
}

void MainWindow::Run(UINT command) {
  switch (command) {
    case kMenuOpen:
      return Reveal();
    case kMenuToggle:
      return oh_command("toggle");
    case kMenuCleanup:
      return oh_command("toggle-default-ai");
    case kMenuQuit:
      Quit();
  }
}

// The title bar follows the theme chosen in the app.
void MainWindow::ApplyTheme() {
  BOOL dark = theme_ == "dark";
  if (theme_ == "system") {
    DWORD light = 1;
    DWORD size = sizeof(light);
    RegGetValueW(
        HKEY_CURRENT_USER,
        L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
    dark = !light;
  }
  DwmSetWindowAttribute(window_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                        sizeof(dark));
}

void MainWindow::Quit() {
  ShowWindow(window_, SW_HIDE);
  tray_->Remove();
  oh_stop();
  // The core's threads can still send events to Dart, which would crash if
  // Flutter were taken down first.
  ExitProcess(0);
}
