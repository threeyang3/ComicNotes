#include "windows_storage.h"

#include <bcrypt.h>
#include <shlobj.h>
#include <wincrypt.h>

#include <array>

#include "windows_launch.h"

namespace manjian {
namespace {

constexpr DWORD kMaxCredentialBytes = 1024 * 1024;
constexpr DWORD kMaxEncryptedBytes = kMaxCredentialBytes + 4096;

struct ProtectedBytes {
  DATA_BLOB blob{};
  ~ProtectedBytes() {
    if (blob.pbData) {
      SecureZeroMemory(blob.pbData, blob.cbData);
      LocalFree(blob.pbData);
    }
  }
};

DATA_BLOB AsBlob(const std::string& bytes) {
  return {static_cast<DWORD>(bytes.size()),
          reinterpret_cast<BYTE*>(const_cast<char*>(bytes.data()))};
}

bool ValidKey(const std::string& key) {
  constexpr auto prefix = "comicnotes/";
  return key.size() > 11 && key.size() <= 4096 &&
         key.compare(0, 11, prefix) == 0 &&
         key.find('\0') == std::string::npos;
}

std::filesystem::path CredentialPath(const std::string& key) {
  auto directory = TestRoot();
  if (directory.empty()) {
    PWSTR local_app_data = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_DEFAULT,
                                    nullptr, &local_app_data))) {
      return {};
    }
    directory = local_app_data;
    CoTaskMemFree(local_app_data);
    directory /= L"Manjian";
  }
  directory /= L"Credentials";

  BCRYPT_ALG_HANDLE algorithm = nullptr;
  if (!BCRYPT_SUCCESS(BCryptOpenAlgorithmProvider(
          &algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0))) {
    return {};
  }
  std::array<UCHAR, 32> hash{};
  DATA_BLOB input = AsBlob(key);
  const NTSTATUS status = BCryptHash(algorithm, nullptr, 0, input.pbData,
                                    input.cbData, hash.data(),
                                    static_cast<ULONG>(hash.size()));
  BCryptCloseAlgorithmProvider(algorithm, 0);
  if (!BCRYPT_SUCCESS(status)) {
    return {};
  }

  constexpr wchar_t hex[] = L"0123456789abcdef";
  std::wstring name;
  for (const UCHAR byte : hash) {
    name.push_back(hex[byte >> 4]);
    name.push_back(hex[byte & 15]);
  }
  return directory / (name + L".credential");
}

bool IsMissing(DWORD error) {
  return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND;
}

const char* ReadError(DWORD error) {
  switch (error) {
    case ERROR_ACCESS_DENIED:
      return "denied";
    case ERROR_SHARING_VIOLATION:
    case ERROR_LOCK_VIOLATION:
      return "locked";
    default:
      return "unavailable";
  }
}

}  // namespace

CredentialResult ReadCredential(const std::string& key) {
  if (!ValidKey(key)) {
    return {"denied", false, {}};
  }
  const auto file = CredentialPath(key);
  if (file.empty()) {
    return {"unavailable", false, {}};
  }
  const HANDLE handle =
      CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE,
                  nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    const DWORD error = GetLastError();
    return {IsMissing(error) ? nullptr : ReadError(error), false, {}};
  }

  LARGE_INTEGER size{};
  if (!GetFileSizeEx(handle, &size)) {
    const DWORD error = GetLastError();
    CloseHandle(handle);
    return {ReadError(error), false, {}};
  }
  if (size.QuadPart <= 0 || size.QuadPart > kMaxEncryptedBytes) {
    CloseHandle(handle);
    return {"corrupt", false, {}};
  }
  std::vector<uint8_t> ciphertext(static_cast<size_t>(size.QuadPart));
  DWORD bytes_read = 0;
  const DWORD expected = static_cast<DWORD>(ciphertext.size());
  const BOOL success = ReadFile(handle, ciphertext.data(), expected, &bytes_read,
                                nullptr);
  CloseHandle(handle);
  if (!success || bytes_read != expected) {
    return {"unavailable", false, {}};
  }

  DATA_BLOB encrypted{expected, ciphertext.data()};
  DATA_BLOB entropy = AsBlob(key);
  ProtectedBytes plaintext;
  if (!CryptUnprotectData(&encrypted, nullptr, &entropy, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &plaintext.blob) ||
      plaintext.blob.cbData == 0 || plaintext.blob.cbData > kMaxCredentialBytes) {
    return {"corrupt", false, {}};
  }
  return {nullptr, true,
          std::string(reinterpret_cast<const char*>(plaintext.blob.pbData),
                      plaintext.blob.cbData)};
}

const char* WriteCredential(const std::string& key, const std::string& value) {
  if (!ValidKey(key)) {
    return "denied";
  }
  if (value.empty() || value.size() > kMaxCredentialBytes) {
    return "writeFailed";
  }
  const auto file = CredentialPath(key);
  if (file.empty()) {
    return "unavailable";
  }
  std::error_code directory_error;
  std::filesystem::create_directories(file.parent_path(), directory_error);
  if (directory_error) {
    return "writeFailed";
  }

  DATA_BLOB plaintext = AsBlob(value);
  DATA_BLOB entropy = AsBlob(key);
  ProtectedBytes encrypted;
  if (!CryptProtectData(&plaintext, L"Manjian", &entropy, nullptr, nullptr,
                        CRYPTPROTECT_UI_FORBIDDEN, &encrypted.blob) ||
      !WriteFileAtomically(file, encrypted.blob.pbData,
                           encrypted.blob.cbData)) {
    return "writeFailed";
  }
  return nullptr;
}

const char* DeleteCredential(const std::string& key) {
  if (!ValidKey(key)) {
    return "denied";
  }
  const auto file = CredentialPath(key);
  if (file.empty()) {
    return "unavailable";
  }
  return DeleteFileW(file.c_str()) || IsMissing(GetLastError())
             ? nullptr
             : "deleteFailed";
}

bool WriteFileAtomically(const std::filesystem::path& path,
                        const uint8_t* bytes, DWORD size) {
  GUID guid{};
  wchar_t suffix[40]{};
  if (FAILED(CoCreateGuid(&guid)) ||
      !StringFromGUID2(guid, suffix, ARRAYSIZE(suffix))) {
    return false;
  }
  const auto temporary = path.parent_path() /
                         (std::wstring(L".manjian-") + suffix + L".tmp");
  const HANDLE handle =
      CreateFileW(temporary.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                  FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }

  DWORD written = 0;
  const bool success = WriteFile(handle, bytes, size, &written, nullptr) &&
                       written == size && FlushFileBuffers(handle);
  CloseHandle(handle);
  if (success && MoveFileExW(temporary.c_str(), path.c_str(),
                             MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    return true;
  }
  DeleteFileW(temporary.c_str());
  return false;
}

}  // namespace manjian
