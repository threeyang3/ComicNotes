#ifndef RUNNER_WINDOWS_STORAGE_H_
#define RUNNER_WINDOWS_STORAGE_H_

#include <windows.h>

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace manjian {

struct CredentialResult {
  const char* error = nullptr;
  bool found = false;
  std::string value;
};

CredentialResult ReadCredential(const std::string& key);
const char* WriteCredential(const std::string& key, const std::string& value);
const char* DeleteCredential(const std::string& key);

bool WriteFileAtomically(const std::filesystem::path& path,
                        const uint8_t* bytes, DWORD size);

}  // namespace manjian

#endif  // RUNNER_WINDOWS_STORAGE_H_
