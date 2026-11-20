#include "flutter_window.h"

#include <cstring>
#include <optional>

#include "desktop_integration.h"
#include "flutter/generated_plugin_registrant.h"
#include "windows_launch.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             std::vector<std::string> launch_arguments)
    : project_(project), launch_arguments_(std::move(launch_arguments)) {}

FlutterWindow::~FlutterWindow() = default;

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }

  auto* engine = flutter_controller_->engine();
  RegisterPlugins(engine);
  desktop_ =
      std::make_unique<manjian::DesktopIntegration>(this, engine->messenger());
  desktop_->AcceptArguments(launch_arguments_);
  launch_arguments_.clear();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Display the window only when Flutter has drawn its first frame.
  engine->SetNextFrameCallback([this]() { Show(); });
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  desktop_.reset();
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}

void FlutterWindow::Activate() {
  const HWND window = GetHandle();
  if (IsWindowVisible(window)) {
    if (IsIconic(window)) {
      ShowWindow(window, SW_RESTORE);
    }
    SetForegroundWindow(window);
  }
}

bool FlutterWindow::SetFullscreen(bool enable) {
  const HWND window = GetHandle();
  if (!window) {
    return false;
  }
  if (enable == fullscreen_) {
    return true;
  }
  if (enable) {
    MONITORINFO monitor{sizeof(MONITORINFO)};
    if (!GetWindowPlacement(window, &windowed_placement_) ||
        !GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                         &monitor)) {
      return false;
    }
    windowed_style_ = GetWindowLongPtrW(window, GWL_STYLE);
    SetWindowLongPtrW(window, GWL_STYLE, windowed_style_ & ~WS_OVERLAPPEDWINDOW);
    const auto& bounds = monitor.rcMonitor;
    fullscreen_ = SetWindowPos(
        window, HWND_TOP, bounds.left, bounds.top,
        bounds.right - bounds.left, bounds.bottom - bounds.top,
        SWP_FRAMECHANGED | SWP_NOOWNERZORDER) != FALSE;
    if (!fullscreen_) {
      SetWindowLongPtrW(window, GWL_STYLE, windowed_style_);
      SetWindowPlacement(window, &windowed_placement_);
    }
    return fullscreen_;
  }

  SetWindowLongPtrW(window, GWL_STYLE, windowed_style_);
  const bool restored = SetWindowPlacement(window, &windowed_placement_);
  const bool updated = SetWindowPos(
      window, nullptr, 0, 0, 0, 0,
      SWP_FRAMECHANGED | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE |
          SWP_NOSIZE);
  fullscreen_ = false;
  return restored && updated;
}

bool FlutterWindow::ReceiveLaunch(const COPYDATASTRUCT* message) {
  if (!desktop_ || !message || message->dwData != manjian::kLaunchMessage ||
      message->cbData > manjian::kMaxLaunchMessageBytes ||
      (message->cbData != 0 && !message->lpData)) {
    return false;
  }
  std::vector<std::string> arguments;
  auto* start = static_cast<const char*>(message->lpData);
  size_t remaining = message->cbData;
  while (remaining != 0) {
    const auto* end =
        static_cast<const char*>(std::memchr(start, '\0', remaining));
    if (!end || end == start) {
      return false;
    }
    arguments.emplace_back(start, end);
    const auto consumed = static_cast<size_t>(end - start) + 1;
    remaining -= consumed;
    start += consumed;
  }
  desktop_->AcceptArguments(manjian::SelectLaunchArguments(arguments));
  Activate();
  return true;
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam) noexcept {
  if (message == WM_COPYDATA) {
    return ReceiveLaunch(reinterpret_cast<const COPYDATASTRUCT*>(lparam));
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    const auto handled =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                       lparam);
    if (handled) {
      return *handled;
    }
    if (message == WM_FONTCHANGE) {
      flutter_controller_->engine()->ReloadSystemFonts();
    }
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
