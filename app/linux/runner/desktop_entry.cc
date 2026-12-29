#include "desktop_entry.h"

#include <glib.h>
#include <glib/gstdio.h>
#include <gio/gdesktopappinfo.h>
#include <sys/stat.h>

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <string>

namespace {
constexpr char kGroup[] = "Desktop Entry";
constexpr char kManaged[] = "X-Velaria-Managed";
constexpr char kExecutable[] = "X-Velaria-ExecutableURI";

// Optional machine output shares the same operations and exit status as the CLI.
std::string json_text(const char* value) {
  g_autofree char* valid = g_utf8_make_valid(value ? value : "", -1);
  std::string result = "\"";
  for (const unsigned char* cursor =
           reinterpret_cast<const unsigned char*>(valid); *cursor; ++cursor) {
    if (*cursor == '"' || *cursor == '\\') {
      result += '\\';
      result += *cursor;
    } else if (*cursor < 0x20) {
      char escaped[7];
      std::snprintf(escaped, sizeof(escaped), "\\u%04x", *cursor);
      result += escaped;
    } else {
      result += *cursor;
    }
  }
  return result + '"';
}

int reply(bool machine, bool success, const char* reason,
          const char* message, const char* detail = nullptr) {
  if (machine) {
    g_print("{\"version\":1,\"ok\":%s,\"reason\":%s,\"message\":%s,\"details\":%s}\n",
            success ? "true" : "false", json_text(reason).c_str(),
            json_text(message).c_str(), json_text(detail).c_str());
  } else if (success) {
    g_print("%s\n", message);
  } else {
    g_printerr("%s%s%s\n", message, detail ? "\n" : "", detail ? detail : "");
  }
  return success ? 0 : 1;
}

bool register_links(const char* entry, GError** error) {
  g_autoptr(GDesktopAppInfo) app = g_desktop_app_info_new_from_filename(entry);
  return app != nullptr && g_app_info_set_as_default_for_type(
      G_APP_INFO(app), "x-scheme-handler/velaria", error);
}

// Desktop Exec quoting is separate from GKeyFile string escaping. The latter
// is applied by g_key_file_set_string; percent signs are field-code literals.
std::string argument(const char* value) {
  std::string result = "\"";
  for (const char* cursor = value; *cursor; ++cursor) {
    if (*cursor == '%') {
      result += "%%";
    } else {
      if (*cursor == '"' || *cursor == '\\' || *cursor == '$' ||
          *cursor == '`') {
        result += '\\';
      }
      result += *cursor;
    }
  }
  return result + '"';
}

// Keep displaced generated entries outside the applications search directory.
// The application and its user content are never part of this operation.
bool retain_entry(const char* entry, bool remove, GError** error) {
  g_autofree char* directory = g_build_filename(
      g_get_user_data_dir(), "velaria", "menu-backups", nullptr);
  if (g_mkdir_with_parents(directory, 0700) != 0) {
    g_set_error(error, G_FILE_ERROR, g_file_error_from_errno(errno), "%s",
                g_strerror(errno));
    return false;
  }
  g_autofree char* identity = g_uuid_string_random();
  g_autofree char* name = g_strconcat(identity, ".desktop", nullptr);
  g_autofree char* backup = g_build_filename(directory, name, nullptr);
  if (remove) {
    if (g_rename(entry, backup) != 0) {
      g_set_error(error, G_FILE_ERROR, g_file_error_from_errno(errno), "%s",
                  g_strerror(errno));
      return false;
    }
    return true;
  }
  g_autofree char* contents = nullptr;
  gsize size = 0;
  if (!g_file_get_contents(entry, &contents, &size, error)) return false;
  const auto flags = static_cast<GFileSetContentsFlags>(
      G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE);
  return g_file_set_contents_full(backup, contents, size, flags, 0600, error);
}
}  // namespace

int handle_desktop_entry(int argc, char** argv) {
  const bool machine = argc == 3 && g_str_equal(argv[2], "--desktop-json");
  if (argc != 2 && !machine) return -1;
  const bool status = g_str_equal(argv[1], "--desktop-status");
  const bool install = g_str_equal(argv[1], "--desktop-install");
  const bool remove = g_str_equal(argv[1], "--desktop-remove");
  if (!status && !install && !remove) return -1;

  const auto fail = [machine](const char* reason, const char* message,
                              const char* detail = nullptr) {
    return reply(machine, false, reason, message, detail);
  };
  g_autoptr(GError) error = nullptr;
  g_autofree char* executable = g_file_read_link("/proc/self/exe", &error);
  if (!executable) return fail("executable_unavailable", "无法确定当前应用的位置。", error->message);
  g_autofree char* executable_uri =
      g_filename_to_uri(executable, nullptr, &error);
  if (!executable_uri)
    return fail("executable_path", "当前应用路径无法用于菜单入口。", error->message);
  g_autofree char* directory =
      g_build_filename(g_get_user_data_dir(), "applications", nullptr);
  g_autofree char* entry =
      g_build_filename(directory, APPLICATION_ID ".desktop", nullptr);
  g_autoptr(GKeyFile) previous = g_key_file_new();
  GStatBuf info;
  const bool exists = g_lstat(entry, &info) == 0;
  if (!exists && errno != ENOENT)
    return fail("read_failed", "暂时无法读取应用菜单入口。", g_strerror(errno));
  if (exists) {
    if (!S_ISREG(info.st_mode) ||
        !g_key_file_load_from_file(previous, entry, G_KEY_FILE_NONE, &error) ||
        g_key_file_get_integer(previous, kGroup, kManaged, nullptr) != 1) {
      return fail("unmanaged_entry", "应用菜单中已有其他同名入口，已保留原文件。", entry);
    }
  }
  if (status) {
    g_autofree char* saved =
        exists ? g_key_file_get_string(previous, kGroup, kExecutable, nullptr)
               : nullptr;
    const char* state = !exists ? "missing"
                        : g_strcmp0(saved, executable_uri) == 0 ? "installed"
                                                               : "elsewhere";
    return reply(machine, true, state, state);
  }
  if (remove) {
    if (exists && !retain_entry(entry, true, &error))
      return fail("remove_failed", "菜单入口暂时未能移除。", error->message);
    return reply(machine, true, "removed", "已移除应用菜单入口。");
  }

  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_string(file, kGroup, "Type", "Application");
  g_key_file_set_string(file, kGroup, "Version", "1.0");
  g_key_file_set_string(file, kGroup, "Name", "Velaria");
  g_key_file_set_string(file, kGroup, "GenericName", "互动作品与创作");
  g_key_file_set_string(file, kGroup, "Comment", "游玩和创作互动世界");
  // Exec itself is ASCII-only and forbids '=' in argv[0]. Encode the path
  // as octal bytes in a fixed command, never as executable shell syntax. The
  // trailing sentinel preserves even trailing newlines during substitution.
  std::string encoded;
  for (const unsigned char* cursor =
           reinterpret_cast<const unsigned char*>(executable);
       *cursor; ++cursor) {
    char byte[5];
    std::snprintf(byte, sizeof(byte), "\\%03o", *cursor);
    encoded += byte;
  }
  const std::string script = "vela_menu_executable=$(printf '" + encoded +
                             "x'); exec \"${vela_menu_executable%x}\" \"$@\"";
  const std::string command = "/bin/sh -c " + argument(script.c_str()) + " velaria %U";
  g_key_file_set_string(file, kGroup, "Exec", command.c_str());
  g_key_file_set_string(file, kGroup, "Icon", "applications-games");
  g_key_file_set_string(file, kGroup, "Categories", "Game;");
  g_key_file_set_string(file, kGroup, "MimeType", "x-scheme-handler/velaria;");
  g_key_file_set_string(file, kGroup, "Keywords",
                        "Velaria;互动;创作;");
  g_key_file_set_string(file, kGroup, "StartupWMClass", APPLICATION_ID);
  g_key_file_set_boolean(file, kGroup, "Terminal", false);
  g_key_file_set_boolean(file, kGroup, "StartupNotify", true);
  g_key_file_set_integer(file, kGroup, kManaged, 1);
  g_key_file_set_string(file, kGroup, kExecutable, executable_uri);
  gsize size = 0;
  g_autofree char* contents = g_key_file_to_data(file, &size, &error);
  if (!contents) return fail("generate_failed", "菜单入口暂时无法生成。", error->message);
  if (exists) {
    gsize old_size = 0;
    g_autofree char* old = g_key_file_to_data(previous, &old_size, nullptr);
    if (old_size == size && std::memcmp(old, contents, size) == 0) {
      if (!register_links(entry, &error))
        return fail("links_failed", "舞台链接入口暂时未能登记，请重试。", error ? error->message : nullptr);
      return reply(machine, true, "already_installed", "应用菜单入口已指向当前版本。");
    }
  }
  if (g_mkdir_with_parents(directory, 0755) != 0)
    return fail("directory_failed", "无法创建应用菜单目录。", g_strerror(errno));
  if (exists && !retain_entry(entry, false, &error))
    return fail("backup_failed", "原菜单入口暂时无法更新。", error->message);
  const auto flags = static_cast<GFileSetContentsFlags>(
      G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE);
  if (!g_file_set_contents_full(entry, contents, size, flags, 0644, &error)) {
    return fail("write_failed", "菜单入口暂时未能保存，可以重试。", error->message);
  }
  if (!register_links(entry, &error))
    return fail("saved_links_failed", "菜单已保存，舞台链接入口暂时未能登记，请重试。", error ? error->message : nullptr);
  return reply(machine, true, "installed", "已将当前版本添加到应用菜单。");
}
