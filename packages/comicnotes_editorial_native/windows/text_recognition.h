#ifndef COMICNOTES_EDITORIAL_NATIVE_TEXT_RECOGNITION_H_
#define COMICNOTES_EDITORIAL_NATIVE_TEXT_RECOGNITION_H_

#include <flutter/encodable_value.h>

#include <array>
#include <atomic>
#include <cstdint>
#include <string>
#include <vector>

namespace comicnotes_editorial {

inline constexpr int32_t kMaximumOcrInputBytes = 32 * 1024 * 1024;

struct OcrRequest {
  std::string id;
  std::vector<uint8_t> bytes;
  std::string language;
  int32_t quarter_turns;
  std::array<double, 4> region;
};

flutter::EncodableMap OcrCapabilities();
flutter::EncodableMap RecognizeText(const OcrRequest& request,
                                    const std::atomic_bool& cancelled);

}  // namespace comicnotes_editorial

#endif  // COMICNOTES_EDITORIAL_NATIVE_TEXT_RECOGNITION_H_
