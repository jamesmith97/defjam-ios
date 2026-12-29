/*
 * ios_bridge.h -- what the game's host code and the UIKit files (src/ios) ask of each other.
 * Only C types: the runtime's Win32 vocabulary and Objective-C both define BOOL.
 */
#ifndef DEFJAM_IOS_BRIDGE_H
#define DEFJAM_IOS_BRIDGE_H

#include "touch_layout.h"

#ifdef __cplusplus
extern "C" {
#endif

/* ios_setup.m. Makes the app's Documents folder current and DEFJAM_DATA, shows the launcher, and
 * returns when the player starts the game: game/default.xbe is then the one this app was built
 * from. On the first thread. The launcher stays on screen until ios_setup_dismiss. */
void ios_setup_run(void);
void ios_setup_dismiss(void);

/* touch_view.m, all on the first thread. */
void ios_game_ended(void);                      /* by itself, not by a crash (report_sheet.m) */
void ios_touch_attach(void *ui_window);         /* the UIWindow the game is drawn in */
void ios_touch_overlay_open(int open);          /* the settings screen is up: hide the pad */
int  ios_touch_take_settings_tap(void);         /* 1 once each time the game's own settings screen is asked for */
void ios_settings_open(void);                   /* what the gear does */
void ios_picture_size(int *w, int *h);          /* the shape of the picture the player chose */

/* performance_hud.m: a frame reached the screen; from any thread. */
void ios_frame_shown(void);

/* ios_bridge.c: what the fingers press, to the input layer. */
void ios_bridge_pad(const TouchReport *report);

/* src/hooks/pc_settings_catalog.c; the values are read and changed through recomp_settings.h. */
int  pc_settings_open(const char *path);
void pc_settings_save(void);

#ifdef __cplusplus
}
#endif

#endif
