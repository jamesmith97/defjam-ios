/*
 * report_sheet.m -- see report_sheet.h. Nothing is sent unless the player asks. A report carries the logs, the
 * player's note and pictures, the build, the phone's model, the iOS version and a random number that only tells
 * one phone's reports from another's. The other end is tools/report-worker.
 */
#import <PhotosUI/PhotosUI.h>
#include <sys/utsname.h>

#include "ios_bridge.h"
#import "launcher_ui.h"
#import "report_sheet.h"

static NSString *const kRunning = @"report.running", *const kDevice = @"report.device";

enum { PICTURES = 3 };
/* Of each log. What went wrong is at the end; the phone and the settings are at the beginning. */
static const NSUInteger k_log_start = 16 * 1024, k_log_end = 180 * 1024;
/* The server takes 700,000 characters of Base64, which is a third more than the picture. */
static const NSUInteger k_largest_picture = 500000;

typedef NS_ENUM(NSInteger, Answer) { AnswerSent, AnswerTooSoon, AnswerFailed };

NSURL *report_server(void)
{
    NSString *at = [NSBundle.mainBundle objectForInfoDictionaryKey:@"DJReportURL"];
    return [at hasPrefix:@"https://"] ? [NSURL URLWithString:at] : nil;
}

/* ── Did the last run end by itself? ── */

void report_game_running(BOOL running)
{
    static BOOL started;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        void (^note)(NSNotificationName, BOOL) = ^(NSNotificationName name, BOOL here) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
                if (started) [NSUserDefaults.standardUserDefaults setBool:here forKey:kRunning];
            }];
        };
        note(UIApplicationDidEnterBackgroundNotification, NO);
        note(UIApplicationWillEnterForegroundNotification, YES);
        note(UIApplicationWillTerminateNotification, NO);
    });
    started = running;
    [NSUserDefaults.standardUserDefaults setBool:running forKey:kRunning];
}

void ios_game_ended(void)
{
    report_game_running(NO);
    [NSUserDefaults.standardUserDefaults synchronize];      /* the process is about to go */
}

BOOL report_take_crash(void)
{
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    BOOL crashed = [d boolForKey:kRunning];
    [d removeObjectForKey:kRunning];
    return crashed;
}

/* ── What is sent ── */

static NSString *device(void)
{
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSString *id_ = [d stringForKey:kDevice];

    if (id_.length != 32) {
        id_ = [NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""].lowercaseString;
        [d setObject:id_ forKey:kDevice];
    }
    return id_;
}

/* A cut may fall inside a character, which UTF-8 decoding of the whole would refuse. */
static NSString *text_of(NSData *d)
{
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding] ?: @"";
}

static NSString *shortened(NSURL *log)
{
    NSData *d = [NSData dataWithContentsOfURL:log options:NSDataReadingMappedIfSafe error:nil] ?: NSData.data;

    if (d.length <= k_log_start + k_log_end)
        return text_of(d);
    return [NSString stringWithFormat:@"%@\n[...]\n%@", text_of([d subdataWithRange:NSMakeRange(0, k_log_start)]),
            text_of([d subdataWithRange:NSMakeRange(d.length - k_log_end, k_log_end)])];
}

/* As the server takes them: a JPEG, made smaller until it fits. */
static NSData *small_picture(UIImage *picture)
{
    for (CGFloat side = 1600; side >= 400; side /= 2) {
        CGSize size = picture.size;
        CGFloat scale = MIN(1, side / MAX(MAX(size.width, size.height), 1));
        CGRect frame = CGRectMake(0, 0, size.width * scale, size.height * scale);
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
        f.scale = 1;
        f.opaque = YES;
        NSData *d = [[[UIGraphicsImageRenderer alloc] initWithSize:frame.size format:f]
            JPEGDataWithCompressionQuality:.7 actions:^(UIGraphicsImageRendererContext *c) { [picture drawInRect:frame]; }];
        if (d.length <= k_largest_picture)
            return d;
    }
    return nil;
}

static void send_report(NSString *note, NSArray<NSData *> *pictures, BOOL crashed, NSArray<NSURL *> *logs,
                        void (^answer)(Answer, NSInteger number))
{
    NSMutableString *log = [NSMutableString string];
    NSMutableArray<NSString *> *encoded = [NSMutableArray array];
    struct utsname phone;

    /* The latest run last: the server keeps the end of a log that is too long. */
    for (NSURL *file in logs.reverseObjectEnumerator)
        [log appendFormat:@"==== %@\n%@\n", file.lastPathComponent, shortened(file)];
    if (!log.length)
        [log appendString:@"(no log yet)"];
    for (NSData *p in pictures)
        [encoded addObject:[p base64EncodedStringWithOptions:0]];
    uname(&phone);
    NSDictionary *report = @{
        @"device": device(), @"kind": crashed ? @"crash" : @"manual", @"note": note ?: @"",
        @"build": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"",
        @"model": @(phone.machine), @"ios": UIDevice.currentDevice.systemVersion, @"log": log, @"pictures": encoded };
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:report_server()];
    r.HTTPMethod = @"POST";
    r.timeoutInterval = 60;
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:report options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *res, NSError *error) {
        id reply = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        Answer a = AnswerFailed;
        NSInteger number = 0;
        if ([reply isKindOfClass:NSDictionary.class]) {
            if ([reply[@"ok"] boolValue]) {
                a = AnswerSent;
                number = [reply[@"id"] integerValue];
            } else if ([reply[@"reason"] isEqual:@"slow"])
                a = AnswerTooSoon;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ answer(a, number); });
    }] resume];
}

/* ── The sheet ── */

@interface DJReport () <PHPickerViewControllerDelegate, UITextViewDelegate>
@end

@implementation DJReport {
    NSArray<NSURL *> *_logs;
    BOOL _crashed;
    NSMutableArray<NSData *> *_pictures;
    UITextView *_text;
    UILabel *_hint, *_status;
    UIStackView *_thumbnails;
    UIButton *_attach, *_send, *_close;
}

- (instancetype)initWithLogs:(NSArray<NSURL *> *)logs crashed:(BOOL)crashed
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _logs = logs;
        _crashed = crashed;
        _pictures = [NSMutableArray array];
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (UIButton *)capsule:(NSString *)title main:(BOOL)main action:(SEL)action
{
    UIButtonConfiguration *c = main ? UIButtonConfiguration.filledButtonConfiguration : glass_button();
    if (main) {
        c.baseBackgroundColor = gold();
        c.baseForegroundColor = UIColor.blackColor;
    } else
        c.baseForegroundColor = UIColor.whiteColor;
    c.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    c.contentInsets = NSDirectionalEdgeInsetsMake(4, 10, 4, 10);
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    set_title(b, title, 15, main ? UIColor.blackColor : UIColor.whiteColor);
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:.6];
    UIVisualEffectView *card = glass_pane(28, [UIColor colorWithWhite:.04 alpha:.7]);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];

    UILabel *title = label(18, UIFontWeightBold, UIColor.whiteColor);
    title.text = _crashed ? T(@"เกมปิดไปกลางคัน แจ้งบัคไหม", @"The game closed by itself. Report it?") : T(@"แจ้งบัค", @"Report a bug");
    title.textAlignment = NSTextAlignmentCenter;
    _close = [self capsule:T(@"ปิด", @"Close") main:NO action:@selector(close)];
    _send = [self capsule:T(@"ส่ง", @"Send") main:YES action:@selector(send)];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[ _close, title, _send ]];
    top.spacing = 12;

    /* The text takes the height the keyboard leaves. */
    _text = [UITextView new];
    _text.delegate = self;
    _text.font = [UIFont systemFontOfSize:16];
    _text.textColor = UIColor.whiteColor;
    _text.backgroundColor = [UIColor colorWithWhite:1 alpha:.08];
    _text.layer.cornerRadius = 16;
    _text.textContainerInset = UIEdgeInsetsMake(10, 10, 10, 10);
    _text.keyboardAppearance = UIKeyboardAppearanceDark;
    _hint = label(16, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:.45]);
    _hint.translatesAutoresizingMaskIntoConstraints = NO;
    _hint.text = T(@"เกิดอะไรขึ้น ทำอะไรอยู่ตอนนั้น", @"What happened, and what were you doing?");
    [_text addSubview:_hint];

    _attach = [self capsule:T(@"แนบรูป", @"Add pictures") main:NO action:@selector(attach)];
    _thumbnails = [UIStackView new];
    _thumbnails.spacing = 6;
    _thumbnails.distribution = UIStackViewDistributionFillEqually;
    _status = label(12, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:.7]);
    _status.text = T(@"ส่ง log 2 รอบล่าสุด รุ่นเครื่อง และเวอร์ชัน iOS ไปด้วย", @"The logs of the last two runs, the phone's model and the iOS version go with it.");
    _status.numberOfLines = 0;
    /* Gives way first when the keyboard is up. */
    [_status setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    UIStackView *side = [[UIStackView alloc] initWithArrangedSubviews:@[ _attach, _thumbnails, _status, [UIView new] ]];
    side.axis = UILayoutConstraintAxisVertical;
    side.spacing = 8;
    UIStackView *middle = [[UIStackView alloc] initWithArrangedSubviews:@[ _text, side ]];
    middle.spacing = 12;
    UIStackView *rows = [[UIStackView alloc] initWithArrangedSubviews:@[ top, middle ]];
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 10;
    [card.contentView addSubview:rows];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UIView *inner = card.contentView;
    NSLayoutConstraint *tall = [card.heightAnchor constraintEqualToConstant:300], *wide = [card.widthAnchor constraintEqualToConstant:620];
    tall.priority = UILayoutPriorityDefaultHigh;
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:12],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-16],
        [card.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-8],
        tall, wide,
        [rows.leadingAnchor constraintEqualToAnchor:inner.leadingAnchor constant:14],
        [rows.trailingAnchor constraintEqualToAnchor:inner.trailingAnchor constant:-14],
        [rows.topAnchor constraintEqualToAnchor:inner.topAnchor constant:12],
        [rows.bottomAnchor constraintEqualToAnchor:inner.bottomAnchor constant:-14],
        [top.heightAnchor constraintEqualToConstant:38],
        [_close.widthAnchor constraintEqualToConstant:80],
        [_send.widthAnchor constraintEqualToConstant:80],
        [side.widthAnchor constraintEqualToConstant:170],
        [_attach.heightAnchor constraintEqualToConstant:38],
        [_hint.leadingAnchor constraintEqualToAnchor:_text.leadingAnchor constant:15],
        [_hint.topAnchor constraintEqualToAnchor:_text.topAnchor constant:10],
    ]];
}

- (void)textViewDidChange:(UITextView *)t { _hint.hidden = t.text.length > 0; }

/* iOS shows the album itself and hands over only the picked pictures, so this needs no permission. */
- (void)attach
{
    PHPickerConfiguration *c = [PHPickerConfiguration new];
    c.filter = PHPickerFilter.imagesFilter;
    c.selectionLimit = PICTURES - (NSInteger)_pictures.count;
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:c];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results
{
    [picker dismissViewControllerAnimated:YES completion:nil];
    for (PHPickerResult *r in results) {
        if (![r.itemProvider canLoadObjectOfClass:UIImage.class]) {
            [self add:nil];
            continue;
        }
        [r.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> picture, NSError *error) {
            NSData *d = picture ? small_picture((UIImage *)picture) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ [self add:d]; });
        }];
    }
}

- (void)add:(NSData *)picture
{
    if (!picture) {
        _status.text = T(@"เปิดรูปที่เลือกไม่ได้", @"That picture cannot be opened.");
        return;
    }
    if (_pictures.count == PICTURES)
        return;
    [_pictures addObject:picture];
    [self showPictures];
}

- (void)showPictures
{
    for (UIView *old in _thumbnails.arrangedSubviews)
        [old removeFromSuperview];
    for (NSUInteger i = 0; i < _pictures.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b setImage:[UIImage imageWithData:_pictures[i]] forState:UIControlStateNormal];
        b.imageView.contentMode = UIViewContentModeScaleAspectFill;
        b.layer.cornerRadius = 10;
        b.clipsToBounds = YES;
        b.tag = (NSInteger)i;
        b.accessibilityLabel = T(@"เอารูปออก", @"Remove the picture");
        [b addTarget:self action:@selector(removePicture:) forControlEvents:UIControlEventTouchUpInside];
        NSLayoutConstraint *h = [b.heightAnchor constraintEqualToConstant:44];
        h.priority = UILayoutPriorityDefaultLow + 1;        /* smaller while the keyboard is up */
        h.active = YES;
        [_thumbnails addArrangedSubview:b];
    }
    _attach.enabled = _pictures.count < PICTURES;
    if (_pictures.count)
        _status.text = T(@"แตะรูปเพื่อเอาออก", @"Tap a picture to remove it.");
}

- (void)removePicture:(UIButton *)b
{
    [_pictures removeObjectAtIndex:(NSUInteger)b.tag];
    [self showPictures];
}

- (void)busy:(BOOL)busy
{
    _send.enabled = _close.enabled = !busy;
    _attach.enabled = !busy && _pictures.count < PICTURES;
    _thumbnails.userInteractionEnabled = !busy;
    _text.editable = !busy;
}

- (void)send
{
    [self.view endEditing:YES];
    [self busy:YES];
    _status.text = T(@"กำลังส่ง…", @"Sending…");
    send_report(_text.text, _pictures, _crashed, _logs, ^(Answer a, NSInteger number) {
        [self busy:NO];
        switch (a) {
        case AnswerSent: [self thank:number]; break;
        case AnswerTooSoon:
            self->_status.text = T(@"เพิ่งส่งไปเมื่อกี้ รอ 1 นาทีแล้วกดส่งใหม่", @"One was just sent. Wait a minute, then send again.");
            break;
        case AnswerFailed:
            self->_status.text = T(@"ส่งไม่สำเร็จ", @"It was not sent.");
            [self offerToShare];
            break;
        }
    });
}

- (void)thank:(NSInteger)number
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"ส่งถึงผู้พัฒนาแล้ว ขอบคุณครับ", @"Sent to the developer. Thank you!")
        message:[NSString stringWithFormat:T(@"รายงานเลขที่ %ld", @"Report number %ld"), (long)number]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"ตกลง", @"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self close]; }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)offerToShare
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"ส่งไม่สำเร็จ", @"It was not sent")
        message:T(@"ตรวจอินเทอร์เน็ตแล้วกดส่งใหม่ หรือส่งไฟล์ log ทางแอปอื่น", @"Check the connection and send again, or send the log files with another app.")
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"ปิด", @"Close") style:UIAlertActionStyleCancel handler:nil]];
    if (_logs.count)
        [a addAction:[UIAlertAction actionWithTitle:T(@"ส่งไฟล์เอง", @"Send the files") style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *x) { [self share]; }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)share
{
    UIActivityViewController *s = [[UIActivityViewController alloc] initWithActivityItems:_logs applicationActivities:nil];
    s.popoverPresentationController.sourceView = _send;
    [self presentViewController:s animated:YES completion:nil];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

@end
