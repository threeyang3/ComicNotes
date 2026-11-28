#include "epub_service.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <WebView2.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <winrt/Windows.Data.Json.h>
#include <wrl.h>

#include <algorithm>
#include <filesystem>
#include <map>
#include <string>
#include <vector>

namespace comicnotes_editorial {
namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Channel = flutter::MethodChannel<EncodableValue>;
using Call = flutter::MethodCall<EncodableValue>;
using Reply = flutter::MethodResult<EncodableValue>;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Bytes = std::vector<uint8_t>;
using winrt::Windows::Data::Json::JsonObject;

constexpr auto kReaderPath = L"/reader/index.html";
constexpr auto kNoStore = L"Cache-Control: no-store\r\n";
constexpr size_t kMaxJson = 128 * 1024;
constexpr size_t kMaxResource = 32 * 1024 * 1024;

template <typename T>
const T* Key(const EncodableValue* value, const char* key) {
  const auto* map = value ? std::get_if<EncodableMap>(value) : nullptr;
  if (!map) return nullptr;
  const auto item = map->find(EncodableValue(key));
  return item == map->end() ? nullptr : std::get_if<T>(&item->second);
}

LONG Number(const EncodableValue* args, const char* key) {
  const auto* number = Key<int32_t>(args, key);
  return number ? std::clamp<LONG>(*number, -100000, 100000) : 0;
}

bool ValidMimeType(const std::string& mime) {
  if (mime.empty() || mime.size() > 128) return false;
  const auto slash = mime.find('/');
  if (slash == 0 || slash == std::string::npos || slash + 1 == mime.size()) {
    return false;
  }
  constexpr auto valid =
      "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.+_-";
  return mime.find_first_not_of(valid) == slash &&
         mime.find_first_not_of(valid, slash + 1) == std::string::npos;
}

struct CoString {
  LPWSTR data = nullptr;
  ~CoString() { CoTaskMemFree(data); }
  std::wstring_view view() const { return data ? data : L""; }
};

std::wstring WebViewProfile() {
  wchar_t isolated_root[32768]{};
  const auto length =
      GetEnvironmentVariableW(L"MANJIAN_WINDOWS_TEST_ROOT", isolated_root,
                              ARRAYSIZE(isolated_root));
  if (length && length < ARRAYSIZE(isolated_root)) {
    const std::filesystem::path isolated(isolated_root);
    if (isolated.is_absolute()) return (isolated / L"WebView2").wstring();
  }

  CoString folder;
  winrt::check_hresult(SHGetKnownFolderPath(
      FOLDERID_LocalAppData, KF_FLAG_DEFAULT, nullptr, &folder.data));
  return (std::filesystem::path(folder.data) / L"Manjian" / L"WebView2")
      .wstring();
}

class Session : public std::enable_shared_from_this<Session> {
 public:
  Session(flutter::BinaryMessenger* messenger,
          FlutterDesktopMessengerRef native_messenger, HWND host,
          std::string session)
      : native_messenger_(native_messenger),
        channel_(messenger, "comicnotes/epub-view/" + session,
                 &flutter::StandardMethodCodec::GetInstance()),
        parent_(host),
        session_(std::move(session)),
        origin_(std::wstring(L"https://") + winrt::to_hstring(session_).c_str() +
                std::wstring(L".manjian-epub.invalid")),
        reader_url_(origin_ + kReaderPath) {}

  void Listen() {
    channel_.SetMethodCallHandler(
        [self = weak_from_this()](const Call& call,
                                 std::unique_ptr<Reply> reply) {
          if (const auto session = self.lock()) {
            session->Handle(call, std::move(reply));
          }
        });
  }

  ~Session() {
    if (FlutterDesktopMessengerIsAvailable(native_messenger_)) {
      channel_.SetMethodCallHandler(nullptr);
    }
    for (const auto& [key, pending] : pending_) {
      Respond(pending, 404, L"Not Found", nullptr);
    }
    // Close disconnects browser callbacks before destroying its parent HWND.
    if (controller_) controller_->Close();
    if (surface_) DestroyWindow(surface_);
  }

 private:
  struct ResourceRequest {
    ComPtr<ICoreWebView2WebResourceRequestedEventArgs> args;
    ComPtr<ICoreWebView2Deferral> deferral;
    bool book;
  };

  void Handle(const Call& call, std::unique_ptr<Reply> reply) {
    const auto& method = call.method_name();
    const auto* args = call.arguments();
    if (method == "start") {
      const auto* configuration = args ? std::get_if<std::string>(args) : nullptr;
      if (started_ || !configuration || configuration->size() > kMaxJson) {
        reply->Error("epub_session", "EPUB 阅读器已关闭或会话无效。");
        return;
      }
      try {
        auto json = JsonObject::Parse(winrt::to_hstring(*configuration));
        json.SetNamedValue(L"origin",
                           winrt::Windows::Data::Json::JsonValue::CreateStringValue(origin_));
        config_ = json.Stringify().c_str();
        Start();
        reply->Success();
      } catch (...) {
        reply->Error("epub_webview",
                     "EPUB 阅读组件无法启动，请确认已安装 Microsoft Edge WebView2 运行时。");
      }
      return;
    }
    if (method == "bounds") {
      bounds_ = RECT{Number(args, "left"), Number(args, "top"),
                     Number(args, "right"), Number(args, "bottom")};
      const auto* visible = Key<bool>(args, "visible");
      visible_ = visible != nullptr && *visible;
      ApplyBounds();
      reply->Success();
      return;
    }
    if (method == "command") {
      const auto* json = args ? std::get_if<std::string>(args) : nullptr;
      if (!view_ || !json || json->size() > kMaxJson) {
        reply->Error("epub_not_ready", "EPUB 阅读器还未准备好。");
        return;
      }
      Command(*json, std::move(reply));
      return;
    }
    reply->NotImplemented();
  }

  void Start() {
    if (!parent_ || !IsWindow(parent_)) {
      throw winrt::hresult_error(E_HANDLE);
    }
    started_ = true;
    surface_ = CreateWindowExW(0, L"STATIC", nullptr,
                              WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN |
                                  WS_CLIPSIBLINGS,
                              0, 0, 1, 1, parent_, nullptr,
                              GetModuleHandleW(nullptr), nullptr);
    if (!surface_) throw winrt::hresult_error(E_HANDLE);
    ClipSurface(false);
    const auto profile = WebViewProfile();
    winrt::check_hresult(CreateCoreWebView2EnvironmentWithOptions(
        nullptr, profile.c_str(), nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [self = weak_from_this()](HRESULT hr, ICoreWebView2Environment* env)
                -> HRESULT {
              if (const auto session = self.lock()) {
                session->CreateController(hr, env);
              }
              return S_OK;
            }).Get()));
  }

  void CreateController(HRESULT hr, ICoreWebView2Environment* environment) {
    if (FAILED(hr) || !environment || !IsWindow(surface_)) {
      Fail(L"无法启动 EPUB 阅读组件，请检查 Microsoft Edge WebView2 运行时。");
      return;
    }
    environment_ = environment;
    hr = environment_->CreateCoreWebView2Controller(
        surface_, Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                     [self = weak_from_this()](HRESULT result,
                                              ICoreWebView2Controller* controller)
                         -> HRESULT {
                       if (const auto session = self.lock()) {
                         session->Configure(result, controller);
                       } else if (controller) {
                         controller->Close();
                       }
                       return S_OK;
                     }).Get());
    if (FAILED(hr)) Fail(L"无法建立 EPUB 阅读页面，请重新打开。");
  }

  void Configure(HRESULT hr, ICoreWebView2Controller* controller) {
    try {
      winrt::check_hresult(hr);
      if (!controller) throw winrt::hresult_error(E_POINTER);
      controller_ = controller;
      controller_->put_IsVisible(TRUE);
      ApplyBounds();
      winrt::check_hresult(controller_->get_CoreWebView2(&view_));
      ComPtr<ICoreWebView2Settings> settings;
      winrt::check_hresult(view_->get_Settings(&settings));
      settings->put_AreDevToolsEnabled(FALSE);
      settings->put_AreHostObjectsAllowed(FALSE);
      settings->put_AreDefaultScriptDialogsEnabled(FALSE);
      settings->put_IsStatusBarEnabled(FALSE);
      settings->put_IsZoomControlEnabled(FALSE);
      ComPtr<ICoreWebView2Settings3> shortcuts;
      if (SUCCEEDED(settings.As(&shortcuts))) {
        shortcuts->put_AreBrowserAcceleratorKeysEnabled(FALSE);
      }
      InstallNavigationPolicy();
      InstallResourcePolicy();
      InstallSelectionMenu();
      InstallBridge();
      winrt::check_hresult(view_->Navigate(reader_url_.c_str()));
    } catch (...) {
      if (controller_) controller_->Close();
      controller_.Reset();
      view_.Reset();
      Fail(L"无法配置安全的 EPUB 阅读页面。请更新 Microsoft Edge WebView2 运行时。");
    }
  }

  void InstallNavigationPolicy() {
    EventRegistrationToken event;
    winrt::check_hresult(view_->add_NavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [self = weak_from_this()](ICoreWebView2*,
                                      ICoreWebView2NavigationStartingEventArgs* args)
                -> HRESULT {
              const auto session = self.lock();
              CoString url;
              args->get_Uri(&url.data);
              if (!session || url.view() != session->reader_url_) {
                args->put_Cancel(TRUE);
              }
              return S_OK;
            }).Get(), &event));
    winrt::check_hresult(view_->add_FrameNavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [self = weak_from_this()](ICoreWebView2*,
                                      ICoreWebView2NavigationStartingEventArgs* args)
                -> HRESULT {
              const auto session = self.lock();
              CoString url;
              args->get_Uri(&url.data);
              if (!session || !session->AllowedFrame(url.view())) {
                args->put_Cancel(TRUE);
              }
              return S_OK;
            }).Get(), &event));
    winrt::check_hresult(view_->add_NewWindowRequested(
        Callback<ICoreWebView2NewWindowRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args)
                -> HRESULT { return args->put_Handled(TRUE); }).Get(), &event));
    winrt::check_hresult(view_->add_PermissionRequested(
        Callback<ICoreWebView2PermissionRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args)
                -> HRESULT {
              return args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
            }).Get(), &event));
    ComPtr<ICoreWebView2_4> downloads;
    winrt::check_hresult(view_.As(&downloads));
    winrt::check_hresult(downloads->add_DownloadStarting(
        Callback<ICoreWebView2DownloadStartingEventHandler>(
            [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args)
                -> HRESULT {
              args->put_Handled(TRUE);
              return args->put_Cancel(TRUE);
            }).Get(), &event));
    winrt::check_hresult(view_->add_NavigationCompleted(
        Callback<ICoreWebView2NavigationCompletedEventHandler>(
            [self = weak_from_this()](ICoreWebView2*,
                                      ICoreWebView2NavigationCompletedEventArgs* args)
                -> HRESULT {
              BOOL ok = FALSE;
              args->get_IsSuccess(&ok);
              COREWEBVIEW2_WEB_ERROR_STATUS status{};
              args->get_WebErrorStatus(&status);
              const auto session = self.lock();
              if (session && !ok &&
                  status != COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
                session->Fail(L"EPUB 页面加载失败，请重试。");
              }
              return S_OK;
            }).Get(), &event));
    winrt::check_hresult(view_->add_ProcessFailed(
        Callback<ICoreWebView2ProcessFailedEventHandler>(
            [self = weak_from_this()](ICoreWebView2*,
                                      ICoreWebView2ProcessFailedEventArgs*)
                -> HRESULT {
              if (const auto session = self.lock()) {
                session->Fail(L"阅读组件已停止。请退出后重新打开，已保存的进度仍可使用。");
              }
              return S_OK;
            }).Get(), &event));
  }

  bool AllowedFrame(std::wstring_view uri) const {
    return uri == L"about:blank" || uri == L"about:srcdoc" ||
           uri.starts_with(L"blob:" + origin_ + L"/");
  }

  void InstallSelectionMenu() {
    ComPtr<ICoreWebView2_11> menus;
    winrt::check_hresult(view_.As(&menus));
    EventRegistrationToken event;
    winrt::check_hresult(menus->add_ContextMenuRequested(
        Callback<ICoreWebView2ContextMenuRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2ContextMenuRequestedEventArgs* args)
                -> HRESULT {
              ComPtr<ICoreWebView2ContextMenuTarget> target;
              ComPtr<ICoreWebView2ContextMenuItemCollection> items;
              BOOL selected = FALSE;
              UINT32 count = 0;
              if (FAILED(args->get_ContextMenuTarget(&target)) || !target ||
                  FAILED(target->get_HasSelection(&selected)) || !selected ||
                  FAILED(args->get_MenuItems(&items)) || !items ||
                  FAILED(items->get_Count(&count))) {
                return args->put_Handled(TRUE);
              }
              // Preserve WebView2's native, localized Copy command for the
              // selected text. The reader owns the rest of the context menu.
              bool copy = false;
              for (UINT32 index = count; index > 0; --index) {
                ComPtr<ICoreWebView2ContextMenuItem> item;
                CoString name;
                if (FAILED(items->GetValueAtIndex(index - 1, &item)) || !item ||
                    FAILED(item->get_Name(&name.data))) {
                  return args->put_Handled(TRUE);
                }
                if (name.view() == L"copy") {
                  copy = true;
                } else if (FAILED(items->RemoveValueAtIndex(index - 1))) {
                  return args->put_Handled(TRUE);
                }
              }
              return copy ? S_OK : args->put_Handled(TRUE);
            }).Get(), &event));
  }

  void InstallResourcePolicy() {
    ComPtr<ICoreWebView2_22> requests;
    winrt::check_hresult(view_.As(&requests));
    winrt::check_hresult(requests->AddWebResourceRequestedFilterWithRequestSourceKinds(
        L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL,
        COREWEBVIEW2_WEB_RESOURCE_REQUEST_SOURCE_KINDS_ALL));
    EventRegistrationToken event;
    winrt::check_hresult(view_->add_WebResourceRequested(
        Callback<ICoreWebView2WebResourceRequestedEventHandler>(
            [self = weak_from_this()](ICoreWebView2*,
                                      ICoreWebView2WebResourceRequestedEventArgs* args)
                -> HRESULT {
              if (const auto session = self.lock()) session->Request(args);
              return S_OK;
            }).Get(), &event));
  }

  void Request(ICoreWebView2WebResourceRequestedEventArgs* args) {
    ComPtr<ICoreWebView2WebResourceRequest> request;
    CoString url, method;
    if (FAILED(args->get_Request(&request)) || !request ||
        FAILED(request->get_Uri(&url.data)) ||
        FAILED(request->get_Method(&method.data))) {
      Respond(ResourceRequest{args, nullptr, false}, 403, L"Forbidden", nullptr);
      return;
    }
    const auto uri = url.view();
    if (!uri.starts_with(origin_ + L"/") || method.view() != L"GET" ||
        uri.length() > 16384 || uri.find_first_of(L"?#") != std::wstring_view::npos) {
      Respond(ResourceRequest{args, nullptr, false}, 403, L"Forbidden", nullptr);
      return;
    }
    const auto path = uri.substr(origin_.size());
    const bool book = path.starts_with(L"/book/");
    if (!book && !path.starts_with(L"/reader/")) {
      Respond(ResourceRequest{args, nullptr, false}, 403, L"Forbidden", nullptr);
      return;
    }
    const ResourceRequest pending{args, nullptr, book};
    if (pending_.size() >= 64) {
      Respond(pending, 503, L"Service Unavailable", nullptr);
      return;
    }
    auto deferred = pending;
    if (FAILED(args->GetDeferral(&deferred.deferral))) {
      Respond(pending, 503, L"Service Unavailable", nullptr);
      return;
    }
    const auto key = ++next_request_;
    pending_.emplace(key, deferred);
    const auto self = weak_from_this();
    channel_.InvokeMethod(
        "readResource",
        std::make_unique<EncodableValue>(EncodableMap{
            {EncodableValue("url"), EncodableValue(
                "manjian-epub://" + session_ +
                winrt::to_string(winrt::hstring(path)))},
        }),
        std::make_unique<flutter::MethodResultFunctions<>>(
            [self, key](const EncodableValue* value) {
              if (const auto session = self.lock()) session->Answer(key, value);
            },
            [self, key](const auto&, const auto&, const auto*) {
              if (const auto session = self.lock()) session->Answer(key, nullptr);
            },
            [self, key] {
              if (const auto session = self.lock()) session->Answer(key, nullptr);
            }));
  }

  void Answer(uint64_t key, const EncodableValue* value) {
    const auto found = pending_.find(key);
    if (found == pending_.end()) return;
    const auto pending = found->second;
    pending_.erase(found);
    const auto* content = Key<Bytes>(value, "bytes");
    const auto* mime = Key<std::string>(value, "mimeType");
    if (content && content->size() <= kMaxResource && mime && ValidMimeType(*mime)) {
      Respond(pending, 200, L"OK", content, winrt::to_hstring(*mime).c_str());
    } else {
      Respond(pending, 404, L"Not Found", nullptr);
    }
  }

  void Respond(const ResourceRequest& pending, int status, const wchar_t* label,
               const Bytes* content, std::wstring mime = L"text/plain") const {
    ComPtr<IStream> stream;
    stream.Attach(content
                      ? SHCreateMemStream(content->data(),
                                          static_cast<UINT>(content->size()))
                      : SHCreateMemStream(nullptr, 0));
    std::wstring headers(kNoStore);
    headers += L"X-Content-Type-Options: nosniff\r\n"
               L"X-DNS-Prefetch-Control: off\r\nContent-Type: " + mime + L"\r\n";
    if (pending.book) {
      headers += L"Content-Security-Policy: default-src 'none'; style-src 'self' 'unsafe-inline'; "
                 L"img-src 'self' data: blob:; font-src 'self' data:; base-uri 'none'; form-action 'none'\r\n";
    }
    ComPtr<ICoreWebView2WebResourceResponse> response;
    if (environment_ &&
        SUCCEEDED(environment_->CreateWebResourceResponse(
            stream.Get(), status, label, headers.c_str(), &response))) {
      pending.args->put_Response(response.Get());
    }
    if (pending.deferral) pending.deferral->Complete();
  }

  void InstallBridge() {
    EventRegistrationToken event;
    winrt::check_hresult(view_->add_WebMessageReceived(
        Callback<ICoreWebView2WebMessageReceivedEventHandler>(
            [self = weak_from_this()](ICoreWebView2*,
                                      ICoreWebView2WebMessageReceivedEventArgs* args)
                -> HRESULT {
              if (const auto session = self.lock()) session->Receive(args);
              return S_OK;
            }).Get(), &event));
  }

  void Receive(ICoreWebView2WebMessageReceivedEventArgs* args) {
    CoString source, message;
    if (FAILED(args->get_Source(&source.data)) || source.view() != reader_url_ ||
        FAILED(args->get_WebMessageAsJson(&message.data)) ||
        message.view().empty() || message.view().size() > kMaxJson) {
      return;
    }
    try {
      const auto data = JsonObject::Parse(winrt::hstring(message.view()));
      if (data.GetNamedString(L"kind") == L"boot") {
        if (config_.empty()) return;
        const auto command = L"window.ManjianEpub.open(" + config_ +
                             L").catch(() => window.chrome.webview.postMessage({kind:'error'}));";
        config_.clear();
        if (FAILED(view_->ExecuteScript(command.c_str(), nullptr))) {
          Fail(L"EPUB 排版未能启动，请重试。");
        }
        return;
      }
      channel_.InvokeMethod(
          "jsonEvent", std::make_unique<EncodableValue>(
                           winrt::to_string(winrt::hstring(message.view()))));
    } catch (...) {
      // Malformed browser messages cannot become Flutter reader events.
    }
  }

  void Command(const std::string& json, std::unique_ptr<Reply> reply) {
    try {
      const auto data = JsonObject::Parse(winrt::to_hstring(json));
      const auto name = data.GetNamedString(L"name");
      if (name != L"next" && name != L"previous" && name != L"display" &&
          name != L"settings" && name != L"highlight" &&
          name != L"removeHighlight" && name != L"clearHighlights" &&
          name != L"clearSelection" && name != L"location") {
        reply->Error("epub_command", "未知的 EPUB 阅读操作。");
        return;
      }
      const auto canonical = data.Stringify();
      const auto command = std::wstring(L"(() => { const request = ") +
          canonical.c_str() +
          L"; const send = (error, value) => window.chrome.webview.postMessage("
          L"{kind:'commandResult',id:request.id,error,value});"
          L"Promise.resolve().then(() => window.ManjianEpub.command("
          L"request.name, request.arguments || {}))"
          L".then(value => send(false,value), () => send(true,null)); })();";
      winrt::check_hresult(view_->ExecuteScript(command.c_str(), nullptr));
      reply->Success();
    } catch (...) {
      reply->Error("epub_command_failed", "EPUB 阅读操作未完成，请重试。");
    }
  }

  void Fail(std::wstring_view message) {
    visible_ = false;
    ApplyBounds();
    channel_.InvokeMethod(
        "error", std::make_unique<EncodableValue>(
                     winrt::to_string(winrt::hstring(message))));
  }

  void ApplyBounds() {
    if (!surface_) return;
    const LONG width = bounds_.right - bounds_.left;
    const LONG height = bounds_.bottom - bounds_.top;
    if (width > 0 && height > 0) {
      SetWindowPos(surface_, HWND_TOP, bounds_.left, bounds_.top, width, height,
                   SWP_NOACTIVATE);
      if (controller_) controller_->put_Bounds({0, 0, width, height});
    }
    ClipSurface(visible_ && width > 0 && height > 0);
  }

  void ClipSurface(bool visible) {
    if (visible == surface_visible_) return;
    // Keep the WebView's viewport active behind Flutter overlays. EPUB.js
    // waits for animation frames even when a Flutter chapter panel is open.
    HRGN region = visible ? nullptr : CreateRectRgn(0, 0, 0, 0);
    if (!visible && !region) return;
    if (SetWindowRgn(surface_, region, TRUE)) {
      surface_visible_ = visible;
      if (!visible) {
        GUITHREADINFO input{};
        input.cbSize = sizeof(input);
        if (GetGUIThreadInfo(0, &input) && input.hwndFocus &&
            (input.hwndFocus == surface_ || IsChild(surface_, input.hwndFocus))) {
          SetFocus(parent_);
        }
      }
    } else if (region) {
      DeleteObject(region);
    }
  }

  FlutterDesktopMessengerRef native_messenger_;
  Channel channel_;
  HWND parent_;
  HWND surface_ = nullptr;
  std::string session_;
  std::wstring origin_;
  std::wstring reader_url_;
  std::wstring config_;
  ComPtr<ICoreWebView2Environment> environment_;
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2> view_;
  RECT bounds_{};
  bool started_ = false;
  bool visible_ = false;
  bool surface_visible_ = true;
  uint64_t next_request_ = 0;
  std::map<uint64_t, ResourceRequest> pending_;
};

}  // namespace

struct EpubService::State {
  State(flutter::PluginRegistrarWindows* registrar,
        FlutterDesktopMessengerRef native_messenger)
      : messenger(registrar->messenger()),
        native_messenger(native_messenger),
        parent(registrar->GetView() ? registrar->GetView()->GetNativeWindow()
                                    : nullptr),
        channel(messenger, "comicnotes/epub-surface",
                &flutter::StandardMethodCodec::GetInstance()) {
    channel.SetMethodCallHandler([this](const Call& call,
                                        std::unique_ptr<Reply> reply) {
      Handle(call, std::move(reply));
    });
  }

  ~State() {
    if (FlutterDesktopMessengerIsAvailable(native_messenger)) {
      channel.SetMethodCallHandler(nullptr);
    }
  }

  void Handle(const Call& call, std::unique_ptr<Reply> reply) {
    const auto* value = call.arguments();
    const auto* session = value ? std::get_if<std::string>(value) : nullptr;
    if (!session || session->size() != 32 ||
        session->find_first_not_of("0123456789abcdef") != std::string::npos) {
      reply->Error("epub_session", "EPUB 会话无效。");
      return;
    }
    if (call.method_name() == "create") {
      if (sessions.size() >= 8 || sessions.contains(*session)) {
        reply->Error("epub_session", "请关闭已打开的 EPUB 后重试。");
        return;
      }
      auto opened =
          std::make_shared<Session>(messenger, native_messenger, parent, *session);
      opened->Listen();
      sessions.emplace(*session, std::move(opened));
      reply->Success();
      return;
    }
    if (call.method_name() == "dispose") {
      sessions.erase(*session);
      reply->Success();
      return;
    }
    reply->NotImplemented();
  }

  flutter::BinaryMessenger* messenger;
  FlutterDesktopMessengerRef native_messenger;
  HWND parent;
  Channel channel;
  std::map<std::string, std::shared_ptr<Session>> sessions;
};

EpubService::EpubService(flutter::PluginRegistrarWindows* registrar,
                         FlutterDesktopMessengerRef native_messenger)
    : state_(std::make_unique<State>(registrar, native_messenger)) {}
EpubService::~EpubService() = default;

}  // namespace comicnotes_editorial
