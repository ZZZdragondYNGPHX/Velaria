#include "my_application.h"
#include "desktop_entry.h"

int main(int argc, char** argv) {
  const int desktop_result = handle_desktop_entry(argc, argv);
  if (desktop_result >= 0) return desktop_result;
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
