#include "core.h"

#include <shellapi.h>
#include <shlobj.h>

#include <memory>

namespace {

HWND main_window = nullptr;
std::function<void(const JsonObject&)> on_view;
JsonObject strings{nullptr};

JsonObject Take(char* json) {
  const auto object = JsonObject::Parse(Utf16(json));
  oh_free(json);
  return object;
}

// The shell needs COM on the calling thread, which can be any of the core's.
struct Com {
  const HRESULT status = CoInitializeEx(
      nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  ~Com() {
    if (SUCCEEDED(status)) CoUninitialize();
  }
};

bool Open(const char* target) {
  const Com com;
  const auto code = ShellExecuteW(nullptr, nullptr, Utf16(target).c_str(),
                                  nullptr, nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(code) > 32;
}

// Rust can write C:\ as \\?\C:\, which the shell does not understand.
std::string ShellPath(std::string path) {
  if (path.starts_with("\\\\?\\") && path.size() > 5 && path[5] == ':') {
    path.erase(0, 4);
  }
  return path;
}

bool Reveal(const char* path) {
  const Com com;
  const auto item = ILCreateFromPathW(Utf16(ShellPath(path)).c_str());
  if (!item) return false;
  const HRESULT shown = SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
  ILFree(item);
  return SUCCEEDED(shown);
}

bool Copy(const char* utf8) {
  std::wstring text = Utf16(utf8);
  // Older text fields need both characters at the end of a line.
  for (size_t at = 0; (at = text.find(L'\n', at)) != text.npos; ++at) {
    if (at == 0 || text[at - 1] != L'\r') text.insert(at++, 1, L'\r');
  }
  // Another app can hold the clipboard for a moment.
  for (int tries = 1; !OpenClipboard(main_window); ++tries) {
    if (tries == 10) return false;
    Sleep(20);
  }
  bool copied = false;
  const size_t size = (text.size() + 1) * sizeof(wchar_t);
  if (const HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size)) {
    if (void* target = GlobalLock(memory)) {
      memcpy(target, text.c_str(), size);
      GlobalUnlock(memory);
      copied = EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, memory);
    }
    if (!copied) GlobalFree(memory);
  }
  CloseClipboard();
  return copied;
}

// The app before this one used the same name, so its entry gets replaced.
#ifdef _DEBUG
constexpr wchar_t kLoginEntry[] = L"Offhand Dev";
#else
constexpr wchar_t kLoginEntry[] = L"Offhand";
#endif
constexpr wchar_t kLogin[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
// Where Task Manager notes the entries that the person turned off.
constexpr wchar_t kLoginState[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved"
    L"\\Run";

bool OpensAtLogin() {
  if (RegGetValueW(HKEY_CURRENT_USER, kLogin, kLoginEntry, RRF_RT_REG_SZ,
                   nullptr, nullptr, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  BYTE state[12]{};
  DWORD size = sizeof(state);
  const LSTATUS known =
      RegGetValueW(HKEY_CURRENT_USER, kLoginState, kLoginEntry,
                   RRF_RT_REG_BINARY, nullptr, state, &size);
  // Its first byte is odd when the entry is off.
  return known != ERROR_SUCCESS || !(state[0] & 1);
}

bool SetOpensAtLogin(bool on) {
  if (on) {
    std::wstring program(32768, L'\0');
    program.resize(GetModuleFileNameW(nullptr, program.data(),
                                      static_cast<DWORD>(program.size())));
    const std::wstring command = L"\"" + program + L"\" --background";
    if (RegSetKeyValueW(HKEY_CURRENT_USER, kLogin, kLoginEntry, REG_SZ,
                        command.c_str(),
                        static_cast<DWORD>((command.size() + 1) *
                                           sizeof(wchar_t))) != ERROR_SUCCESS) {
      return false;
    }
  } else {
    RegDeleteKeyValueW(HKEY_CURRENT_USER, kLogin, kLoginEntry);
  }
  RegDeleteKeyValueW(HKEY_CURRENT_USER, kLoginState, kLoginEntry);
  return OpensAtLogin() == on;
}

// What the core asks of Windows. These can be called from any thread.
const OhShell kShell{
    .present =
        [](const char* view) {
          OnMainThread([json = std::string(view)] {
            on_view(JsonObject::Parse(Utf16(json)));
          });
        },
    .localize =
        [](bool chinese) {
          OnMainThread([chinese] { strings = Take(oh_strings(chinese)); });
        },
    .copy = Copy,
    .open_url = Open,
    .open_path =
        [](const char* path) { return Open(ShellPath(path).c_str()); },
    .reveal = Reveal,
    .opens_at_login = OpensAtLogin,
    .set_open_at_login = SetOpensAtLogin,
};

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

void Fail(const std::wstring& reason) {
  MessageBoxW(nullptr, reason.c_str(), L"Offhand could not open",
              MB_OK | MB_ICONERROR);
  ExitProcess(1);
}

void OnMainThread(std::function<void()> work) {
  auto message = std::make_unique<std::function<void()>>(std::move(work));
  if (PostMessageW(main_window, kRunMessage, 0,
                   reinterpret_cast<LPARAM>(message.get()))) {
    message.release();
  }
}

std::wstring ProfileFolder() {
  PWSTR local = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local))) {
    Fail(L"Windows did not say where apps keep their files.");
  }
  std::wstring folder(local);
  CoTaskMemFree(local);
  folder += L"\\io.github.samuelhe52.offhand";
#ifdef _DEBUG
  folder += L".dev";
#endif
  return folder;
}

JsonObject OpenCore(HWND window, const std::wstring& folder,
                    std::function<void(const JsonObject&)> present) {
  main_window = window;
  on_view = std::move(present);
  const auto start = Take(oh_open(Utf8(folder).c_str(), kShell));
  if (start.HasKey(L"error")) {
    Fail(std::wstring(start.GetNamedString(L"error")));
  }
  strings = Take(oh_strings(start.GetNamedBoolean(L"chinese")));
  // The app is a folder that people can move, so the entry follows it.
  if (OpensAtLogin()) SetOpensAtLogin(true);
  return start;
}

std::wstring Text(const wchar_t* key) {
  return std::wstring(strings.GetNamedString(key, key));
}
