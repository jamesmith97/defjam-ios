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

/* ios_setup.m. Makes the app's Documents folder current and DEFJAM_DATA, and does not return
 * until game/default.xbe there is the one this app was built from. On the first thread. */
void ios_setup_run(void);

/* touch_view.m, all on the first thread but the last. */
void ios_touch_attach(void *ui_window);         /* the UIWindow the game is drawn in */
void ios_touch_overlay_open(int open);          /* the settings screen is up: hide the pad */
int  ios_touch_take_settings_tap(void);         /* 1 once per tap on the settings button */

/* ios_bridge.c: what the fingers press, to the input layer. */
void ios_bridge_pad(const TouchReport *report);

#ifdef __cplusplus
}
#endif

#endif
