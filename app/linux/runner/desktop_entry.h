#ifndef VELARIA_DESKTOP_ENTRY_H_
#define VELARIA_DESKTOP_ENTRY_H_

// Returns -1 for normal application arguments, otherwise a helper exit status.
// These commands run before GTK/Flutter initialization and require no display.
int handle_desktop_entry(int argc, char** argv);

#endif
