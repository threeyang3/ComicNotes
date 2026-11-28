#ifndef COMICNOTES_EDITORIAL_PDF_SERVICE_H_
#define COMICNOTES_EDITORIAL_PDF_SERVICE_H_

#include <flutter/binary_messenger.h>
#include <flutter_messenger.h>

#include <memory>

namespace comicnotes_editorial {

class PdfService {
 public:
  PdfService(flutter::BinaryMessenger* messenger,
             FlutterDesktopMessengerRef native_messenger);
  ~PdfService();

 private:
  struct State;
  std::unique_ptr<State> state_;
};

}  // namespace comicnotes_editorial

#endif
