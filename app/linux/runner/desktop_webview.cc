#include "desktop_webview.h"

#include <dlfcn.h>

#include <cmath>
#include <cstring>
#include <memory>
#include <string>

namespace {
constexpr char kDocument[] = "velaria-app://local/index.html";

// WebKitGTK 4.1 (GTK3) ABI. Keep even the build independent of WebKit headers.
// GTypes remain registered for the process lifetime, so never unload the DSO.
using SchemeHandler = void (*)(gpointer, gpointer);
struct WebKit {
  void* library = dlopen("libwebkit2gtk-4.1.so.0", RTLD_LAZY | RTLD_LOCAL);
  // WebKitGTK 4.1 already loads libsoup 3. Never mix in a different ABI.
  void* soup =
      library ? dlopen("libsoup-3.0.so.0", RTLD_LAZY | RTLD_NOLOAD) : nullptr;
  const char* failure = !library ? "未安装 WebKitGTK 4.1"
                        : !soup  ? "未加载 libsoup 3"
                                 : nullptr;

  template <typename T>
  T load(void* handle, const char* name) {
    if (failure) return nullptr;
    auto symbol = reinterpret_cast<T>(dlsym(handle, name));
    if (!symbol) failure = name;
    return symbol;
  }

#define API(result, name, ...) \
  result (*name)(__VA_ARGS__) = load<decltype(name)>(library, #name)
  API(gpointer, webkit_web_context_new_ephemeral);
  API(void, webkit_web_context_register_uri_scheme, gpointer, const char*,
      SchemeHandler, gpointer, GDestroyNotify);
  API(const char*, webkit_uri_scheme_request_get_uri, gpointer);
  API(void, webkit_uri_scheme_request_finish_error, gpointer, GError*);
  API(gpointer, webkit_uri_scheme_response_new, GInputStream*, gint64);
  API(void, webkit_uri_scheme_response_set_content_type, gpointer, const char*);
  API(void, webkit_uri_scheme_response_set_http_headers, gpointer, gpointer);
  API(void, webkit_uri_scheme_request_finish_with_response, gpointer, gpointer);
  gpointer (*soup_message_headers_new)(int) =
      load<decltype(soup_message_headers_new)>(soup,
                                               "soup_message_headers_new");
  void (*soup_message_headers_append)(gpointer, const char*, const char*) =
      load<decltype(soup_message_headers_append)>(
          soup, "soup_message_headers_append");
  API(GtkWidget*, webkit_web_view_new_with_context, gpointer);
  API(gpointer, webkit_web_view_get_user_content_manager, gpointer);
  API(gboolean, webkit_user_content_manager_register_script_message_handler,
      gpointer, const char*);
  API(gpointer, webkit_javascript_result_get_js_value, gpointer);
  API(gboolean, jsc_value_is_string, gpointer);
  API(char*, jsc_value_to_string, gpointer);
  API(gpointer, webkit_web_view_get_settings, gpointer);
  API(void, webkit_settings_set_allow_file_access_from_file_urls, gpointer,
      gboolean);
  API(void, webkit_settings_set_allow_universal_access_from_file_urls, gpointer,
      gboolean);
  API(void, webkit_settings_set_javascript_can_open_windows_automatically,
      gpointer, gboolean);
  API(void, webkit_settings_set_enable_developer_extras, gpointer, gboolean);
  API(gpointer, webkit_navigation_policy_decision_get_navigation_action,
      gpointer);
  API(gpointer, webkit_navigation_action_get_request, gpointer);
  API(const char*, webkit_uri_request_get_uri, gpointer);
  API(void, webkit_policy_decision_ignore, gpointer);
  API(void, webkit_web_view_load_uri, gpointer, const char*);
  API(void, webkit_web_view_evaluate_javascript, gpointer, const char*, gssize,
      const char*, const char*, GCancellable*, GAsyncReadyCallback, gpointer);
  API(void, webkit_web_view_set_background_color, gpointer, const GdkRGBA*);
#undef API
};

WebKit& api() {
  static WebKit webkit;
  return webkit;
}

// Each ephemeral context has one immutable identity. Late replies never
// dereference the window, even if a new page is already mounted.
struct Page {
  GBytes* html;
  std::string csp;
  std::string mount_nonce;
  FlMethodChannel* channel;
  gint64 id;
  GCancellable* cancel = g_cancellable_new();

  ~Page() {
    g_bytes_unref(html);
    g_object_unref(channel);
    g_object_unref(cancel);
  }
};

void not_found(gpointer request) {
  g_autoptr(GError) error =
      g_error_new_literal(G_IO_ERROR, G_IO_ERROR_NOT_FOUND, "Not found");
  api().webkit_uri_scheme_request_finish_error(request, error);
}

struct AssetRequest {
  gpointer request;
  GCancellable* cancel;

  // Cancellation and channel replies both run on the GTK thread. A null
  // request marks completion even if Dart replies after the page is gone.
  static void Cancel(GCancellable*, AssetRequest* pending) {
    auto request = pending->request;
    pending->request = nullptr;
    g_autoptr(GError) error =
        g_error_new_literal(G_IO_ERROR, G_IO_ERROR_CANCELLED, "Page unmounted");
    api().webkit_uri_scheme_request_finish_error(request, error);
    g_object_unref(request);
  }

  ~AssetRequest() {
    if (request) g_object_unref(request);
    g_object_unref(cancel);
  }
};

void finish_response(gpointer request, GBytes* contents, const char* mime,
                     const char* csp, const char* cache_control) {
  g_autoptr(GInputStream) input =
      g_memory_input_stream_new_from_bytes(contents);
  auto& wk = api();
  auto response =
      wk.webkit_uri_scheme_response_new(input, g_bytes_get_size(contents));
  wk.webkit_uri_scheme_response_set_content_type(response, mime);
  constexpr int kSoupMessageHeadersResponse = 1;
  auto headers = wk.soup_message_headers_new(kSoupMessageHeadersResponse);
  wk.soup_message_headers_append(headers, "Content-Type", mime);
  wk.soup_message_headers_append(headers, "Content-Security-Policy",
                                 csp);
  wk.soup_message_headers_append(headers, "Cache-Control", cache_control);
  wk.soup_message_headers_append(headers, "X-Content-Type-Options",
                                 "nosniff");
  // set_http_headers takes ownership of the SoupMessageHeaders.
  wk.webkit_uri_scheme_response_set_http_headers(response, headers);
  wk.webkit_uri_scheme_request_finish_with_response(request, response);
  g_object_unref(response);
}

void asset_ready(GObject* source, GAsyncResult* result, gpointer data) {
  std::unique_ptr<AssetRequest> pending(static_cast<AssetRequest*>(data));
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(source), result, nullptr);
  g_signal_handlers_disconnect_by_data(pending->cancel, pending.get());
  if (!pending->request) return;
  auto value =
      response ? fl_method_response_get_result(response, nullptr) : nullptr;
  if (!value || fl_value_get_type(value) != FL_VALUE_TYPE_MAP) {
    not_found(pending->request);
    return;
  }
  auto mime = fl_value_lookup_string(value, "mimeType");
  auto bytes = fl_value_lookup_string(value, "bytes");
  if (!mime || fl_value_get_type(mime) != FL_VALUE_TYPE_STRING || !bytes ||
      fl_value_get_type(bytes) != FL_VALUE_TYPE_UINT8_LIST) {
    not_found(pending->request);
    return;
  }
  const auto length = fl_value_get_length(bytes);
  const char* mime_str = fl_value_get_string(mime);
  if (length == 0 || !mime_str || !*mime_str || strpbrk(mime_str, "\r\n")) {
    not_found(pending->request);
    return;
  }
  g_autoptr(GBytes) contents =
      g_bytes_new(fl_value_get_uint8_list(bytes), length);
  finish_response(pending->request, contents, mime_str,
                  "default-src 'none'; style-src 'unsafe-inline'",
                  "private, max-age=31536000, immutable");
}

void serve_document(gpointer request, gpointer data) {
  auto page = static_cast<Page*>(data);
  const char* uri = api().webkit_uri_scheme_request_get_uri(request);
  if (!uri || g_cancellable_is_cancelled(page->cancel)) {
    not_found(request);
    return;
  }
  if (strcmp(uri, kDocument) == 0) {
    finish_response(request, page->html, "text/html; charset=utf-8",
                    page->csp.c_str(), "no-store");
    return;
  }
  if (!page->mount_nonce.empty()) {
    const std::string asset_prefix =
        "velaria-app://local/asset/" + page->mount_nonce + "/";
    if (g_str_has_prefix(uri, asset_prefix.c_str())) {
      const char* id = uri + asset_prefix.size();
      if (strlen(id) == 64 && strspn(id, "0123456789abcdef") == 64) {
        g_autoptr(FlValue) args = fl_value_new_map();
        fl_value_set_string_take(args, "instanceId", fl_value_new_int(page->id));
        fl_value_set_string_take(args, "assetId", fl_value_new_string(id));
        auto pending = new AssetRequest{
            g_object_ref(request), G_CANCELLABLE(g_object_ref(page->cancel))};
        g_signal_connect(page->cancel, "cancelled",
                         G_CALLBACK(AssetRequest::Cancel), pending);
        fl_method_channel_invoke_method(page->channel, "resolveAsset", args,
                                        page->cancel, asset_ready, pending);
        return;
      }
    }
    const std::string remote_prefix =
        "velaria-app://local/remote/" + page->mount_nonce + "/";
    if (g_str_has_prefix(uri, remote_prefix.c_str())) {
      const char* raw_rel = uri + remote_prefix.size();
      const size_t len = strcspn(raw_rel, "?#");
      if (len > 0 && len <= 2304) {
        std::string rel(raw_rel, len);
        if (g_utf8_validate(rel.c_str(), static_cast<gssize>(rel.size()),
                            nullptr)) {
          g_autoptr(FlValue) args = fl_value_new_map();
          fl_value_set_string_take(args, "instanceId",
                                   fl_value_new_int(page->id));
          fl_value_set_string_take(args, "relPath",
                                   fl_value_new_string(rel.c_str()));
          auto pending = new AssetRequest{
              g_object_ref(request),
              G_CANCELLABLE(g_object_ref(page->cancel))};
          g_signal_connect(page->cancel, "cancelled",
                           G_CALLBACK(AssetRequest::Cancel), pending);
          fl_method_channel_invoke_method(page->channel, "resolveRemoteMedia",
                                          args, page->cancel, asset_ready,
                                          pending);
          return;
        }
      }
    }
  }
  not_found(request);
}

gboolean decide_policy(GtkWidget*, gpointer decision, int type, gpointer) {
  constexpr int kNavigation = 0, kNewWindow = 1;
  if (type == kNavigation) {
    auto action =
        api().webkit_navigation_policy_decision_get_navigation_action(decision);
    auto request = api().webkit_navigation_action_get_request(action);
    const char* uri = api().webkit_uri_request_get_uri(request);
    if (g_strcmp0(uri, kDocument) == 0 || g_strcmp0(uri, "about:blank") == 0)
      return FALSE;
  } else if (type != kNewWindow) {
    return FALSE;
  }
  api().webkit_policy_decision_ignore(decision);
  return TRUE;
}

class Host {
 public:
  Host(FlView* view, GtkOverlay* overlay)
      : flutter_(GTK_WIDGET(view)), overlay_(overlay) {
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    channel_ = fl_method_channel_new(
        fl_engine_get_binary_messenger(fl_view_get_engine(view)),
        "app.velaria/desktop_webview", FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        channel_,
        [](FlMethodChannel*, FlMethodCall* call, gpointer data) {
          static_cast<Host*>(data)->Handle(call);
        },
        this, nullptr);
    g_signal_connect(overlay, "get-child-position", G_CALLBACK(Position), this);
  }

  ~Host() {
    g_signal_handlers_disconnect_by_data(overlay_, this);
    fl_method_channel_set_method_call_handler(channel_, nullptr, nullptr,
                                              nullptr);
    Unmount(false);
    g_object_unref(channel_);
  }

 private:
  static gboolean Position(GtkOverlay*, GtkWidget* child, GdkRectangle* rect,
                           Host* self) {
    if (child != self->web_) return FALSE;
    *rect = self->bounds_;
    return TRUE;
  }

  void Emit(const char* method, const char* key = nullptr,
            const char* value = nullptr) {
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "instanceId", fl_value_new_int(id_));
    if (key) fl_value_set_string_take(args, key, fl_value_new_string(value));
    fl_method_channel_invoke_method(channel_, method, args, nullptr, nullptr,
                                    nullptr);
  }

  static void Message(gpointer, gpointer result, Host* self) {
    auto js = api().webkit_javascript_result_get_js_value(result);
    if (!api().jsc_value_is_string(js)) return;
    g_autofree char* raw = api().jsc_value_to_string(js);
    if (raw) self->Emit("onMessage", "message", raw);
  }

  static void Loaded(GtkWidget*, int event, Host* self) {
    constexpr int kLoadFinished = 3;
    if (event == kLoadFinished) self->Emit("onPageFinished");
  }

  static gboolean Failed(GtkWidget*, int, const char* uri, GError* error,
                         Host* self) {
    if (g_strcmp0(uri, kDocument) == 0) {
      self->Emit("onLoadError", "reason", error->message);
      self->Unmount();
    }
    return TRUE;
  }

  static void Terminated(GtkWidget*, int, Host* self) {
    self->Emit("onLoadError", "reason", "WebKitGTK 网页进程已终止");
    self->Unmount();
  }

  void Unmount(bool restore_focus = true) {
    if (!web_) return;
    g_cancellable_cancel(cancel_);
    g_clear_object(&cancel_);
    g_signal_handlers_disconnect_by_data(web_, this);
    g_signal_handlers_disconnect_by_data(
        api().webkit_web_view_get_user_content_manager(web_), this);
    if (restore_focus && gtk_widget_has_focus(web_))
      gtk_widget_grab_focus(flutter_);
    gtk_widget_destroy(web_);
    web_ = nullptr;
  }

  void Mount(FlValue* args, gint64 id) {
    Unmount();
    id_ = id;
    auto& wk = api();
    auto context = wk.webkit_web_context_new_ephemeral();
    const char* html =
        fl_value_get_string(fl_value_lookup_string(args, "html"));
    const char* csp =
        fl_value_get_string(fl_value_lookup_string(args, "cspHeader"));
    if (!*csp || strpbrk(csp, "\r\n")) csp = "default-src 'none'";
    std::string mount_nonce;
    if (auto nonce_val = fl_value_lookup_string(args, "mountNonce");
        nonce_val && fl_value_get_type(nonce_val) == FL_VALUE_TYPE_STRING) {
      const char* raw_nonce = fl_value_get_string(nonce_val);
      if (raw_nonce && strlen(raw_nonce) == 32 &&
          strspn(raw_nonce, "0123456789abcdef") == 32) {
        mount_nonce = raw_nonce;
      }
    }
    auto page = new Page{g_bytes_new(html, strlen(html)), csp,
                         std::move(mount_nonce),
                         FL_METHOD_CHANNEL(g_object_ref(channel_)), id};
    cancel_ = G_CANCELLABLE(g_object_ref(page->cancel));
    wk.webkit_web_context_register_uri_scheme(
        context, "velaria-app", serve_document, page,
        [](gpointer data) { delete static_cast<Page*>(data); });
    web_ = wk.webkit_web_view_new_with_context(context);
    g_object_unref(context);
    gtk_widget_set_no_show_all(web_, TRUE);
    gtk_overlay_add_overlay(overlay_, web_);
    auto settings = wk.webkit_web_view_get_settings(web_);
    wk.webkit_settings_set_allow_file_access_from_file_urls(settings, FALSE);
    wk.webkit_settings_set_allow_universal_access_from_file_urls(settings,
                                                                 FALSE);
    wk.webkit_settings_set_javascript_can_open_windows_automatically(settings,
                                                                     FALSE);
    wk.webkit_settings_set_enable_developer_extras(settings, FALSE);
    auto manager = wk.webkit_web_view_get_user_content_manager(web_);
    g_signal_connect(manager, "script-message-received::velaria",
                     G_CALLBACK(Message), this);
    if (!wk.webkit_user_content_manager_register_script_message_handler(
            manager, "velaria")) {
      Emit("onLoadError", "reason", "无法注册 WebKitGTK 消息通道");
      Unmount();
      return;
    }
    g_signal_connect(web_, "decide-policy", G_CALLBACK(decide_policy), this);
    g_signal_connect(
        web_, "create",
        G_CALLBACK(+[](GtkWidget*, gpointer, gpointer) -> GtkWidget* {
          return nullptr;
        }),
        this);
    g_signal_connect(web_, "context-menu", G_CALLBACK(gtk_true), this);
    g_signal_connect(web_, "load-changed", G_CALLBACK(Loaded), this);
    g_signal_connect(web_, "load-failed", G_CALLBACK(Failed), this);
    g_signal_connect(web_, "web-process-terminated", G_CALLBACK(Terminated),
                     this);
    SetBackground(args);
    SetBounds(args);
    wk.webkit_web_view_load_uri(web_, kDocument);
  }

  void SetBackground(FlValue* args) {
    auto argb =
        fl_value_get_int(fl_value_lookup_string(args, "backgroundArgb"));
    GdkRGBA color{((argb >> 16) & 255) / 255., ((argb >> 8) & 255) / 255.,
                  (argb & 255) / 255., ((argb >> 24) & 255) / 255.};
    api().webkit_web_view_set_background_color(web_, &color);
  }

  void SetBounds(FlValue* args) {
    auto pixel = [args](const char* key) {
      return static_cast<int>(
          std::lround(fl_value_get_float(fl_value_lookup_string(args, key))));
    };
    bounds_ = {pixel("x"), pixel("y"), pixel("width"), pixel("height")};
    bool visible = fl_value_get_bool(fl_value_lookup_string(args, "visible"));
    gtk_widget_set_visible(web_, visible);
    if (!visible) gtk_widget_grab_focus(flutter_);
    gtk_widget_queue_resize(GTK_WIDGET(overlay_));
  }

  void Handle(FlMethodCall* call) {
    auto method = fl_method_call_get_name(call);
    if (strcmp(method, "isAvailable") == 0) {
      const char* reason = api().failure;
      g_autoptr(FlValue) result = fl_value_new_map();
      fl_value_set_string_take(result, "available", fl_value_new_bool(!reason));
      fl_value_set_string_take(
          result, "backend",
          fl_value_new_string(reason ? "none" : "webkitgtk"));
      if (reason)
        fl_value_set_string_take(result, "reason", fl_value_new_string(reason));
      fl_method_call_respond_success(call, result, nullptr);
      return;
    }
    auto args = fl_method_call_get_args(call);
    auto id = fl_value_get_int(fl_value_lookup_string(args, "instanceId"));
    if (strcmp(method, "mount") == 0) {
      if (api().failure) {
        fl_method_call_respond_error(call, "unavailable", api().failure,
                                     nullptr, nullptr);
        return;
      }
      Mount(args, id);
    } else if (web_ && id == id_) {
      if (strcmp(method, "setBounds") == 0)
        SetBounds(args);
      else if (strcmp(method, "setBackground") == 0)
        SetBackground(args);
      else if (strcmp(method, "unmount") == 0)
        Unmount();
      else if (strcmp(method, "evalJs") == 0) {
        auto script =
            fl_value_get_string(fl_value_lookup_string(args, "script"));
        api().webkit_web_view_evaluate_javascript(
            web_, script, -1, nullptr, nullptr, nullptr, nullptr, nullptr);
      } else {
        fl_method_call_respond_not_implemented(call, nullptr);
        return;
      }
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  }

  GtkWidget* flutter_;
  GtkOverlay* overlay_;
  FlMethodChannel* channel_;
  GCancellable* cancel_ = nullptr;
  GtkWidget* web_ = nullptr;
  GdkRectangle bounds_{};
  gint64 id_ = 0;
};
}  // namespace

void vela_desktop_webview_register(FlView* view, GtkOverlay* overlay) {
  g_signal_connect(overlay, "destroy",
                   G_CALLBACK(+[](GtkWidget*, Host* host) { delete host; }),
                   new Host(view, overlay));
}
