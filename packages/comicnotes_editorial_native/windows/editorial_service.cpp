#include "editorial_service.h"

#include <bcrypt.h>
#include <flutter/standard_method_codec.h>
#include <winrt/base.h>

#include <array>
#include <cmath>
#include <filesystem>
#include <limits>
#include <stdexcept>
#include <string_view>
#include <utility>

#include "text_recognition.h"

namespace comicnotes_editorial {
namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

template <class T>
const T* Read(const EncodableMap& args, const char* key) {
  const auto item = args.find(EncodableValue(key));
  return item == args.end() ? nullptr : std::get_if<T>(&item->second);
}

double Number(const EncodableValue& value) {
  if (const auto* number = std::get_if<double>(&value)) return *number;
  if (const auto number = value.TryGetLongValue()) {
    return static_cast<double>(*number);
  }
  return std::numeric_limits<double>::quiet_NaN();
}

OcrRequest DecodeOcr(const EncodableMap& args, const std::string& id) {
  const auto* bytes = Read<std::vector<uint8_t>>(args, "bytes");
  const auto* language = Read<std::string>(args, "language");
  const auto* turns = Read<int32_t>(args, "quarterTurns");
  const auto* raw_region = Read<EncodableList>(args, "region");
  if (!bytes || bytes->empty() || bytes->size() > kMaximumOcrInputBytes ||
      !language || language->empty() || language->size() > 64 ||
      !turns || *turns < 0 || *turns > 3 ||
      !raw_region || raw_region->size() != 4) {
    throw std::invalid_argument("OCR 图片、语言或旋转参数无效。");
  }
  const std::array<double, 4> region{
      Number((*raw_region)[0]), Number((*raw_region)[1]),
      Number((*raw_region)[2]), Number((*raw_region)[3])};
  for (const auto coordinate : region) {
    if (!std::isfinite(coordinate)) {
      throw std::invalid_argument("文字识别选区无效。");
    }
  }
  const auto [x, y, width, height] = region;
  if (x < 0 || y < 0 || width <= 0 || height <= 0 ||
      x + width > 1.000001 || y + height > 1.000001) {
    throw std::invalid_argument("文字识别选区超出页面。");
  }
  return {id, *bytes, *language, *turns, region};
}

class Sha256 {
 public:
  Sha256() {
    if (BCryptOpenAlgorithmProvider(&algorithm_, BCRYPT_SHA256_ALGORITHM,
                                    nullptr, 0) < 0) {
      throw std::runtime_error("SHA-256 unavailable");
    }
    if (BCryptCreateHash(algorithm_, &hash_, nullptr, 0, nullptr, 0, 0) < 0) {
      BCryptCloseAlgorithmProvider(algorithm_, 0);
      throw std::runtime_error("SHA-256 unavailable");
    }
  }

  ~Sha256() {
    BCryptDestroyHash(hash_);
    BCryptCloseAlgorithmProvider(algorithm_, 0);
  }

  Sha256(const Sha256&) = delete;
  Sha256& operator=(const Sha256&) = delete;

  void Add(const void* bytes, ULONG length) const {
    if (length == 0) return;
    if (BCryptHashData(hash_, const_cast<PUCHAR>(
                                  static_cast<const uint8_t*>(bytes)),
                       length, 0) < 0) {
      throw std::runtime_error("SHA-256 update failed");
    }
  }

  std::array<uint8_t, 32> Finish() const {
    std::array<uint8_t, 32> digest{};
    if (BCryptFinishHash(hash_, digest.data(), static_cast<ULONG>(digest.size()),
                         0) < 0) {
      throw std::runtime_error("SHA-256 finalization failed");
    }
    return digest;
  }

 private:
  BCRYPT_ALG_HANDLE algorithm_ = nullptr;
  BCRYPT_HASH_HANDLE hash_ = nullptr;
};

template <size_t N>
std::string Hex(const std::array<uint8_t, N>& bytes) {
  constexpr char kDigits[] = "0123456789abcdef";
  std::string text;
  text.reserve(bytes.size() * 2);
  for (const auto byte : bytes) {
    text.push_back(kDigits[byte >> 4]);
    text.push_back(kDigits[byte & 0xf]);
  }
  return text;
}

std::string FileDigest(const std::string& path,
                       const std::atomic_bool& cancelled) {
  if (path.empty() || path.find('\0') != std::string::npos) {
    throw std::invalid_argument("需要有效的本地文件绝对路径。");
  }
  const std::filesystem::path absolute(winrt::to_hstring(path).c_str());
  if (!absolute.is_absolute()) {
    throw std::invalid_argument("需要有效的本地文件绝对路径。");
  }
  const winrt::file_handle file(CreateFileW(
      absolute.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
      FILE_FLAG_SEQUENTIAL_SCAN, nullptr));
  if (!file) throw std::runtime_error("Source file unavailable");

  Sha256 hasher;
  std::array<uint8_t, 256 * 1024> block;
  while (!cancelled) {
    DWORD length = 0;
    if (!ReadFile(file.get(), block.data(), static_cast<DWORD>(block.size()),
                  &length, nullptr)) {
      throw std::runtime_error("Source file could not be read");
    }
    if (!length) return Hex(hasher.Finish());
    hasher.Add(block.data(), length);
  }
  return {};
}

class RegistryLock {
 public:
  RegistryLock() : mutex_(CreateMutexW(nullptr, FALSE, L"Local\\ManjianEditorialIdentity")) {
    if (!mutex_) throw std::runtime_error("Identity lock unavailable");
    const auto wait = WaitForSingleObject(mutex_.get(), 5000);
    if (wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED) {
      throw std::runtime_error("Identity lock could not be acquired");
    }
  }

  ~RegistryLock() { ReleaseMutex(mutex_.get()); }

  RegistryLock(const RegistryLock&) = delete;
  RegistryLock& operator=(const RegistryLock&) = delete;

 private:
  winrt::handle mutex_;
};

std::string InstallationId(const std::string& name_space) {
  if (name_space.size() > 16384 || name_space.find('\0') != std::string::npos) {
    throw std::invalid_argument("本机编辑身份的命名空间无效。");
  }
  constexpr char kIdentityKey[] = "Software\\Manjian\\EditorialIdentity";
  Sha256 hasher;
  hasher.Add(name_space.data(), static_cast<ULONG>(name_space.size()));
  const auto value_name = Hex(hasher.Finish());

  const RegistryLock lock;
  std::array<char, 37> existing{};
  DWORD length = static_cast<DWORD>(existing.size());
  const auto status = RegGetValueA(HKEY_CURRENT_USER, kIdentityKey,
                                   value_name.c_str(), RRF_RT_REG_SZ, nullptr,
                                   existing.data(), &length);
  if (status == ERROR_SUCCESS && length == existing.size() &&
      existing[36] == '\0') {
    return existing.data();
  }
  if (status != ERROR_SUCCESS && status != ERROR_FILE_NOT_FOUND) {
    throw std::runtime_error("Identity store unreadable");
  }

  std::array<uint8_t, 16> random{};
  if (BCryptGenRandom(nullptr, random.data(), static_cast<ULONG>(random.size()),
                      BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) {
    throw std::runtime_error("System randomness unavailable");
  }
  random[6] = (random[6] & 0x0f) | 0x40;
  random[8] = (random[8] & 0x3f) | 0x80;
  const auto hex = Hex(random);
  const auto uuid = hex.substr(0, 8) + "-" + hex.substr(8, 4) + "-" +
                    hex.substr(12, 4) + "-" + hex.substr(16, 4) + "-" +
                    hex.substr(20, 12);
  if (RegSetKeyValueA(HKEY_CURRENT_USER, kIdentityKey, value_name.c_str(), REG_SZ,
                    uuid.c_str(), static_cast<DWORD>(uuid.size() + 1)) !=
      ERROR_SUCCESS) {
    throw std::runtime_error("Identity store unwritable");
  }
  return uuid;
}

}  // namespace

EditorialService::EditorialService(
    flutter::PluginRegistrarWindows* registrar,
    FlutterDesktopMessengerRef native_messenger)
    : native_messenger_(native_messenger),
      channel_(registrar->messenger(), "comicnotes/editorial",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });
}

EditorialService::~EditorialService() {
  if (FlutterDesktopMessengerIsAvailable(native_messenger_)) {
    channel_.SetMethodCallHandler(nullptr);
  }
  cancelled_ = true;
  if (worker_.joinable()) worker_.join();
}

void EditorialService::Handle(const flutter::MethodCall<Value>& call,
                              std::unique_ptr<Result> result) {
  const auto& method = call.method_name();
  if (method == "capabilities") {
    result->Success(Value(OcrCapabilities()));
    return;
  }
  if (method != "recognize" && method != "cancel" && method != "fileDigest" &&
      method != "installationId") {
    result->NotImplemented();
    return;
  }

  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (!args) {
    result->Error("invalid_request", "原生操作参数无效。");
    return;
  }
  if (method == "installationId") {
    const auto* name_space = Read<std::string>(*args, "namespace");
    if (!name_space) {
      result->Error("invalid_request", "本机编辑身份的命名空间无效。");
      return;
    }
    try {
      result->Success(Value(InstallationId(*name_space)));
    } catch (const std::exception&) {
      result->Error("installation_id", "无法保存本机编辑身份，请检查 Windows 用户配置后重试。");
    }
    return;
  }

  const auto* id = Read<std::string>(*args, "requestId");
  if (method == "cancel") {
    if (id && *id == active_id_) cancelled_ = true;
    result->Success();
    return;
  }
  if (!id || id->empty() || id->size() > 512 ||
      id->find('\0') != std::string::npos) {
    result->Error("invalid_request", "请求标识无效。");
    return;
  }
  if (!active_id_.empty()) {
    result->Error("busy", "上一任务仍在释放资源，请稍后重试。");
    return;
  }

  if (method == "recognize") {
    try {
      auto request = DecodeOcr(*args, *id);
      Start(*id,
            [request = std::move(request)](const std::atomic_bool& cancelled) {
              return Value(RecognizeText(request, cancelled));
            },
            "本机文字识别失败，请检查图片和 Windows 语言组件后重试。",
            std::move(result));
    } catch (const std::invalid_argument& error) {
      result->Error("invalid_request", error.what());
    }
    return;
  }

  const auto* path = Read<std::string>(*args, "path");
  if (!path || path->size() > 131072) {
    result->Error("invalid_request", "需要有效的本地文件绝对路径。");
    return;
  }
  Start(*id,
        [path = *path](const std::atomic_bool& cancelled) {
          return Value(FileDigest(path, cancelled));
        },
        "无法读取文件摘要，请检查文件是否可用。", std::move(result));
}

void EditorialService::Start(std::string id, Work work, std::string failure_message,
                             std::unique_ptr<Result> result) {
  if (worker_.joinable()) worker_.join();
  active_id_ = std::move(id);
  cancelled_ = false;
  auto shared_result = std::shared_ptr<Result>(std::move(result));
  try {
    worker_ = std::thread(
        [this, work = std::move(work), failure_message = std::move(failure_message),
         shared_result]() mutable {
          Value value;
          std::string error;
          try {
            winrt::init_apartment();
            try {
              value = work(cancelled_);
            } catch (...) {
              winrt::uninit_apartment();
              throw;
            }
            winrt::uninit_apartment();
          } catch (const std::invalid_argument& invalid) {
            error = invalid.what();
          } catch (...) {
            error = std::move(failure_message);
          }
          dispatcher_.Post([this, shared_result, value = std::move(value),
                            error = std::move(error)]() {
            active_id_.clear();
            if (cancelled_) {
              shared_result->Error("cancelled", "当前操作已取消。");
            } else if (!error.empty()) {
              shared_result->Error("editorial_failed", error);
            } else {
              shared_result->Success(value);
            }
          });
        });
  } catch (const std::system_error&) {
    active_id_.clear();
    shared_result->Error("editorial_failed", "无法启动整理操作，请稍后重试。");
  }
}

}  // namespace comicnotes_editorial
