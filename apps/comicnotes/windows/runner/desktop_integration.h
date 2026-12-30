#ifndef RUNNER_DESKTOP_INTEGRATION_H_
#define RUNNER_DESKTOP_INTEGRATION_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <optional>
#include <string>
#include <vector>

class FlutterWindow;

namespace manjian {

class DesktopIntegration {
 public:
  DesktopIntegration(FlutterWindow* window, flutter::BinaryMessenger* messenger);
  ~DesktopIntegration();

  void AcceptArguments(const std::vector<std::string>& arguments);
  void ReportFullscreen(bool fullscreen);
  void ReportCaptionMetrics();
  void LockPrivacySpace();

 private:
  using Channel = flutter::MethodChannel<flutter::EncodableValue>;

  FlutterWindow* window_;
  Channel platform_;
  Channel files_;
  Channel links_;
  Channel clipboard_;
  Channel reader_share_;
  Channel reader_window_;
  Channel appearance_;
  Channel locale_;
  Channel window_chrome_;
  Channel privacy_window_;
  flutter::EncodableValue reported_caption_metrics_;
  bool japanese_ = false;
  bool files_ready_ = false;
  bool links_ready_ = false;
  flutter::EncodableList pending_files_;
  std::optional<std::string> pending_link_;
};

}  // namespace manjian

#endif  // RUNNER_DESKTOP_INTEGRATION_H_
