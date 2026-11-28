#include "pdf_service.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <filesystem>
#include <future>
#include <map>
#include <thread>
#include <vector>

#include "ui_dispatcher.h"

namespace comicnotes_editorial {
namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Channel = flutter::MethodChannel<EncodableValue>;
using Call = flutter::MethodCall<EncodableValue>;
using Reply = flutter::MethodResult<EncodableValue>;
using Bytes = std::vector<uint8_t>;
using namespace winrt::Windows::Data::Pdf;
using namespace winrt::Windows::Foundation;
using namespace winrt::Windows::Storage;
using namespace winrt::Windows::Storage::Streams;

template <typename T>
const T* Argument(const EncodableValue* value, const char* key) {
  const auto* map = value ? std::get_if<EncodableMap>(value) : nullptr;
  if (!map) return nullptr;
  const auto item = map->find(EncodableValue(key));
  return item == map->end() ? nullptr : std::get_if<T>(&item->second);
}

int64_t Integer(const EncodableValue* value, const char* key) {
  if (const auto* narrow = Argument<int32_t>(value, key)) return *narrow;
  if (const auto* large = Argument<int64_t>(value, key)) return *large;
  return -1;
}

struct RangeSource : std::enable_shared_from_this<RangeSource> {
  RangeSource(std::string name, uint64_t size, UiDispatcher& dispatcher,
              Channel& channel)
      : name(std::move(name)), size(size), dispatcher(dispatcher),
        channel(channel) {}

  Bytes Read(uint64_t offset, uint32_t count) {
    RequireReadable();
    try {
      return RequestRange(offset, count);
    } catch (...) {
      failed_ = true;
      throw;
    }
  }

  // The PDF decoder can treat a failed stream read as missing image content
  // and still return a valid PNG. Reject that incomplete render explicitly.
  void RequireReadable() const {
    if (stopping) throw winrt::hresult_canceled();
    if (failed_) {
      throw winrt::hresult_error(HRESULT_FROM_WIN32(ERROR_READ_FAULT));
    }
  }

  const std::string name;
  const uint64_t size;
  std::atomic<bool> stopping = false;

 private:
  Bytes RequestRange(uint64_t offset, uint32_t count) {
    auto reply = std::make_shared<std::promise<Bytes>>();
    auto future = reply->get_future();
    if (!dispatcher.Post([this, reply, offset, count, life = shared_from_this()] {
          if (stopping) {
            reply->set_value({});
            return;
          }
          channel.InvokeMethod(
              "readRange",
              std::make_unique<EncodableValue>(EncodableMap{
                  {EncodableValue("source"), EncodableValue(name)},
                  {EncodableValue("offset"), EncodableValue(
                      static_cast<int64_t>(offset))},
                  {EncodableValue("count"), EncodableValue(
                      static_cast<int32_t>(count))},
              }),
              std::make_unique<flutter::MethodResultFunctions<>>(
                  [reply](const EncodableValue* value) {
                    const auto* bytes = value ? std::get_if<Bytes>(value) : nullptr;
                    reply->set_value(bytes ? *bytes : Bytes{});
                  },
                  [reply](const auto&, const auto&, const auto*) {
                    reply->set_value({});
                  },
                  [reply] { reply->set_value({}); }));
        })) {
      throw winrt::hresult_canceled();
    }
    using namespace std::chrono_literals;
    const auto deadline = std::chrono::steady_clock::now() + 60s;
    while (future.wait_for(50ms) != std::future_status::ready) {
      if (stopping) throw winrt::hresult_canceled();
      if (std::chrono::steady_clock::now() >= deadline) {
        throw winrt::hresult_error(HRESULT_FROM_WIN32(ERROR_TIMEOUT));
      }
    }
    auto bytes = future.get();
    if (bytes.size() != static_cast<size_t>(count)) {
      throw winrt::hresult_error(HRESULT_FROM_WIN32(ERROR_READ_FAULT));
    }
    return bytes;
  }

  std::atomic<bool> failed_ = false;
  UiDispatcher& dispatcher;
  Channel& channel;
};

// Windows.Data.Pdf uses the same Dart range cache as the Apple and Android
// providers. Every cloned WinRT stream gets its own seek position.
struct RemotePdfStream
    : winrt::implements<RemotePdfStream, IRandomAccessStream, IInputStream,
                        IOutputStream, IClosable> {
  RemotePdfStream(std::shared_ptr<RangeSource> source, uint64_t offset = 0)
      : source_(std::move(source)), offset_(offset) {}

  bool CanRead() const { return true; }
  bool CanWrite() const { return false; }
  uint64_t Size() const { return source_->size; }
  void Size(uint64_t) { throw winrt::hresult_access_denied(); }

  uint64_t Position() {
    const std::lock_guard lock(mutex_);
    return offset_;
  }

  void Seek(uint64_t offset) {
    const std::lock_guard lock(mutex_);
    RequireOpen();
    if (offset > source_->size) throw winrt::hresult_invalid_argument();
    offset_ = offset;
  }

  IRandomAccessStream CloneStream() {
    const std::lock_guard lock(mutex_);
    RequireOpen();
    return winrt::make<RemotePdfStream>(source_, offset_);
  }

  IInputStream GetInputStreamAt(uint64_t offset) {
    const std::lock_guard lock(mutex_);
    RequireOpen();
    if (offset > source_->size) throw winrt::hresult_invalid_argument();
    return winrt::make<RemotePdfStream>(source_, offset).as<IInputStream>();
  }

  IOutputStream GetOutputStreamAt(uint64_t) {
    throw winrt::hresult_access_denied();
  }

  IAsyncOperationWithProgress<IBuffer, uint32_t> ReadAsync(
      IBuffer buffer, uint32_t count, InputStreamOptions) {
    const auto lifetime = get_strong();
    co_await winrt::resume_background();
    auto canceled = co_await winrt::get_cancellation_token();
    const std::lock_guard lock(mutex_);
    RequireOpen();
    if (!buffer || count > buffer.Capacity()) {
      throw winrt::hresult_invalid_argument();
    }
    const auto length =
        static_cast<uint32_t>((std::min<uint64_t>)(count, source_->size - offset_));
    constexpr uint32_t kTransferChunk = 1024 * 1024;
    uint32_t written = 0;
    while (written < length) {
      if (canceled()) throw winrt::hresult_canceled();
      const uint32_t read = (std::min)(length - written, kTransferChunk);
      const auto bytes = source_->Read(offset_ + written, read);
      std::copy(bytes.begin(), bytes.end(), buffer.data() + written);
      written += read;
    }
    offset_ += written;
    buffer.Length(written);
    co_return buffer;
  }

  IAsyncOperationWithProgress<uint32_t, uint32_t> WriteAsync(const IBuffer&) {
    throw winrt::hresult_access_denied();
  }
  IAsyncOperation<bool> FlushAsync() { throw winrt::hresult_access_denied(); }

  void Close() {
    const std::lock_guard lock(mutex_);
    closed_ = true;
  }

 private:
  void RequireOpen() const {
    if (closed_) throw winrt::hresult_error(RO_E_CLOSED);
  }

  std::mutex mutex_;
  std::shared_ptr<RangeSource> source_;
  uint64_t offset_;
  bool closed_ = false;
};

Bytes Render(const PdfDocument& document, uint32_t index) {
  auto page = document.GetPage(index);
  const auto size = page.Size();
  const auto longest = (std::max)(size.Width, size.Height);
  if (!(size.Width > 0 && size.Height > 0 && std::isfinite(longest))) {
    throw winrt::hresult_invalid_argument();
  }
  const double scale = (std::min)(2.0, 2048.0 / longest);
  const PdfPageRenderOptions settings;
  settings.DestinationWidth(
      static_cast<uint32_t>((std::max)(1.0, std::round(scale * size.Width))));
  settings.DestinationHeight(
      static_cast<uint32_t>((std::max)(1.0, std::round(scale * size.Height))));
  settings.BitmapEncoderId(
      winrt::Windows::Graphics::Imaging::BitmapEncoder::PngEncoderId());
  settings.BackgroundColor(winrt::Windows::UI::Color{255, 255, 255, 255});
  const InMemoryRandomAccessStream stream;
  page.RenderToStreamAsync(stream, settings).get();
  const auto length = stream.Size();
  if (length == 0 || length > 32 * 1024 * 1024) {
    throw winrt::hresult_error(E_FAIL);
  }
  const DataReader reader(stream.GetInputStreamAt(0));
  if (reader.LoadAsync(static_cast<uint32_t>(length)).get() != length) {
    throw winrt::hresult_error(HRESULT_FROM_WIN32(ERROR_READ_FAULT));
  }
  Bytes bytes(static_cast<size_t>(length));
  reader.ReadBytes(bytes);
  return bytes;
}

}  // namespace

struct PdfService::State {
  State(flutter::BinaryMessenger* messenger,
        FlutterDesktopMessengerRef native_messenger)
      : native_messenger(native_messenger),
        channel(messenger, "comicnotes/pdf",
                &flutter::StandardMethodCodec::GetInstance()) {
    channel.SetMethodCallHandler([this](const Call& call,
                                         std::unique_ptr<Reply> result) {
      Handle(call, std::move(result));
    });
  }

  ~State() {
    if (FlutterDesktopMessengerIsAvailable(native_messenger)) {
      channel.SetMethodCallHandler(nullptr);
    }
    for (const auto& [handle, lane] : lanes) Stop(lane);
    {
      const std::lock_guard lock(mutex);
      stopped = true;
      std::queue<std::function<void()>> empty;
      jobs.swap(empty);
    }
    changed.notify_all();
    if (worker.joinable()) worker.join();
  }

  struct Lane {
    std::atomic<bool> canceled = false;
    std::shared_ptr<RangeSource> range;
  };

  static void Stop(const std::shared_ptr<Lane>& lane) {
    lane->canceled = true;
    if (lane->range) lane->range->stopping = true;
  }

  void Handle(const Call& call, std::shared_ptr<Reply> result) {
    const auto& method = call.method_name();
    const auto* args = call.arguments();
    if (method == "open" || method == "openRemote") {
      Open(method, args, std::move(result));
      return;
    }
    const auto* id = Argument<std::string>(args, "handle");
    const auto found = id ? lanes.find(*id) : lanes.end();
    if (method == "cancelPending") {
      if (found != lanes.end()) Stop(found->second);
      result->Success();
      return;
    }
    if (method == "close") {
      if (found == lanes.end()) {
        result->Success();
        return;
      }
      Stop(found->second);
      lanes.erase(found);
      Enqueue([this, handle = *id, result] {
        documents.erase(handle);
        dispatcher.Post([result] { result->Success(); });
      });
      return;
    }
    if (method != "render") {
      result->NotImplemented();
      return;
    }
    const auto index = Integer(args, "index");
    if (found == lanes.end() || index < 0 || index > 1000000) {
      result->Error("invalid_page", "PDF 页面不可用，请重新打开。");
      return;
    }
    Enqueue([this, handle = *id, index, lane = found->second, result] {
      if (lane->canceled) {
        Failed(result, "cancelled", "PDF 页面请求已取消。");
        return;
      }
      try {
        const auto document = documents.at(handle);
        if (lane->range) lane->range->RequireReadable();
        auto bytes = Render(document, static_cast<uint32_t>(index));
        if (lane->range) lane->range->RequireReadable();
        dispatcher.Post([result, lane, bytes = std::move(bytes)] {
          if (lane->canceled) {
            result->Error("cancelled", "PDF 页面请求已取消。");
          } else {
            result->Success(EncodableValue(bytes));
          }
        });
      } catch (...) {
        Failed(result, "render_failed", "无法渲染 PDF 页面，请检查文件或网络后重试。");
      }
    });
  }

  void Open(const std::string& method, const EncodableValue* args,
            std::shared_ptr<Reply> result) {
    const auto* path = Argument<std::string>(args, "path");
    const auto* source = Argument<std::string>(args, "source");
    const auto size = Integer(args, "size");
    auto lane = std::make_shared<Lane>();
    if (method == "openRemote") {
      if (!source || source->empty() || source->size() > 128 || size <= 0) {
        result->Error("invalid_source", "PDF 来源不可用，请重新打开。");
        return;
      }
      lane->range = std::make_shared<RangeSource>(
          *source, static_cast<uint64_t>(size), dispatcher, channel);
    } else if (!path || path->empty() || path->size() > 32768) {
      result->Error("invalid_path", "PDF 文件路径无效。");
      return;
    }
    const auto handle = std::to_string(++next_handle);
    lanes.emplace(handle, lane);
    Enqueue([this, handle, path = path ? *path : std::string(), lane, result] {
      try {
        PdfDocument document{nullptr};
        if (lane->range) {
          const auto input = winrt::make<RemotePdfStream>(lane->range);
          document = PdfDocument::LoadFromStreamAsync(input).get();
        } else {
          auto normalized = std::filesystem::path(winrt::to_hstring(path).c_str());
          normalized.make_preferred();
          const auto file = StorageFile::GetFileFromPathAsync(
              normalized.native()).get();
          document = PdfDocument::LoadFromFileAsync(file).get();
        }
        const auto pages = document.PageCount();
        if (lane->range) lane->range->RequireReadable();
        if (pages == 0 || pages > 1000000) {
          throw winrt::hresult_invalid_argument();
        }
        documents.emplace(handle, std::move(document));
        dispatcher.Post([result, handle, pages] {
          result->Success(EncodableValue(EncodableMap{
              {EncodableValue("handle"), EncodableValue(handle)},
              {EncodableValue("pageCount"),
               EncodableValue(static_cast<int32_t>(pages))},
          }));
        });
      } catch (...) {
        dispatcher.Post([this, result, handle] {
          lanes.erase(handle);
          result->Error("open_failed",
                        "无法打开 PDF，请检查文件是否损坏或需要密码。");
        });
      }
    });
  }

  void Failed(std::shared_ptr<Reply> result, std::string code,
              std::string message) {
    dispatcher.Post([result, code = std::move(code), message = std::move(message)] {
      result->Error(code, message);
    });
  }

  void Enqueue(std::function<void()> job) {
    if (!worker.joinable()) {
      worker = std::thread([this] { Work(); });
    }
    {
      const std::lock_guard lock(mutex);
      jobs.push(std::move(job));
    }
    changed.notify_one();
  }

  void Work() {
    winrt::init_apartment();
    for (;;) {
      std::function<void()> job;
      {
        std::unique_lock lock(mutex);
        changed.wait(lock, [this] { return stopped || !jobs.empty(); });
        if (stopped) break;
        job = std::move(jobs.front());
        jobs.pop();
      }
      job();
    }
    documents.clear();
    winrt::uninit_apartment();
  }

  FlutterDesktopMessengerRef native_messenger;
  Channel channel;
  UiDispatcher dispatcher;
  uint64_t next_handle = 0;
  std::map<std::string, std::shared_ptr<Lane>> lanes;
  std::map<std::string, PdfDocument> documents;  // PDF worker only
  std::mutex mutex;
  std::condition_variable changed;
  std::queue<std::function<void()>> jobs;
  bool stopped = false;
  std::thread worker;
};

PdfService::PdfService(flutter::BinaryMessenger* messenger,
                       FlutterDesktopMessengerRef native_messenger)
    : state_(std::make_unique<State>(messenger, native_messenger)) {}
PdfService::~PdfService() = default;

}  // namespace comicnotes_editorial
