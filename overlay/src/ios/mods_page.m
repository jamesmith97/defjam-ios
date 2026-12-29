/*
 * mods_page.m -- see mods_page.h.
 *
 * A pack is a folder in Documents/mods. The game reads which ones to use from settings.ini: texture
 * packs in [textures] packs, where the last wins, and one language pack in [language] pack. The
 * downloads are the ones of mod_list.h, checked against its SHA-256 before anything is unpacked.
 *
 * Fighters and clothing are not used as they come: upstream's helper installs them, makes the game's
 * files from them and the disc, and keeps the list in mod-manager/state.json (ios_python.h).
 */
#import <CommonCrypto/CommonDigest.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <fcntl.h>
#include <stdatomic.h>
#include <unistd.h>

#include "ios_bridge.h"
#include "ios_python.h"
#import "launcher_ui.h"
#include "mod_list.h"
#import "mods_page.h"
#include "pack_zip.h"
#include "recomp_settings.h"

static NSString *mods_folder(void) { return [documents() stringByAppendingPathComponent:@"mods"]; }
static NSString *partial_folder(void) { return [mods_folder() stringByAppendingPathComponent:@".partial"]; }

static BOOL has_file(NSString *folder, NSString *name)
{
    return [NSFileManager.defaultManager fileExistsAtPath:[folder stringByAppendingPathComponent:name]];
}
static BOOL is_language(NSString *folder) { return has_file(folder, @"language.ini"); }
static BOOL is_pack(NSString *folder) { return is_language(folder) || has_file(folder, @"manifest.ini"); }

/* Of the two kinds the helper looks after. */
static BOOL is_fighter(NSString *folder) { return has_file(folder, @"fighters.json"); }
static BOOL is_managed(NSString *folder) { return is_fighter(folder) || has_file(folder, @"clothing.json"); }

static NSDictionary *helper_state(void)
{
    NSData *d = [NSData dataWithContentsOfFile:[documents() stringByAppendingPathComponent:@"mod-manager/state.json"]];
    id state = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [state isKindOfClass:NSDictionary.class] ? state : nil;
}

static BOOL managed_is(NSString *list, NSString *name)
{
    id names = helper_state()[list];
    return [names isKindOfClass:NSArray.class] && [names containsObject:name];
}

static NSString *setting(const char *section, const char *key)
{
    const RecompSetting *s = recomp_settings_find(section, key);
    return s ? @(s->stored_text) : @"";
}

static NSArray<NSString *> *packs_on(void)
{
    return recomp_settings_find("textures", "enabled") && recomp_settings_find("textures", "enabled")->stored
        ? [setting("textures", "packs") componentsSeparatedByString:@";"] : @[];
}

static BOOL is_on(NSString *name)
{
    if (is_managed([mods_folder() stringByAppendingPathComponent:name]))
        return managed_is(@"fighters", name) || managed_is(@"clothing", name);
    return is_language([mods_folder() stringByAppendingPathComponent:name])
        ? [setting("language", "pack") isEqualToString:name] : [packs_on() containsObject:name];
}

static NSUInteger place_in_list(NSString *name)
{
    for (NSUInteger i = 0; i < MOD_COUNT; i++)
        if ([name isEqualToString:@(k_mods[i].folder)])
            return i;
    return MOD_COUNT;
}

/* The game may keep this many MB of replaced pictures. Its own 2048 is a computer's; iOS ends an app
 * that takes too much of a phone's memory. */
static int picture_memory(void)
{
    uint64_t gb = (NSProcessInfo.processInfo.physicalMemory + (512u << 20)) >> 30;
    return gb >= 8 ? 768 : gb >= 6 ? 512 : 256;
}

static void switch_pack(NSString *name, BOOL on)
{
    if (is_language([mods_folder() stringByAppendingPathComponent:name]) || [setting("language", "pack") isEqualToString:name]) {
        if (on || [setting("language", "pack") isEqualToString:name])
            recomp_settings_set_text("language", "pack", on ? name.UTF8String : "");
        pc_settings_save();
        return;
    }
    NSMutableArray<NSString *> *packs = [NSMutableArray array];
    for (NSString *p in packs_on())             /* a pack that is gone leaves the list */
        if (![p isEqualToString:name] && is_pack([mods_folder() stringByAppendingPathComponent:p]))
            [packs addObject:p];
    if (on)
        [packs addObject:name];
    [packs sortWithOptions:NSSortStable usingComparator:^(NSString *a, NSString *b) {
        NSUInteger x = place_in_list(a), y = place_in_list(b);
        return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    recomp_settings_set_text("textures", "packs", [packs componentsJoinedByString:@";"].UTF8String);
    recomp_settings_set("textures", "enabled", packs.count > 0);
    const RecompSetting *memory = recomp_settings_find("textures", "cache_mb");
    if (memory && memory->stored == memory->def)
        recomp_settings_set("textures", "cache_mb", picture_memory());
    pc_settings_save();
}

void remove_picked_copy(NSURL *file)
{
    NSString *tmp = NSTemporaryDirectory().stringByResolvingSymlinksInPath;
    if ([file.path.stringByResolvingSymlinksInPath hasPrefix:[tmp stringByAppendingString:@"/"]])
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];
}

void remove_picked_copies(void)
{
    NSURL *tmp = [NSURL fileURLWithPath:NSTemporaryDirectory()];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:tmp.path error:nil])
        if ([name hasSuffix:@"-Inbox"])
            [NSFileManager.defaultManager removeItemAtURL:[tmp URLByAppendingPathComponent:name] error:nil];
}

void mods_add_thai(void)
{
    static NSString *const name = @"thai-defjam", *const key = @"thaiPackBuild";
    NSFileManager *files = NSFileManager.defaultManager;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *from = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:name];
    NSString *to = [mods_folder() stringByAppendingPathComponent:name];
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"], *had = [defaults stringForKey:key];

    /* Once for each build of the app: a pack the player deleted stays away. */
    if (!is_language(from) || !build || [had isEqualToString:build] || (had && !is_language(to)))
        return;
    NSString *next = [partial_folder() stringByAppendingPathComponent:name];
    [files createDirectoryAtPath:partial_folder() withIntermediateDirectories:YES attributes:nil error:nil];
    [files removeItemAtPath:next error:nil];
    if (![files copyItemAtPath:from toPath:next error:nil])
        return;
    [files removeItemAtPath:to error:nil];
    if (![files moveItemAtPath:next toPath:to error:nil])
        return;
    if (!had)
        switch_pack(name, YES);
    [defaults setObject:build forKey:key];
}

static NSString *in_mb(unsigned long long bytes)
{
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}

@interface DJMods () <NSURLSessionDownloadDelegate, UIDocumentPickerDelegate>
@end

@implementation DJMods {
    UIStackView *_rows;
    UIVisualEffectView *_foot;
    UILabel *_note;
    UIProgressView *_bar;
    UIButton *_close, *_stopButton, *_file;
    BOOL _busy;
    NSURLSession *_session;
    NSURLSessionDownloadTask *_task;
    const ModDownload *_wanted;
    NSString *_downloaded;
    NSMutableDictionary<NSString *, NSData *> *_halves;     /* downloads that stopped on the way */
    BOOL _waiting;                                          /* cut off in the background: goes on when back */
    atomic_int _stop, _permille;
}

- (instancetype)init
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        self.modalPresentationStyle = UIModalPresentationFullScreen;
        _halves = [NSMutableDictionary dictionary];
    }
    return self;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }

- (UIButton *)button:(NSString *)title main:(BOOL)main action:(SEL)action
{
    UIButtonConfiguration *c = main ? UIButtonConfiguration.filledButtonConfiguration : glass_button();
    if (main)
        c.baseBackgroundColor = gold();
    c.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    c.contentInsets = NSDirectionalEdgeInsetsMake(7, 16, 7, 16);
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    set_title(b, title, 14, main ? UIColor.blackColor : UIColor.whiteColor);
    if (action)
        [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [b setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [b setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return b;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    /* The launcher's own city, darker, since the words here go all the way across. */
    self.view.backgroundColor = [UIColor colorWithRed:.02 green:.015 blue:.01 alpha:1];
    self.view.tintColor = gold();
    self.view.clipsToBounds = YES;
    UIImageView *city = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"launcher-city.jpg"]];
    city.contentMode = UIViewContentModeScaleAspectFill;
    UIView *dark = [UIView new];
    dark.backgroundColor = [UIColor colorWithWhite:0 alpha:.45];
    for (UIView *v in @[ city, dark ]) {
        v.frame = self.view.bounds;
        v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.view addSubview:v];
    }
    /* What an interrupted installation left. */
    [NSFileManager.defaultManager removeItemAtPath:partial_folder() error:nil];

    UILabel *title = label(24, UIFontWeightHeavy, UIColor.whiteColor);
    title.text = T(@"มอด", @"Mods");
    _file = [self button:T(@"ติดตั้งจากไฟล์ ZIP", @"Install a ZIP") main:NO action:@selector(pick)];
    _close = [self button:T(@"เสร็จ", @"Done") main:YES action:@selector(close)];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[ title, _file, _close ]];
    top.spacing = 10;
    top.alignment = UIStackViewAlignmentCenter;

    _rows = [UIStackView new];
    _rows.axis = UILayoutConstraintAxisVertical;
    _rows.spacing = 10;
    _rows.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *scroll = [UIScrollView new];
    scroll.alwaysBounceVertical = YES;
    [scroll addSubview:_rows];

    _note = label(13, UIFontWeightMedium, [UIColor colorWithWhite:.86 alpha:1]);
    _note.numberOfLines = 2;
    _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _bar.progressTintColor = gold();
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[ _note, _bar ]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 7;
    _stopButton = [self button:T(@"หยุด", @"Stop") main:NO action:@selector(stop)];
    UIStackView *foot = [[UIStackView alloc] initWithArrangedSubviews:@[ words, _stopButton ]];
    foot.spacing = 14;
    foot.alignment = UIStackViewAlignmentCenter;
    foot.translatesAutoresizingMaskIntoConstraints = NO;
    _foot = glass_pane(20, nil);
    [_foot.contentView addSubview:foot];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    for (UIView *v in @[ top, scroll, _foot ]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [v.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
            [v.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16] ]];
    }
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [top.heightAnchor constraintEqualToConstant:40],
        [scroll.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:10],
        [scroll.bottomAnchor constraintEqualToAnchor:_foot.topAnchor constant:-10],
        [_foot.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-14],
        [_foot.heightAnchor constraintEqualToConstant:56],
        [foot.leadingAnchor constraintEqualToAnchor:_foot.contentView.leadingAnchor constant:16],
        [foot.trailingAnchor constraintEqualToAnchor:_foot.contentView.trailingAnchor constant:-12],
        [foot.centerYAnchor constraintEqualToAnchor:_foot.contentView.centerYAnchor],
        [_rows.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [_rows.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [_rows.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [_rows.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [_rows.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(becameActive)
                                               name:UIApplicationDidBecomeActiveNotification object:nil];
    [self idle:T(@"มอดมีผลเมื่อเปิดเกมครั้งถัดไป ไฟล์ใหญ่ ควรโหลดผ่าน Wi-Fi",
                 @"Mods take effect the next time the game starts. They are large: use Wi-Fi.")];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

/* ── The rows ── */

- (UIView *)card:(NSString *)name about:(NSString *)about controls:(NSArray<UIView *> *)controls
{
    UILabel *title = label(16, UIFontWeightSemibold, UIColor.whiteColor);
    title.text = name;
    UILabel *text = label(12.5, UIFontWeightRegular, [UIColor colorWithWhite:.76 alpha:1]);
    text.text = about;
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[ title, text ]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 3;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:[@[ words ] arrayByAddingObjectsFromArray:controls]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    row.layoutMarginsRelativeArrangement = YES;
    row.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 16, 0, 14);
    UIVisualEffectView *card = glass_pane(20, nil);
    row.frame = card.contentView.bounds;
    row.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [card.contentView addSubview:row];
    [card.heightAnchor constraintEqualToConstant:62].active = YES;
    return card;
}

- (NSArray<UIView *> *)controlsFor:(NSString *)folder named:(NSString *)name
{
    __weak DJMods *me = self;
    UISwitch *on = [[UISwitch alloc] initWithFrame:CGRectZero primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
        BOOL want = ((UISwitch *)a.sender).on;
        if (is_managed([mods_folder() stringByAppendingPathComponent:folder])) {
            [me switchManaged:folder named:name on:want];
            return;
        }
        switch_pack(folder, want);
        [me list];                              /* one language at a time: another may have gone off */
    }]];
    on.on = is_on(folder);
    on.onTintColor = gold();
    on.enabled = !_busy;
    on.accessibilityLabel = name;
    [on setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIButtonConfiguration *c = UIButtonConfiguration.plainButtonConfiguration;
    c.image = symbol(@"trash", 15, [UIColor colorWithRed:1 green:.42 blue:.4 alpha:1]);
    UIButton *bin = [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
        [me askToDelete:folder named:name];
    }]];
    bin.enabled = !_busy;
    bin.accessibilityLabel = T(@"ลบ", @"Delete");
    [bin setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return @[ on, bin ];
}

- (void)list
{
    NSMutableArray<NSString *> *others = [NSMutableArray array];

    for (UIView *v in _rows.arrangedSubviews)
        [v removeFromSuperview];
    for (NSUInteger i = 0; i < MOD_COUNT; i++) {
        const ModDownload *m = &k_mods[i];
        NSString *folder = @(m->folder), *name = @(m->name);
        NSArray<UIView *> *controls;
        NSString *home = [mods_folder() stringByAppendingPathComponent:folder];
        if (is_pack(home) || is_managed(home))
            controls = [self controlsFor:folder named:name];
        else {
            UIButton *get = [self button:_halves[folder] ? T(@"โหลดต่อ", @"Resume") : T(@"ติดตั้ง", @"Install") main:YES action:NULL];
            __weak DJMods *me = self;
            [get addAction:[UIAction actionWithHandler:^(UIAction *a) { [me download:m]; }] forControlEvents:UIControlEventTouchUpInside];
            get.enabled = !_busy;
            controls = @[ get ];
        }
        [_rows addArrangedSubview:[self card:name about:[NSString stringWithFormat:@"%@ · %@", T(@(m->thai), @(m->english)), in_mb(m->size)]
                                    controls:controls]];
    }
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:mods_folder() error:nil])
        if (place_in_list(n) == MOD_COUNT && ![n hasPrefix:@"fighter-ui-"]      /* what the helper made for a fighter */
                && (is_pack([mods_folder() stringByAppendingPathComponent:n]) || is_managed([mods_folder() stringByAppendingPathComponent:n])))
            [others addObject:n];
    for (NSString *n in [others sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        NSString *home = [mods_folder() stringByAppendingPathComponent:n];
        NSString *about = is_language(home) ? T(@"มอดภาษา เปิดได้ทีละภาษา", @"Language pack, one at a time")
            : is_fighter(home) ? T(@"มอดตัวละคร", @"Fighter pack") : is_managed(home) ? T(@"มอดเสื้อผ้า", @"Clothing pack")
            : T(@"มอดภาพ", @"Texture pack");
        [_rows addArrangedSubview:[self card:n about:about controls:[self controlsFor:n named:n]]];
    }
}

- (void)idle:(NSString *)note
{
    _busy = NO;
    _note.text = note;
    _bar.hidden = _stopButton.hidden = YES;
    _close.enabled = _file.enabled = YES;
    [self list];
}

- (void)busy:(NSString *)note
{
    if (!_busy) {
        _busy = YES;
        _bar.progress = 0;
        _bar.hidden = _stopButton.hidden = NO;
        _close.enabled = _file.enabled = NO;
        [self list];
    }
    _note.text = note;
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)askToDelete:(NSString *)folder named:(NSString *)name
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:T(@"ลบ %@ ไหม", @"Delete %@?"), name]
        message:T(@"เกมและเซฟไม่ถูกแตะ ติดตั้งใหม่ได้ทุกเมื่อ", @"The game and its saves are not touched. You can install it again.")
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"ยกเลิก", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"ลบ", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        if (is_managed([mods_folder() stringByAppendingPathComponent:folder])) {
            [self work:T(@"กำลังลบ…", @"Deleting…") done:[NSString stringWithFormat:T(@"ลบ %@ แล้ว", @"%@ was deleted"), name] on:^NSString *{
                NSString *problem = is_on(folder) ? [self setManaged:folder on:NO] : nil;
                return problem ?: [self helper:"remove" pack:folder zip:nil];
            }];
            return;
        }
        switch_pack(folder, NO);
        NSError *e = nil;
        BOOL gone = [NSFileManager.defaultManager removeItemAtPath:[mods_folder() stringByAppendingPathComponent:folder] error:&e];
        [self idle:gone ? [NSString stringWithFormat:T(@"ลบ %@ แล้ว", @"%@ was deleted"), name] : e.localizedDescription];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

/* ── Upstream's helper ── */

/* Run one of its commands to the end, showing what it says. nil, or what went wrong. Not on the first thread. */
- (NSString *)helper:(const char *)command pack:(NSString *)pack zip:(NSString *)zip
{
    NSString *root = [documents() stringByAppendingPathComponent:@"mod-manager"];
    NSString *notes = [root stringByAppendingPathComponent:@"progress.ini"], *said = nil;
    int code = 1;

    [NSFileManager.defaultManager removeItemAtPath:notes error:nil];
    if (!ios_python_mods(command, documents().fileSystemRepresentation, pack.UTF8String, zip.fileSystemRepresentation))
        return T(@"เปิดตัวแปลงมอดไม่ได้", @"The mod helper did not start.");
    for (BOOL ended = NO, asked = NO; !ended; ) {
        usleep(100000);
        ended = ios_python_ended(&code) != 0;
        if (atomic_load(&_stop) && !asked)
            asked = [NSData.data writeToFile:[root stringByAppendingPathComponent:@"cancel"] atomically:NO];
        for (NSString *line in [[NSString stringWithContentsOfFile:notes encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"])
            if ([line hasPrefix:@"message="] && ![line isEqualToString:said]) {
                said = line;
                dispatch_async(dispatch_get_main_queue(), ^{ self->_note.text = [line substringFromIndex:8]; });
            }
    }
    return !code ? nil : said.length > 8 ? [said substringFromIndex:8] : T(@"ตัวแปลงมอดทำงานไม่สำเร็จ ดูใน log", @"The mod helper failed; see the log.");
}

/* The helper builds a fighter or clothes from the game's own files, so those must be here. */
- (NSString *)setManaged:(NSString *)folder on:(BOOL)on
{
    BOOL fighter = is_fighter([mods_folder() stringByAppendingPathComponent:folder]);
    if (on && !has_file([documents() stringByAppendingPathComponent:@"game"], @"default.xbe"))
        return T(@"ติดตั้งแล้ว แต่ต้องแตกไฟล์เกมจาก ISO ก่อนจึงจะเปิดมอดนี้ได้", @"Installed. Unpack the game from its ISO before turning this mod on.");
    return [self helper:fighter ? (on ? "fighter-enable" : "fighter-disable") : (on ? "clothing-enable" : "clothing-disable")
                   pack:folder zip:nil];
}

- (void)work:(NSString *)note done:(NSString *)done on:(NSString *(^)(void))job
{
    atomic_store(&_stop, 0);
    [self busy:note];
    _bar.hidden = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *problem = job();
        dispatch_async(dispatch_get_main_queue(), ^{ [self idle:problem ?: done]; });
    });
}

- (void)switchManaged:(NSString *)folder named:(NSString *)name on:(BOOL)on
{
    [self work:on ? T(@"กำลังเตรียมมอดจากไฟล์เกม…", @"Preparing the mod from the game files…") : T(@"กำลังปิดมอด…", @"Turning the mod off…")
          done:[NSString stringWithFormat:on ? T(@"เปิด %@ แล้ว", @"%@ is on") : T(@"ปิด %@ แล้ว", @"%@ is off"), name]
            on:^NSString *{ return [self setManaged:folder on:on]; }];
}

/* ── Getting one ── */

- (void)download:(const ModDownload *)m
{
    uint64_t room = [[NSFileManager.defaultManager attributesOfFileSystemForPath:documents() error:nil][NSFileSystemFreeSize] unsignedLongLongValue];
    /* The ZIP and what comes out of it, which is as large, are both there for a moment. */
    if (_busy)
        return;
    if (room && room < 2 * m->size + (300u << 20)) {
        [self idle:[NSString stringWithFormat:T(@"พื้นที่ไม่พอ ต้องว่าง %@ แต่เหลือ %@", @"Not enough space: %@ needed, %@ free"),
                    in_mb(2 * m->size + (300u << 20)), in_mb(room)]];
        return;
    }
    if (!_session)
        _session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration
                                                 delegate:self delegateQueue:NSOperationQueue.mainQueue];
    _wanted = m;
    [self busy:[NSString stringWithFormat:T(@"กำลังโหลด %s…", @"Downloading %s…"), m->name]];
    [self goOn];
}

- (void)goOn
{
    NSString *folder = @(_wanted->folder);
    NSData *half = _halves[folder];

    _waiting = NO;
    _downloaded = nil;
    [_halves removeObjectForKey:folder];
    _task = half ? [_session downloadTaskWithResumeData:half]
                 : [_session downloadTaskWithURL:[NSURL URLWithString:@(_wanted->url)]];
    [_task resume];
}

- (void)becameActive
{
    if (_waiting)
        [self goOn];
}

- (void)stop
{
    atomic_store(&_stop, 1);
    if (_waiting) {
        _waiting = NO;
        [self idle:T(@"หยุดแล้ว กดโหลดต่อได้", @"Stopped. You can resume it.")];
    } else if (_task) {
        NSString *folder = @(_wanted->folder);
        NSMutableDictionary *halves = _halves;
        __weak DJMods *me = self;
        [_task cancelByProducingResumeData:^(NSData *d) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (d) halves[folder] = d;
                [me idle:T(@"หยุดแล้ว กดโหลดต่อได้", @"Stopped. You can resume it.")];
            });
        }];
        _task = nil;
    }
}

- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didWriteData:(int64_t)n
    totalBytesWritten:(int64_t)done totalBytesExpectedToWrite:(int64_t)total
{
    if (t != _task)
        return;
    _bar.progress = (float)((double)done / (double)_wanted->size);
    _note.text = [NSString stringWithFormat:T(@"กำลังโหลด %s  %@ จาก %@", @"Downloading %s  %@ of %@"), _wanted->name,
                  in_mb((unsigned long long)done), in_mb(_wanted->size)];
}

- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didFinishDownloadingToURL:(NSURL *)at
{
    NSInteger code = ((NSHTTPURLResponse *)t.response).statusCode;
    NSString *to = [NSTemporaryDirectory() stringByAppendingPathComponent:@"mod.zip"];

    if (t != _task || (code != 200 && code != 206))
        return;
    /* The file is gone once this returns. */
    [NSFileManager.defaultManager removeItemAtPath:to error:nil];
    if ([NSFileManager.defaultManager moveItemAtURL:at toURL:[NSURL fileURLWithPath:to] error:nil])
        _downloaded = to;
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)error
{
    if (t != _task)
        return;
    _task = nil;
    if (_downloaded) {
        [self install:[NSURL fileURLWithPath:_downloaded] as:_wanted];
        return;
    }
    NSData *half = error.userInfo[NSURLSessionDownloadTaskResumeData];
    if (half)
        _halves[@(_wanted->folder)] = half;
    if (error && UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        _waiting = YES;
        return;
    }
    [self idle:[NSString stringWithFormat:T(@"โหลดไม่สำเร็จ: %@", @"The download failed: %@"), error ? error.localizedDescription
                : [NSString stringWithFormat:@"HTTP %ld", (long)((NSHTTPURLResponse *)t.response).statusCode]]];
}

- (void)pick
{
    UIDocumentPickerViewController *p =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeZIP ] asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    if (urls.firstObject)
        [self installFile:urls.firstObject];
}

- (void)installFile:(NSURL *)zip
{
    if (!_busy)
        [self install:zip as:NULL];
}

/* ── Unpacking ── */

static int unpacked(uint64_t done, uint64_t total, void *user)
{
    DJMods *self = (__bridge DJMods *)user;
    int now = total ? (int)(done * 1000 / total) : 0;

    if (atomic_exchange(&self->_permille, now) != now)
        dispatch_async(dispatch_get_main_queue(), ^{ self->_bar.progress = now / 1000.f; });
    return !atomic_load(&self->_stop);
}

/* From a download when m is given, which is then deleted, or from the player's own file. */
- (void)install:(NSURL *)zip as:(const ModDownload *)m
{
    atomic_store(&_stop, 0);
    atomic_store(&_permille, -1);
    [self busy:T(@"กำลังตรวจและแตกไฟล์มอด…", @"Checking and unpacking the mod…")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL scoped = !m && [zip startAccessingSecurityScopedResource];
        __block NSString *problem = nil, *name = nil;
        NSError *error = nil;
        [[NSFileCoordinator new] coordinateReadingItemAtURL:zip options:0 error:&error byAccessor:^(NSURL *at) {
            NSString *n = nil;
            problem = [self unpack:at.path as:m name:&n];
            name = n;
        }];
        if (scoped)
            [zip stopAccessingSecurityScopedResource];
        if (m)
            [NSFileManager.defaultManager removeItemAtURL:zip error:nil];
        else
            remove_picked_copy(zip);
        [NSFileManager.defaultManager removeItemAtPath:partial_folder() error:nil];
        if (error)
            problem = error.localizedDescription;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!problem && !is_managed([mods_folder() stringByAppendingPathComponent:name]))
                switch_pack(name, YES);
            [self idle:problem ?: [NSString stringWithFormat:T(@"ติดตั้งและเปิด %@ แล้ว", @"%@ is installed and on"),
                                   m ? @(m->name) : name]];
        });
    });
}

- (BOOL)file:(int)fd matches:(const char *)sha
{
    NSMutableData *block = [NSMutableData dataWithLength:1 << 20];
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_CTX c;
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    ssize_t n;

    CC_SHA256_Init(&c);
    while ((n = read(fd, block.mutableBytes, block.length)) > 0)
        CC_SHA256_Update(&c, block.bytes, (CC_LONG)n);
    CC_SHA256_Final(h, &c);
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
        snprintf(hex + 2 * i, 3, "%02x", h[i]);
    return n == 0 && !strcmp(hex, sha);
}

/* nil, or what went wrong. */
- (NSString *)unpack:(NSString *)path as:(const ModDownload *)m name:(NSString **)named
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *part = partial_folder(), *home;
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    char name[PACK_NAME];
    uint64_t bytes = 0;
    PackResult r;

    if (fd < 0)
        return T(@"เปิดไฟล์นี้ไม่ได้", @"This file cannot be opened.");
    if (m && ![self file:fd matches:m->sha256]) {
        close(fd);
        return T(@"ไฟล์ที่โหลดมาไม่ตรงกับของผู้ทำมอด ลองโหลดใหม่", @"The download is not the author's file. Try again.");
    }
    r = pack_measure(fd, name, &bytes);
    uint64_t room = [[fm attributesOfFileSystemForPath:documents() error:nil][NSFileSystemFreeSize] unsignedLongLongValue];
    if (!r && room && room < bytes + (200u << 20)) {
        close(fd);
        return [NSString stringWithFormat:T(@"พื้นที่ไม่พอ ต้องว่าง %@", @"Not enough space: %@ needed"), in_mb(bytes + (200u << 20))];
    }
    if (!r) {
        [fm removeItemAtPath:part error:nil];
        [fm createDirectoryAtPath:part withIntermediateDirectories:YES attributes:nil error:nil];
        keep_out_of_backup(mods_folder());
        r = pack_extract(fd, part.fileSystemRepresentation, unpacked, (__bridge void *)self);
    }
    close(fd);
    switch (r) {
    case PACK_OK:        break;
    case PACK_NOT_A_ZIP: return T(@"ไฟล์นี้ไม่ใช่ ZIP", @"This file is not a ZIP.");
    case PACK_LAYOUT:    return T(@"ZIP นี้ไม่ใช่มอดของเกมนี้", @"This ZIP is not a mod for this game.");
    case PACK_BAD:       return T(@"ไฟล์ ZIP เสียหาย", @"The ZIP is damaged.");
    case PACK_WRITE:     return T(@"เขียนไฟล์ไม่ได้ พื้นที่อาจเต็ม", @"The files could not be written. The device may be full.");
    case PACK_CANCELLED: return T(@"หยุดแล้ว", @"Stopped.");
    }
    if (is_managed(part)) {                 /* the helper checks and unpacks it its own way */
        NSString *problem;
        [fm removeItemAtPath:part error:nil];
        problem = [self helper:"install-local" pack:nil zip:path] ?: [self setManaged:@(name) on:YES];
        *named = @(name);
        return problem;
    }
    if (!is_pack(part))
        return T(@"ZIP นี้ไม่ใช่มอดของเกมนี้", @"This ZIP is not a mod for this game.");
    /* An earlier copy of the pack goes only once the new one is whole. */
    home = [mods_folder() stringByAppendingPathComponent:@(name)];
    [fm removeItemAtPath:home error:nil];
    NSError *e = nil;
    if (![fm moveItemAtPath:part toPath:home error:&e])
        return e.localizedDescription;
    *named = @(name);
    return nil;
}

@end
