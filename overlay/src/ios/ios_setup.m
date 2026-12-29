/*
 * ios_setup.m -- before the game starts: the launcher, the app's folders, and the player's own
 * game files.
 *
 * Everything lives in the app's Documents folder, which the Files app shows: game/ (the unpacked
 * disc), save/, settings.ini and logs/ (the last two runs). When game/default.xbe is missing, the launcher asks for
 * the disc image and unpacks it there. The app holds code made from one exact default.xbe, so any
 * other is refused: the data would not match the code.
 */
#import <CommonCrypto/CommonDigest.h>
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <fcntl.h>
#include <stdatomic.h>
#include <sys/utsname.h>
#include <unistd.h>

#include "ios_bridge.h"
#import "launcher_ui.h"
#import "mods_page.h"
#import "report_sheet.h"
#include "recomp_settings.h"
#import "support_sheet.h"
#import "settings_sheet.h"
#import "touch_view.h"
#include "xiso.h"

#ifndef DEFJAM_XBE_SHA256       /* tests/simulator.sh gives a made-up one */
#define DEFJAM_XBE_SHA256 "31cc0d11f7c656b1a6f337fdf7d9bbaac9df11c324a2fb881f7eb639d4be00c2"
#endif
static NSString *const kXbeHash = @DEFJAM_XBE_SHA256;

static BOOL right_xbe(NSString *path)
{
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    unsigned char h[CC_SHA256_DIGEST_LENGTH];

    if (!d.length || d.length > 64u << 20)
        return NO;
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
        [hex appendFormat:@"%02x", h[i]];
    return [hex isEqualToString:kXbeHash];
}

/* Give a folder with the right default.xbe the name the game looks for. An existing game folder
 * is moved aside, never deleted: it may be a copy the player is still making. */
static BOOL adopt(NSString *folder)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *game = [documents() stringByAppendingPathComponent:@"game"];

    if ([fm fileExistsAtPath:game]) {
        NSString *aside = [game stringByAppendingFormat:@"-old-%ld", (long)time(NULL)];
        if (![fm moveItemAtPath:game toPath:aside error:nil])
            return NO;
        keep_out_of_backup(aside);
    }
    if (![fm moveItemAtPath:folder toPath:game error:nil])
        return NO;
    keep_out_of_backup(game);
    return YES;
}

/* The game folder itself, or one a player copied in under another name. */
static BOOL find_game(void)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = documents(), *game = [docs stringByAppendingPathComponent:@"game"];

    if (right_xbe([game stringByAppendingPathComponent:@"default.xbe"])) {
        keep_out_of_backup(game);
        return YES;
    }
    for (NSString *name in [fm contentsOfDirectoryAtPath:docs error:nil]) {
        NSString *dir = [docs stringByAppendingPathComponent:name];
        if ([name isEqualToString:@"game.partial"] || [name isEqualToString:@"game"])
            continue;
        if (right_xbe([dir stringByAppendingPathComponent:@"default.xbe"]))
            return adopt(dir);
    }
    return NO;
}

static NSString *find_iso(void)
{
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:documents() error:nil])
        if ([name.pathExtension.lowercaseString isEqualToString:@"iso"])
            return [documents() stringByAppendingPathComponent:name];
    return nil;
}

/* Where the runtime writes (open_log_if_needed in src/hooks/pc_settings.c): out of the player's sight. */
static NSString *run_logs(void)
{
    return [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject
            stringByAppendingPathComponent:@"run-logs"];
}

/* Each run of the game leaves run-<time>.log and .log.err there. The player gets the last two runs as one
 * file each, in Documents/logs: 1 is the latest, 2 the one before, still there after the app was opened again. */
static NSArray<NSURL *> *write_logs(void)
{
    static NSString *const name[] = { @"DefJam-log-1-latest.txt", @"DefJam-log-2-previous.txt" };
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = run_logs(), *seen = [documents() stringByAppendingPathComponent:@"logs"];
    NSMutableArray<NSString *> *runs = [NSMutableArray array];
    NSMutableArray<NSURL *> *made = [NSMutableArray array];
    struct utsname phone;

    uname(&phone);
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:nil])
        if ([n hasPrefix:@"run-"] && [n hasSuffix:@".log"])
            [runs addObject:n];
    [runs sortUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i < 2; i++) {
        NSString *to = [seen stringByAppendingPathComponent:name[i]];
        if (i >= runs.count) {
            [fm removeItemAtPath:to error:nil];
            continue;
        }
        NSString *run = [dir stringByAppendingPathComponent:runs[runs.count - 1 - i]];
        NSMutableData *all = [[NSString stringWithFormat:@"%@\nApp now: build %@ on %s, iOS %@\n", run.lastPathComponent,
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"], phone.machine,
            UIDevice.currentDevice.systemVersion] dataUsingEncoding:NSUTF8StringEncoding].mutableCopy;
        for (NSString *part in @[ run, [run stringByAppendingString:@".err"] ]) {
            NSData *d = [NSData dataWithContentsOfFile:part options:NSDataReadingMappedIfSafe error:nil];
            [all appendData:[[NSString stringWithFormat:@"\n===== %@ (%lu bytes)\n", part.pathExtension, (unsigned long)d.length]
                             dataUsingEncoding:NSUTF8StringEncoding]];
            if (d) [all appendData:d];
        }
        if (i == 0) {           /* what the mod helper said last: it runs in the launcher, before any log */
            NSData *d = [NSData dataWithContentsOfFile:[documents() stringByAppendingPathComponent:@"mod-manager/progress.ini"]];
            if (d.length && d.length < 64 << 10) {
                [all appendData:[@"\n===== mods\n" dataUsingEncoding:NSUTF8StringEncoding]];
                [all appendData:d];
            }
        }
        if ([all writeToFile:to atomically:YES])
            [made addObject:[NSURL fileURLWithPath:to]];
    }
    return made;
}

/* The runtime buffers its log. An app that is swiped away gets no chance to write the rest, so this does
 * every second and whenever the app is left. */
static void keep_log_written(void)
{
    static dispatch_source_t timer;

    if (timer)
        return;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(timer, ^{ fflush(stdout); fflush(stderr); });
    dispatch_resume(timer);
    for (NSNotificationName n in @[ UIApplicationWillResignActiveNotification, UIApplicationWillTerminateNotification ])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { fflush(stdout); fflush(stderr); write_logs(); }];
}

/* What the panel says about the game and the phone. */
static NSUInteger game_file_count(void)
{
    NSString *game = [documents() stringByAppendingPathComponent:@"game"], *name;
    NSDirectoryEnumerator *all = [NSFileManager.defaultManager enumeratorAtPath:game];
    NSUInteger n = 0;
    while ((name = all.nextObject))
        n += [all.fileAttributes.fileType isEqualToString:NSFileTypeRegular];
    return n;
}

static BOOL has_saves(void)
{
    NSString *save = [documents() stringByAppendingPathComponent:@"save/UserData"], *name;
    NSDirectoryEnumerator *all = [NSFileManager.defaultManager enumeratorAtPath:save];
    while ((name = all.nextObject))
        if ([all.fileAttributes.fileType isEqualToString:NSFileTypeRegular])
            return YES;
    return NO;
}

/* ── The size of the touch buttons, tried on the pad itself ────────────── */

@interface DJPadPage () <UIGestureRecognizerDelegate>
@end

@implementation DJPadPage {
    DJTouchView *_pad;
    UIView *_panel;
    UILabel *_note;
    UISlider *_size;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (UISegmentedControl *)choices:(NSArray<NSString *> *)names values:(NSArray<NSNumber *> *)values key:(NSString *)key
{
    UISegmentedControl *c = [[UISegmentedControl alloc] initWithItems:names];
    double now = [NSUserDefaults.standardUserDefaults doubleForKey:key] ?: 1;
    __weak DJPadPage *page = self;

    for (NSUInteger i = 0; i < values.count; i++)
        if (fabs(values[i].doubleValue - now) < .01)
            c.selectedSegmentIndex = i;
    [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
        UISegmentedControl *from = a.sender;
        [NSUserDefaults.standardUserDefaults setDouble:values[from.selectedSegmentIndex].doubleValue forKey:key];
        DJPadPage *p = page;
        if (p) [p->_pad setNeedsLayout];
    }] forControlEvents:UIControlEventValueChanged];
    return c;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithWhite:.12 alpha:1];
    _pad = [[DJTouchView alloc] initWithFrame:self.view.bounds];
    _pad.arranging = YES;
    [self.view addSubview:_pad];
    UILabel *title = label(15, UIFontWeightBold, UIColor.whiteColor);
    title.text = T(@"จัดปุ่มบนจอ", @"Arrange the buttons");
    _note = label(12, UIFontWeightRegular, UIColor.secondaryLabelColor);
    _note.textAlignment = NSTextAlignmentCenter;
    _size = [UISlider new];
    _size.minimumValue = .6;
    _size.maximumValue = 1.8;
    _size.minimumTrackTintColor = gold();
    _size.minimumValueImage = symbol(@"minus", 12, UIColor.secondaryLabelColor);
    _size.maximumValueImage = symbol(@"plus", 12, UIColor.secondaryLabelColor);
    _size.accessibilityLabel = T(@"ขนาดปุ่มที่เลือก", @"Size of the chosen button");
    __weak DJPadPage *page = self;
    [_size addAction:[UIAction actionWithHandler:^(UIAction *a) {
        DJPadPage *p = page;
        if (p) p->_pad.selectedScale = p->_size.value;
    }] forControlEvents:UIControlEventValueChanged];
    _pad.onSelect = ^{ [page showSelected]; };
    [self showSelected];
    UIButton *reset = [UIButton buttonWithConfiguration:glass_button() primaryAction:
        [UIAction actionWithTitle:T(@"คืนค่าเดิม", @"Reset") image:nil identifier:nil handler:^(UIAction *a) { [page askReset]; }]];
    UIButton *done = [UIButton buttonWithConfiguration:glass_button() primaryAction:
        [UIAction actionWithTitle:T(@"เสร็จ", @"Done") image:nil identifier:nil
                          handler:^(UIAction *a) {
        DJPadPage *p = page;
        if (p.onDone) p.onDone();
        [p dismissViewControllerAnimated:YES completion:nil];
    }]];
    done.accessibilityIdentifier = @"done";
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[ reset, done ]];
    buttons.spacing = 10;
    buttons.distribution = UIStackViewDistributionFillEqually;
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[
        title, _note, _size,
        [self choices:@[ T(@"เล็ก", @"Small"), T(@"ปกติ", @"Normal"), T(@"ใหญ่", @"Large") ] values:@[ @.82, @1, @1.06 ] key:kTouchSize],
        [self choices:@[ T(@"จาง", @"Faint"), T(@"กลาง", @"Medium"), T(@"ชัด", @"Clear") ] values:@[ @.4, @.7, @1 ] key:kTouchOpacity],
        buttons ]];
    title.textAlignment = NSTextAlignmentCenter;
    all.axis = UILayoutConstraintAxisVertical;
    all.spacing = 9;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    /* Over the pad, and moved by its own background, so that a button can go where it was. */
    _panel = [UIView new];
    _panel.backgroundColor = [UIColor colorWithWhite:.05 alpha:.88];
    _panel.layer.cornerRadius = 18;
    _panel.layer.borderWidth = 1;
    _panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:.14].CGColor;
    _panel.translatesAutoresizingMaskIntoConstraints = NO;
    UIPanGestureRecognizer *move = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(movePanel:)];
    move.delegate = self;
    [_panel addGestureRecognizer:move];
    [_panel addSubview:all];
    [self.view addSubview:_panel];
    [NSLayoutConstraint activateConstraints:@[
        [_panel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_panel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-6],
        [_panel.widthAnchor constraintEqualToConstant:252],
        [all.leadingAnchor constraintEqualToAnchor:_panel.leadingAnchor constant:14],
        [all.trailingAnchor constraintEqualToAnchor:_panel.trailingAnchor constant:-14],
        [all.topAnchor constraintEqualToAnchor:_panel.topAnchor constant:12],
        [all.bottomAnchor constraintEqualToAnchor:_panel.bottomAnchor constant:-12],
    ]];
}

- (void)showSelected
{
    NSArray<NSString *> *names = @[ T(@"จอยซ้าย", @"Left stick"), T(@"จอยขวา", @"Right stick"), T(@"ปุ่มทิศทาง", @"D-pad"),
        @"A", @"B", @"X", @"Y", T(@"ปุ่มดำ", @"Black"), T(@"ปุ่มขาว", @"White"), @"LT", @"RT", @"START", @"BACK", @"L3", @"R3",
        T(@"ปุ่มตั้งค่า", @"Settings") ];
    int id_ = _pad.selected;

    _size.enabled = id_ >= 0;
    _size.value = _pad.selectedScale;
    _note.text = id_ < 0 ? T(@"ลากปุ่มไปวางตรงไหนก็ได้", @"Drag any button to where you want it")
        : [NSString stringWithFormat:T(@"%@ · เลื่อนเพื่อปรับขนาด", @"%@ · slide to size it"), names[id_]];
}

- (void)askReset
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"คืนปุ่มทั้งหมดไปที่เดิม?", @"Put every button back?")
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    __weak DJPadPage *page = self;
    [a addAction:[UIAlertAction actionWithTitle:T(@"ยกเลิก", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"คืนค่าเดิม", @"Reset") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        DJPadPage *p = page;
        if (p) [p->_pad resetPlaces];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t
{
    for (UIView *v = t.view; v && v != _panel; v = v.superview)
        if ([v isKindOfClass:UIControl.class])
            return NO;
    return YES;
}

- (void)movePanel:(UIPanGestureRecognizer *)g
{
    CGPoint by = [g translationInView:self.view], c = _panel.center;
    CGAffineTransform t = _panel.transform;
    CGSize s = self.view.bounds.size;

    /* Its middle stays on the screen. */
    t.tx = MIN(MAX(t.tx + by.x, -c.x), s.width - c.x);
    t.ty = MIN(MAX(t.ty + by.y, -c.y), s.height - c.y);
    _panel.transform = t;
    [g setTranslation:CGPointZero inView:self.view];
}

@end

/* ── The launcher ──────────────────────────────────────────────────────── */

typedef NS_ENUM(NSInteger, DJState) { DJMissing, DJWorking, DJReady, DJStarting };

@interface DJLauncher : UIViewController <UIDocumentPickerDelegate>
@property (atomic) BOOL finished;
@end

@implementation DJLauncher {
    UIImageView *_city;
    NSArray<CAGradientLayer *> *_shades;
    UIView *_badge;
    UIImageView *_badgeIcon;
    UILabel *_status, *_detail, *_xbe, *_files, *_saves, *_picture, *_controller, *_room;
    UIProgressView *_bar;
    UIButton *_primary, *_settings;
    NSArray<UIButton *> *_tools;
    DJState _state;
    atomic_int _stop, _permille;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }

- (UIView *)chip:(NSString *)text color:(UIColor *)color
{
    UILabel *l = label(12, UIFontWeightSemibold, color);
    UIVisualEffectView *v = glass_pane(-1, nil);
    l.text = text;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    [v.contentView addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [v.heightAnchor constraintEqualToConstant:32],
        [l.leadingAnchor constraintEqualToAnchor:v.contentView.leadingAnchor constant:12],
        [l.trailingAnchor constraintEqualToAnchor:v.contentView.trailingAnchor constant:-12],
        [l.centerYAnchor constraintEqualToAnchor:v.contentView.centerYAnchor],
    ]];
    return v;
}

- (UIButton *)tool:(NSString *)title symbol:(NSString *)name action:(SEL)action
{
    UIButtonConfiguration *c = glass_button();
    c.image = symbol(name, 15, gold());
    c.imagePlacement = NSDirectionalRectEdgeTop;
    c.imagePadding = 4;
    c.contentInsets = NSDirectionalEdgeInsetsMake(6, 4, 6, 4);
    c.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    c.background.cornerRadius = 20;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    set_title(b, title, 11.5, UIColor.whiteColor);
    if (action)
        [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

/* The author of the port: support, and where to ask. */
- (UIView *)credit
{
    UIButtonConfiguration *h = glass_button();
    h.image = symbol(@"heart.fill", 13, [UIColor colorWithRed:1 green:.29 blue:.38 alpha:1]);
    h.imagePadding = 6;
    h.contentInsets = NSDirectionalEdgeInsetsMake(6, 14, 6, 14);
    h.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    UIButton *support = [UIButton buttonWithConfiguration:h primaryAction:nil];
    set_title(support, @"สนับสนุนผมได้ที่นี่ครับ", 13, UIColor.whiteColor);
    [support addTarget:self action:@selector(openSupport) forControlEvents:UIControlEventTouchUpInside];
    UIButton *contact = [UIButton buttonWithConfiguration:UIButtonConfiguration.plainButtonConfiguration primaryAction:nil];
    set_title(contact, @"ติดต่อสอบถาม · by JPCPhone", 12.5, gold());
    [contact addTarget:self action:@selector(openContact) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ support, contact ]];
    row.spacing = 4;
    row.distribution = UIStackViewDistributionFillProportionally;
    [row.heightAnchor constraintEqualToConstant:38].active = YES;
    return row;
}

/* A line on the panel; returns the label for its value. */
- (UILabel *)row:(NSString *)name symbol:(NSString *)icon to:(UIStackView *)rows
{
    UIView *line = [UIView new];
    line.backgroundColor = [UIColor colorWithWhite:1 alpha:.12];
    [line.heightAnchor constraintEqualToConstant:.5].active = YES;
    UIImageView *i = [[UIImageView alloc] initWithImage:symbol(icon, 12, gold())];
    i.contentMode = UIViewContentModeCenter;
    [i.widthAnchor constraintEqualToConstant:20].active = YES;
    UILabel *title = label(13, UIFontWeightRegular, [UIColor colorWithWhite:.84 alpha:1]);
    title.text = name;
    [title setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *value = label(13, UIFontWeightSemibold, UIColor.whiteColor);
    value.textAlignment = NSTextAlignmentRight;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ i, title, value ]];
    row.spacing = 8;
    [row.heightAnchor constraintEqualToConstant:29].active = YES;
    [rows addArrangedSubview:line];
    [rows addArrangedSubview:row];
    return value;
}

static CAGradientLayer *shade(CGPoint from, CGPoint to, NSArray<NSNumber *> *alphas)
{
    CAGradientLayer *g = [CAGradientLayer layer];
    NSMutableArray *colors = [NSMutableArray array];
    for (NSNumber *a in alphas)
        [colors addObject:(id)[UIColor colorWithWhite:0 alpha:a.doubleValue].CGColor];
    g.colors = colors;
    g.startPoint = from;
    g.endPoint = to;
    return g;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    remove_picked_copies();
    mods_add_thai();
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithRed:.02 green:.015 blue:.01 alpha:1];
    self.view.tintColor = gold();
    self.view.clipsToBounds = YES;
    _city = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"launcher-city.jpg"]];
    _city.contentMode = UIViewContentModeScaleAspectFill;
    [self.view addSubview:_city];
    _shades = @[ shade(CGPointMake(0, .5), CGPointMake(.78, .5), @[ @.85, @.45, @0 ]),
                 shade(CGPointMake(.5, 1), CGPointMake(.5, .5), @[ @.65, @0 ]) ];
    for (CAGradientLayer *g in _shades)
        [self.view.layer addSublayer:g];

    /* On the left: the game, and what to do. */
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"];
    UIStackView *chips = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self chip:[@"BUILD " stringByAppendingString:build ?: @"?"] color:gold()],
        [self chip:T(@"Xbox · รุ่น USA", @"Xbox · USA") color:UIColor.whiteColor], [UIView new] ]];
    chips.spacing = 8;
    UIImageView *title = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"launcher-title.png"]];
    title.contentMode = UIViewContentModeScaleAspectFit;
    title.isAccessibilityElement = YES;
    title.accessibilityLabel = @"Def Jam: Fight for NY";
    title.accessibilityTraits |= UIAccessibilityTraitHeader;
    UILabel *sub = label(12, UIFontWeightRegular, [UIColor colorWithWhite:.8 alpha:1]);
    sub.text = @"Xbox · iOS Native Port · Fan Recomp";

    UIButtonConfiguration *play = UIButtonConfiguration.filledButtonConfiguration;
    play.baseBackgroundColor = gold();
    play.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    play.imagePadding = 10;
    _primary = [UIButton buttonWithConfiguration:play primaryAction:nil];
    _primary.accessibilityIdentifier = @"primary";
    [_primary addTarget:self action:@selector(primaryTapped) forControlEvents:UIControlEventTouchUpInside];

    _settings = [self tool:T(@"ตั้งค่า", @"Settings") symbol:@"slider.horizontal.3" action:@selector(openSettings)];
    _settings.accessibilityIdentifier = @"settings";
    UIButton *files = [self tool:T(@"ไฟล์เกม", @"Files") symbol:@"folder" action:nil];
    files.showsMenuAsPrimaryAction = YES;
    files.menu = [self filesMenu];
    _tools = @[ _settings, files,
        [self tool:T(@"มอด", @"Mods") symbol:@"puzzlepiece.extension" action:@selector(openMods)],
        [self tool:T(@"ปุ่มควบคุม", @"Controls") symbol:@"gamecontroller" action:@selector(openPad)],
        [self tool:T(@"แจ้งบัค", @"Report") symbol:@"exclamationmark.bubble" action:@selector(shareLog:)] ];
    UIStackView *tools = [[UIStackView alloc] initWithArrangedSubviews:_tools];
    tools.spacing = 6;
    tools.distribution = UIStackViewDistributionFillEqually;

    UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[ chips, title, sub, _primary, tools, [self credit] ]];
    column.axis = UILayoutConstraintAxisVertical;
    column.spacing = 9;
    column.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:column];

    /* On the right: how the game's files and the phone are doing. */
    UIVisualEffectView *panel = glass_pane(28, [UIColor colorWithRed:.05 green:.04 blue:.02 alpha:.6]);
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:panel];
    _badge = [UIView new];
    _badge.layer.cornerRadius = 21;
    _badgeIcon = [UIImageView new];
    _badgeIcon.translatesAutoresizingMaskIntoConstraints = NO;
    [_badge addSubview:_badgeIcon];
    _status = label(16, UIFontWeightSemibold, UIColor.whiteColor);
    _detail = label(12, UIFontWeightRegular, [UIColor colorWithWhite:.8 alpha:1]);
    _detail.numberOfLines = 3;
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[ _status, _detail ]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    UIStackView *state = [[UIStackView alloc] initWithArrangedSubviews:@[ _badge, texts ]];
    state.spacing = 12;
    state.alignment = UIStackViewAlignmentCenter;
    _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    UIStackView *rows = [[UIStackView alloc] initWithArrangedSubviews:@[ state, _bar ]];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    [rows setCustomSpacing:4 afterView:state];
    [rows setCustomSpacing:6 afterView:_bar];
    _xbe = [self row:@"default.xbe" symbol:@"cpu" to:rows];
    _files = [self row:T(@"ไฟล์เกม", @"Game files") symbol:@"folder" to:rows];
    _saves = [self row:T(@"เซฟเกม", @"Saves") symbol:@"internaldrive" to:rows];
    _picture = [self row:T(@"ความละเอียด", @"Resolution") symbol:@"sparkles.tv" to:rows];
    _controller = [self row:T(@"จอย", @"Controller") symbol:@"gamecontroller" to:rows];
    _room = [self row:T(@"พื้นที่ว่าง", @"Free space") symbol:@"externaldrive" to:rows];
    [panel.contentView addSubview:rows];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *width = [column.widthAnchor constraintEqualToConstant:372];
    width.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *panelWidth = [panel.widthAnchor constraintEqualToConstant:290];
    panelWidth.priority = UILayoutPriorityDefaultHigh + 1;
    [NSLayoutConstraint activateConstraints:@[
        [column.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [column.centerYAnchor constraintEqualToAnchor:g.centerYAnchor], width,
        [title.heightAnchor constraintEqualToAnchor:title.widthAnchor multiplier:182.0 / 1020],
        [_primary.heightAnchor constraintEqualToConstant:58],
        [tools.heightAnchor constraintEqualToConstant:60],
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:column.trailingAnchor constant:16],
        [panel.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [panel.centerYAnchor constraintEqualToAnchor:g.centerYAnchor], panelWidth,
        [panel.widthAnchor constraintGreaterThanOrEqualToConstant:250],
        [rows.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16],
        [rows.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16],
        [rows.topAnchor constraintEqualToAnchor:panel.topAnchor constant:12],
        [rows.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-12],
        [_badge.widthAnchor constraintEqualToConstant:42],
        [_badge.heightAnchor constraintEqualToConstant:42],
        [_badgeIcon.centerXAnchor constraintEqualToAnchor:_badge.centerXAnchor],
        [_badgeIcon.centerYAnchor constraintEqualToAnchor:_badge.centerYAnchor],
        [state.heightAnchor constraintGreaterThanOrEqualToConstant:56],
    ]];

    pc_settings_open([documents() stringByAppendingPathComponent:@"settings.ini"].fileSystemRepresentation);
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    /* The player may have been in Files meanwhile, putting the disc image in. */
    [nc addObserver:self selector:@selector(becameActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    for (NSNotificationName n in @[ GCControllerDidConnectNotification, GCControllerDidDisconnectNotification ])
        [nc addObserver:self selector:@selector(showPhone) name:n object:nil];
    [self check];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    _city.frame = self.view.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CAGradientLayer *g in _shades)
        g.frame = self.view.bounds;
    [CATransaction commit];
}

/* ── What it shows ── */

- (void)showPhone
{
    const RecompSetting *scale = recomp_settings_find("display", "render_scale");
    uint64_t room = 0;
    NSNumber *n = nil;

    if ([[NSURL fileURLWithPath:documents()] getResourceValue:&n forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil])
        room = n.unsignedLongLongValue;
    _room.text = room ? [NSByteCountFormatter stringFromByteCount:(long long)room countStyle:NSByteCountFormatterCountStyleFile] : @"–";
    _saves.text = has_saves() ? T(@"มีเซฟ", @"Yes") : T(@"ยังไม่มี", @"None yet");
    _picture.text = scale ? [NSString stringWithFormat:@"%dp", scale->stored * 480] : @"–";
    BOOL pad = NO;
    for (GCController *c in GCController.controllers)
        pad |= c.extendedGamepad != nil;
    _controller.text = pad ? T(@"เชื่อมต่อแล้ว", @"Connected") : T(@"ไม่ได้เชื่อมต่อ", @"Not connected");
}

- (void)show:(DJState)state title:(NSString *)title detail:(NSString *)detail
{
    static NSString *const icon[] = { @"arrow.down.doc.fill", @"hourglass", @"checkmark", @"hourglass" };
    UIColor *green = [UIColor colorWithRed:.3 green:.85 blue:.53 alpha:1];
    UIColor *tint = state == DJReady ? green : gold(), *ink = [UIColor colorWithRed:.09 green:.07 blue:.04 alpha:1];
    UIButtonConfiguration *c = _primary.configuration;

    _state = state;
    _status.text = title;
    _detail.text = detail;
    _badge.backgroundColor = [tint colorWithAlphaComponent:.2];
    _badgeIcon.image = symbol(icon[state], 18, tint);
    _bar.hidden = state != DJWorking;
    c.image = symbol(state == DJMissing ? @"opticaldisc" : state == DJWorking ? @"stop.fill" : @"play.fill", 17, ink);
    _primary.configuration = c;
    set_title(_primary, state == DJMissing ? T(@"เลือกไฟล์ ISO", @"Choose ISO") : state == DJWorking ? T(@"หยุด", @"Stop")
              : state == DJReady ? T(@"เล่นเกม", @"Play") : T(@"กำลังเปิดเกม…", @"Starting…"), 19, ink);
    _primary.userInteractionEnabled = state != DJStarting;
    for (UIButton *b in _tools)
        b.enabled = state == DJMissing || state == DJReady;
    _xbe.text = state == DJReady || state == DJStarting ? T(@"ถูกต้อง", @"Correct") : @"–";
    if (state != DJStarting)
        _files.text = state == DJReady ? [NSString stringWithFormat:T(@"%lu ไฟล์", @"%lu files"), (unsigned long)game_file_count()] : @"–";
    [self showPhone];
}

- (void)check
{
    /* 118 files are on the disc; a copy through the Files app may still be under way. */
    if (find_game()) {
        BOOL whole = game_file_count() >= 118;
        [self show:DJReady title:whole ? T(@"พร้อมเล่น", @"Ready to play") : T(@"ไฟล์เกมอาจไม่ครบ", @"Files may be missing")
            detail:whole ? T(@"ไฟล์เกมครบแล้ว", @"All game files are here") : T(@"แผ่นเกมมี 118 ไฟล์", @"The disc has 118 files")];
        return;
    }
    NSString *iso = find_iso();
    if (iso)
        [self unpack:[NSURL fileURLWithPath:iso] own:YES];
    else if ([NSFileManager.defaultManager fileExistsAtPath:[documents() stringByAppendingPathComponent:@"game/default.xbe"]])
        [self show:DJMissing title:T(@"ไฟล์เกมไม่ตรงรุ่น", @"Wrong game files")
            detail:T(@"default.xbe ไม่ใช่รุ่น USA หรือยังคัดลอกไม่เสร็จ", @"default.xbe is not the USA version, or is still being copied")];
    else
        [self show:DJMissing title:T(@"ยังไม่มีไฟล์เกม", @"No game files yet")
            detail:T(@"เลือกไฟล์ ISO แผ่น Xbox รุ่น USA (ใช้ราว 3 GB) หรือวางไว้ในโฟลเดอร์ Def Jam ในแอปไฟล์", @"Choose the ISO of your USA Xbox disc (about 3 GB), or put it in the Def Jam folder in Files")];
}

- (void)becameActive
{
    if (_state == DJMissing && !self.presentedViewController)
        [self check];
}

/* ── What its buttons do ── */

- (void)primaryTapped
{
    if (_state == DJMissing)
        [self pick];
    else if (_state == DJWorking)
        atomic_store(&_stop, 1);
    else if (_state == DJReady) {
        [self show:DJStarting title:T(@"กำลังเปิดเกม", @"Starting the game") detail:T(@"รอสักครู่", @"One moment")];
        self.finished = YES;
    }
}

- (void)openSettings
{
    __weak DJLauncher *me = self;
    settings_panel(self.view, ^{ [me showPhone]; }, nil, nil);
}

- (UIMenu *)filesMenu
{
    __weak DJLauncher *me = self;
    return [UIMenu menuWithTitle:@"" children:@[
        [UIAction actionWithTitle:T(@"เปิดในแอปไฟล์", @"Open in Files") image:[UIImage systemImageNamed:@"folder"] identifier:nil
                          handler:^(UIAction *a) {
            NSURL *u = [NSURL URLWithString:[@"shareddocuments://" stringByAppendingString:
                [documents() stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]]];
            if (u) [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
        }],
        [UIAction actionWithTitle:T(@"เลือกไฟล์ ISO", @"Choose ISO") image:[UIImage systemImageNamed:@"opticaldisc"] identifier:nil
                          handler:^(UIAction *a) { [me pick]; }],
        [UIAction actionWithTitle:T(@"ตรวจไฟล์อีกครั้ง", @"Check again") image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil
                          handler:^(UIAction *a) { [me check]; }],
    ]];
}

- (void)openSupport { [self presentViewController:[DJSupport new] animated:YES completion:nil]; }

- (void)openContact
{
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://www.facebook.com/share/1Er6mhTZPo/?mibextid=wwXIfr"]
                                     options:@{} completionHandler:nil];
}

- (void)openMods { [self presentViewController:[DJMods new] animated:YES completion:nil]; }

- (void)openPad
{
    DJPadPage *p = [DJPadPage new];
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (report_take_crash() && report_server())
        [self presentViewController:[[DJReport alloc] initWithLogs:write_logs() crashed:YES] animated:YES completion:nil];
}

/* To the developer; in an app built without the server's address, the logs of the last two runs to
 * wherever the player sends them. */
- (void)shareLog:(UIButton *)from
{
    NSArray<NSURL *> *items = write_logs();
    if (report_server()) {
        [self presentViewController:[[DJReport alloc] initWithLogs:items crashed:NO] animated:YES completion:nil];
        return;
    }
    if (!items.count) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"ยังไม่มี log", @"No log yet")
            message:T(@"เปิดเกมก่อนหนึ่งครั้ง แล้วกลับมาส่ง log ที่นี่", @"Start the game once, then come back to send its log.")
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:T(@"ตกลง", @"OK") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    UIActivityViewController *s = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    s.popoverPresentationController.sourceView = from;
    [self presentViewController:s animated:YES completion:nil];
}

/* As a copy: an app signed by a sideloading tool is often refused files outside its own folder. On the
   phone's own storage iOS makes the copy at once and it takes no more space. */
- (void)pick
{
    UIDocumentPickerViewController *p =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeItem ] asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
    if (_state == DJMissing)        /* seen once the picker closes, until the copy arrives */
        _detail.text = T(@"กำลังรับไฟล์จากแอปไฟล์…", @"Getting the file from the Files app…");
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)p
{
    if (_state == DJMissing)
        [self check];
}

- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    if (urls.firstObject)
        [self unpack:urls.firstObject own:NO];
}

/* ── Unpacking ── */

static int progress(uint64_t done, uint64_t total, void *user)
{
    DJLauncher *self = (__bridge DJLauncher *)user;
    int now = total ? (int)(done * 1000 / total) : 0;

    if (atomic_exchange(&self->_permille, now) != now) {
        NSString *text = [NSString stringWithFormat:T(@"%.1f%% · %.2f จาก %.2f GB เปิดแอปค้างไว้",
                                                      @"%.1f%% · %.2f of %.2f GB. Keep the app open."),
                                                    now / 10.0, done / 1e9, total / 1e9];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_state != DJWorking) return;
            self->_bar.progress = now / 1000.0f;
            self->_detail.text = text;
        });
    }
    return !atomic_load(&self->_stop);
}

/* own: the image is in the app's Documents, where it takes the space twice. */
- (void)unpack:(NSURL *)url own:(BOOL)own
{
    if (_state == DJWorking)
        return;
    atomic_store(&_stop, 0);
    atomic_store(&_permille, -1);
    _bar.progress = 0;
    [self show:DJWorking title:T(@"กำลังแตกไฟล์เกม", @"Unpacking the game") detail:T(@"กำลังเปิดไฟล์…", @"Opening the file…")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL scoped = [url startAccessingSecurityScopedResource];
        __block NSString *problem = nil;
        NSError *error = nil;
        /* Coordinated: a file still in iCloud is downloaded first. */
        [[NSFileCoordinator new] coordinateReadingItemAtURL:url options:0 error:&error
                                                 byAccessor:^(NSURL *at) { problem = [self unpackFile:at.path]; }];
        if (scoped)
            [url stopAccessingSecurityScopedResource];
        if (error)
            problem = error.localizedDescription;
        if (!own)
            remove_picked_copy(url);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (problem) {
                [self show:DJMissing title:T(@"แตกไฟล์เกมไม่สำเร็จ", @"The game was not unpacked") detail:problem];
                return;
            }
            [self show:DJMissing title:@"" detail:@""];
            [self check];
            if (own)
                [self offerToDelete:url];
        });
    });
}

/* nil, or what went wrong. */
- (NSString *)unpackFile:(NSString *)path
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *part = [documents() stringByAppendingPathComponent:@"game.partial"];
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    uint64_t bytes = 0;
    unsigned files = 0;
    XisoResult r;

    if (fd < 0)
        return T(@"เปิดไฟล์นี้ไม่ได้", @"This file cannot be opened.");
    [fm removeItemAtPath:part error:nil];               /* only ever ours: an earlier attempt */
    r = xiso_measure(fd, &bytes, &files);
    if (!r) {
        uint64_t room = [[fm attributesOfFileSystemForPath:documents() error:nil][NSFileSystemFreeSize] unsignedLongLongValue];
        if (room && room < bytes + (200u << 20)) {
            close(fd);
            return [NSString stringWithFormat:T(@"พื้นที่ไม่พอ ต้องการ %.1f GB แต่เหลือ %.1f GB",
                                                @"Not enough space: %.1f GB needed, %.1f GB free."), bytes / 1e9, room / 1e9];
        }
        [fm createDirectoryAtPath:part withIntermediateDirectories:YES attributes:nil error:nil];
        keep_out_of_backup(part);
        r = xiso_extract(fd, part.fileSystemRepresentation, progress, (__bridge void *)self);
    }
    close(fd);
    NSString *problem = nil;
    switch (r) {
    case XISO_OK: {
        /* The name's case is the disc's. */
        NSString *xbe = nil;
        for (NSString *n in [fm contentsOfDirectoryAtPath:part error:nil])
            if ([n.lowercaseString isEqualToString:@"default.xbe"])
                xbe = n;
        if (xbe && ![xbe isEqualToString:@"default.xbe"])
            [fm moveItemAtPath:[part stringByAppendingPathComponent:xbe]
                        toPath:[part stringByAppendingPathComponent:@"default.xbe"] error:nil];
        if (!right_xbe([part stringByAppendingPathComponent:@"default.xbe"]))
            problem = T(@"แผ่นนี้ไม่ใช่ Def Jam: Fight for NY ของ Xbox รุ่น USA", @"This is not the USA Xbox disc of Def Jam: Fight for NY.");
        else if (!adopt(part))
            problem = T(@"ย้ายไฟล์เกมเข้าที่ไม่สำเร็จ", @"The unpacked game could not be moved into place.");
        break;
    }
    case XISO_NOT_AN_IMAGE: problem = T(@"ไฟล์นี้ไม่ใช่ ISO ของแผ่น Xbox", @"This file is not an Xbox disc image."); break;
    case XISO_TRUNCATED:    problem = T(@"ไฟล์ ISO ไม่ครบ ลองโหลดหรือคัดลอกใหม่", @"The disc image is incomplete. Copy it again."); break;
    case XISO_BAD:          problem = T(@"ไฟล์ ISO เสียหาย", @"The disc image is damaged."); break;
    case XISO_WRITE:        problem = T(@"เขียนไฟล์ไม่ได้ พื้นที่อาจเต็ม", @"The files could not be written. The device may be full."); break;
    case XISO_CANCELLED:    problem = T(@"หยุดแล้ว", @"Stopped."); break;
    }
    if (problem)
        [fm removeItemAtPath:part error:nil];
    return problem;
}

- (void)offerToDelete:(NSURL *)url
{
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:T(@"แตกไฟล์เกมเสร็จแล้ว", @"The game is unpacked")
                         message:T(@"ไม่ต้องใช้ไฟล์ ISO ในแอปนี้แล้ว จะลบเพื่อคืนพื้นที่ไหม", @"The ISO in this app is no longer needed. Delete it to free the space?")
                  preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"เก็บไว้", @"Keep") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"ลบ ISO", @"Delete ISO") style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *x) {
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        [self showPhone];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

/* ── Start-up ──────────────────────────────────────────────────────────── */

/* Only the two files made by write_logs stay where the player sees them. Up to build 13 the runs' own logs were
 * there too. */
static void prune_logs(void)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *seen = [documents() stringByAppendingPathComponent:@"logs"], *dir = run_logs();
    NSPredicate *runs = [NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'run-'"];
    NSMutableSet<NSString *> *kept = [NSMutableSet set];

    [fm createDirectoryAtPath:seen withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *n in [[fm contentsOfDirectoryAtPath:seen error:nil] filteredArrayUsingPredicate:runs])
        [fm moveItemAtPath:[seen stringByAppendingPathComponent:n] toPath:[dir stringByAppendingPathComponent:n] error:nil];
    for (NSString *n in [[[fm contentsOfDirectoryAtPath:dir error:nil] filteredArrayUsingPredicate:runs]
                         sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator) {
        NSString *run = [n hasSuffix:@".err"] ? n.stringByDeletingPathExtension : n;
        if (kept.count < 2)
            [kept addObject:run];
        if (![kept containsObject:run])
            [fm removeItemAtPath:[dir stringByAppendingPathComponent:n] error:nil];
    }
}

/* The images that stand for the console's hard disk: 5 GB to look at, but holes that take almost no room. Up to
 * build 15 they were among the saves, where they looked like lost space and could go into a backup. */
static void hide_disk_images(void)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"disk-images"];
    NSString *save = [documents() stringByAppendingPathComponent:@"save"];

    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    keep_out_of_backup(dir);
    for (int i = 0; i <= 5; i++) {
        NSString *name = [NSString stringWithFormat:@"Partition%d.img", i];
        [fm moveItemAtPath:[save stringByAppendingPathComponent:name] toPath:[dir stringByAppendingPathComponent:name] error:nil];
    }
    setenv("RECOMP_DISK_DIR", dir.fileSystemRepresentation, 1);
}

static UIWindow *s_window;

void ios_setup_run(void)
{
    DJLauncher *launcher;

    @autoreleasepool {
        NSString *docs = documents();
        [NSFileManager.defaultManager createDirectoryAtPath:docs withIntermediateDirectories:YES attributes:nil error:nil];
        chdir(docs.fileSystemRepresentation);
        setenv("DEFJAM_DATA", docs.fileSystemRepresentation, 1);
        setenv("DEFJAM_RUN_LOGS", run_logs().fileSystemRepresentation, 1);
        prune_logs();
        hide_disk_images();
        write_logs();           /* for a player who looks in the Files app */
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class])
                s_window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)s];
        if (!s_window)
            s_window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        launcher = [DJLauncher new];
        s_window.rootViewController = launcher;
        s_window.windowLevel = UIWindowLevelNormal + 2;     /* above SDL's launch window */
        [s_window makeKeyAndVisible];
        UIApplication.sharedApplication.idleTimerDisabled = YES;
    }
    while (!launcher.finished)
        @autoreleasepool {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
        }
}

void ios_setup_dismiss(void)
{
    UIWindow *window = s_window;

    keep_log_written();
    report_game_running(YES);
    s_window = nil;
    if (!window)
        return;
    window.userInteractionEnabled = NO;
    [UIView animateWithDuration:.4 delay:.6 options:0 animations:^{ window.alpha = 0; }
                     completion:^(BOOL done) { window.hidden = YES; window.rootViewController = nil; }];
}
