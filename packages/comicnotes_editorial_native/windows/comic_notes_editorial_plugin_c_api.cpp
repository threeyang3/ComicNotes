#include "include/comicnotes_editorial_native/comic_notes_editorial_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include <memory>

#include "editorial_service.h"
#include "epub_service.h"
#include "pdf_service.h"

namespace comicnotes_editorial {

class EditorialPlugin : public flutter::Plugin {
 public:
  explicit EditorialPlugin(flutter::PluginRegistrarWindows* registrar)
      : tools_(registrar), pdf_(registrar->messenger()), epub_(registrar) {}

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
  registrar->AddPlugin(
      std::make_unique<comicnotes_editorial::EditorialPlugin>(registrar));
}
