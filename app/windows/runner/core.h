// The Rust core, as the native half of the app sees it.
#pragma once

#include <windows.h>

#include <offhand.h>

#include <functional>
#include <string>

#include "pill_state.h"

// Messages to the main window.
constexpr UINT kRunMessage = WM_APP + 1;
constexpr UINT kTrayMessage = WM_APP + 2;

// Shows why the app cannot start, and ends it.
[[noreturn]] void Fail(const std::wstring& reason);

// Runs `work` on the main thread, soon. Can be called from any thread.
void OnMainThread(std::function<void()> work);

// Where Offhand keeps everything it saves. Debug builds work on a copy.
std::wstring ProfileFolder();

// Opens the profile and starts everything behind the interface. Dart calls the
// core as soon as it runs, so this has to come first. `present` gets the core's
// view of the current dictation, on the main thread.
JsonObject OpenCore(HWND window, const std::wstring& folder,
                    std::function<void(const PillState&)> present);

// Sends what a button of the pill asks for. The core checks that it is about
// the dictation on screen. `refused` hears why nothing happened, on the main
// thread.
void SendFromPill(const char* action, uint64_t turn,
                  std::function<void(const std::wstring&)> refused);
