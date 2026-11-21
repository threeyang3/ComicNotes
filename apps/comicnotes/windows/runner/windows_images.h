#ifndef RUNNER_WINDOWS_IMAGES_H_
#define RUNNER_WINDOWS_IMAGES_H_

#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

namespace manjian {

bool IsPng(const std::vector<uint8_t>& png);
bool CopyPngToClipboard(HWND owner, const std::vector<uint8_t>& png);

enum class ExportImageResult { kSaved, kCancelled, kFailed };
ExportImageResult ExportPng(HWND owner, const std::vector<uint8_t>& png,
                            std::wstring filename);

}  // namespace manjian

#endif  // RUNNER_WINDOWS_IMAGES_H_
