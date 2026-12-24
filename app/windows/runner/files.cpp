#include "files.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shobjidl.h>

#include <memory>
#include <string>

#include "core.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::com_ptr;

namespace {

template <typename T>
T Argument(const EncodableMap& arguments, const char* name) {
  const auto found = arguments.find(EncodableValue(name));
  if (found == arguments.end()) return {};
  const auto value = std::get_if<T>(&found->second);
  return value ? *value : T{};
}

void AddPath(IShellItem* item, EncodableList& paths) {
  PWSTR path = nullptr;
  if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
    paths.emplace_back(Utf8(path));
    CoTaskMemFree(path);
  }
}

// The chosen paths, or none when the person cancels.
EncodableList Choose(HWND window, const EncodableMap& arguments, bool save) {
  com_ptr<IFileDialog> dialog;
  if (FAILED(CoCreateInstance(save ? CLSID_FileSaveDialog : CLSID_FileOpenDialog,
                              nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(dialog.put())))) {
    return {};
  }
  FILEOPENDIALOGOPTIONS options = 0;
  dialog->GetOptions(&options);
  options |= FOS_FORCEFILESYSTEM;
  if (Argument<bool>(arguments, "multiple")) options |= FOS_ALLOWMULTISELECT;
  if (Argument<bool>(arguments, "folder")) options |= FOS_PICKFOLDERS;
  dialog->SetOptions(options);
  dialog->SetTitle(Utf16(Argument<std::string>(arguments, "title")).c_str());
  dialog->SetFileName(Utf16(Argument<std::string>(arguments, "name")).c_str());

  std::wstring first;
  std::wstring pattern;
  for (const auto& extension :
       Argument<EncodableList>(arguments, "extensions")) {
    const std::wstring name = Utf16(std::get<std::string>(extension));
    if (first.empty()) first = name;
    pattern += (pattern.empty() ? L"*." : L";*.") + name;
  }
  if (!pattern.empty()) {
    const COMDLG_FILTERSPEC filter{pattern.c_str(), pattern.c_str()};
    dialog->SetFileTypes(1, &filter);
    dialog->SetDefaultExtension(first.c_str());
  }

  EncodableList paths;
  if (FAILED(dialog->Show(window))) return paths;
  if (const auto open = dialog.try_as<IFileOpenDialog>()) {
    com_ptr<IShellItemArray> items;
    DWORD count = 0;
    if (SUCCEEDED(open->GetResults(items.put()))) items->GetCount(&count);
    for (DWORD index = 0; index < count; ++index) {
      com_ptr<IShellItem> item;
      if (SUCCEEDED(items->GetItemAt(index, item.put()))) {
        AddPath(item.get(), paths);
      }
    }
  } else {
    com_ptr<IShellItem> item;
    if (SUCCEEDED(dialog->GetResult(item.put()))) AddPath(item.get(), paths);
  }
  return paths;
}

}  // namespace

void RegisterFiles(flutter::BinaryMessenger* messenger, HWND window) {
  flutter::MethodChannel<> channel(
      messenger, "offhand/files", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([window](const auto& call, auto result) {
    const auto arguments = std::get_if<EncodableMap>(call.arguments());
    const bool save = call.method_name() == "save";
    if (!arguments || (!save && call.method_name() != "open")) {
      return result->NotImplemented();
    }
    const auto paths = Choose(window, *arguments, save);
    if (!save) {
      result->Success(EncodableValue(paths));
    } else if (paths.empty()) {
      result->Success();
    } else {
      result->Success(paths.front());
    }
  });
}
