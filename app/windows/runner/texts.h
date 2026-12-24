// The texts of the interface, shared with the Flutter pages, and what it takes
// to read the core's.
#pragma once

#include <windows.h>

#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Foundation.Collections.h>

#include <string>
#include <string_view>

using winrt::Windows::Data::Json::JsonObject;

std::string Utf8(std::wstring_view text);
std::wstring Utf16(std::string_view text);

// Reads JSON that the core gave away.
JsonObject TakeJson(char* json);

void UseLanguage(bool chinese);
bool InChinese();

std::wstring Text(const wchar_t* key);

// The same with its one {placeholder} filled in.
std::wstring Text(const wchar_t* key, const std::wstring& value);
