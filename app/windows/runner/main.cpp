#include <windows.h>

#include <algorithm>
#include <string>

#include "core.h"
#include "window.h"

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE,
                      _In_ wchar_t* command_line, _In_ int) {
  // For what `flutter run` prints.
  AttachConsole(ATTACH_PARENT_PROCESS);
  const bool background = wcsstr(command_line, L"--background") != nullptr;
  const std::wstring folder = ProfileFolder();

  // Two copies must not open one profile, so its folder names the lock. The
  // later copy shows the window of the first and leaves. The event comes before
  // the lock: whoever finds the lock taken can count on the event.
  std::wstring name = folder;
  std::replace(name.begin(), name.end(), L'\\', L'/');
  name = L"Global\\" + name;
  const std::wstring show_name = name + L"/show";
  const HANDLE show = CreateEventW(nullptr, FALSE, FALSE, show_name.c_str());
  const HANDLE lock = CreateMutexW(nullptr, FALSE, name.c_str());
  if (!lock || GetLastError() == ERROR_ALREADY_EXISTS) {
    if (!background) {
      AllowSetForegroundWindow(ASFW_ANY);
      SetEvent(show);
    }
    return 0;
  }

  winrt::init_apartment(winrt::apartment_type::single_threaded);
  MainWindow window(folder, background);
  HANDLE wait = nullptr;
  RegisterWaitForSingleObject(
      &wait, show,
      [](void* context, BOOLEAN) {
        const auto main_window = static_cast<MainWindow*>(context);
        OnMainThread([main_window] { main_window->Reveal(); });
      },
      &window, INFINITE, WT_EXECUTEDEFAULT);

  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  return 0;
}
