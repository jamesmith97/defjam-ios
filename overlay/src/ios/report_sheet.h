/* report_sheet.h -- the player's bug report: what happened, some pictures and the logs, sent to the developer. */
#ifndef DEFJAM_REPORT_SHEET_H
#define DEFJAM_REPORT_SHEET_H

#import <UIKit/UIKit.h>

@interface DJReport : UIViewController
- (instancetype)initWithLogs:(NSArray<NSURL *> *)logs crashed:(BOOL)crashed;
@end

/* Where reports go (Info.plist, DJReportURL), or nil in an app built without it. */
NSURL *report_server(void);

/* From the game's start to its end. iOS closing the app in the background is no crash, so the note is taken
 * back while the app is there. */
void report_game_running(BOOL running);
/* Whether the last run ended in the middle of the game. YES once for each such run. */
BOOL report_take_crash(void);

#endif
