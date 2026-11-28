#include "include/comicnotes_editorial_native/comic_notes_editorial_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include <memory>

#include "editorial_service.h"
#include "epub_service.h"
#include "pdf_service.h"

namespace comicnotes_editorial {

class EditorialPlugin : public flutter::Plugin {
 public:
  EditorialPlugin(flutter::PluginRegistrarWindows* registrar,
                  FlutterDesktopMessengerRef native_messenger)
      : tools_(registrar, native_messenger),
        pdf_(registrar->messenger(), native_messenger),
        epub_(registrar, native_messenger) {}

 private:
  EditorialService tools_;
  PdfService pdf_;
  EpubService epub_;
};

}  // namespace comicnotes_editorial

void ComicNotesEditorialPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef native_registrar) {
  auto* registrar = flutter::PluginRegistrarManager::GetInstance()
      ->GetRegistrar<flutter::PluginRegistrarWindows>(native_registrar);
  // The engine clears its messenger before destroying registered plugins.
  // Retain the native reference so services can check availability on teardown.
  registrar->AddPlugin(std::make_unique<comicnotes_editorial::EditorialPlugin>(
      registrar, FlutterDesktopPluginRegistrarGetMessenger(native_registrar)));
}
