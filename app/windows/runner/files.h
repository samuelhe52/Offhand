// The system's open and save dialogs.
#pragma once

#include <flutter/binary_messenger.h>
#include <windows.h>

void RegisterFiles(flutter::BinaryMessenger* messenger, HWND window);
