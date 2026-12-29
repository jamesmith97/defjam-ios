/* settings_sheet.h -- the settings, from the launcher and from the game's gear: everything a player needs of the
 * game's own settings screen (src/hooks/pc_ui.cpp), in Thai or English and in rows for fingers. */
#ifndef DEFJAM_SETTINGS_SHEET_H
#define DEFJAM_SETTINGS_SHEET_H

#import <UIKit/UIKit.h>

/* Over all of `parent`. In the game, `arrange` moves the touch buttons and `more` opens the game's own screen,
 * for the developer's tools; the launcher gives neither, and what needs a running game is then left out. The panel
 * takes itself away before it calls any of the three. */
UIView *settings_panel(UIView *parent, void (^closed)(void), void (^arrange)(void), void (^more)(void));

/* 1 when the picture keeps clear of the iPhone's notch, 0 when it fills the screen. */
int settings_picture_fits(void);

#endif
