#include "video_player.h"

#include <gst/app/gstappsink.h>
#include <gst/gst.h>
#include <gst/video/video.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

// Only the latest decoded frame and the frame borrowed by Flutter are retained.
// RGBA is copied row by row because decoder strides need not equal width * 4.
constexpr size_t kMaxFrameBytes = 64 * 1024 * 1024;
struct Frames {
  std::mutex mutex;
  std::vector<uint8_t> latest;
  std::vector<uint8_t> displayed;
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t displayed_width = 0;
  uint32_t displayed_height = 0;
  bool updated = false;
};

typedef struct _VelaVideoTexture {
  FlPixelBufferTexture parent_instance;
  Frames* frames;
} VelaVideoTexture;
typedef struct _VelaVideoTextureClass {
  FlPixelBufferTextureClass parent_class;
} VelaVideoTextureClass;

G_DEFINE_TYPE(VelaVideoTexture, vela_video_texture,
              fl_pixel_buffer_texture_get_type())

gboolean copy_pixels(FlPixelBufferTexture* texture, const uint8_t** buffer,
                     uint32_t* width, uint32_t* height, GError**) {
  auto* frames = reinterpret_cast<VelaVideoTexture*>(texture)->frames;
  std::lock_guard<std::mutex> lock(frames->mutex);
  if (frames->updated) {
    frames->displayed.swap(frames->latest);
    frames->displayed_width = frames->width;
    frames->displayed_height = frames->height;
    frames->updated = false;
  }
  if (frames->displayed.empty()) return FALSE;
  *buffer = frames->displayed.data();
  *width = frames->displayed_width;
  *height = frames->displayed_height;
  return TRUE;
}

void texture_finalize(GObject* object) {
  delete reinterpret_cast<VelaVideoTexture*>(object)->frames;
  G_OBJECT_CLASS(vela_video_texture_parent_class)->finalize(object);
}

void vela_video_texture_class_init(VelaVideoTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = copy_pixels;
  G_OBJECT_CLASS(klass)->finalize = texture_finalize;
}

void vela_video_texture_init(VelaVideoTexture* self) {
  self->frames = new Frames();
}

class Player : public std::enable_shared_from_this<Player> {
 public:
  Player(FlBinaryMessenger* messenger, FlTextureRegistrar* registrar)
      : messenger_(messenger), registrar_(registrar) {}
  ~Player() { Dispose(); }

  bool Create(const char* path, std::string* error) {
    self_ = shared_from_this();
    pipeline_ = gst_element_factory_make("playbin", nullptr);
    sink_ = gst_element_factory_make("appsink", nullptr);
    if (pipeline_ == nullptr || sink_ == nullptr) {
      *error = "视频播放组件未就绪，请重新安装应用。";
      return false;
    }
    // Keep our references separate from the references owned by playbin.
    gst_object_ref_sink(pipeline_);
    gst_object_ref_sink(sink_);
    g_autoptr(GstCaps) caps = gst_caps_new_simple(
        "video/x-raw", "format", G_TYPE_STRING, "RGBA", nullptr);
    g_object_set(sink_, "caps", caps, "max-buffers", 1u, "drop", TRUE,
                 "sync", TRUE, "enable-last-sample", FALSE, nullptr);
    g_autofree gchar* uri = gst_filename_to_uri(path, nullptr);
    if (uri == nullptr) {
      *error = "视频文件路径无法识别，请重新选择。";
      return false;
    }
    g_object_set(pipeline_, "uri", uri, "video-sink", sink_, nullptr);
    texture_ = reinterpret_cast<VelaVideoTexture*>(
        g_object_new(vela_video_texture_get_type(), nullptr));
    if (!fl_texture_registrar_register_texture(registrar_, FL_TEXTURE(texture_))) {
      *error = "视频画面暂时无法显示，请重试。";
      return false;
    }
    registered_ = true;
    id_ = fl_texture_get_id(FL_TEXTURE(texture_));
    const std::string name = "app.velaria/video/events/" + std::to_string(id_);
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    events_ = fl_event_channel_new(messenger_, name.c_str(), FL_METHOD_CODEC(codec));
    fl_event_channel_set_stream_handlers(events_, Listen, Cancel, this, nullptr);
    GstAppSinkCallbacks callbacks = {};
    callbacks.new_preroll = Preroll;
    callbacks.new_sample = Sample;
    gst_app_sink_set_callbacks(GST_APP_SINK(sink_), &callbacks, this, nullptr);
    g_autoptr(GstBus) bus = gst_element_get_bus(pipeline_);
    bus_source_ = gst_bus_add_watch(bus, Bus, this);
    if (gst_element_set_state(pipeline_, GST_STATE_PAUSED) == GST_STATE_CHANGE_FAILURE) {
      *error = "视频暂时无法打开，请重新选择视频或重试。";
      return false;
    }
    return true;
  }

  int64_t id() const { return id_; }

  void Dispose() {
    if (closed_.exchange(true)) return;
    if (bus_source_ != 0) {
      g_source_remove(bus_source_);
      bus_source_ = 0;
    }
    if (events_ != nullptr) {
      listening_ = false;
      fl_event_channel_set_stream_handlers(events_, nullptr, nullptr, nullptr, nullptr);
    }
    // NULL waits for streaming threads to finish before their pointers or the
    // texture can be released. Idle frame notifications hold weak ownership.
    if (pipeline_ != nullptr) gst_element_set_state(pipeline_, GST_STATE_NULL);
    if (sink_ != nullptr) {
      GstAppSinkCallbacks callbacks = {};
      gst_app_sink_set_callbacks(GST_APP_SINK(sink_), &callbacks, nullptr, nullptr);
    }
    if (registered_) {
      fl_texture_registrar_unregister_texture(registrar_, FL_TEXTURE(texture_));
      registered_ = false;
    }
    g_clear_object(&events_);
    g_clear_object(&texture_);
    gst_clear_object(&pipeline_);
    gst_clear_object(&sink_);
  }

  bool Play(bool playing) {
    requested_playing_ = playing;
    if (playing && completed_) {
      if (!Seek(0)) return false;
    }
    return gst_element_set_state(pipeline_, playing && !buffering_
                                               ? GST_STATE_PLAYING
                                               : GST_STATE_PAUSED) !=
           GST_STATE_CHANGE_FAILURE;
  }

  int64_t Position() const {
    gint64 position = 0;
    if (!gst_element_query_position(pipeline_, GST_FORMAT_TIME, &position)) return 0;
    return std::max<int64_t>(0, position / GST_MSECOND);
  }

  bool Seek(int64_t milliseconds) {
    if (milliseconds < 0 ||
        milliseconds > std::numeric_limits<int64_t>::max() / GST_MSECOND) {
      return false;
    }
    const gint64 position = duration_ > 0
        ? std::min<int64_t>(milliseconds, duration_) * GST_MSECOND
        : milliseconds * GST_MSECOND;
    if (!gst_element_seek(pipeline_, speed_, GST_FORMAT_TIME,
                          static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE),
                          GST_SEEK_TYPE_SET, position, GST_SEEK_TYPE_NONE, GST_CLOCK_TIME_NONE)) {
      return false;
    }
    completed_ = false;
    return true;
  }

  bool Speed(double value) {
    if (!std::isfinite(value) || value <= 0) return false;
    const double previous = speed_;
    speed_ = value;
    if (Seek(Position())) return true;
    speed_ = previous;
    return false;
  }

  bool Volume(double value) {
    if (!std::isfinite(value) || value < 0 || value > 1) return false;
    g_object_set(pipeline_, "volume", value, nullptr);
    return true;
  }

  void Loop(bool value) { looping_ = value; }

 private:
  static FlMethodErrorResponse* Listen(FlEventChannel*, FlValue*, gpointer data) {
    auto* self = static_cast<Player*>(data);
    self->listening_ = true;
    self->PublishInitialized();
    if (!self->error_.empty()) self->PublishError();
    return nullptr;
  }

  static FlMethodErrorResponse* Cancel(FlEventChannel*, FlValue*, gpointer data) {
    static_cast<Player*>(data)->listening_ = false;
    return nullptr;
  }

  static GstFlowReturn Preroll(GstAppSink* sink, gpointer data) {
    return static_cast<Player*>(data)->Frame(gst_app_sink_pull_preroll(sink));
  }

  static GstFlowReturn Sample(GstAppSink* sink, gpointer data) {
    return static_cast<Player*>(data)->Frame(gst_app_sink_pull_sample(sink));
  }

  GstFlowReturn Frame(GstSample* sample) {
    if (sample == nullptr) return GST_FLOW_EOS;
    if (closed_.load()) {
      gst_sample_unref(sample);
      return GST_FLOW_FLUSHING;
    }
    GstVideoInfo info;
    gst_video_info_init(&info);
    GstVideoFrame frame;
    const bool mapped = gst_video_info_from_caps(&info, gst_sample_get_caps(sample)) &&
        GST_VIDEO_INFO_FORMAT(&info) == GST_VIDEO_FORMAT_RGBA &&
        gst_video_frame_map(&frame, &info, gst_sample_get_buffer(sample), GST_MAP_READ);
    if (!mapped) {
      gst_sample_unref(sample);
      return GST_FLOW_ERROR;
    }
    const size_t width = GST_VIDEO_INFO_WIDTH(&info);
    const size_t height = GST_VIDEO_INFO_HEIGHT(&info);
    const bool valid = width > 0 && height > 0 &&
        width <= kMaxFrameBytes / 4 / height;
    if (!valid) {
      gst_video_frame_unmap(&frame);
      gst_sample_unref(sample);
      return GST_FLOW_ERROR;
    }
    {
      auto* frames = texture_->frames;
      std::lock_guard<std::mutex> lock(frames->mutex);
      frames->latest.resize(width * height * 4);
      const auto* pixels = static_cast<const uint8_t*>(GST_VIDEO_FRAME_PLANE_DATA(&frame, 0));
      const auto stride = GST_VIDEO_FRAME_PLANE_STRIDE(&frame, 0);
      for (size_t row = 0; row < height; ++row) {
        std::memcpy(frames->latest.data() + row * width * 4,
                    pixels + static_cast<ptrdiff_t>(row) * stride, width * 4);
      }
      frames->width = static_cast<uint32_t>(width);
      frames->height = static_cast<uint32_t>(height);
      frames->updated = true;
    }
    gst_video_frame_unmap(&frame);
    gst_sample_unref(sample);
    if (!frame_pending_.exchange(true)) {
      // The host can begin destruction while a final sample is in flight.
      // Copy the established weak identity instead of acquiring shared
      // ownership after the last owner has entered Dispose().
      auto* weak = new std::weak_ptr<Player>(self_);
      g_idle_add_full(G_PRIORITY_DEFAULT, [](gpointer data) -> gboolean {
        const auto self = static_cast<std::weak_ptr<Player>*>(data)->lock();
        if (self == nullptr || self->closed_.load()) return G_SOURCE_REMOVE;
        self->frame_pending_.store(false);
        self->PublishInitialized();
        fl_texture_registrar_mark_texture_frame_available(
            self->registrar_, FL_TEXTURE(self->texture_));
        return G_SOURCE_REMOVE;
      }, weak, [](gpointer data) { delete static_cast<std::weak_ptr<Player>*>(data); });
    }
    return GST_FLOW_OK;
  }

  static gboolean Bus(GstBus*, GstMessage* message, gpointer data) {
    auto* self = static_cast<Player*>(data);
    if (self->closed_.load()) return G_SOURCE_REMOVE;
    switch (GST_MESSAGE_TYPE(message)) {
      case GST_MESSAGE_ERROR: {
        g_autoptr(GError) error = nullptr;
        g_autofree gchar* debug = nullptr;
        gst_message_parse_error(message, &error, &debug);
        self->error_ = error != nullptr ? error->message : "GStreamer playback failed";
        self->requested_playing_ = false;
        gst_element_set_state(self->pipeline_, GST_STATE_PAUSED);
        self->PublishError();
        break;
      }
      case GST_MESSAGE_EOS:
        if (self->looping_ && self->requested_playing_ && self->Seek(0)) {
          gst_element_set_state(self->pipeline_, GST_STATE_PLAYING);
        } else {
          self->completed_ = true;
          self->requested_playing_ = false;
          gst_element_set_state(self->pipeline_, GST_STATE_PAUSED);
          self->Send("completed");
        }
        break;
      case GST_MESSAGE_ASYNC_DONE:
      case GST_MESSAGE_DURATION_CHANGED:
        self->PublishInitialized();
        break;
      case GST_MESSAGE_STATE_CHANGED:
        if (GST_MESSAGE_SRC(message) == GST_OBJECT(self->pipeline_)) {
          GstState old_state, state, pending;
          gst_message_parse_state_changed(message, &old_state, &state, &pending);
          if (state == GST_STATE_PAUSED || state == GST_STATE_PLAYING) {
            self->PublishInitialized();
            self->Send("isPlayingStateUpdate", state == GST_STATE_PLAYING);
          }
        }
        break;
      case GST_MESSAGE_BUFFERING: {
        gint percent = 0;
        gst_message_parse_buffering(message, &percent);
        const bool buffering = percent < 100;
        if (buffering != self->buffering_) {
          self->buffering_ = buffering;
          self->Send(buffering ? "bufferingStart" : "bufferingEnd");
          if (self->requested_playing_) {
            gst_element_set_state(self->pipeline_, buffering ? GST_STATE_PAUSED : GST_STATE_PLAYING);
          }
        }
        break;
      }
      default:
        break;
    }
    return G_SOURCE_CONTINUE;
  }

  void PublishInitialized() {
    if (initialized_ || !listening_ || closed_.load()) return;
    gint64 duration = 0;
    if (!gst_element_query_duration(pipeline_, GST_FORMAT_TIME, &duration) || duration <= 0) return;
    auto* frames = texture_->frames;
    std::lock_guard<std::mutex> lock(frames->mutex);
    if (frames->width == 0 || frames->height == 0) return;
    duration_ = duration / GST_MSECOND;
    g_autoptr(FlValue) event = fl_value_new_map();
    fl_value_set_string_take(event, "event", fl_value_new_string("initialized"));
    fl_value_set_string_take(event, "duration", fl_value_new_int(duration_));
    fl_value_set_string_take(event, "width", fl_value_new_int(frames->width));
    fl_value_set_string_take(event, "height", fl_value_new_int(frames->height));
    initialized_ = true;
    fl_event_channel_send(events_, event, nullptr, nullptr);
  }

  void PublishError() {
    if (listening_ && !closed_.load()) {
      g_autoptr(FlValue) details = fl_value_new_string(error_.c_str());
      fl_event_channel_send_error(events_, "video.playback",
          "视频暂时无法播放，请重新选择视频或重试。", details, nullptr, nullptr);
    }
  }

  void Send(const char* type, bool playing = false) {
    if (!listening_ || closed_.load()) return;
    g_autoptr(FlValue) event = fl_value_new_map();
    fl_value_set_string_take(event, "event", fl_value_new_string(type));
    if (std::strcmp(type, "isPlayingStateUpdate") == 0) {
      fl_value_set_string_take(event, "isPlaying", fl_value_new_bool(playing));
    }
    fl_event_channel_send(events_, event, nullptr, nullptr);
  }

  FlBinaryMessenger* messenger_;
  FlTextureRegistrar* registrar_;
  GstElement* pipeline_ = nullptr;
  GstElement* sink_ = nullptr;
  VelaVideoTexture* texture_ = nullptr;
  FlEventChannel* events_ = nullptr;
  guint bus_source_ = 0;
  int64_t id_ = 0;
  int64_t duration_ = 0;
  double speed_ = 1;
  bool registered_ = false;
  bool initialized_ = false;
  bool listening_ = false;
  bool requested_playing_ = false;
  bool completed_ = false;
  bool buffering_ = false;
  bool looping_ = false;
  std::string error_;
  std::weak_ptr<Player> self_;
  std::atomic<bool> closed_{false};
  std::atomic<bool> frame_pending_{false};
};

class VideoHost {
 public:
  explicit VideoHost(FlView* view) {
    auto* engine = fl_view_get_engine(view);
    messenger_ = FL_BINARY_MESSENGER(g_object_ref(fl_engine_get_binary_messenger(engine)));
    registrar_ = FL_TEXTURE_REGISTRAR(g_object_ref(fl_engine_get_texture_registrar(engine)));
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    channel_ = fl_method_channel_new(messenger_, "app.velaria/video", FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(channel_, Call, this, nullptr);
  }

  ~VideoHost() {
    fl_method_channel_set_method_call_handler(channel_, nullptr, nullptr, nullptr);
    players_.clear();
    g_clear_object(&channel_);
    g_clear_object(&registrar_);
    g_clear_object(&messenger_);
  }

 private:
  static void Failure(FlMethodCall* call, const char* code, const char* message) {
    fl_method_call_respond_error(call, code, message, nullptr, nullptr);
  }

  static void Call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
    static_cast<VideoHost*>(data)->Handle(call);
  }

  void Handle(FlMethodCall* call) {
    const char* method = fl_method_call_get_name(call);
    if (std::strcmp(method, "init") == 0) {
      players_.clear();
      fl_method_call_respond_success(call, nullptr, nullptr);
      return;
    }
    FlValue* args = fl_method_call_get_args(call);
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
      Failure(call, "video.arguments", "视频操作无法识别，请重新打开视频。");
      return;
    }
    if (std::strcmp(method, "create") == 0) {
      FlValue* path = fl_value_lookup_string(args, "path");
      if (path == nullptr || fl_value_get_type(path) != FL_VALUE_TYPE_STRING ||
          !g_path_is_absolute(fl_value_get_string(path)) ||
          !g_file_test(fl_value_get_string(path), G_FILE_TEST_IS_REGULAR)) {
        Failure(call, "video.source", "视频文件无法读取，请重新选择。");
        return;
      }
      auto player = std::make_shared<Player>(messenger_, registrar_);
      std::string error;
      if (!player->Create(fl_value_get_string(path), &error)) {
        Failure(call, "video.open", error.c_str());
        return;
      }
      const auto id = player->id();
      players_.emplace(id, player);
      g_autoptr(FlValue) result = fl_value_new_int(id);
      fl_method_call_respond_success(call, result, nullptr);
      return;
    }
    FlValue* identifier = fl_value_lookup_string(args, "playerId");
    if (identifier == nullptr || fl_value_get_type(identifier) != FL_VALUE_TYPE_INT) {
      Failure(call, "video.arguments", "视频操作无法识别，请重新打开视频。");
      return;
    }
    const auto id = fl_value_get_int(identifier);
    const auto found = players_.find(id);
    if (std::strcmp(method, "dispose") == 0) {
      if (found != players_.end()) {
        found->second->Dispose();
        players_.erase(found);
      }
      fl_method_call_respond_success(call, nullptr, nullptr);
      return;
    }
    if (found == players_.end()) {
      Failure(call, "video.closed", "视频已关闭，请重新打开。");
      return;
    }
    auto& player = found->second;
    FlValue* value = fl_value_lookup_string(args, "value");
    const bool number = value != nullptr &&
        (fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT || fl_value_get_type(value) == FL_VALUE_TYPE_INT);
    const double numeric = number ? fl_value_get_type(value) == FL_VALUE_TYPE_INT
        ? static_cast<double>(fl_value_get_int(value)) : fl_value_get_float(value) : 0;
    bool success = false;
    if (std::strcmp(method, "play") == 0) {
      success = player->Play(true);
    } else if (std::strcmp(method, "pause") == 0) {
      success = player->Play(false);
    } else if (std::strcmp(method, "getPosition") == 0) {
      g_autoptr(FlValue) result = fl_value_new_int(player->Position());
      fl_method_call_respond_success(call, result, nullptr);
      return;
    } else if (std::strcmp(method, "seekTo") == 0 && value != nullptr &&
               fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
      success = player->Seek(fl_value_get_int(value));
    } else if (std::strcmp(method, "setVolume") == 0 && number) {
      success = player->Volume(numeric);
    } else if (std::strcmp(method, "setPlaybackSpeed") == 0 && number) {
      success = player->Speed(numeric);
    } else if (std::strcmp(method, "setLooping") == 0 && value != nullptr &&
               fl_value_get_type(value) == FL_VALUE_TYPE_BOOL) {
      player->Loop(fl_value_get_bool(value));
      success = true;
    } else {
      fl_method_call_respond_not_implemented(call, nullptr);
      return;
    }
    if (success) {
      fl_method_call_respond_success(call, nullptr, nullptr);
    } else {
      Failure(call, "video.operation", "视频操作暂时未完成，请重试。");
    }
  }

  FlBinaryMessenger* messenger_ = nullptr;
  FlTextureRegistrar* registrar_ = nullptr;
  FlMethodChannel* channel_ = nullptr;
  std::map<int64_t, std::shared_ptr<Player>> players_;
};

}  // namespace

void vela_video_player_register(FlView* view) {
  if (g_object_get_data(G_OBJECT(view), "vela-video-player") != nullptr) return;
  gst_init(nullptr, nullptr);
  g_object_set_data_full(G_OBJECT(view), "vela-video-player", new VideoHost(view),
                        [](gpointer data) { delete static_cast<VideoHost*>(data); });
}
