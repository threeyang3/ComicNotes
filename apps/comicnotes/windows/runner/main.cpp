#include <flutter/dart_project.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"
#include "windows_launch.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  const auto arguments = GetCommandLineArguments();
  auto launch_arguments = manjian::SelectLaunchArguments(arguments);
  const bool show_without_activation =
      !manjian::TestRoot().empty() ||
      std::find(arguments.begin(), arguments.end(), "--no-activate") !=
          arguments.end();
  manjian::SingleInstance instance_guard;
  switch (instance_guard.Enter(launch_arguments)) {
    case manjian::SingleInstance::Action::kForwarded:
      return EXIT_SUCCESS;
    case manjian::SingleInstance::Action::kUnavailable:
      return EXIT_FAILURE;
    case manjian::SingleInstance::Action::kStart:
      break;
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  if (FAILED(::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {
    return EXIT_FAILURE;
  }
  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(arguments);

  FlutterWindow window(project, std::move(launch_arguments),
                       show_without_activation);
  const Win32Window::Size size(1360, 860);
  if (!window.Create(L"漫笺", size)) {
    window.Destroy();
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  MSG message{};
  BOOL status;
  while ((status = ::GetMessageW(&message, nullptr, 0, 0)) > 0) {
    ::TranslateMessage(&message);
    ::DispatchMessageW(&message);
  }

  window.Destroy();
  ::CoUninitialize();
  return status < 0 ? EXIT_FAILURE : EXIT_SUCCESS;
}
