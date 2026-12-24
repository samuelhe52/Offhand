// The Rust core, as the native half of the app sees it.
#pragma once

#include <windows.h>

#include <offhand.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Foundation.Collections.h>

#include <functional>
#include <string>
#include <string_view>

using winrt::Windows::Data::Json::JsonObject;

std::string Utf8(std::wstring_view text);
std::wstring Utf16(std::string_view text);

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
                    std::function<void(const JsonObject&)> present);

// A text of the interface, shared with the Flutter pages.
std::wstring Text(const wchar_t* key);
