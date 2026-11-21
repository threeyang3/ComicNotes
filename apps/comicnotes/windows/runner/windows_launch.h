#ifndef RUNNER_WINDOWS_LAUNCH_H_
#define RUNNER_WINDOWS_LAUNCH_H_

#include <windows.h>

#include <filesystem>
#include <string>
#include <vector>

namespace manjian {

constexpr ULONG_PTR kLaunchMessage = 0x4d4a5731;  // MJW1
constexpr DWORD kMaxLaunchMessageBytes = 128 * 1024;

std::filesystem::path TestRoot();
const std::wstring& WindowClassName();
std::vector<std::string> SelectLaunchArguments(
    const std::vector<std::string>& arguments);
bool IsManjianLink(const std::string& value);
std::wstring WideFromUtf8(const std::string& value);

class SingleInstance {
 public:
  SingleInstance();
  ~SingleInstance();

  enum class Action { kStart, kForwarded, kUnavailable };
  Action Enter(const std::vector<std::string>& arguments);

 private:
  HANDLE mutex_ = nullptr;
  bool owns_mutex_ = false;
};

}  // namespace manjian

#endif  // RUNNER_WINDOWS_LAUNCH_H_
