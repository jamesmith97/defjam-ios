/*
 * preview.m -- the launcher and the touch pad in a plain app, to look at on a simulator.
 * No SDL and no game code. Launched with "pad" it shows the pad over a gradient, with "support" the QR page,
 * with "mods" the mods page, which first installs Documents/test-mod.zip if it is there; otherwise the
 * launcher runs as in the game, on whatever is in Documents.
 */
#import <UIKit/UIKit.h>
#include "ios/ios_bridge.h"
#include "recomp_settings.h"
#import "ios/mods_page.h"
#import "ios/report_sheet.h"
#import "ios/support_sheet.h"
#include "ios/touch_layout.h"
#import "ios/touch_view.h"

/* The settings the launcher and the gear offer, as src/hooks/pc_settings_catalog.c lists them. */
static const char *const k_any[] = { "0", "1", "2", "3", "4", "5", "6", NULL };
static const char *const k_aspect[] = { "4:3", "stretch", "widescreen (auto)", "16:9", NULL };
#define ENUM(section, key, def) { section, key, RECOMP_SETTING_ENUM, def, 0, 0, k_any }
#define BOOL_(section, key, def) { section, key, RECOMP_SETTING_BOOL, def }
#define INT_(section, key, def, low, high) { section, key, RECOMP_SETTING_INT, def, low, high }
#define PAD(key, def) { "gamepad", key, RECOMP_SETTING_STRING, .def_text = def }
static RecompSetting s_table[] = {
    { "display", "aspect", RECOMP_SETTING_ENUM, 2, 0, 0, k_aspect },
    INT_("display", "render_scale", 2, 1, 4), INT_("display", "brightness", 100, 50, 200),
    ENUM("display", "msaa", 0), ENUM("display", "anisotropy", 0), ENUM("display", "filter", 0),
    BOOL_("display", "texture_mips", 0), BOOL_("display", "vsync", 1), BOOL_("display", "vignette", 1),
    INT_("display", "vignette_strength", 100, 0, 100), INT_("display", "color_tint", 100, 0, 100), BOOL_("display", "scratches", 1),
    ENUM("display", "widescreen_hud", 0), ENUM("display", "widescreen_cutscenes", 0), ENUM("display", "widescreen_side_fill", 0),
    INT_("input", "rumble", 100, 0, 100), BOOL_("input", "rumble_on_connect", 1), ENUM("input", "keyboard_player", 0),
    INT_("gamepad", "left_deadzone", 15, 0, 90), INT_("gamepad", "right_deadzone", 15, 0, 90),
    INT_("gamepad", "trigger_threshold", 10, 0, 90), ENUM("gamepad", "left_stick", 0), ENUM("gamepad", "right_stick", 1),
    PAD("dpad_up", "dpad_up"), PAD("start", "start"), PAD("a", "south"), PAD("black", "right_shoulder"),
    BOOL_("songs", "restored", 1), BOOL_("songs", "custom", 1),
    ENUM("language", "subtitle_size", 0), ENUM("language", "story_subtitles", 0), ENUM("language", "voice_subtitles", 0),
    ENUM("language", "game", 0),
    ENUM("cheats", "infinite_health", 0), ENUM("cheats", "max_blazin", 0), BOOL_("cheats", "no_regen", 0),
    ENUM("cheats", "fighter_size", 0), BOOL_("cheats", "instant_ko", 0), BOOL_("cheats", "battle_cpu_p1", 0),
    INT_("cheats", "story_hero", -1, -1, 141), BOOL_("cheats", "story_randomizer", 0), BOOL_("cheats", "story_randomizer_all", 0),
    BOOL_("cheats", "story_randomizer_native_scaling", 1), BOOL_("debug", "unlock_all", 0), BOOL_("debug", "skip_intro", 0),
    BOOL_("textures", "enabled", 0), { "textures", "packs", RECOMP_SETTING_STRING, .def_text = "faithful-hd" },
    INT_("textures", "cache_mb", 2048, 32, 4096), { "language", "pack", RECOMP_SETTING_STRING },
};
static char s_path[1024];

int pc_settings_open(const char *path)
{
    snprintf(s_path, sizeof s_path, "%s", path);
    recomp_settings_register(s_table, sizeof s_table / sizeof *s_table);
    return recomp_settings_load(path);
}
void pc_settings_save(void) { recomp_settings_save(s_path); }

void ios_bridge_pad(const TouchReport *r)
{
    static TouchReport last;
    if (memcmp(&last, r, sizeof last))
        NSLog(@"PAD buttons %04x A %d X %d left %d %d", r->buttons, r->analog[0], r->analog[2], r->lx, r->ly);
    last = *r;
}

@interface Root : UIViewController
@end
@implementation Root
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }
@end

@interface Scene : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation Scene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)o
{
    [self performSelector:@selector(go:) withObject:scene afterDelay:0];
}
static UIView *view_named(UIView *in, NSString *name)
{
    if ([in.accessibilityIdentifier isEqualToString:name])
        return in;
    for (UIView *v in in.subviews) {
        UIView *found = view_named(v, name);
        if (found) return found;
    }
    return nil;
}
/* What the gear does: fingers choose the full picture and leave, and the panel comes up again to be looked at. */
- (void)trySettings:(UIView *)root
{
    int fit[2], full[2];

    recomp_settings_set("display", "aspect", 2);
    ios_picture_size(&fit[0], &fit[1]);
    ios_settings_open();
    UISegmentedControl *c = (UISegmentedControl *)view_named(root, @"display.aspect");
    c.selectedSegmentIndex = 1;
    [c sendActionsForControlEvents:UIControlEventValueChanged];
    ios_picture_size(&full[0], &full[1]);
    NSLog(@"PICTURE fits in %d x %d, full %d x %d", fit[0], fit[1], full[0], full[1]);
    [(UIControl *)view_named(root, @"settings-done") sendActionsForControlEvents:UIControlEventTouchUpInside];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        ios_settings_open();
        for (NSString *arg in NSProcessInfo.processInfo.arguments)
            if ([arg hasPrefix:@"settings-page-"])
                [(UIControl *)view_named(root, arg) sendActionsForControlEvents:UIControlEventTouchUpInside];
        if ([NSProcessInfo.processInfo.arguments containsObject:@"end"]) {
            UIScrollView *s = (UIScrollView *)view_named(root, @"settings-scroll");
            [root layoutIfNeeded];
            s.contentOffset = CGPointMake(0, MAX(s.contentSize.height - s.bounds.size.height, 0));
        }
    });
}
- (void)go:(UIWindowScene *)scene
{
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSString *ini = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"settings.ini"];
    if ([args containsObject:@"pad"] || [args containsObject:@"settings"]) {
        self.window = [[UIWindow alloc] initWithWindowScene:scene];
        Root *root = [Root new];
        CAGradientLayer *g = [CAGradientLayer layer];
        g.colors = @[ (id)UIColor.brownColor.CGColor, (id)UIColor.darkGrayColor.CGColor ];
        g.frame = CGRectMake(0, 0, 1500, 1500);
        [root.view.layer addSublayer:g];
        self.window.rootViewController = root;
        [self.window makeKeyAndVisible];
        pc_settings_open(ini.fileSystemRepresentation);
        ios_touch_attach((__bridge void *)self.window);
        [NSTimer scheduledTimerWithTimeInterval:1 / 60.0 repeats:YES block:^(NSTimer *t) { ios_frame_shown(); }];
        if ([args containsObject:@"settings"])
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self trySettings:root.view]; });
        return;
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"arrange"]) {
        self.window = [[UIWindow alloc] initWithWindowScene:scene];
        self.window.rootViewController = [NSClassFromString(@"DJPadPage") new];
        [self.window makeKeyAndVisible];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            /* A finger takes A to the upper left of the middle; then it is made larger. */
            for (DJTouchView *v in self.window.rootViewController.view.subviews)
                if ([v isKindOfClass:DJTouchView.class]) {
                    CGSize s = v.bounds.size;
                    UIView *a = v.subviews[TOUCH_A];
                    CGPoint from = a.center;
                    BOOL got = [v grab:CGPointMake(from.x + 5, from.y)];
                    [v drag:CGPointMake(s.width * .3 + 5, s.height * .25)];
                    [v drop];
                    [v layoutIfNeeded];
                    v.selectedScale = 1.6;
                    [v layoutIfNeeded];
                    NSArray *kept = [NSUserDefaults.standardUserDefaults dictionaryForKey:kTouchPlaces][@(TOUCH_A).stringValue];
                    BOOL ok = got && v.selected == TOUCH_A && fabs(a.center.x - s.width * .3) < 1 && fabs(a.center.y - s.height * .25) < 1
                        && kept.count == 3 && fabs([kept[2] doubleValue] - 1.6) < .01;
                    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
                    [(ok ? @"ok" : [NSString stringWithFormat:@"A is at %@, kept %@", NSStringFromCGPoint(a.center), kept])
                        writeToFile:[docs stringByAppendingPathComponent:@"arrange.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                }
        });
        return;
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"report"]) {
        self.window = [[UIWindow alloc] initWithWindowScene:scene];
        NSString *log = [NSTemporaryDirectory() stringByAppendingPathComponent:@"DefJam-log-1-latest.txt"];
        [@"a log from the simulator test" writeToFile:log atomically:YES encoding:NSUTF8StringEncoding error:nil];
        DJReport *report = [[DJReport alloc] initWithLogs:@[ [NSURL fileURLWithPath:log] ] crashed:NO];
        self.window.rootViewController = report;
        [self.window makeKeyAndVisible];
        if ([NSProcessInfo.processInfo.arguments containsObject:@"send"])
            [report performSelector:NSSelectorFromString(@"send") withObject:nil afterDelay:2];
        return;
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"support"]) {
        self.window = [[UIWindow alloc] initWithWindowScene:scene];
        self.window.rootViewController = [DJSupport new];
        [self.window makeKeyAndVisible];
        return;
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"mods"]) {
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSString *zip = [docs stringByAppendingPathComponent:@"test-mod.zip"];
        DJMods *mods = [DJMods new];
        pc_settings_open([docs stringByAppendingPathComponent:@"settings.ini"].fileSystemRepresentation);
        self.window = [[UIWindow alloc] initWithWindowScene:scene];
        self.window.rootViewController = mods;
        [self.window makeKeyAndVisible];
        if ([NSFileManager.defaultManager fileExistsAtPath:zip])
            [mods installFile:[NSURL fileURLWithPath:zip]];
        return;
    }
    if ([args containsObject:@"launcher-settings"])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                [(UIControl *)view_named(w, @"settings") sendActionsForControlEvents:UIControlEventTouchUpInside];
        });
    if ([NSProcessInfo.processInfo.arguments containsObject:@"pick"])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            /* What the Files app does with the disc the player picks. */
            NSFileManager *fm = NSFileManager.defaultManager;
            NSString *from = [NSTemporaryDirectory() stringByAppendingPathComponent:@"test-Inbox"];
            NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
            NSURL *copy = [NSURL fileURLWithPath:[from stringByAppendingPathComponent:@"picked.iso"]];
            UIDocumentPickerViewController *none = nil;
            [fm createDirectoryAtPath:from withIntermediateDirectories:YES attributes:nil error:nil];
            [fm moveItemAtPath:[docs stringByAppendingPathComponent:@"picked.img"] toPath:copy.path error:nil];
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                if ([w.rootViewController conformsToProtocol:@protocol(UIDocumentPickerDelegate)])
                    [(id<UIDocumentPickerDelegate>)w.rootViewController documentPicker:none didPickDocumentsAtURLs:@[ copy ]];
        });
    ios_setup_run();
    NSLog(@"SETUP finished");
}
@end

@interface App : UIResponder <UIApplicationDelegate>
@end
@implementation App
- (UISceneConfiguration *)application:(UIApplication *)a configurationForConnectingSceneSession:(UISceneSession *)s options:(UISceneConnectionOptions *)o
{
    UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:@"d" sessionRole:s.role];
    c.delegateClass = Scene.class;
    return c;
}
@end

int main(int argc, char **argv)
{
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(App.class)); }
}
