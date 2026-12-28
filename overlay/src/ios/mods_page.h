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

#endif
