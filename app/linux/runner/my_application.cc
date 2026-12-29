#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "desktop_webview.h"
#include "video_player.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* links;
  gchar* pending_link;
  gboolean links_ready;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void link_method_call(FlMethodChannel*, FlMethodCall* call,
                             gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (g_strcmp0(fl_method_call_get_name(call), "listen") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  self->links_ready = TRUE;
  g_autoptr(FlValue) pending = self->pending_link
      ? fl_value_new_string(self->pending_link) : fl_value_new_null();
  fl_method_call_respond_success(call, pending, nullptr);
  g_clear_pointer(&self->pending_link, g_free);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* active = gtk_application_get_active_window(GTK_APPLICATION(application));
  if (active != nullptr) {
    gtk_window_present(active);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Velaria");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Velaria");
  }

  gtk_window_set_default_size(window, 1360, 860);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  // Keep UI frame scheduling off GTK's platform task queue.
  fl_dart_project_set_ui_thread_policy(
      project, FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  GtkWidget* overlay = gtk_overlay_new();
  gtk_container_add(GTK_CONTAINER(overlay), GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), overlay);
  gtk_widget_show(overlay);

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  vela_video_player_register(view);
  vela_desktop_webview_register(view, GTK_OVERLAY(overlay));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->links = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "app.velaria/links", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->links, link_method_call,
                                            self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// GApplication forwards URI launches to the existing process over D-Bus.
static void my_application_open(GApplication* application, GFile** files,
                                gint count, const gchar*) {
  MyApplication* self = MY_APPLICATION(application);
  if (count > 0) {
    g_autofree gchar* uri = g_file_get_uri(files[count - 1]);
    if (self->links_ready && self->links != nullptr) {
      g_autoptr(FlValue) value = fl_value_new_string(uri);
      fl_method_channel_invoke_method(self->links, "open", value, nullptr,
                                      nullptr, nullptr);
    } else {
      g_free(self->pending_link);
      self->pending_link = g_strdup(uri);
    }
  }
  g_application_activate(application);
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_autoptr(GPtrArray) files = g_ptr_array_new_with_free_func(g_object_unref);
  for (gchar** arg = *arguments + 1; *arg != nullptr; ++arg) {
    if (g_str_has_prefix(*arg, "velaria:")) {
      g_ptr_array_add(files, g_file_new_for_uri(*arg));
    }
  }
  if (files->len > 0) {
    g_application_open(application, reinterpret_cast<GFile**>(files->pdata),
                       files->len, "");
  } else {
    g_application_activate(application);
  }
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // Register bundled audio codecs before Flutter creates the audio plugin.
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable != nullptr) {
    g_autofree gchar* directory = g_path_get_dirname(executable);
    g_autofree gchar* tools = g_build_filename(directory, "tools", nullptr);
    if (g_file_test(tools, G_FILE_TEST_IS_DIR)) {
      const gchar* previous = g_getenv("PATH");
      g_autofree gchar* path = previous != nullptr && *previous
          ? g_strconcat(tools, G_SEARCHPATH_SEPARATOR_S, previous, nullptr)
          : g_strdup(tools);
      g_setenv("PATH", path, TRUE);
    }
    g_autofree gchar* plugins = g_build_filename(directory, "lib", "gstreamer-1.0", nullptr);
    if (g_file_test(plugins, G_FILE_TEST_IS_DIR)) {
      const gchar* previous = g_getenv("GST_PLUGIN_PATH_1_0");
      if (previous == nullptr) previous = g_getenv("GST_PLUGIN_PATH");
      g_autofree gchar* path = previous != nullptr && *previous
          ? g_strconcat(plugins, G_SEARCHPATH_SEPARATOR_S, previous, nullptr)
          : g_strdup(plugins);
      g_setenv("GST_PLUGIN_PATH_1_0", path, TRUE);
    }
  }

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->pending_link, g_free);
  g_clear_object(&self->links);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  // A restored backup or an explicit development data directory must remain an
  // independent process. Ordinary menu launches reuse the current application.
  const gchar* data_directory = g_getenv("VELARIA_DATA_DIR");
  const auto flags = static_cast<GApplicationFlags>(
      G_APPLICATION_HANDLES_OPEN |
      (data_directory != nullptr && *data_directory ? G_APPLICATION_NON_UNIQUE : 0));
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     flags, nullptr));
}
