// Where the recording pill and the result card go.
#pragma once

#include <windows.h>

struct Display {
  // Without the taskbar.
  RECT area;
  // The scaling of the display, times the text size of Windows. All of the pill
  // and the card grows with it, as far as it fits.
  float scale;
};

// The display with the pointer.
Display DisplayInUse();
