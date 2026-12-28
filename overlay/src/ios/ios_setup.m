/*
 * ios_setup.m -- before the game starts: the app's folders, and the player's own game files.
 *
 * Everything lives in the app's Documents folder, which the Files app shows: game/ (the unpacked
 * disc), save/, settings.ini and logs/. When game/default.xbe is missing, a screen asks for the
 * disc image and unpacks it there. The app holds code made from one exact default.xbe, so any
 * other is refused: the data would not match the code.
 */
#import <CommonCrypto/CommonDigest.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <fcntl.h>
#include <stdatomic.h>
#include <unistd.h>

#include "ios_bridge.h"
#include "xiso.h"

static NSString *const kXbeHash = @"31cc0d11f7c656b1a6f337fdf7d9bbaac9df11c324a2fb881f7eb639d4be00c2";

static NSString *T(NSString *thai, NSString *english)
{
    static BOOL th;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ th = [NSLocale.preferredLanguages.firstObject hasPrefix:@"th"]; });
    return th ? thai : english;
}

static NSString *documents(void)
{
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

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

/* The disc can be unpacked again, so it stays out of the device's backup. */
static void keep_out_of_backup(NSString *path)
{
    [[NSURL fileURLWithPath:path] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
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

/* ── The screen ────────────────────────────────────────────────────────── */

@interface DJSetup : UIViewController <UIDocumentPickerDelegate>
@property (atomic) BOOL finished;
@end

@implementation DJSetup {
    UILabel *_status;
    UIProgressView *_bar;
    UIButton *_pick, *_again, *_cancel;
    BOOL _working;
    atomic_int _stop, _permille;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (UIButton *)button:(NSString *)title action:(SEL)action main:(BOOL)main
{
    UIButtonConfiguration *c = main ? UIButtonConfiguration.filledButtonConfiguration
                                    : UIButtonConfiguration.grayButtonConfiguration;
    c.title = title;
    c.buttonSize = UIButtonConfigurationSizeLarge;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithRed:.06 green:.06 blue:.07 alpha:1];
    self.view.tintColor = [UIColor colorWithRed:.8 green:.13 blue:.12 alpha:1];

    UILabel *title = [UILabel new];
    title.text = @"Def Jam: Fight for NY";
    title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightHeavy];
    UILabel *help = [UILabel new];
    help.numberOfLines = 0;
    help.textColor = UIColor.secondaryLabelColor;
    help.font = [UIFont systemFontOfSize:15];
    help.text = T(@"แอปนี้ไม่มีไฟล์เกมมาด้วย ให้เลือกไฟล์ ISO ของแผ่น Xbox รุ่น USA ที่เป็นของคุณ แล้วแอปจะแตกไฟล์ให้ (ใช้พื้นที่ประมาณ 3 GB)\n"
                  @"หรือวางโฟลเดอร์เกมที่แตกแล้วชื่อ game ไว้ในโฟลเดอร์ Def Jam ในแอปไฟล์ แล้วแตะ “ตรวจอีกครั้ง”",
                  @"The game's own files are not in this app. Choose the disc image (ISO) of your own USA Xbox copy and it will be unpacked here (about 3 GB).\n"
                  @"Or put an unpacked copy, in a folder named game, in the Def Jam folder in the Files app and tap Check again.");
    _status = [UILabel new];
    _status.numberOfLines = 0;
    _status.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
    _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _pick = [self button:T(@"เลือกไฟล์ ISO", @"Choose ISO") action:@selector(pick) main:YES];
    _pick.accessibilityIdentifier = @"pick";
    _again = [self button:T(@"ตรวจอีกครั้ง", @"Check again") action:@selector(check) main:NO];
    _cancel = [self button:T(@"หยุด", @"Stop") action:@selector(stop) main:NO];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ _pick, _again, _cancel ]];
    row.spacing = 12;
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ title, help, _bar, _status, row ]];
    all.axis = UILayoutConstraintAxisVertical;
    all.alignment = UIStackViewAlignmentLeading;
    all.spacing = 16;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:all];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [all.widthAnchor constraintEqualToAnchor:g.widthAnchor constant:-48];
    wide.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [all.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
        [all.centerYAnchor constraintEqualToAnchor:g.centerYAnchor],
        [all.widthAnchor constraintLessThanOrEqualToConstant:680], wide,
        [_bar.widthAnchor constraintEqualToAnchor:all.widthAnchor],
    ]];
    [self show:@"" working:NO];
}

- (void)show:(NSString *)text working:(BOOL)working
{
    _working = working;
    _status.text = text;
    _bar.hidden = _cancel.hidden = !working;
    _pick.hidden = _again.hidden = working;
}

- (void)check
{
    if (find_game()) {
        self.finished = YES;
        return;
    }
    NSString *iso = find_iso();
    if (iso)
        [self unpack:[NSURL fileURLWithPath:iso] own:YES];
    else if ([NSFileManager.defaultManager fileExistsAtPath:[documents() stringByAppendingPathComponent:@"game/default.xbe"]])
        [self show:T(@"default.xbe ในโฟลเดอร์ game ไม่ใช่รุ่น USA ที่แอปนี้ใช้ หรือคัดลอกมายังไม่ครบ",
                     @"The default.xbe in the game folder is not the USA version this app needs, or is still being copied.") working:NO];
    else
        [self show:T(@"ยังไม่พบไฟล์เกม", @"No game files found yet.") working:NO];
}

- (void)pick
{
    UIDocumentPickerViewController *p =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeData ] asCopy:NO];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    if (urls.firstObject)
        [self unpack:urls.firstObject own:NO];
}

- (void)stop { atomic_store(&_stop, 1); }

static int progress(uint64_t done, uint64_t total, void *user)
{
    DJSetup *self = (__bridge DJSetup *)user;
    int now = total ? (int)(done * 1000 / total) : 0;

    if (atomic_exchange(&self->_permille, now) != now) {
        NSString *text = [NSString stringWithFormat:T(@"กำลังแตกไฟล์เกม %.1f%% (%.2f / %.2f GB) เปิดแอปค้างไว้",
                                                      @"Unpacking the game: %.1f%% (%.2f of %.2f GB). Keep the app open."),
                                                    now / 10.0, done / 1e9, total / 1e9];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_working) return;
            self->_bar.progress = now / 1000.0f;
            self->_status.text = text;
        });
    }
    return !atomic_load(&self->_stop);
}

/* own: the image is in the app's Documents, where it takes the space twice. */
- (void)unpack:(NSURL *)url own:(BOOL)own
{
    if (_working)
        return;
    atomic_store(&_stop, 0);
    atomic_store(&_permille, -1);
    _bar.progress = 0;
    [self show:T(@"กำลังเปิดไฟล์…", @"Opening the file…") working:YES];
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
        dispatch_async(dispatch_get_main_queue(), ^{
            if (problem)
                [self show:problem working:NO];
            else if (own)
                [self offerToDelete:url];
            else
                self.finished = YES;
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
    [a addAction:[UIAlertAction actionWithTitle:T(@"เก็บไว้", @"Keep") style:UIAlertActionStyleCancel
                                        handler:^(UIAlertAction *x) { self.finished = YES; }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"ลบ ISO", @"Delete ISO") style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *x) {
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        self.finished = YES;
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

/* ── Start-up ──────────────────────────────────────────────────────────── */

/* Each run leaves a log and its .err; the newest ten files are kept. */
static void prune_logs(void)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = [documents() stringByAppendingPathComponent:@"logs"];
    NSPredicate *runs = [NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'run-'"];
    NSArray<NSString *> *names = [[[fm contentsOfDirectoryAtPath:dir error:nil] filteredArrayUsingPredicate:runs]
                                  sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i + 10 < names.count; i++)
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:names[i]] error:nil];
}

void ios_setup_run(void)
{
    @autoreleasepool {
        NSString *docs = documents();
        [NSFileManager.defaultManager createDirectoryAtPath:docs withIntermediateDirectories:YES attributes:nil error:nil];
        chdir(docs.fileSystemRepresentation);
        setenv("DEFJAM_DATA", docs.fileSystemRepresentation, 1);
        prune_logs();
        if (find_game())
            return;
    }
    UIWindow *window = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class])
            window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)s];
    if (!window)
        window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    DJSetup *setup = [DJSetup new];
    window.rootViewController = setup;
    window.windowLevel = UIWindowLevelNormal + 2;       /* above SDL's launch window */
    [window makeKeyAndVisible];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    [setup check];
    while (!setup.finished)
        @autoreleasepool {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
        }
    window.hidden = YES;
}
