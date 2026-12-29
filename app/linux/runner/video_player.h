#ifndef VELA_VIDEO_PLAYER_H_
#define VELA_VIDEO_PLAYER_H_

#include <flutter_linux/flutter_linux.h>

// One host per Flutter view; released with the view and safe across hot restart.
void vela_video_player_register(FlView* view);

#endif
