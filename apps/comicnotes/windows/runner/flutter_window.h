#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

namespace manjian {
class DesktopIntegration;
}

class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project,
                         std::vector<std::string> launch_arguments,
                         bool show_without_activation);
  ~FlutterWindow() override;

  void Activate();
  bool SetFullscreen(bool enable);

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override;

 private:
  bool ReceiveLaunch(const COPYDATASTRUCT* message);

  flutter::DartProject project_;
  std::vector<std::string> launch_arguments_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<manjian::DesktopIntegration> desktop_;
  HWND session_notification_window_ = nullptr;
  WINDOWPLACEMENT windowed_placement_{sizeof(WINDOWPLACEMENT)};
  LONG_PTR windowed_style_ = 0;
  bool fullscreen_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
