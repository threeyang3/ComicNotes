#include "win32_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <algorithm>

#include "resource.h"
#include "windows_launch.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

UINT WindowDpi(HWND window) {
  const UINT dpi = FlutterDesktopGetDpiForMonitor(
      MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST));
  return dpi != 0 ? dpi : USER_DEFAULT_SCREEN_DPI;
}

int WindowMetric(int metric, UINT dpi) {
  using MetricsForDpi = int(WINAPI*)(int, UINT);
  static const auto metrics_for_dpi = reinterpret_cast<MetricsForDpi>(
      GetProcAddress(GetModuleHandleW(L"user32.dll"), "GetSystemMetricsForDpi"));
  return metrics_for_dpi ? metrics_for_dpi(metric, dpi)
                         : GetSystemMetrics(metric);
}

int TopResizeBorder(UINT dpi) {
  return WindowMetric(SM_CYSIZEFRAME, dpi) +
         WindowMetric(SM_CXPADDEDBORDER, dpi);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = manjian::WindowClassName().c_str();
    window_class.style = CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return manjian::WindowClassName().c_str();
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(manjian::WindowClassName().c_str(), GetModuleHandle(nullptr));
  class_registered_ = false;
}

Win32Window::Win32Window(bool show_without_activation)
    : show_without_activation_(show_without_activation) {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title, const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();
  const HMONITOR monitor = MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY);
  const double scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
  MONITORINFO monitor_info{sizeof(MONITORINFO)};
  RECT work_area{0, 0, GetSystemMetrics(SM_CXSCREEN),
                 GetSystemMetrics(SM_CYSCREEN)};
  if (GetMonitorInfoW(monitor, &monitor_info)) {
    work_area = monitor_info.rcWork;
  }
  const int work_width = work_area.right - work_area.left;
  const int work_height = work_area.bottom - work_area.top;
  const int width = std::min(Scale(static_cast<int>(size.width), scale), work_width);
  const int height =
      std::min(Scale(static_cast<int>(size.height), scale), work_height);
  const int left = work_area.left + (work_width - width) / 2;
  const int top = work_area.top + (work_height - height) / 2;

  HWND window = CreateWindowW(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      left, top, width, height, nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, show_without_activation_ ? SW_SHOWNOACTIVATE
                                                             : SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  if (message == WM_CLOSE && integrated_titlebar_) {
    SetIntegratedTitlebar(false);
  }
  if (HasIntegratedTitlebar()) {
    LRESULT result = 0;
    const bool dwm_handled =
        (message == WM_NCHITTEST || message == WM_NCPAINT ||
         message == WM_NCACTIVATE || message == WM_NCMOUSEMOVE ||
         message == WM_NCMOUSELEAVE || message == WM_NCLBUTTONDOWN ||
         message == WM_NCLBUTTONUP) &&
        DwmDefWindowProc(hwnd, message, wparam, lparam, &result);
    if (dwm_handled &&
        (message != WM_NCHITTEST || result == HTMINBUTTON ||
         result == HTMAXBUTTON || result == HTCLOSE)) {
      return result;
    }
    if (message == WM_NCCALCSIZE) {
      // DWM draws the buttons in its extended top frame. Keep the standard
      // sides and bottom, and only inset the top to respect maximized bounds.
      auto& rect = wparam != FALSE
                       ? reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                       : *reinterpret_cast<RECT*>(lparam);
      const LONG top = rect.top;
      DefWindowProc(hwnd, message, wparam, lparam);
      rect.top = IsZoomed(hwnd)
                     ? std::min(rect.bottom, top + TopResizeBorder(WindowDpi(hwnd)))
                     : top;
      return 0;
    }
    if (message == WM_NCHITTEST) {
      const POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      POINT client_point = point;
      const RECT client = GetClientArea();
      if (ScreenToClient(hwnd, &client_point) && PtInRect(&client, client_point)) {
        return ClientTitlebarHit(client_point);
      }
      return DefWindowProc(hwnd, message, wparam, lparam);
    }
    if (message == WM_ERASEBKGND) {
      // DWM draws the native buttons on the parent's extended frame. The
      // Flutter child is clipped out just over those buttons.
      const RECT frame = GetClientArea();
      FillRect(reinterpret_cast<HDC>(wparam), &frame,
               static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
      return 1;
    }
  }

  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);
      RefreshIntegratedFrame();
      return 0;
    }
    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = WindowDpi(hwnd);
      info->ptMinTrackSize.x = Scale(360, dpi / 96.0);
      info->ptMinTrackSize.y = Scale(480, dpi / 96.0);
      return 0;
    }

    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
        UpdateChildCaptionClip();
      }
      return 0;
    }

    case WM_ACTIVATE:
      RefreshIntegratedFrame();
      UpdateChildCaptionClip();
      if (child_content_ != nullptr && LOWORD(wparam) != WA_INACTIVE) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_SETTINGCHANGE:
    case WM_THEMECHANGED:
    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(hwnd, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  child_subclassed_ = SetWindowSubclass(
      content, ChildWindowProc, 1, reinterpret_cast<DWORD_PTR>(this)) != FALSE;
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  if (!show_without_activation_) {
    SetFocus(child_content_);
  }
}

void Win32Window::DetachChildContent() {
  if (child_content_) {
    if (child_subclassed_) {
      RemoveWindowSubclass(child_content_, ChildWindowProc, 1);
    }
    if (child_caption_clipped_) {
      SetWindowRgn(child_content_, nullptr, FALSE);
    }
  }
  child_content_ = nullptr;
  child_subclassed_ = false;
  child_caption_clipped_ = false;
}

RECT Win32Window::GetClientArea() {
  RECT frame{};
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::SetDarkTitlebar(std::optional<bool> dark) {
  dark_titlebar_ = dark;
  UpdateTheme(window_handle_);
}

void Win32Window::SetTitlebarColors(TitlebarColors light, TitlebarColors dark) {
  light_titlebar_colors_ = light;
  dark_titlebar_colors_ = dark;
  UpdateTheme(window_handle_);
}

bool Win32Window::SetIntegratedTitlebar(bool enabled) {
  if (enabled == integrated_titlebar_) {
    return true;
  }
  if (!window_handle_) {
    return false;
  }
  if (enabled) {
    BOOL composition = FALSE;
    if (!child_subclassed_ || FAILED(DwmIsCompositionEnabled(&composition)) ||
        !composition) {
      return false;
    }
  }
  integrated_titlebar_ = enabled;
  titlebar_drag_region_.reset();
  if (!RefreshIntegratedFrame() && enabled) {
    integrated_titlebar_ = false;
    return false;
  }
  const bool changed = SetWindowPos(
      window_handle_, nullptr, 0, 0, 0, 0,
      SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
          SWP_NOACTIVATE | SWP_NOOWNERZORDER) != FALSE;
  if (!changed && enabled) {
    integrated_titlebar_ = false;
    RefreshIntegratedFrame();
  }
  UpdateChildCaptionClip();
  return changed;
}

bool Win32Window::HasIntegratedTitlebar() const {
  return integrated_titlebar_ && window_handle_ &&
         (GetWindowLongPtr(window_handle_, GWL_STYLE) & WS_CAPTION) ==
             WS_CAPTION;
}

bool Win32Window::RefreshIntegratedFrame() {
  if (!window_handle_) {
    return false;
  }
  const bool extend_frame = HasIntegratedTitlebar();
  if (!extend_frame && !dwm_frame_extended_) {
    return true;
  }

  const UINT dpi = WindowDpi(window_handle_);
  const MARGINS margins{
      0, 0, extend_frame ? WindowMetric(SM_CYCAPTION, dpi) : 0, 0};
  if (FAILED(DwmExtendFrameIntoClientArea(window_handle_, &margins))) {
    return false;
  }
  dwm_frame_extended_ = extend_frame;
  return true;
}

RECT Win32Window::CaptionClip() const {
  RECT clip{};
  if (!HasIntegratedTitlebar() || IsIconic(window_handle_)) {
    return clip;
  }
  RECT frame{};
  GetClientRect(window_handle_, &frame);
  const UINT dpi = WindowDpi(window_handle_);
  const int extended_height = WindowMetric(SM_CYCAPTION, dpi);
  RECT buttons{};
  if (SUCCEEDED(DwmGetWindowAttribute(window_handle_, DWMWA_CAPTION_BUTTON_BOUNDS,
                                      &buttons, sizeof(buttons))) &&
      buttons.right > buttons.left && buttons.bottom > buttons.top) {
    RECT outer{};
    POINT origin{};
    GetWindowRect(window_handle_, &outer);
    ClientToScreen(window_handle_, &origin);
    OffsetRect(&buttons, outer.left - origin.x, outer.top - origin.y);
  }
  if (buttons.bottom <= 0 || buttons.left >= frame.right ||
      buttons.right <= buttons.left) {
    // DWM does not report valid bounds until the window is visible.
    buttons.left = frame.right - MulDiv(46 * 3, dpi, USER_DEFAULT_SCREEN_DPI);
    buttons.bottom = extended_height;
  }
  return {std::clamp(buttons.left, 0L, frame.right), 0, frame.right,
          std::clamp(buttons.bottom, 0L,
                     std::min(frame.bottom, static_cast<LONG>(extended_height)))};
}

std::optional<Win32Window::CaptionMetrics>
Win32Window::IntegratedCaptionMetrics() {
  if (!HasIntegratedTitlebar()) {
    return std::nullopt;
  }
  const RECT clip = CaptionClip();
  const double scale = WindowDpi(window_handle_) /
                       static_cast<double>(USER_DEFAULT_SCREEN_DPI);
  return CaptionMetrics{(clip.right - clip.left) / scale,
                        (clip.bottom - clip.top) / scale};
}

void Win32Window::SetTitlebarDragRegion(std::optional<LogicalRect> region) {
  titlebar_drag_region_ = HasIntegratedTitlebar() ? region : std::nullopt;
}

LRESULT Win32Window::ClientTitlebarHit(POINT point) const {
  const RECT caption = CaptionClip();
  if (PtInRect(&caption, point)) {
    // Keep the visual DWM button bounds clickable even when DWM defers to the
    // application hit test after maximizing or moving between displays.
    const LONG width = caption.right - caption.left;
    const LONG distance = caption.right - point.x - 1;
    if (distance < width / 3) return HTCLOSE;
    if (distance < width * 2 / 3) return HTMAXBUTTON;
    return HTMINBUTTON;
  }
  const UINT dpi = WindowDpi(window_handle_);
  if (!IsZoomed(window_handle_) && point.y < TopResizeBorder(dpi)) {
    return HTTOP;
  }
  if (!titlebar_drag_region_) {
    return HTCLIENT;
  }
  const auto& region = *titlebar_drag_region_;
  const double scale = dpi / static_cast<double>(USER_DEFAULT_SCREEN_DPI);
  const double x = point.x / scale;
  const double y = point.y / scale;
  return x >= region.left && x < region.left + region.width &&
                 y >= region.top && y < region.top + region.height
             ? HTCAPTION
             : HTCLIENT;
}

void Win32Window::UpdateChildCaptionClip() {
  if (!child_content_) {
    return;
  }
  const RECT caption = CaptionClip();
  if (IsRectEmpty(&caption)) {
    if (child_caption_clipped_) {
      SetWindowRgn(child_content_, nullptr, TRUE);
      child_caption_clipped_ = false;
    }
    return;
  }

  RECT frame{};
  GetClientRect(child_content_, &frame);
  const HRGN content = CreateRectRgnIndirect(&frame);
  const HRGN controls = CreateRectRgnIndirect(&caption);
  if (content && controls &&
      CombineRgn(content, content, controls, RGN_DIFF) != ERROR &&
      SetWindowRgn(child_content_, content, TRUE)) {
    child_caption_clipped_ = true;
  } else if (content) {
    DeleteObject(content);
  }
  if (controls) {
    DeleteObject(controls);
  }
}

LRESULT CALLBACK Win32Window::ChildWindowProc(HWND window, UINT message,
                                             WPARAM wparam, LPARAM lparam,
                                             UINT_PTR subclass_id,
                                             DWORD_PTR reference) {
  auto* owner = reinterpret_cast<Win32Window*>(reference);
  if (message == WM_NCHITTEST && owner->HasIntegratedTitlebar()) {
    POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    if (ScreenToClient(owner->window_handle_, &point) &&
        owner->ClientTitlebarHit(point) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  }
  if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(window, ChildWindowProc, subclass_id);
    owner->child_content_ = nullptr;
    owner->child_subclassed_ = false;
    owner->child_caption_clipped_ = false;
  }
  return DefSubclassProc(window, message, wparam, lparam);
}

void Win32Window::UpdateTheme(HWND window) {
  BOOL enable_dark_mode = FALSE;
  if (dark_titlebar_.has_value()) {
    enable_dark_mode = *dark_titlebar_;
  } else {
    DWORD light_mode = 1;
    DWORD bytes = sizeof(light_mode);
    RegGetValueW(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                 kGetPreferredBrightnessRegValue, RRF_RT_REG_DWORD, nullptr,
                 &light_mode, &bytes);
    enable_dark_mode = light_mode == 0;
  }

  HIGHCONTRASTW contrast{sizeof(contrast)};
  const bool high_contrast =
      SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) &&
      (contrast.dwFlags & HCF_HIGHCONTRASTON);
  if (high_contrast) {
    enable_dark_mode = FALSE;
  }

  if (FAILED(DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                                   &enable_dark_mode,
                                   sizeof(enable_dark_mode)))) {
    // Older Windows 10 builds used attribute 19 for the same option.
    DwmSetWindowAttribute(window, 19, &enable_dark_mode,
                          sizeof(enable_dark_mode));
  }

  // Custom caption colors are supported on Windows 11. Older systems retain
  // the immersive light/dark frame configured above.
  const auto& colors = enable_dark_mode ? dark_titlebar_colors_
                                       : light_titlebar_colors_;
  const bool custom_colors = !high_contrast && colors.has_value();
  const COLORREF caption = custom_colors ? colors->caption : DWMWA_COLOR_DEFAULT;
  const COLORREF text = custom_colors ? colors->text : DWMWA_COLOR_DEFAULT;
  DwmSetWindowAttribute(window, DWMWA_CAPTION_COLOR, &caption, sizeof(caption));
  DwmSetWindowAttribute(window, DWMWA_TEXT_COLOR, &text, sizeof(text));
}
