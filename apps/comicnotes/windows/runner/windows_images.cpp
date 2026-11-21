#include "windows_images.h"

#include <shobjidl.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <array>
#include <cstring>

#include "windows_storage.h"

namespace manjian {
namespace {

using Microsoft::WRL::ComPtr;
constexpr size_t kMaxPngBytes = 64 * 1024 * 1024;
constexpr uint64_t kMaxDecodedPixels = 64ull * 1024 * 1024;

class ClipboardMemory {
 public:
  explicit ClipboardMemory(size_t size)
      : handle_(GlobalAlloc(GMEM_MOVEABLE, size)) {}
  ~ClipboardMemory() {
    if (handle_) {
      GlobalFree(handle_);
    }
  }

  void* Lock() const { return handle_ ? GlobalLock(handle_) : nullptr; }
  void Unlock() const { GlobalUnlock(handle_); }

  bool Publish(UINT format) {
    if (!handle_ || !SetClipboardData(format, handle_)) {
      return false;
    }
    handle_ = nullptr;
    return true;
  }

 private:
  HGLOBAL handle_;
};

ComPtr<IWICFormatConverter> PngConverter(const std::vector<uint8_t>& png) {
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICFormatConverter> converter;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
      FAILED(factory->CreateStream(&stream)) ||
      FAILED(stream->InitializeFromMemory(const_cast<BYTE*>(png.data()),
                                          static_cast<DWORD>(png.size()))) ||
      FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr,
                                               WICDecodeMetadataCacheOnDemand,
                                               &decoder)) ||
      FAILED(decoder->GetFrame(0, &frame)) ||
      FAILED(factory->CreateFormatConverter(&converter)) ||
      FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppBGRA,
                                   WICBitmapDitherTypeNone, nullptr, 0,
                                   WICBitmapPaletteTypeCustom))) {
    return {};
  }
  return converter;
}

std::wstring SafePngName(std::wstring filename) {
  for (auto& character : filename) {
    if (character < 32 || wcschr(L"<>:\"/\\|?*", character)) {
      character = L'_';
    }
  }
  return filename.empty() ? L"Manjian.png" : filename;
}

}  // namespace

bool IsPng(const std::vector<uint8_t>& png) {
  constexpr std::array<uint8_t, 8> signature{137, 80, 78, 71, 13, 10, 26, 10};
  return png.size() > signature.size() && png.size() <= kMaxPngBytes &&
         std::equal(signature.begin(), signature.end(), png.begin());
}

bool CopyPngToClipboard(HWND owner, const std::vector<uint8_t>& png) {
  if (!IsPng(png)) {
    return false;
  }
  auto converter = PngConverter(png);
  UINT width = 0;
  UINT height = 0;
  if (!converter || FAILED(converter->GetSize(&width, &height)) || width == 0 ||
      height == 0 || uint64_t{width} * height > kMaxDecodedPixels) {
    return false;
  }

  const UINT stride = width * 4;
  const UINT pixel_bytes = stride * height;
  ClipboardMemory bitmap(sizeof(BITMAPV5HEADER) + pixel_bytes);
  ClipboardMemory original(png.size());
  auto* header = static_cast<BITMAPV5HEADER*>(bitmap.Lock());
  if (!header) {
    return false;
  }
  *header = {};
  header->bV5Size = sizeof(BITMAPV5HEADER);
  header->bV5Width = static_cast<LONG>(width);
  header->bV5Height = -static_cast<LONG>(height);
  header->bV5Planes = 1;
  header->bV5BitCount = 32;
  header->bV5Compression = BI_BITFIELDS;
  header->bV5SizeImage = pixel_bytes;
  header->bV5RedMask = 0x00ff0000;
  header->bV5GreenMask = 0x0000ff00;
  header->bV5BlueMask = 0x000000ff;
  header->bV5AlphaMask = 0xff000000;
  header->bV5CSType = LCS_sRGB;
  header->bV5Intent = LCS_GM_IMAGES;
  const HRESULT decoded = converter->CopyPixels(
      nullptr, stride, pixel_bytes, reinterpret_cast<BYTE*>(header + 1));
  bitmap.Unlock();
  if (FAILED(decoded)) {
    return false;
  }

  const UINT png_format = RegisterClipboardFormatW(L"PNG");
  const bool png_available = png_format != 0;
  void* compressed = png_available ? original.Lock() : nullptr;
  if (compressed) {
    std::memcpy(compressed, png.data(), png.size());
    original.Unlock();
  }
  if (!OpenClipboard(owner)) {
    return false;
  }
  bool copied = false;
  if (EmptyClipboard()) {
    if (compressed) {
      copied = original.Publish(png_format);
    }
    const bool bitmap_copied = bitmap.Publish(CF_DIBV5);
    copied = copied || bitmap_copied;
  }
  CloseClipboard();
  return copied;
}

ExportImageResult ExportPng(HWND owner, const std::vector<uint8_t>& png,
                            std::wstring filename) {
  ComPtr<IFileSaveDialog> dialog;
  if (!IsPng(png) ||
      FAILED(CoCreateInstance(CLSID_FileSaveDialog, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) {
    return ExportImageResult::kFailed;
  }
  const COMDLG_FILTERSPEC file_type = {L"PNG (*.png)", L"*.png"};
  FILEOPENDIALOGOPTIONS options = 0;
  if (FAILED(dialog->GetOptions(&options)) ||
      FAILED(dialog->SetOptions(options | FOS_FORCEFILESYSTEM |
                                FOS_OVERWRITEPROMPT | FOS_STRICTFILETYPES)) ||
      FAILED(dialog->SetFileTypes(1, &file_type)) ||
      FAILED(dialog->SetDefaultExtension(L"png")) ||
      FAILED(dialog->SetFileName(SafePngName(std::move(filename)).c_str()))) {
    return ExportImageResult::kFailed;
  }

  const HRESULT shown = dialog->Show(owner);
  if (shown == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    return ExportImageResult::kCancelled;
  }
  ComPtr<IShellItem> result;
  PWSTR path = nullptr;
  if (FAILED(shown) || FAILED(dialog->GetResult(&result)) ||
      FAILED(result->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
    return ExportImageResult::kFailed;
  }
  const bool saved =
      WriteFileAtomically(path, png.data(), static_cast<DWORD>(png.size()));
  CoTaskMemFree(path);
  return saved ? ExportImageResult::kSaved : ExportImageResult::kFailed;
}

}  // namespace manjian
