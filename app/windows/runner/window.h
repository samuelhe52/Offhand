// The main window with its Flutter view, and what goes on while it is hidden.
#pragma once

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>

#include "core.h"
#include "pill_window.h"
#include "player.h"
#include "tray.h"

class MainWindow {
 public:
  // Opens the profile, and shows the window unless the app starts hidden.
  MainWindow(const std::wstring& folder, bool background);

  // Flutter starts the first time the window shows, so an app that stays in the
  // notification area never loads it. Without `activate`, the window stays on
  // top until the result is gone, and the keyboard with the app that has it.
  void Reveal(bool activate = true);

  // Shows a frame of the current dictation.
  void Present(const PillState& state);

 private:
  LRESULT Handle(UINT message, WPARAM wparam, LPARAM lparam);
  void StartFlutter();
  void Show(bool activate);
  void Dismiss();
  void Run(UINT command);
  void ApplyTheme();
  [[noreturn]] void Quit();

  HWND window_ = nullptr;
  const UINT taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  std::unique_ptr<Tray> tray_;
  std::unique_ptr<PillWindow> pill_;
  std::unique_ptr<flutter::FlutterViewController> flutter_;
  std::unique_ptr<flutter::MethodChannel<>> channel_;
  std::unique_ptr<Player> player_;

  // The theme chosen in the app: light, dark or system.
  std::string theme_ = "system";

  // A result card is open, and the dictation it belongs to.
  bool card_ = false;
  uint64_t turn_ = 0;
  // How to put the window away with the card: SW_HIDE or SW_MINIMIZE. Empty if
  // it was open before, or the person has used it for something else since.
  std::optional<int> put_away_;
};
