/*
 * touch_view.m -- the on-screen Xbox pad, drawn over the game (touch_layout.c places it).
 * It goes away while a real pad is connected and while the settings screen is up; a finger that
 * is not on a control goes through to the game's own view.
 */
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>

#include "ios_bridge.h"
#import "touch_view.h"

NSString *const kTouchSize = @"touch.size", *const kTouchOpacity = @"touch.opacity";

static int s_settings_tap;
static DJTouchView *s_view;

@implementation DJTouchView {
    TouchPad _pad;
    UIView *_control[TOUCH_COUNT];
    UIView *_knob[TOUCH_COUNT];
}

- (instancetype)initWithFrame:(CGRect)frame
{
    static NSString *const name[TOUCH_COUNT] = {
        @"", @"", @"", @"A", @"B", @"X", @"Y", @"", @"", @"LT", @"RT", @"START", @"BACK", @"L3", @"R3", @"" };

    if (!(self = [super initWithFrame:frame]))
        return nil;
    self.multipleTouchEnabled = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.accessibilityIdentifier = @"touch-pad";
    UIColor *color[TOUCH_COUNT] = { nil };
    color[TOUCH_A] = [UIColor colorWithRed:.35 green:.85 blue:.4 alpha:1];
    color[TOUCH_B] = [UIColor colorWithRed:.95 green:.35 blue:.3 alpha:1];
    color[TOUCH_X] = [UIColor colorWithRed:.35 green:.6 blue:1 alpha:1];
    color[TOUCH_Y] = [UIColor colorWithRed:1 green:.8 blue:.25 alpha:1];
    for (int i = 0; i < TOUCH_COUNT; i++) {
        UIView *v = [UIView new];
        v.userInteractionEnabled = NO;
        v.layer.borderWidth = 1.5;
        v.layer.borderColor = [(color[i] ?: UIColor.whiteColor) colorWithAlphaComponent:.55].CGColor;
        [self addSubview:v];
        _control[i] = v;
        if (name[i].length) {
            UILabel *l = [UILabel new];
            l.text = name[i];
            l.textAlignment = NSTextAlignmentCenter;
            l.textColor = [(color[i] ?: UIColor.whiteColor) colorWithAlphaComponent:.85];
            l.adjustsFontSizeToFitWidth = YES;
            l.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [v addSubview:l];
        }
        if (i == TOUCH_LSTICK || i == TOUCH_RSTICK) {
            UIView *k = [UIView new];
            k.backgroundColor = [UIColor colorWithWhite:1 alpha:.35];
            [v addSubview:k];
            _knob[i] = k;
        }
        if (i == TOUCH_DPAD || i == TOUCH_SETTINGS) {
            UIImageView *m = [[UIImageView alloc] initWithImage:
                [UIImage systemImageNamed:i == TOUCH_DPAD ? @"dpad.fill" : @"gearshape.fill"]];
            m.contentMode = UIViewContentModeScaleAspectFit;
            m.tintColor = [UIColor colorWithWhite:1 alpha:.6];
            m.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [v addSubview:m];
        }
    }
    [self refresh];
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    UIEdgeInsets in = self.safeAreaInsets;

    touch_clear(&_pad);
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    CGFloat size = [d doubleForKey:kTouchSize], opacity = [d doubleForKey:kTouchOpacity];

    self.alpha = opacity > 0 ? opacity : 1;
    touch_layout(&_pad, s.width, s.height, in.left, in.right, in.bottom, size > 0 ? size : 1);
    for (int i = 0; i < TOUCH_COUNT; i++) {
        TouchControl c = _pad.control[i];
        UIView *v = _control[i];
        v.frame = CGRectMake(c.x - c.rx, c.y - c.ry, c.rx * 2, c.ry * 2);
        v.layer.cornerRadius = c.ry;
        for (UIView *in_v in v.subviews) {
            if (in_v == _knob[i])
                continue;
            in_v.frame = CGRectInset(v.bounds, c.rx * .22, c.ry * .22);
            if ([in_v isKindOfClass:UILabel.class])
                ((UILabel *)in_v).font = [UIFont systemFontOfSize:c.ry * .85 weight:UIFontWeightBold];
        }
        if (_knob[i]) {
            _knob[i].bounds = CGRectMake(0, 0, c.rx * .9, c.rx * .9);
            _knob[i].layer.cornerRadius = c.rx * .45;
        }
    }
    [self changed];
}

- (BOOL)padHidden { return self.overlayOpen || self.padConnected; }

- (void)refresh
{
    for (int i = 0; i < TOUCH_COUNT; i++)
        _control[i].hidden = i == TOUCH_SETTINGS ? NO : [self padHidden];
    touch_clear(&_pad);
    [self changed];
}

/* The fingers changed: show it and tell the game. */
- (void)changed
{
    TouchReport r;

    touch_report(&_pad, &r);
    ios_bridge_pad(&r);
    for (int i = 0; i < TOUCH_COUNT; i++) {
        BOOL held = touch_held(&_pad, i);
        CGFloat dark = i == TOUCH_BLACK ? .55 : .28;
        _control[i].backgroundColor = held ? [UIColor colorWithWhite:1 alpha:.4]
            : i == TOUCH_WHITE ? [UIColor colorWithWhite:1 alpha:.2] : [UIColor colorWithWhite:0 alpha:dark];
    }
    for (int i = TOUCH_LSTICK; i <= TOUCH_RSTICK; i++) {
        CGRect b = _control[i].bounds;
        CGFloat x = (i == TOUCH_LSTICK ? r.lx : r.rx) / 32767.0, y = (i == TOUCH_LSTICK ? r.ly : r.ry) / 32767.0;
        _knob[i].center = CGPointMake(b.size.width * (.5 + x * .3), b.size.height * (.5 - y * .3));
    }
}

- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event
{
    int id_ = touch_hit(&_pad, p.x, p.y);
    if (id_ < 0 || (id_ != TOUCH_SETTINGS && [self padHidden]))
        return nil;
    return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        int id_ = touch_hit(&_pad, p.x, p.y);
        if (id_ == TOUCH_SETTINGS)
            s_settings_tap = 1;
        else if (![self padHidden])
            touch_down(&_pad, (__bridge const void *)t, p.x, p.y);
    }
    [self changed];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        touch_move(&_pad, (__bridge const void *)t, p.x, p.y);
    }
    [self changed];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    for (UITouch *t in touches)
        touch_up(&_pad, (__bridge const void *)t);
    [self changed];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    [self touchesEnded:touches withEvent:event];
}

- (void)checkPads
{
    BOOL any = NO;
    for (GCController *c in GCController.controllers)
        if (c.extendedGamepad)
            any = YES;
    if (any != self.padConnected) {
        self.padConnected = any;
        [self refresh];
    }
}

@end

void ios_touch_attach(void *ui_window)
{
    UIWindow *window = (__bridge UIWindow *)ui_window;
    UIView *root = window.rootViewController.view;

    if (!root)
        return;
    BOOL open = s_view.overlayOpen;
    [s_view removeFromSuperview];
    s_view = [[DJTouchView alloc] initWithFrame:root.bounds];
    s_view.overlayOpen = open;
    [s_view refresh];
    [root addSubview:s_view];
    ios_setup_dismiss();
    [s_view checkPads];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSString *n in @[ GCControllerDidConnectNotification, GCControllerDidDisconnectNotification ])
            [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *note) { [s_view checkPads]; }];
    });
}

void ios_touch_overlay_open(int open)
{
    s_view.overlayOpen = open != 0;
    [s_view refresh];
}

int ios_touch_take_settings_tap(void)
{
    int tapped = s_settings_tap;
    s_settings_tap = 0;
    return tapped;
}
