#include "tray.h"

#include "core.h"
#include "resource.h"

Tray::Tray(HWND window) {
  icon_.cbSize = sizeof(icon_);
  icon_.hWnd = window;
  icon_.uID = 1;
  icon_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  icon_.uCallbackMessage = kTrayMessage;
  icon_.uVersion = NOTIFYICON_VERSION_4;
  // The file has a picture for each size that Windows can ask for here.
  icon_.hIcon = static_cast<HICON>(
      LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON),
                 IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                 GetSystemMetrics(SM_CYSMICON), LR_DEFAULTCOLOR));
  lstrcpynW(icon_.szTip, L"Offhand", ARRAYSIZE(icon_.szTip));
  Add();
}

void Tray::Add() {
  Shell_NotifyIconW(NIM_ADD, &icon_);
  Shell_NotifyIconW(NIM_SETVERSION, &icon_);
}

void Tray::Remove() { Shell_NotifyIconW(NIM_DELETE, &icon_); }

void Tray::SetTooltip(const std::wstring& text) {
  // The core sends many frames a second while it records.
  if (text == icon_.szTip) return;
  lstrcpynW(icon_.szTip, text.c_str(), ARRAYSIZE(icon_.szTip));
  Shell_NotifyIconW(NIM_MODIFY, &icon_);
}

void Tray::ShowMenu(int x, int y) {
  const HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuOpen, Text(L"tray.open").c_str());
  AppendMenuW(menu, MF_STRING, kMenuToggle, Text(L"tray.dictate").c_str());
  AppendMenuW(menu, MF_STRING, kMenuCleanup, Text(L"tray.cleanup").c_str());
  AppendMenuW(menu, MF_STRING, kMenuQuit, Text(L"tray.quit").c_str());
  // Without these two, a click elsewhere would not close the menu.
  SetForegroundWindow(icon_.hWnd);
  TrackPopupMenuEx(menu, TPM_RIGHTBUTTON, x, y, icon_.hWnd, nullptr);
  PostMessageW(icon_.hWnd, WM_NULL, 0, 0);
  DestroyMenu(menu);
}
