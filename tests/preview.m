/*
 * preview.m -- the launcher and the touch pad in a plain app, to look at on a simulator.
 * No SDL and no game code. Launched with "pad" it shows the pad over a gradient, with "support" the QR page; otherwise the
 * launcher runs as in the game, on whatever is in Documents.
 */
#import <UIKit/UIKit.h>
#include "ios/ios_bridge.h"
#include "recomp_settings.h"
#import "ios/support_sheet.h"

/* The settings the launcher offers, as src/hooks/pc_settings_catalog.c lists them. */
static const char *const k_aspect[] = { "4:3", "stretch", "widescreen (auto)", "16:9", NULL };
static const char *const k_msaa[] = { "off", "2x", "4x", "8x", NULL };
static RecompSetting s_table[] = {
    { "display", "aspect", RECOMP_SETTING_ENUM, 2, 0, 0, k_aspect },
    { "display", "render_scale", RECOMP_SETTING_INT, 2, 1, 4 },
    { "display", "msaa", RECOMP_SETTING_ENUM, 0, 0, 0, k_msaa },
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
- (void)go:(UIWindowScene *)scene
{
    if ([NSProcessInfo.processInfo.arguments containsObject:@"pad"]) {
        self.window = [[UIWindow alloc] initWithWindowScene:scene];
        Root *root = [Root new];
        CAGradientLayer *g = [CAGradientLayer layer];
        g.colors = @[ (id)UIColor.brownColor.CGColor, (id)UIColor.darkGrayColor.CGColor ];
        g.frame = CGRectMake(0, 0, 1500, 1500);
        [root.view.layer addSublayer:g];
        self.window.rootViewController = root;
        [self.window makeKeyAndVisible];
        ios_touch_attach((__bridge void *)self.window);
        return;
    }
    if ([NSProcessInfo.processInfo.arguments containsObject:@"support"]) {
        self.window = [[UIWindow alloc] initWithWindowScene:scene];
        self.window.rootViewController = [DJSupport new];
        [self.window makeKeyAndVisible];
        return;
    }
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
