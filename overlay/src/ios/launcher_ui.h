/* launcher_ui.h -- what the launcher's pages share: words in two languages, folders and looks. */
#ifndef DEFJAM_LAUNCHER_UI_H
#define DEFJAM_LAUNCHER_UI_H

#import <UIKit/UIKit.h>
#import "glass.h"

/* Thai on a phone set to Thai, English on any other. */
static inline NSString *T(NSString *thai, NSString *english)
{
    static BOOL th;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ th = [NSLocale.preferredLanguages.firstObject hasPrefix:@"th"]; });
    return th ? thai : english;
}

static inline NSString *documents(void)
{
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

/* The game and its mods can be fetched again, so they stay out of the device's backup. */
static inline void keep_out_of_backup(NSString *path)
{
    [[NSURL fileURLWithPath:path] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
}

static inline UIColor *gold(void) { return [UIColor colorWithRed:.945 green:.753 blue:.298 alpha:1]; }

static inline UILabel *label(CGFloat size, UIFontWeight weight, UIColor *color)
{
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:size weight:weight];
    l.textColor = color;
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = .7;
    return l;
}

static inline UIImage *symbol(NSString *name, CGFloat size, UIColor *color)
{
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold];
    return [[UIImage systemImageNamed:name withConfiguration:c] imageWithTintColor:color
                                                                     renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static inline void set_title(UIButton *b, NSString *title, CGFloat size, UIColor *color)
{
    UIButtonConfiguration *c = b.configuration;
    c.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightSemibold], NSForegroundColorAttributeName: color }];
    c.titleLineBreakMode = NSLineBreakByTruncatingTail;
    b.configuration = c;
}

#endif
