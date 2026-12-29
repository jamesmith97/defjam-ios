/* mods_page.h -- the launcher's page for the game's mods: get them, switch them on and off, delete them. */
#ifndef DEFJAM_MODS_PAGE_H
#define DEFJAM_MODS_PAGE_H

#import <UIKit/UIKit.h>

@interface DJMods : UIViewController
/* Install a pack from a ZIP on this device, as its button does with the file the player picks. */
- (void)installFile:(NSURL *)zip;
@end

/* Put the Thai language pack that comes with the app in the mods folder, and switch it on the first time. */
void mods_add_thai(void);

/* A file from the Files app comes as a copy in the app's temporary folder: delete it once used, and at
   the start all that a stopped run left. A file anywhere else is the player's own and stays. */
void remove_picked_copy(NSURL *file);
void remove_picked_copies(void);

#endif
