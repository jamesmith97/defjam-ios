/* performance_hud.h -- frame rate, memory, battery, clock and heat in the upper left corner of the game. */
#ifndef DEFJAM_PERFORMANCE_HUD_H
#define DEFJAM_PERFORMANCE_HUD_H

#import <UIKit/UIKit.h>

/* User default: absent, it is shown. */
extern NSString *const kHideStats;

@interface DJPerformanceHUD : UIView
+ (CGSize)size;
@end

#endif
