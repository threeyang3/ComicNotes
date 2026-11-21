#include "text_recognition.h"

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <string_view>

namespace comicnotes_editorial {
namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Globalization::Language;
using namespace winrt::Windows::Graphics::Imaging;
using winrt::Windows::Media::Ocr::OcrEngine;
using winrt::Windows::Media::Ocr::OcrResult;
using winrt::Windows::Storage::Streams::DataWriter;
using winrt::Windows::Storage::Streams::InMemoryRandomAccessStream;

constexpr char kEngine[] = "windows-ocr";
constexpr int32_t kRevision = 1;
constexpr int32_t kConfiguration = 2;
constexpr uint32_t kMaximumPageEdge = 2400;
constexpr uint32_t kMaximumRegionEdge = 4096;
constexpr uint32_t kMaximumSourceEdge = 65536;
constexpr uint32_t kMaximumSourcePixels = 64 * 1024 * 1024;
constexpr size_t kMaximumLines = 4096;

struct Bounds {
  double left;
  double top;
  double right;
  double bottom;

  EncodableList Normalize(uint32_t width, uint32_t height) const {
    return {EncodableValue(left / width), EncodableValue(top / height),
            EncodableValue((right - left) / width),
            EncodableValue((bottom - top) / height)};
  }
};

struct Preparation {
  SoftwareBitmap bitmap;
  Bounds region;
  uint32_t width;
  uint32_t height;
};

void CheckCancelled(const std::atomic_bool& cancelled) {
  if (cancelled) {
    throw std::runtime_error("当前操作已取消。");
  }
}

Language InstalledLanguage(const std::string& requested) {
  for (const auto& language : OcrEngine::AvailableRecognizerLanguages()) {
    if (winrt::to_string(language.LanguageTag()) == requested) {
      return language;
    }
  }
  throw std::invalid_argument("请在 Windows 设置中安装所选语言的光学字符识别组件。");
}

Preparation PrepareBitmap(const OcrRequest& request,
                          const std::atomic_bool& cancelled) {
  const auto stream = InMemoryRandomAccessStream();
  {
    DataWriter writer(stream);
    writer.WriteBytes(winrt::array_view<const uint8_t>(request.bytes));
    writer.StoreAsync().get();
    writer.DetachStream();
    stream.Seek(0);
  }
  const auto decoder = BitmapDecoder::CreateAsync(stream).get();
  const auto source_width = decoder.PixelWidth();
  const auto source_height = decoder.PixelHeight();
  if (source_width == 0 || source_height == 0 ||
      source_width > kMaximumSourceEdge || source_height > kMaximumSourceEdge ||
      static_cast<uint64_t>(source_width) * source_height > kMaximumSourcePixels) {
    throw std::invalid_argument("图片不可识别或原始像素超过识别上限。");
  }
  CheckCancelled(cancelled);

  // WIC scales in source coordinates, then applies the combined EXIF and
  // user rotation, then crops using the final displayed-page coordinates.
  const bool user_swaps_axes = request.quarter_turns % 2 != 0;
  const auto oriented_width = decoder.OrientedPixelWidth();
  const auto oriented_height = decoder.OrientedPixelHeight();
  const bool display_swaps_axes =
      (oriented_width != source_width) != user_swaps_axes;
  const auto displayed_width = user_swaps_axes ? oriented_height : oriented_width;
  const auto displayed_height = user_swaps_axes ? oriented_width : oriented_height;
  const auto source_edge = std::max(source_width, source_height);
  const auto [x, y, region_width, region_height] = request.region;
  const auto fraction = std::max(region_width * displayed_width,
                                 region_height * displayed_height) / source_edge;
  const auto engine_budget = std::min(kMaximumPageEdge,
                                      OcrEngine::MaxImageDimension());
  const auto target_edge = std::min(
      static_cast<double>(kMaximumRegionEdge),
      std::ceil(engine_budget / std::max(fraction, 0.001)));
  const auto scale = std::min(1.0, target_edge / source_edge);
  const auto scaled_width =
      std::max(1u, static_cast<uint32_t>(std::round(source_width * scale)));
  const auto scaled_height =
      std::max(1u, static_cast<uint32_t>(std::round(source_height * scale)));
  const auto width = display_swaps_axes ? scaled_height : scaled_width;
  const auto height = display_swaps_axes ? scaled_width : scaled_height;
  const auto left = static_cast<uint32_t>(std::floor(x * width));
  const auto top = static_cast<uint32_t>(std::floor(y * height));
  const auto right = std::min(
      width, static_cast<uint32_t>(std::ceil((x + region_width) * width)));
  const auto bottom = std::min(
      height, static_cast<uint32_t>(std::ceil((y + region_height) * height)));
  if (right < left + 2 || bottom < top + 2) {
    throw std::invalid_argument("选区太小，请重新选择。");
  }

  BitmapTransform transform;
  transform.ScaledWidth(scaled_width);
  transform.ScaledHeight(scaled_height);
  constexpr BitmapRotation rotations[] = {
      BitmapRotation::None, BitmapRotation::Clockwise90Degrees,
      BitmapRotation::Clockwise180Degrees, BitmapRotation::Clockwise270Degrees};
  transform.Rotation(rotations[request.quarter_turns]);
  transform.Bounds({left, top, right - left, bottom - top});
  const auto bitmap =
      decoder
          .GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8,
                                  BitmapAlphaMode::Ignore, transform,
                                  ExifOrientationMode::RespectExifOrientation,
                                  ColorManagementMode::ColorManageToSRgb)
          .get();
  if (static_cast<uint32_t>(bitmap.PixelWidth()) != right - left ||
      static_cast<uint32_t>(bitmap.PixelHeight()) != bottom - top) {
    throw std::runtime_error("无法建立与页面选区对应的文字识别预览。");
  }
  return {bitmap,
          {static_cast<double>(left), static_cast<double>(top),
           static_cast<double>(right), static_cast<double>(bottom)},
          width, height};
}

EncodableList RecognizedLines(const OcrResult& result,
                             const Preparation& image) {
  EncodableList lines;
  for (const auto& line : result.Lines()) {
    auto text = line.Text();
    if (text.empty()) continue;
    if (text.size() > 4096) {
      uint32_t limit = 4096;
      if (text[limit - 1] >= 0xd800 && text[limit - 1] <= 0xdbff) --limit;
      text = winrt::hstring(std::wstring_view(text.c_str(), limit));
    }
    const auto& crop = image.region;
    Bounds bounds{crop.right, crop.bottom, crop.left, crop.top};
    for (const auto& word : line.Words()) {
      const auto position = word.BoundingRect();
      if (!std::isfinite(position.X) || !std::isfinite(position.Y) ||
          !std::isfinite(position.Width) || !std::isfinite(position.Height) ||
          position.Width <= 0 || position.Height <= 0) {
        continue;
      }
      bounds.left = std::min(bounds.left, crop.left + position.X);
      bounds.top = std::min(bounds.top, crop.top + position.Y);
      bounds.right =
          std::max(bounds.right, crop.left + position.X + position.Width);
      bounds.bottom =
          std::max(bounds.bottom, crop.top + position.Y + position.Height);
    }
    bounds.left = std::max(bounds.left, crop.left);
    bounds.top = std::max(bounds.top, crop.top);
    bounds.right = std::min(bounds.right, crop.right);
    bounds.bottom = std::min(bounds.bottom, crop.bottom);
    if (bounds.left >= bounds.right || bounds.top >= bounds.bottom) continue;
    lines.emplace_back(EncodableMap{
        {EncodableValue("text"), EncodableValue(winrt::to_string(text))},
        {EncodableValue("box"),
         EncodableValue(bounds.Normalize(image.width, image.height))},
    });
    if (lines.size() >= kMaximumLines) break;
  }
  return lines;
}

}  // namespace

EncodableMap OcrCapabilities() {
  EncodableList languages;
  try {
    for (const auto& language : OcrEngine::AvailableRecognizerLanguages()) {
      if (languages.size() >= 128) break;
      languages.emplace_back(winrt::to_string(language.LanguageTag()));
    }
  } catch (const winrt::hresult_error&) {
    // Windows editions with no installed recognizer retain manual editing.
  }
  const auto available = !languages.empty();
  return {
      {EncodableValue("version"), EncodableValue(1)},
      {EncodableValue("engine"), EncodableValue(kEngine)},
      {EncodableValue("available"), EncodableValue(available)},
      {EncodableValue("onDevice"), EncodableValue(true)},
      {EncodableValue("revision"), EncodableValue(kRevision)},
      {EncodableValue("configurationVersion"), EncodableValue(kConfiguration)},
      {EncodableValue("maximumInputBytes"), EncodableValue(kMaximumOcrInputBytes)},
      {EncodableValue("maximumEdge"), EncodableValue(static_cast<int32_t>(kMaximumPageEdge))},
      {EncodableValue("maximumRegionEdge"),
       EncodableValue(static_cast<int32_t>(kMaximumRegionEdge))},
      {EncodableValue("languages"), EncodableValue(std::move(languages))},
      {EncodableValue("cbzCopy"), EncodableValue(false)},
      {EncodableValue("pdfCopy"), EncodableValue(false)},
      {EncodableValue("epubCopy"), EncodableValue(false)},
  };
}

EncodableMap RecognizeText(const OcrRequest& request,
                          const std::atomic_bool& cancelled) {
  CheckCancelled(cancelled);
  const auto engine = OcrEngine::TryCreateFromLanguage(
      InstalledLanguage(request.language));
  if (!engine) {
    throw std::invalid_argument("所选语言的 Windows 文字识别组件不可用。");
  }
  const auto image = PrepareBitmap(request, cancelled);
  CheckCancelled(cancelled);
  const auto result = engine.RecognizeAsync(image.bitmap).get();
  CheckCancelled(cancelled);
  return {
      {EncodableValue("version"), EncodableValue(1)},
      {EncodableValue("engine"), EncodableValue(kEngine)},
      {EncodableValue("requestId"), EncodableValue(request.id)},
      {EncodableValue("revision"), EncodableValue(kRevision)},
      {EncodableValue("configurationVersion"), EncodableValue(kConfiguration)},
      {EncodableValue("languages"),
       EncodableValue(EncodableList{EncodableValue(request.language)})},
      {EncodableValue("coordinateSpace"),
       EncodableValue("normalized-top-left-displayed-page")},
      {EncodableValue("quarterTurns"), EncodableValue(request.quarter_turns)},
      {EncodableValue("pixelWidth"), EncodableValue(static_cast<int32_t>(image.width))},
      {EncodableValue("pixelHeight"), EncodableValue(static_cast<int32_t>(image.height))},
      {EncodableValue("region"), EncodableValue(image.region.Normalize(image.width, image.height))},
      {EncodableValue("lines"), EncodableValue(RecognizedLines(result, image))},
  };
}

}  // namespace comicnotes_editorial
