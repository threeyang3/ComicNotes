#ifndef COMICNOTES_EDITORIAL_PDF_SERVICE_H_
#define COMICNOTES_EDITORIAL_PDF_SERVICE_H_

#include <flutter/binary_messenger.h>

#include <memory>

namespace comicnotes_editorial {

class PdfService {
 public:
  explicit PdfService(flutter::BinaryMessenger* messenger);
  ~PdfService();

 private:
  struct State;
  std::unique_ptr<State> state_;
};

}  // namespace comicnotes_editorial

#endif
