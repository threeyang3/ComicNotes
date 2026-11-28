#ifndef COMICNOTES_EDITORIAL_NATIVE_EDITORIAL_SERVICE_H_
#define COMICNOTES_EDITORIAL_NATIVE_EDITORIAL_SERVICE_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <atomic>
#include <functional>
#include <memory>
#include <string>
#include <thread>

#include "ui_dispatcher.h"

namespace comicnotes_editorial {

class EditorialService {
 public:
  EditorialService(flutter::PluginRegistrarWindows* registrar,
                   FlutterDesktopMessengerRef native_messenger);
  ~EditorialService();

  EditorialService(const EditorialService&) = delete;
  EditorialService& operator=(const EditorialService&) = delete;

 private:
  using Value = flutter::EncodableValue;
  using Result = flutter::MethodResult<Value>;
  using Work = std::function<Value(const std::atomic_bool&)>;

  void Handle(const flutter::MethodCall<Value>& call,
              std::unique_ptr<Result> result);
  void Start(std::string id, Work work, std::string failure_message,
             std::unique_ptr<Result> result);

  UiDispatcher dispatcher_;
  FlutterDesktopMessengerRef native_messenger_;
  flutter::MethodChannel<Value> channel_;
  std::thread worker_;
  std::string active_id_;
  std::atomic_bool cancelled_ = false;
};

}  // namespace comicnotes_editorial

#endif  // COMICNOTES_EDITORIAL_NATIVE_EDITORIAL_SERVICE_H_
