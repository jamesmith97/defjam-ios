/* touch_view.h -- the on-screen Xbox pad, for the launcher's page that sizes it. */
#ifndef DEFJAM_TOUCH_VIEW_H
#define DEFJAM_TOUCH_VIEW_H

#import <UIKit/UIKit.h>

/* User defaults, both numbers around 1; 0 or absent is the normal pad. Read when it is laid out. */
extern NSString *const kTouchSize, *const kTouchOpacity;
/* What the player moved: { control number: [ x, y, size ] }, as touch_place takes them. */
extern NSString *const kTouchPlaces;

@interface DJTouchView : UIView
@property (nonatomic) BOOL overlayOpen;
@property (nonatomic) BOOL padConnected;
/* For the launcher's page: a finger moves the controls instead of pressing them. */
@property (nonatomic) BOOL arranging;
@property (nonatomic, readonly) int selected;           /* the control moved last, or -1 */
@property (nonatomic) CGFloat selectedScale;
@property (nonatomic, copy) void (^onSelect)(void);
- (BOOL)grab:(CGPoint)p;
- (void)drag:(CGPoint)p;
- (void)drop;
- (void)resetPlaces;
- (void)reloadPlaces;                                   /* they were moved on another pad */
@end

/* The page that moves and sizes the controls (ios_setup.m). */
@interface DJPadPage : UIViewController
@property (nonatomic, copy) void (^onDone)(void);
@end

#endif
