#include "desktop_webview.h"

#include <flutter/standard_method_codec.h>

#ifdef VELARIA_HAS_WEBVIEW2
#include <WebView2.h>
#include <flutter/method_result_functions.h>
#include <flutter_windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wrl.h>

#include <cmath>
#include <filesystem>
#include <iterator>
#include <map>
#include <string>
#include <vector>
#endif

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;

#ifdef VELARIA_HAS_WEBVIEW2
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
constexpr wchar_t kDocument[] = L"https://velaria.local/index.html";

std::wstring ExternalDataDirectory() {
  namespace fs = std::filesystem;
  const DWORD length = GetEnvironmentVariableW(L"VELARIA_DATA_DIR", nullptr, 0);
  if (!length) return {};
  std::wstring raw(length, L'\0');
  const DWORD read =
      GetEnvironmentVariableW(L"VELARIA_DATA_DIR", raw.data(), length);
  if (!read || read >= length) return {};
  raw.resize(read);
  if (!fs::path(raw).is_absolute()) return {};

  std::wstring exe(32768, L'\0');
  const DWORD size =
      GetModuleFileNameW(nullptr, exe.data(), static_cast<DWORD>(exe.size()));
  if (!size || size >= exe.size()) return {};
  exe.resize(size);
  std::error_code error;
  const auto app = fs::weakly_canonical(fs::path(exe).parent_path(), error);
  if (error) return {};
  // Compare directory components, including existing junctions, without
  // treating a sibling such as VelariaData as part of Velaria.
  auto inside_app = [&app](const fs::path& path) {
    auto part = path.begin();
    for (const auto& component : app) {
      if (part == path.end()) return false;
      const int order =
          CompareStringOrdinal(component.c_str(), -1, part->c_str(), -1, TRUE);
      if (!order) return true;  // Fall back if Windows could not compare.
      if (order != CSTR_EQUAL) return false;
      ++part;
    }
    return true;
  };
  const auto base = fs::weakly_canonical(raw, error);
  if (error || inside_app(base)) return {};
  const auto data = fs::weakly_canonical(base / L"webview2", error);
  if (error || inside_app(data)) return {};
  return data.native();
}

std::wstring DataDirectory() {
  const auto external = ExternalDataDirectory();
  if (!external.empty()) return external;
  PWSTR local = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local)))
    return {};
  std::wstring path(local);
  CoTaskMemFree(local);
  return path + L"\\Velaria\\webview2";
}

std::wstring Wide(const std::string& text) {
  const int size =
      MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  std::wstring result(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, result.data(), size);
  if (size) result.pop_back();
  return result;
}

std::string Utf8(LPCWSTR text) {
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (!size) return {};
  std::string result(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, result.data(), size, nullptr,
                      nullptr);
  result.pop_back();
  return result;
}

bool Available() {
  LPWSTR version = nullptr;
  const HRESULT hr =
      GetAvailableCoreWebView2BrowserVersionString(nullptr, &version);
  const bool available = SUCCEEDED(hr) && version != nullptr;
  CoTaskMemFree(version);
  return available;
}
#endif
}  // namespace

#ifdef VELARIA_HAS_WEBVIEW2
// Each async callback holds only a weak reference to this particular mount.
// Replacing it invalidates both pending creation and old event handlers.
class DesktopWebView::Page : public std::enable_shared_from_this<Page> {
 public:
  Page(HWND parent, HWND flutter_view, flutter::MethodChannel<Value>* channel,
       int64_t instance, const Map& args)
      : id(instance),
        parent_(parent),
        flutter_(flutter_view),
        channel_(channel),
        html_(std::get<std::string>(args.at(Value("html")))),
        csp_(Wide(std::get<std::string>(args.at(Value("cspHeader"))))) {
    if (auto it = args.find(Value("mountNonce")); it != args.end()) {
      if (const auto* raw = std::get_if<std::string>(&it->second)) {
        if (raw->size() == 32 &&
            raw->find_first_not_of("0123456789abcdef") == std::string::npos) {
          mount_nonce_ = Wide(*raw);
        }
      }
    }
    if (csp_.empty() || csp_.find_first_of(L"\r\n") != std::wstring::npos)
      csp_ = L"default-src 'none'";
    SetBounds(args);
    SetBackground(args);
  }

  ~Page() {
    while (!pending_.empty()) Finish(pending_.begin()->first, nullptr);
    if (controller_) {
      controller_->Close();
      if (visible_ && IsWindow(flutter_)) SetFocus(flutter_);
    }
  }

  void Start() {
    const auto directory = DataDirectory();
    if (directory.empty()) {
      Fail("无法定位 WebView2 用户数据目录");
      return;
    }
    auto created =
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak = weak_from_this()](
                HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
              auto page = weak.lock();
              if (!page) return S_OK;
              if (FAILED(hr) || !env) {
                page->Fail("WebView2 环境初始化失败");
              } else {
                page->CreateController(env);
              }
              return S_OK;
            });
    if (FAILED(CreateCoreWebView2EnvironmentWithOptions(
            nullptr, directory.c_str(), nullptr, created.Get()))) {
      Fail("无法启动 WebView2");
    }
  }

  void SetBounds(const Map& args) {
    x_ = std::get<double>(args.at(Value("x")));
    y_ = std::get<double>(args.at(Value("y")));
    width_ = std::get<double>(args.at(Value("width")));
    height_ = std::get<double>(args.at(Value("height")));
    visible_ = std::get<bool>(args.at(Value("visible")));
    ApplyBounds();
    if (!visible_) SetFocus(flutter_);
  }

  void ParentMoved() {
    if (!controller_) return;
    controller_->NotifyParentWindowPositionChanged();
    ApplyBounds();
  }

  void SetBackground(const Map& args) {
    argb_ = static_cast<uint32_t>(args.at(Value("backgroundArgb")).LongValue());
    ApplyBackground();
  }

  void Eval(const Map& args) {
    if (!web_) return;
    auto script = Wide(std::get<std::string>(args.at(Value("script"))));
    web_->ExecuteScript(script.c_str(), nullptr);
  }

  const int64_t id;

 private:
  void Emit(const char* method, const char* key = nullptr,
            const std::string& text = {}) {
    Map args{{Value("instanceId"), Value(id)}};
    if (key) args.emplace(Value(key), Value(text));
    channel_->InvokeMethod(method, std::make_unique<Value>(std::move(args)));
  }

  void Fail(const char* reason) {
    if (controller_) controller_->put_IsVisible(FALSE);
    Emit("onLoadError", "reason", reason);
  }

  void ApplyBounds() {
    if (!controller_) return;
    const double scale = FlutterDesktopGetDpiForHWND(parent_) / 96.0;
    auto pixel = [scale](double logical) {
      return std::lround(logical * scale);
    };
    controller_->put_Bounds(
        {pixel(x_), pixel(y_), pixel(x_ + width_), pixel(y_ + height_)});
    controller_->put_IsVisible(visible_ ? TRUE : FALSE);
  }

  void ApplyBackground() {
    ComPtr<ICoreWebView2Controller2> colors;
    if (controller_ && SUCCEEDED(controller_.As(&colors))) {
      colors->put_DefaultBackgroundColor(
          {static_cast<BYTE>(argb_ >> 24), static_cast<BYTE>(argb_ >> 16),
           static_cast<BYTE>(argb_ >> 8), static_cast<BYTE>(argb_)});
    }
  }

  void CreateController(ICoreWebView2Environment* env) {
    environment_ = env;
    auto created =
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [weak = weak_from_this()](
                HRESULT hr, ICoreWebView2Controller* controller) -> HRESULT {
              auto page = weak.lock();
              if (!page) {
                if (controller) controller->Close();
              } else if (FAILED(hr) || !controller ||
                         !page->Initialize(controller)) {
                page->Fail("WebView2 控制器初始化失败");
              }
              return S_OK;
            });
    if (FAILED(env->CreateCoreWebView2Controller(parent_, created.Get())))
      Fail("无法创建 WebView2 控制器");
  }

  using ResourceArgs = ICoreWebView2WebResourceRequestedEventArgs;
  struct Pending {
    ComPtr<ResourceArgs> args;
    ComPtr<ICoreWebView2Deferral> deferral;
  };
  uint64_t sequence_ = 0;
  std::map<uint64_t, Pending> pending_;

  HRESULT Respond(ResourceArgs* args, const BYTE* bytes = nullptr,
                  size_t size = 0, std::wstring mime = L"text/plain",
                  bool document = false) {
    ComPtr<IStream> stream;
    if (bytes && size)
      stream.Attach(SHCreateMemStream(bytes, static_cast<UINT>(size)));
    ComPtr<ICoreWebView2WebResourceResponse> response;
    const wchar_t* cache_control =
        (!document && stream) ? L"private, max-age=31536000, immutable"
                              : L"no-store";
    auto headers = L"Content-Type: " + mime + L"\r\nCache-Control: " +
                   cache_control + L"\r\nX-Content-Type-Options: nosniff\r\n";
    headers += L"Content-Security-Policy: ";
    headers += document ? csp_ : L"default-src 'none'; style-src 'unsafe-inline'";
    headers += L"\r\n";
    HRESULT hr = environment_->CreateWebResourceResponse(
        stream.Get(), stream ? 200 : 404, stream ? L"OK" : L"Not Found",
        headers.c_str(), &response);
    return FAILED(hr) ? hr : args->put_Response(response.Get());
  }

  void Finish(uint64_t token, const Value* value) {
    auto entry = pending_.extract(token);
    if (entry.empty()) return;
    auto& pending = entry.mapped();
    const auto* result = value ? std::get_if<Map>(value) : nullptr;
    const std::vector<uint8_t>* bytes = nullptr;
    const std::string* mime = nullptr;
    if (result) {
      auto data = result->find(Value("bytes"));
      auto type = result->find(Value("mimeType"));
      if (data != result->end())
        bytes = std::get_if<std::vector<uint8_t>>(&data->second);
      if (type != result->end()) mime = std::get_if<std::string>(&type->second);
    }
    if (bytes && !bytes->empty() && mime && !mime->empty() &&
        mime->find_first_of("\r\n") == std::string::npos) {
      Respond(pending.args.Get(), bytes->data(), bytes->size(), Wide(*mime));
    } else {
      Respond(pending.args.Get());
    }
    pending.deferral->Complete();
  }

  HRESULT Serve(ResourceArgs* args) {
    ComPtr<ICoreWebView2WebResourceRequest> request;
    LPWSTR raw = nullptr;
    if (FAILED(args->get_Request(&request)) || FAILED(request->get_Uri(&raw)))
      return E_FAIL;
    const std::wstring uri = raw ? raw : L"";
    CoTaskMemFree(raw);
    if (uri == kDocument)
      return Respond(args, reinterpret_cast<const BYTE*>(html_.data()),
                     html_.size(), L"text/html; charset=utf-8", true);

    if (mount_nonce_.empty()) return Respond(args);

    const char* method = nullptr;
    Map payload{{Value("instanceId"), Value(id)}};

    const std::wstring asset_prefix =
        L"https://velaria.local/asset/" + mount_nonce_ + L"/";
    const std::wstring remote_prefix =
        L"https://velaria.local/remote/" + mount_nonce_ + L"/";

    if (uri.compare(0, asset_prefix.size(), asset_prefix) == 0) {
      const size_t start = asset_prefix.size();
      if (uri.size() != start + 64 ||
          uri.find_first_not_of(L"0123456789abcdef", start) !=
              std::wstring::npos) {
        return Respond(args);
      }
      method = "resolveAsset";
      payload.emplace(Value("assetId"), Value(Utf8(uri.c_str() + start)));
    } else if (uri.compare(0, remote_prefix.size(), remote_prefix) == 0) {
      const size_t start = remote_prefix.size();
      const size_t end = uri.find_first_of(L"?#", start);
      const size_t len = (end == std::wstring::npos ? uri.size() : end) - start;
      if (len == 0 || len > 2304) return Respond(args);
      const std::wstring rel_wide = uri.substr(start, len);
      if (rel_wide.find(L'\0') != std::wstring::npos) return Respond(args);
      const std::string rel_utf8 = Utf8(rel_wide.c_str());
      if (rel_utf8.empty() || rel_utf8.size() > 2304) return Respond(args);
      method = "resolveRemoteMedia";
      payload.emplace(Value("relPath"), Value(rel_utf8));
    } else {
      return Respond(args);
    }

    ComPtr<ICoreWebView2Deferral> deferral;
    if (FAILED(args->GetDeferral(&deferral))) return Respond(args);
    const auto token = ++sequence_;
    pending_.emplace(token, Pending{args, deferral});
    auto finish = [weak = weak_from_this(), token](const Value* value) {
      if (auto page = weak.lock()) page->Finish(token, value);
    };
    channel_->InvokeMethod(
        method, std::make_unique<Value>(std::move(payload)),
        std::make_unique<flutter::MethodResultFunctions<Value>>(
            finish,
            [finish](const auto&, const auto&, const Value*) {
              finish(nullptr);
            },
            [finish]() { finish(nullptr); }));
    return S_OK;
  }

  bool Initialize(ICoreWebView2Controller* controller) {
    controller_ = controller;
    controller_->put_IsVisible(FALSE);
    // Keep the full-window Flutter sibling behind the rectangular controller.
    SetWindowPos(flutter_, HWND_BOTTOM, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    ComPtr<ICoreWebView2Settings> settings;
    ComPtr<ICoreWebView2Settings3> shortcuts;
    if (FAILED(controller->get_CoreWebView2(&web_)) ||
        FAILED(web_->get_Settings(&settings)) ||
        FAILED(settings->put_AreHostObjectsAllowed(FALSE)) ||
        FAILED(settings->put_AreDevToolsEnabled(FALSE)) ||
        FAILED(settings->put_IsZoomControlEnabled(FALSE)) ||
        FAILED(settings->put_AreDefaultContextMenusEnabled(FALSE)) ||
        FAILED(settings->put_AreDefaultScriptDialogsEnabled(FALSE)) ||
        FAILED(settings->put_IsWebMessageEnabled(TRUE)) ||
        FAILED(settings.As(&shortcuts)) ||
        FAILED(shortcuts->put_AreBrowserAcceleratorKeysEnabled(FALSE)))
      return false;

    auto weak = weak_from_this();
    auto resource = Callback<ICoreWebView2WebResourceRequestedEventHandler>(
        [weak](ICoreWebView2*,
               ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
          auto page = weak.lock();
          return page ? page->Serve(args) : E_ABORT;
        });
    auto navigation = Callback<ICoreWebView2NavigationStartingEventHandler>(
        [](ICoreWebView2*,
           ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
          LPWSTR uri = nullptr;
          const bool allowed =
              SUCCEEDED(args->get_Uri(&uri)) && uri &&
              (wcscmp(uri, kDocument) == 0 || wcscmp(uri, L"about:blank") == 0);
          CoTaskMemFree(uri);
          return args->put_Cancel(!allowed);
        });
    auto popup = Callback<ICoreWebView2NewWindowRequestedEventHandler>(
        [](ICoreWebView2*,
           ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
          return args->put_Handled(TRUE);
        });
    auto message = Callback<ICoreWebView2WebMessageReceivedEventHandler>(
        [weak](ICoreWebView2*,
               ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
          auto page = weak.lock();
          LPWSTR raw = nullptr;
          if (page && SUCCEEDED(args->TryGetWebMessageAsString(&raw)) && raw)
            page->Emit("onMessage", "message", Utf8(raw));
          CoTaskMemFree(raw);
          return S_OK;
        });
    auto completed = Callback<ICoreWebView2NavigationCompletedEventHandler>(
        [weak](ICoreWebView2*,
               ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
          auto page = weak.lock();
          if (!page) return S_OK;
          BOOL success = FALSE;
          COREWEBVIEW2_WEB_ERROR_STATUS status{};
          if (SUCCEEDED(args->get_IsSuccess(&success)) && success) {
            page->Emit("onPageFinished");
          } else if (FAILED(args->get_WebErrorStatus(&status)) ||
                     status !=
                         COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
            page->Fail("WebView2 页面加载失败");
          }
          return S_OK;
        });
    auto failed = Callback<ICoreWebView2ProcessFailedEventHandler>(
        [weak](ICoreWebView2*,
               ICoreWebView2ProcessFailedEventArgs*) -> HRESULT {
          if (auto page = weak.lock()) page->Fail("WebView2 网页进程已终止");
          return S_OK;
        });

    // All handlers have exactly the controller lifetime (Close releases them).
    EventRegistrationToken token{};
    if (FAILED(web_->AddWebResourceRequestedFilter(
            L"https://velaria.local/*",
            COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)) ||
        FAILED(web_->add_WebResourceRequested(resource.Get(), &token)) ||
        FAILED(web_->add_NavigationStarting(navigation.Get(), &token)) ||
        FAILED(web_->add_NewWindowRequested(popup.Get(), &token)) ||
        FAILED(web_->add_WebMessageReceived(message.Get(), &token)) ||
        FAILED(web_->add_NavigationCompleted(completed.Get(), &token)) ||
        FAILED(web_->add_ProcessFailed(failed.Get(), &token)))
      return false;
    ApplyBackground();
    ApplyBounds();
    return SUCCEEDED(web_->Navigate(kDocument));
  }

  HWND parent_;
  HWND flutter_;
  flutter::MethodChannel<Value>* channel_;
  std::string html_;
  std::wstring csp_;
  std::wstring mount_nonce_;
  double x_, y_, width_, height_;
  bool visible_;
  uint32_t argb_;
  ComPtr<ICoreWebView2Environment> environment_;
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2> web_;
};
#endif

DesktopWebView::DesktopWebView(HWND parent, HWND flutter_view,
                               flutter::BinaryMessenger* messenger)
    : channel_(messenger, "app.velaria/desktop_webview",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this, parent, flutter_view](
          const flutter::MethodCall<Value>& call,
          std::unique_ptr<flutter::MethodResult<Value>> result) {
        const auto& method = call.method_name();
        if (method == "isAvailable") {
#ifdef VELARIA_HAS_WEBVIEW2
          const bool available = Available();
          const char* reason = "未安装 WebView2 运行时";
#else
          const bool available = false;
          const char* reason = "当前构建未包含 WebView2 SDK";
#endif
          Map info{{Value("available"), Value(available)},
                   {Value("backend"), Value(available ? "webview2" : "none")}};
          if (!available) info.emplace(Value("reason"), Value(reason));
          result->Success(Value(std::move(info)));
          return;
        }
#ifdef VELARIA_HAS_WEBVIEW2
        const auto& args = std::get<Map>(*call.arguments());
        const auto id = args.at(Value("instanceId")).LongValue();
        if (method == "mount") {
          page_.reset();
          page_ =
              std::make_shared<Page>(parent, flutter_view, &channel_, id, args);
          page_->Start();
        } else if (page_ && page_->id == id) {
          if (method == "unmount")
            page_.reset();
          else if (method == "setBounds")
            page_->SetBounds(args);
          else if (method == "setBackground")
            page_->SetBackground(args);
          else if (method == "evalJs")
            page_->Eval(args);
          else {
            result->NotImplemented();
            return;
          }
        }
        result->Success();
#else
        result->NotImplemented();
#endif
      });
}

DesktopWebView::~DesktopWebView() { channel_.SetMethodCallHandler(nullptr); }

void DesktopWebView::ParentMoved() {
#ifdef VELARIA_HAS_WEBVIEW2
  if (page_) page_->ParentMoved();
#endif
}
