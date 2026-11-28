#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <optional>
#include <memory>
#include <string>

// A class abstraction for a high DPI-aware Win32 Window. Intended to be
// inherited from by classes that wish to specialize with custom
// rendering and input handling
class Win32Window {
 public:

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height)
        : width(width), height(height) {}
  };

  explicit Win32Window(bool show_without_activation);
  virtual ~Win32Window();

  // Creates a scaled window centered in the primary display's working area.
  // The window stays invisible until Show().
  bool Create(const std::wstring& title, const Size& size);

  // Show the current window. Returns true if the window was successfully shown.
  bool Show();

  // Release OS resources associated with window.
  void Destroy();

  // Inserts |content| into the window tree.
  void SetChildContent(HWND content);

  // Returns the backing Window handle to enable clients to set icon and other
  // window properties. Returns nullptr if the window has been destroyed.
  HWND GetHandle();

  // If true, closing this window will quit the application.
  void SetQuitOnClose(bool quit_on_close);

  // Return a RECT representing the bounds of the current client area.
  RECT GetClientArea();

  struct TitlebarColors {
    COLORREF caption;
    COLORREF text;
  };

  void SetDarkTitlebar(std::optional<bool> dark);
  void SetTitlebarColors(TitlebarColors light, TitlebarColors dark);

  struct CaptionMetrics {
    double trailing_inset;
    double height;
  };

  struct LogicalRect {
    double left;
    double top;
    double width;
    double height;
  };

  bool SetIntegratedTitlebar(bool enabled);
  std::optional<CaptionMetrics> IntegratedCaptionMetrics();
  void SetTitlebarDragRegion(std::optional<LogicalRect> region);

 protected:
  // Processes and route salient window messages for mouse handling,
  // size change and DPI. Delegates handling of these to member overloads that
  // inheriting classes can handle.
  virtual LRESULT MessageHandler(HWND window,
                                 UINT const message,
                                 WPARAM const wparam,
                                 LPARAM const lparam) noexcept;

  // Called when CreateAndShow is called, allowing subclass window-related
  // setup. Subclasses should return false if setup fails.
  virtual bool OnCreate();

  // Called when Destroy is called.
  virtual void OnDestroy();

  // Refresh after the overlapped window style changes, for example when going
  // fullscreen and returning to the prior window placement.
  bool RefreshIntegratedFrame();
  void DetachChildContent();
  bool ShowsWithoutActivation() const { return show_without_activation_; }

 private:
  friend class WindowClassRegistrar;

  // OS callback called by message pump. Handles the WM_NCCREATE message which
  // is passed when the non-client area is being created and enables automatic
  // non-client DPI scaling so that the non-client area automatically
  // responds to changes in DPI. All other messages are handled by
  // MessageHandler.
  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;

  // Retrieves a class instance pointer for |window|
  static Win32Window* GetThisFromHandle(HWND const window) noexcept;

  // Update the window frame's theme to match the system theme.
  void UpdateTheme(HWND window);

  bool HasIntegratedTitlebar() const;
  RECT CaptionClip() const;
  LRESULT ClientTitlebarHit(POINT point) const;
  void UpdateChildCaptionClip();
  static LRESULT CALLBACK ChildWindowProc(HWND window, UINT message,
                                          WPARAM wparam, LPARAM lparam,
                                          UINT_PTR subclass_id,
                                          DWORD_PTR reference);

  bool quit_on_close_ = false;
  const bool show_without_activation_;
  std::optional<bool> dark_titlebar_;
  std::optional<TitlebarColors> light_titlebar_colors_;
  std::optional<TitlebarColors> dark_titlebar_colors_;
  bool integrated_titlebar_ = false;
  bool dwm_frame_extended_ = false;
  bool child_subclassed_ = false;
  bool child_caption_clipped_ = false;
  std::optional<LogicalRect> titlebar_drag_region_;

  // window handle for top level window.
  HWND window_handle_ = nullptr;

  // window handle for hosted content.
  HWND child_content_ = nullptr;
};

#endif  // RUNNER_WIN32_WINDOW_H_
