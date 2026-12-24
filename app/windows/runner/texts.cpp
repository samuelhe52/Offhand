#include "texts.h"

#include <offhand.h>

namespace {
JsonObject strings{nullptr};
bool in_chinese = false;
}  // namespace

std::string Utf8(std::wstring_view text) {
  const int length = static_cast<int>(text.size());
  std::string bytes(WideCharToMultiByte(CP_UTF8, 0, text.data(), length,
                                        nullptr, 0, nullptr, nullptr),
                    '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.data(), length, bytes.data(),
                      static_cast<int>(bytes.size()), nullptr, nullptr);
  return bytes;
}

std::wstring Utf16(std::string_view text) {
  const int length = static_cast<int>(text.size());
  std::wstring units(
      MultiByteToWideChar(CP_UTF8, 0, text.data(), length, nullptr, 0), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), length, units.data(),
                      static_cast<int>(units.size()));
  return units;
}

JsonObject TakeJson(char* json) {
  const auto object = JsonObject::Parse(Utf16(json));
  oh_free(json);
  return object;
}

void UseLanguage(bool chinese) {
  strings = TakeJson(oh_strings(chinese));
  in_chinese = chinese;
}

bool InChinese() { return in_chinese; }

std::wstring Text(const wchar_t* key) {
  return std::wstring(strings.GetNamedString(key, key));
}

std::wstring Text(const wchar_t* key, const std::wstring& value) {
  std::wstring text = Text(key);
  const size_t start = text.find(L'{');
  const size_t end = text.find(L'}', start);
  if (end != text.npos) text.replace(start, end - start + 1, value);
  return text;
}
