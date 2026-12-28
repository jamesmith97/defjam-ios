/* touch_view.h -- the on-screen Xbox pad, for the launcher's page that sizes it. */
#ifndef DEFJAM_TOUCH_VIEW_H
#define DEFJAM_TOUCH_VIEW_H

#import <UIKit/UIKit.h>

/* User defaults, both numbers around 1; 0 or absent is the normal pad. Read when it is laid out. */
extern NSString *const kTouchSize, *const kTouchOpacity;

@interface DJTouchView : UIView
@property (nonatomic) BOOL overlayOpen;
@property (nonatomic) BOOL padConnected;
@end

#endif
