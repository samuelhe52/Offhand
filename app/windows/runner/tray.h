// The icon in the notification area and its menu.
#pragma once

#include <windows.h>

#include <shellapi.h>

#include <string>

// What the menu sends to the window as WM_COMMAND.
enum MenuItem : UINT { kMenuOpen = 1, kMenuToggle, kMenuCleanup, kMenuQuit };

class Tray {
 public:
  explicit Tray(HWND window);

  // Explorer forgets every icon when it restarts, so this runs again then.
  void Add();
  void Remove();
  void SetTooltip(const std::wstring& text);
  void ShowMenu(int x, int y);

 private:
  NOTIFYICONDATAW icon_{};
};
