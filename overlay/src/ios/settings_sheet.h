/* settings_sheet.h -- the few settings a player changes, in large rows: from the launcher and the game's gear. */
#ifndef DEFJAM_SETTINGS_SHEET_H
#define DEFJAM_SETTINGS_SHEET_H

#import <UIKit/UIKit.h>

/* Over all of `parent`. In the game, `arrange` moves the touch buttons and `more` opens the game's own settings
 * screen; without them (the launcher) those rows are left out, and so are the marks for a restart. The panel takes
 * itself away before it calls any of the three. */
UIView *settings_panel(UIView *parent, void (^closed)(void), void (^arrange)(void), void (^more)(void));

/* 1 when the picture keeps clear of the iPhone's notch, 0 when it fills the screen. */
int settings_picture_fits(void);

#endif
