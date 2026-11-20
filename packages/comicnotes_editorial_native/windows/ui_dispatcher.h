#ifndef COMICNOTES_EDITORIAL_UI_DISPATCHER_H_
#define COMICNOTES_EDITORIAL_UI_DISPATCHER_H_

#include <windows.h>

#include <functional>
#include <mutex>
#include <queue>
#include <utility>

namespace comicnotes_editorial {

// Flutter channels belong to the platform thread. Native worker operations
// post their replies here, independently of window focus and Flutter frames.
class UiDispatcher {
 public:
  UiDispatcher() {
    const HINSTANCE app = GetModuleHandleW(nullptr);
    WNDCLASSW window_class{};
    window_class.lpfnWndProc = WindowProc;
    window_class.hInstance = app;
    window_class.lpszClassName = L"ManjianEditorialDispatcher";
    if (!RegisterClassW(&window_class) &&
        GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
      return;
    }
    window_ = CreateWindowExW(0, window_class.lpszClassName, nullptr, 0, 0,
                              0, 0, 0, HWND_MESSAGE, nullptr, app, this);
  }

  ~UiDispatcher() {
    if (window_) DestroyWindow(window_);
  }

  UiDispatcher(const UiDispatcher&) = delete;
  UiDispatcher& operator=(const UiDispatcher&) = delete;

  bool Post(std::function<void()> task) {
    const std::lock_guard lock(mutex_);
    if (!window_) return false;
    if (!PostMessageW(window_, kDispatch, 0, 0)) return false;
    tasks_.push(std::move(task));
    return true;
  }

 private:
  static constexpr UINT kDispatch = WM_APP + 1;

  static LRESULT CALLBACK WindowProc(HWND window, UINT message,
                                     WPARAM wparam, LPARAM lparam) {
    if (message == WM_NCCREATE) {
      const auto* creation = reinterpret_cast<CREATESTRUCTW*>(lparam);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(creation->lpCreateParams));
    } else if (message == kDispatch) {
      auto* self = reinterpret_cast<UiDispatcher*>(
          GetWindowLongPtrW(window, GWLP_USERDATA));
      if (self) self->Dispatch();
      return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  void Dispatch() {
    std::function<void()> task;
    {
      const std::lock_guard lock(mutex_);
      if (tasks_.empty()) return;
      task = std::move(tasks_.front());
      tasks_.pop();
    }
    task();
  }

  HWND window_ = nullptr;
  std::queue<std::function<void()>> tasks_;
  std::mutex mutex_;
};

}  // namespace comicnotes_editorial

#endif
