#include "display.h"

#include <shellscalingapi.h>
#include <winrt/Windows.UI.ViewManagement.h>

Display DisplayInUse() {
  static const winrt::Windows::UI::ViewManagement::UISettings settings;
  POINT pointer{};
  GetCursorPos(&pointer);
  const HMONITOR display = MonitorFromPoint(pointer, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{sizeof(info)};
  GetMonitorInfoW(display, &info);
  UINT dpi = 96, same = 96;
  GetDpiForMonitor(display, MDT_EFFECTIVE_DPI, &dpi, &same);
  return {info.rcWork,
          dpi / 96.0f * static_cast<float>(settings.TextScaleFactor())};
}
