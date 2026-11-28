#ifndef COMICNOTES_EDITORIAL_EPUB_SERVICE_H_
#define COMICNOTES_EDITORIAL_EPUB_SERVICE_H_

#include <flutter/plugin_registrar_windows.h>

#include <memory>

namespace comicnotes_editorial {

class EpubService {
 public:
  EpubService(flutter::PluginRegistrarWindows* registrar,
              FlutterDesktopMessengerRef native_messenger);
  ~EpubService();

 private:
  struct State;
  std::unique_ptr<State> state_;
};

}  // namespace comicnotes_editorial

#endif
