#include "windows_launch.h"

#include <shellapi.h>

#include <algorithm>
#include <functional>

#include "utils.h"

namespace manjian {
namespace {

bool IsComicPath(const std::wstring& path) {
  const auto extension = std::filesystem::path(path).extension().native();
  return _wcsicmp(extension.c_str(), L".cbz") == 0 ||
         _wcsicmp(extension.c_str(), L".pdf") == 0 ||
         _wcsicmp(extension.c_str(), L".epub") == 0 ||
         _wcsicmp(extension.c_str(), L".mobi") == 0 ||
         _wcsicmp(extension.c_str(), L".json") == 0;
}

std::wstring ExistingComicPath(const std::string& value) {
  const auto wide = WideFromUtf8(value);
  if (wide.empty() || wide.size() >= UNICODE_STRING_MAX_CHARS ||
      wide.front() == L'-') {
    return {};
  }
  const DWORD required = GetFullPathNameW(wide.c_str(), 0, nullptr, nullptr);
  if (!required || required > UNICODE_STRING_MAX_CHARS) {
    return {};
  }
  std::wstring path(required, L'\0');
  const DWORD written =
      GetFullPathNameW(wide.c_str(), required, path.data(), nullptr);
  if (!written || written >= required) {
    return {};
  }
  path.resize(written);
  if (path.compare(0, 4, L"\\\\.\\") == 0 || !IsComicPath(path)) {
    return {};
  }
  const DWORD attributes = GetFileAttributesW(path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_DEVICE)) != 0) {
    return {};
  }
  return path;
}

bool ForwardLaunch(HWND target, const std::vector<std::string>& arguments) {
  std::vector<char> payload;
  for (const auto& argument : arguments) {
    if (payload.size() + argument.size() + 1 > kMaxLaunchMessageBytes) {
      return false;
    }
    payload.insert(payload.end(), argument.begin(), argument.end());
    payload.push_back('\0');
  }
  COPYDATASTRUCT data{kLaunchMessage, static_cast<DWORD>(payload.size()),
                      payload.empty() ? nullptr : payload.data()};
  DWORD_PTR accepted = 0;
  return SendMessageTimeoutW(target, WM_COPYDATA, 0,
                             reinterpret_cast<LPARAM>(&data),
                             SMTO_ABORTIFHUNG | SMTO_BLOCK, 2000, &accepted) &&
         accepted;
}

}  // namespace

std::filesystem::path TestRoot() {
#ifdef _DEBUG
  // Native debug acceptance may isolate production DPAPI data and the window
  // inbox while exercising the same files and app entry points.
  constexpr wchar_t name[] = L"MANJIAN_WINDOWS_TEST_ROOT";
  const DWORD required = GetEnvironmentVariableW(name, nullptr, 0);
  if (required > 1 && required < UNICODE_STRING_MAX_CHARS) {
    std::wstring value(required, L'\0');
    const DWORD written = GetEnvironmentVariableW(name, value.data(), required);
    if (written > 0 && written < required) {
      value.resize(written);
      const std::filesystem::path path(value);
      const DWORD attributes = GetFileAttributesW(value.c_str());
      if (path.is_absolute() && attributes != INVALID_FILE_ATTRIBUTES &&
          (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        return path;
      }
    }
  }
#endif
  return {};
}

const std::wstring& WindowClassName() {
  static const std::wstring name = [] {
    std::wstring value = L"Manjian.ComicNotes.Window";
    const auto test_root = TestRoot();
    if (!test_root.empty()) {
      value += L"." + std::to_wstring(
          std::hash<std::wstring>{}(test_root.native()));
    }
    return value;
  }();
  return name;
}

std::vector<std::string> SelectLaunchArguments(
    const std::vector<std::string>& arguments) {
  std::vector<std::string> selected;
  size_t total_bytes = 0;
  for (const auto& argument : arguments) {
    std::string validated;
    if (IsManjianLink(argument)) {
      validated = argument;
    } else if (const auto path = ExistingComicPath(argument); !path.empty()) {
      validated = Utf8FromUtf16(path.c_str());
    }
    if (validated.empty()) {
      continue;
    }
    total_bytes += validated.size() + 1;
    if (total_bytes > kMaxLaunchMessageBytes) {
      break;
    }
    selected.push_back(std::move(validated));
  }
  return selected;
}

bool IsManjianLink(const std::string& value) {
  constexpr char prefix[] = "manjian://";
  return value.size() > sizeof(prefix) - 1 && value.size() <= 4096 &&
         _strnicmp(value.c_str(), prefix, sizeof(prefix) - 1) == 0 &&
         std::none_of(value.begin(), value.end(), [](unsigned char ch) {
           return ch <= 32 || ch == 127 || ch == '\\';
         });
}

std::wstring WideFromUtf8(const std::string& value) {
  if (value.empty() || value.size() > kMaxLaunchMessageBytes ||
      value.find('\0') != std::string::npos) {
    return {};
  }
  const int bytes = static_cast<int>(value.size());
  const int required =
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), bytes,
                          nullptr, 0);
  if (required <= 0) {
    return {};
  }
  std::wstring wide(required, L'\0');
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), bytes,
                           wide.data(), required)) {
    return {};
  }
  return wide;
}

SingleInstance::SingleInstance()
    : mutex_(CreateMutexW(nullptr, FALSE,
                          (L"Local\\" + WindowClassName()).c_str())) {}

SingleInstance::~SingleInstance() {
  if (mutex_) {
    if (owns_mutex_) {
      ReleaseMutex(mutex_);
    }
    CloseHandle(mutex_);
  }
}

SingleInstance::Action SingleInstance::Enter(
    const std::vector<std::string>& arguments) {
  if (!mutex_) {
    return Action::kUnavailable;
  }
  // A concurrently starting process may own the mutex before its window
  // exists. Retry until it can receive the request or gives up the mutex.
  for (int attempts = 0; attempts < 50; ++attempts) {
    const DWORD wait = WaitForSingleObject(mutex_, 50);
    if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) {
      owns_mutex_ = true;
      return Action::kStart;
    }
    const HWND target = FindWindowW(WindowClassName().c_str(), nullptr);
    if (target) {
      DWORD pid = 0;
      GetWindowThreadProcessId(target, &pid);
      AllowSetForegroundWindow(pid);
      return ForwardLaunch(target, arguments) ? Action::kForwarded
                                               : Action::kUnavailable;
    }
  }
  return Action::kUnavailable;
}

}  // namespace manjian
