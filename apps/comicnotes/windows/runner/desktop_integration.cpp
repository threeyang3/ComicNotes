#include "desktop_integration.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <urlmon.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cwctype>
#include <filesystem>
#include <memory>
#include <utility>

#include "flutter_window.h"
#include "windows_images.h"
#include "windows_launch.h"
#include "windows_storage.h"

namespace manjian {
namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using MethodCall = flutter::MethodCall<EncodableValue>;
using Reply = flutter::MethodResult<EncodableValue>;
using Microsoft::WRL::ComPtr;

template <typename T>
const T* Argument(const MethodCall& call, const char* key) {
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (!args) {
    return nullptr;
  }
  const auto found = args->find(EncodableValue(key));
  return found == args->end() ? nullptr : std::get_if<T>(&found->second);
}

std::optional<COLORREF> TitlebarColor(const MethodCall& call, const char* key) {
  const auto* value = Argument<int32_t>(call, key);
  if (!value || *value < 0 || *value > 0xffffff) {
    return std::nullopt;
  }
  return RGB(*value >> 16, *value >> 8, *value);
}

EncodableValue CaptionMetrics(FlutterWindow* window) {
  const auto metrics = window->IntegratedCaptionMetrics();
  if (!metrics || metrics->height == 0 || metrics->trailing_inset == 0) {
    return EncodableValue();
  }
  return EncodableValue(EncodableMap{
      {EncodableValue("trailingInset"), EncodableValue(metrics->trailing_inset)},
      {EncodableValue("topInset"), EncodableValue(0.0)},
      {EncodableValue("height"), EncodableValue(metrics->height)},
  });
}

std::wstring WebProperty(IUri* uri, Uri_PROPERTY property) {
  BSTR buffer = nullptr;
  if (FAILED(uri->GetPropertyBSTR(property, &buffer, 0))) {
    return {};
  }
  std::wstring value(buffer ? buffer : L"", SysStringLen(buffer));
  SysFreeString(buffer);
  return value;
}

bool IsDeviceAuthorizationUrl(IUri* uri) {
  DWORD scheme = 0;
  const auto host = WebProperty(uri, Uri_PROPERTY_HOST);
  const auto path = WebProperty(uri, Uri_PROPERTY_PATH);
  DWORD port = 443;
  uri->GetPort(&port);
  if (FAILED(uri->GetScheme(&scheme)) || scheme != URL_SCHEME_HTTPS ||
      (port != 0 && port != 443) ||
      !WebProperty(uri, Uri_PROPERTY_FRAGMENT).empty()) {
    return false;
  }
  if (host == L"openapi.baidu.com") {
    return (path == L"/device" || path == L"/oauth/2.0/device") &&
           WebProperty(uri, Uri_PROPERTY_QUERY).empty();
  }
  if (host == L"www.microsoft.com" || host == L"microsoft.com") {
    return path == L"/link" || path == L"/devicelogin";
  }
  return host == L"login.microsoftonline.com" &&
         path == L"/common/oauth2/deviceauth";
}

bool OpenWebUrl(HWND window, const std::string& url,
                bool device_authorization = false) {
  const std::wstring wide = WideFromUtf8(url);
  if (wide.empty() ||
      std::any_of(wide.begin(), wide.end(), [](wchar_t ch) {
        return ch < 32 || ch == 127 || ch == L'\\' || std::iswspace(ch);
      })) {
    return false;
  }
  ComPtr<IUri> uri;
  DWORD scheme = 0;
  BOOL has_user_info = FALSE;
  if (FAILED(CreateUri(wide.c_str(), Uri_CREATE_NO_DECODE_EXTRA_INFO, 0,
                       &uri)) ||
      FAILED(uri->GetScheme(&scheme)) ||
      (scheme != URL_SCHEME_HTTP && scheme != URL_SCHEME_HTTPS) ||
      FAILED(uri->HasProperty(Uri_PROPERTY_USER_INFO, &has_user_info)) ||
      has_user_info || WebProperty(uri.Get(), Uri_PROPERTY_HOST).empty() ||
      (device_authorization && !IsDeviceAuthorizationUrl(uri.Get()))) {
    return false;
  }
  const auto normalized = WebProperty(uri.Get(), Uri_PROPERTY_ABSOLUTE_URI);
  if (normalized.empty()) {
    return false;
  }
  return reinterpret_cast<INT_PTR>(ShellExecuteW(
             window, L"open", normalized.c_str(), nullptr, nullptr,
             SW_SHOWNORMAL)) > 32;
}

bool RevealInExplorer(HWND window, const std::string& path) {
  const auto wide = WideFromUtf8(path);
  if (!std::filesystem::path(wide).is_absolute() ||
      wide.compare(0, 4, L"\\\\.\\") == 0) {
    return false;
  }
  const DWORD attributes = GetFileAttributesW(wide.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES) {
    return false;
  }
  if ((attributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return reinterpret_cast<INT_PTR>(ShellExecuteW(
               window, L"explore", wide.c_str(), nullptr, nullptr,
               SW_SHOWNORMAL)) > 32;
  }
  PIDLIST_ABSOLUTE item = nullptr;
  if (FAILED(SHParseDisplayName(wide.c_str(), nullptr, &item, 0, nullptr))) {
    return false;
  }
  const HRESULT opened = SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
  CoTaskMemFree(item);
  return SUCCEEDED(opened);
}

bool RegisterNoteLinks() {
  std::wstring executable(UNICODE_STRING_MAX_CHARS, L'\0');
  const auto capacity = static_cast<DWORD>(executable.size());
  const DWORD written = GetModuleFileNameW(nullptr, executable.data(), capacity);
  if (written == 0 || written == capacity) {
    return false;
  }
  executable.resize(written);
  const std::wstring root = L"Software\\Classes\\manjian";
  auto write = [](const std::wstring& subkey, const wchar_t* name,
                  const std::wstring& data) {
    return RegSetKeyValueW(HKEY_CURRENT_USER, subkey.c_str(), name, REG_SZ,
                           data.c_str(),
                           static_cast<DWORD>((data.size() + 1) *
                                              sizeof(wchar_t))) == ERROR_SUCCESS;
  };

  const std::wstring quoted = L"\"" + executable + L"\"";
  if (!write(root, nullptr, L"URL:Manjian") ||
      !write(root + L"\\DefaultIcon", nullptr, quoted + L",0") ||
      !write(root + L"\\shell\\open\\command", nullptr, quoted + L" \"%1\"") ||
      !write(root, L"URL Protocol", L"")) {
    return false;
  }
  SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  return true;
}

void ReplyCredentialResult(CredentialResult value, Reply& reply) {
  if (value.error) {
    reply.Error(value.error, "Windows credential storage unavailable");
  } else if (value.found) {
    reply.Success(EncodableValue(std::move(value.value)));
  } else {
    reply.Success();
  }
}

void HandleCredential(const MethodCall& call, Reply& reply) {
  const auto& method = call.method_name();
  if (method == "readPersonalConfiguration") {
    ReplyCredentialResult(ReadCredential("comicnotes/personal-baidu-app/v1"),
                          reply);
    return;
  }
  if (method == "authorizeAccountCredentials") {
    const auto* keys = Argument<EncodableList>(call, "keys");
    if (!keys) {
      reply.Error("denied");
      return;
    }
    for (const auto& key : *keys) {
      const auto* reference = std::get_if<std::string>(&key);
      if (!reference) {
        reply.Error("denied");
        return;
      }
      if (const auto record = ReadCredential(*reference); record.error) {
        reply.Error(record.error, "Windows credential storage unavailable");
        return;
      }
    }
    reply.Success();
    return;
  }
  if (method != "read" && method != "write" && method != "delete") {
    reply.NotImplemented();
    return;
  }
  const auto* key = Argument<std::string>(call, "key");
  if (!key) {
    reply.Error("denied");
    return;
  }
  if (method == "read") {
    ReplyCredentialResult(ReadCredential(*key), reply);
    return;
  }
  const char* error = nullptr;
  if (method == "delete") {
    error = DeleteCredential(*key);
  } else if (const auto* value = Argument<std::string>(call, "value")) {
    error = WriteCredential(*key, *value);
  } else {
    error = "writeFailed";
  }
  if (error) {
    reply.Error(error, "Windows credential storage unavailable");
  } else {
    reply.Success();
  }
}

}  // namespace

DesktopIntegration::DesktopIntegration(FlutterWindow* window,
                                       flutter::BinaryMessenger* messenger)
    : window_(window),
      platform_(messenger, "comicnotes/platform",
                &flutter::StandardMethodCodec::GetInstance()),
      files_(messenger, "comicnotes/file-access",
             &flutter::StandardMethodCodec::GetInstance()),
      links_(messenger, "comicnotes/source-links",
             &flutter::StandardMethodCodec::GetInstance()),
      clipboard_(messenger, "comicnotes/image-clipboard",
                 &flutter::StandardMethodCodec::GetInstance()),
      reader_share_(messenger, "comicnotes/reader-share",
                    &flutter::StandardMethodCodec::GetInstance()),
      reader_window_(messenger, "comicnotes/reader-window",
                     &flutter::StandardMethodCodec::GetInstance()),
      appearance_(messenger, "comicnotes/appearance",
                  &flutter::StandardMethodCodec::GetInstance()),
      locale_(messenger, "comicnotes/locale",
              &flutter::StandardMethodCodec::GetInstance()),
      window_chrome_(messenger, "comicnotes/window-chrome",
                     &flutter::StandardMethodCodec::GetInstance()),
      privacy_window_(messenger, "comicnotes/privacy-window",
                      &flutter::StandardMethodCodec::GetInstance()) {
  platform_.SetMethodCallHandler([this](const auto& call, auto reply) {
    const auto& method = call.method_name();
    if (method == "usesCompactWindowToolbar") {
      reply->Success(EncodableValue(false));
    } else if (method == "showLibraryWindow") {
      window_->Activate();
      reply->Success();
    } else if (method == "registerNoteLinks") {
      reply->Success(EncodableValue(RegisterNoteLinks()));
    } else if (method == "revealInExplorer") {
      const auto* path = Argument<std::string>(call, "path");
      reply->Success(EncodableValue(
          path && RevealInExplorer(window_->GetHandle(), *path)));
    } else if (method == "openSeriesWebLink" || method == "openMetadataLink" ||
               method == "openAuthorization") {
      const auto* url = Argument<std::string>(call, "url");
      reply->Success(EncodableValue(
          url && OpenWebUrl(window_->GetHandle(), *url,
                            method == "openAuthorization")));
    } else if (method == "openBangumiTokenPage") {
      reply->Success(EncodableValue(OpenWebUrl(
          window_->GetHandle(), "https://next.bgm.tv/demo/access-token")));
    } else if (method == "openQQMail") {
      reply->Success(EncodableValue(
          OpenWebUrl(window_->GetHandle(), "https://mail.qq.com/")));
    } else {
      HandleCredential(call, *reply);
    }
  });
  files_.SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() == "ready") {
      files_ready_ = true;
      reply->Success(EncodableValue(
          std::exchange(pending_files_, EncodableList{})));
    } else if (call.method_name() == "pause") {
      files_ready_ = false;
      reply->Success();
    } else {
      // Flutter's file_selector plugin provides the regular pickers.
      reply->NotImplemented();
    }
  });
  links_.SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() == "ready") {
      links_ready_ = true;
      if (auto link = std::exchange(pending_link_, std::nullopt)) {
        reply->Success(EncodableValue(std::move(*link)));
      } else {
        reply->Success();
      }
    } else if (call.method_name() == "pause") {
      links_ready_ = false;
      reply->Success();
    } else {
      reply->NotImplemented();
    }
  });
  clipboard_.SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() != "writeImage") {
      reply->NotImplemented();
      return;
    }
    const auto* png = Argument<std::vector<uint8_t>>(call, "png");
    if (!png || !IsPng(*png)) {
      reply->Error("invalid_image",
                   japanese_ ? "マンガ画像をデコードできないか、サイズの上限を超えています。"
                             : "漫画图片无法解码或超过大小限制。");
    } else if (!CopyPngToClipboard(window_->GetHandle(), *png)) {
      reply->Error("clipboard_failed",
                   japanese_ ? "画像をコピーできませんでした。やり直してください。"
                             : "无法复制图片，请重试。");
    } else {
      reply->Success();
    }
  });
  reader_share_.SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() != "exportPageImage") {
      reply->NotImplemented();
      return;
    }
    const auto* png = Argument<std::vector<uint8_t>>(call, "png");
    const auto* name = Argument<std::string>(call, "filename");
    if (!png || !IsPng(*png)) {
      reply->Error("invalid_image",
                   japanese_ ? "マンガ画像をデコードできないか、サイズの上限を超えています。"
                             : "漫画图片无法解码或超过大小限制。");
      return;
    }
    const auto outcome = ExportPng(window_->GetHandle(), *png,
                                  name ? WideFromUtf8(*name) : std::wstring{});
    if (outcome == ExportImageResult::kFailed) {
      reply->Error("export_failed",
                   japanese_ ? "画像を保存できませんでした。保存先を確認してやり直してください。"
                             : "无法保存图片，请检查选定位置后重试。");
    } else {
      reply->Success(EncodableValue(outcome == ExportImageResult::kSaved));
    }
  });
  reader_window_.SetMethodCallHandler([this](const auto& call, auto reply) {
    const auto& method = call.method_name();
    if (method != "enterFullscreen" && method != "exitFullscreen") {
      reply->NotImplemented();
      return;
    }
    const bool enter = method == "enterFullscreen";
    if (!window_->SetFullscreen(enter)) {
      reply->Error("window_unavailable",
                   japanese_ ? "読書ウインドウのフルスクリーン表示を切り替えられません。"
                             : "无法切换阅读窗口全屏。");
      return;
    }
    reply->Success(EncodableValue(true));
    ReportFullscreen(enter);
  });
  locale_.SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() != "setLanguage") {
      reply->NotImplemented();
      return;
    }
    const auto* language = std::get_if<std::string>(call.arguments());
    if (!language || (*language != "ja" && *language != "zh")) {
      reply->Error("invalid_language");
      return;
    }
    japanese_ = *language == "ja";
    SetWindowTextW(window_->GetHandle(), japanese_ ? L"漫箋" : L"漫笺");
    reply->Success();
  });
  appearance_.SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() == "setTitlebarColors") {
      const auto light_caption = TitlebarColor(call, "lightCaption");
      const auto light_text = TitlebarColor(call, "lightText");
      const auto dark_caption = TitlebarColor(call, "darkCaption");
      const auto dark_text = TitlebarColor(call, "darkText");
      if (!light_caption || !light_text || !dark_caption || !dark_text) {
        reply->Error("invalid_colors",
                   japanese_ ? "タイトルバーの色が無効です。"
                             : "标题栏颜色无效。");
        return;
      }
      window_->SetTitlebarColors({*light_caption, *light_text},
                                 {*dark_caption, *dark_text});
      reply->Success();
      return;
    }
    if (call.method_name() != "setTheme") {
      reply->NotImplemented();
      return;
    }
    const auto* theme = std::get_if<std::string>(call.arguments());
    if (!theme || (*theme != "system" && *theme != "dark" && *theme != "light")) {
      reply->Error("invalid_theme",
                   japanese_ ? "この外観設定には対応していません。"
                             : "不支持的外观设置。");
      return;
    }
    window_->SetDarkTitlebar(*theme == "system"
                                ? std::nullopt
                                : std::make_optional(*theme == "dark"));
    reply->Success();
  });
  window_chrome_.SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() == "setIntegratedTitlebar") {
      const auto* enabled = Argument<bool>(call, "enabled");
      if (!enabled) {
        reply->Error("invalid_titlebar_state",
                   japanese_ ? "タイトルバーの状態が無効です。"
                             : "窗口标题栏状态无效。");
        return;
      }
      if (!window_->SetIntegratedTitlebar(*enabled)) {
        reply->Success();
        return;
      }
      reported_caption_metrics_ = CaptionMetrics(window_);
      reply->Success(reported_caption_metrics_);
      return;
    }
    if (call.method_name() == "updateDragRegion") {
      const auto* left = Argument<double>(call, "left");
      const auto* top = Argument<double>(call, "top");
      const auto* width = Argument<double>(call, "width");
      const auto* height = Argument<double>(call, "height");
      if (!left || !top || !width || !height || !std::isfinite(*left) ||
          !std::isfinite(*top) || !std::isfinite(*width) ||
          !std::isfinite(*height) || *width < 0 || *height < 0) {
        reply->Error("invalid_drag_region",
                   japanese_ ? "ウインドウのドラッグ領域が無効です。"
                             : "窗口拖动区域无效。");
        return;
      }
      window_->SetTitlebarDragRegion(
          *width == 0 || *height == 0
              ? std::nullopt
              : std::make_optional(Win32Window::LogicalRect{
                    *left, *top, *width, *height}));
      reply->Success();
      return;
    }
    reply->NotImplemented();
  });
}

DesktopIntegration::~DesktopIntegration() {
  for (auto* channel : {&platform_, &files_, &links_, &clipboard_, &reader_share_,
                        &reader_window_, &appearance_, &locale_, &window_chrome_}) {
    channel->SetMethodCallHandler(nullptr);
  }
}


void DesktopIntegration::AcceptArguments(
    const std::vector<std::string>& arguments) {
  EncodableList paths;
  for (const auto& argument : arguments) {
    if (IsManjianLink(argument)) {
      if (links_ready_) {
        links_.InvokeMethod("open", std::make_unique<EncodableValue>(argument));
      } else {
        pending_link_ = argument;
      }
    } else {
      paths.emplace_back(argument);
    }
  }
  if (paths.empty()) {
    return;
  }
  EncodableValue selection(EncodableMap{
      {EncodableValue("paths"), EncodableValue(std::move(paths))},
      {EncodableValue("canReference"), EncodableValue(true)},
  });
  if (files_ready_) {
    files_.InvokeMethod("open",
                        std::make_unique<EncodableValue>(std::move(selection)));
  } else {
    pending_files_.push_back(std::move(selection));
  }
}

void DesktopIntegration::ReportFullscreen(bool fullscreen) {
  reader_window_.InvokeMethod(
      "fullscreenChanged", std::make_unique<EncodableValue>(fullscreen));
}

void DesktopIntegration::ReportCaptionMetrics() {
  const auto metrics = CaptionMetrics(window_);
  if (metrics.IsNull() || metrics == reported_caption_metrics_) {
    return;
  }
  reported_caption_metrics_ = metrics;
  window_chrome_.InvokeMethod("metricsChanged",
                             std::make_unique<EncodableValue>(metrics));
}

void DesktopIntegration::LockPrivacySpace() {
  privacy_window_.InvokeMethod("lock", nullptr);
}

}  // namespace manjian
