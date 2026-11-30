#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstdint>
#include <cstdlib>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  auto arguments = GetCommandLineArguments();
  const bool pinned = arguments.size() == 2 && arguments[0] == "--pinned-host";
  HWND main_window = nullptr;
  HANDLE single_instance = nullptr;
  if (pinned) {
    main_window = reinterpret_cast<HWND>(static_cast<uintptr_t>(
        std::strtoull(arguments[1].c_str(), nullptr, 10)));
    if (!IsWindow(main_window)) return EXIT_FAILURE;
    arguments = {"--pinned"};
  } else {
    single_instance = CreateMutexW(nullptr, FALSE, L"Local\\DoIt.Todo");
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
      HWND existing = Win32Window::FindByTitle(L"Do It");
      if (existing) {
        DWORD pid = 0;
        if (GetWindowThreadProcessId(existing, &pid)) AllowSetForegroundWindow(pid);
        PostMessageW(existing, WM_APP + 2, 0, 0);
      }
      if (single_instance) CloseHandle(single_instance);
      return EXIT_SUCCESS;
    }
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(arguments));

  FlutterWindow window(project, main_window);
  Win32Window::Point origin(230, 75);
  Win32Window::Size size = pinned ? Win32Window::Size(218, 48)
                                  : Win32Window::Size(404, 650);
  if (!window.Create(pinned ? L"Do It - 置顶待办" : L"Do It", origin, size)) {
    if (single_instance) CloseHandle(single_instance);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance) CloseHandle(single_instance);
  return EXIT_SUCCESS;
}
