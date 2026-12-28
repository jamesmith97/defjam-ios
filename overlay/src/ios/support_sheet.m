/* support_sheet.m -- see support_sheet.h. */
#import "glass.h"
#import "support_sheet.h"

/* Fetched when asked for, so that it can change without a new build; the author's other games show
 * the same picture. */
static NSString *const kPicture =
    @"https://github.com/jamesmith97/pes2018-ios/releases/download/Patch-thai/donate-qr.jpg";

/* The last one fetched, for a phone that is offline. */
static NSURL *kept(void)
{
    return [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject
            URLByAppendingPathComponent:@"support-qr.jpg"];
}

@implementation DJSupport {
    UIImageView *_picture;
    UILabel *_note;
    UIButton *_save;
}

- (instancetype)init
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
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
        c.baseBackgroundColor = [UIColor colorWithRed:.945 green:.753 blue:.298 alpha:1];
        c.baseForegroundColor = UIColor.blackColor;
    } else
        c.baseForegroundColor = UIColor.whiteColor;
    c.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    c.title = title;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [b.heightAnchor constraintEqualToConstant:44].active = YES;
    return b;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:.6];
    UIControl *outside = [[UIControl alloc] initWithFrame:self.view.bounds];
    outside.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [outside addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:outside];

    UIVisualEffectView *card = glass_pane(28, [UIColor colorWithWhite:.04 alpha:.7]);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    _picture = [UIImageView new];
    _picture.translatesAutoresizingMaskIntoConstraints = NO;
    _picture.contentMode = UIViewContentModeScaleAspectFit;
    _picture.backgroundColor = UIColor.whiteColor;
    _picture.layer.cornerRadius = 18;
    _picture.clipsToBounds = YES;
    _picture.isAccessibilityElement = YES;
    _picture.accessibilityLabel = @"QR พร้อมเพย์";
    [card.contentView addSubview:_picture];

    UILabel *title = [UILabel new];
    title.text = @"ขอบคุณที่สนับสนุนครับ ❤️";
    title.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    title.adjustsFontSizeToFitWidth = YES;
    UILabel *credit = [UILabel new];
    credit.text = @"JPCPhone";
    credit.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    credit.textColor = [UIColor colorWithRed:.945 green:.753 blue:.298 alpha:1];
    _note = [UILabel new];
    _note.text = @"กำลังโหลด QR…";
    _note.font = [UIFont systemFontOfSize:13];
    _note.textColor = [UIColor colorWithWhite:1 alpha:.75];
    _note.numberOfLines = 0;
    _save = [self capsule:@"บันทึกรูป QR" main:YES action:@selector(save)];
    _save.enabled = NO;
    UIStackView *side = [[UIStackView alloc] initWithArrangedSubviews:@[
        title, credit, _note, _save, [self capsule:@"ปิด" main:NO action:@selector(close)] ]];
    side.translatesAutoresizingMaskIntoConstraints = NO;
    side.axis = UILayoutConstraintAxisVertical;
    side.spacing = 10;
    [side setCustomSpacing:2 afterView:title];
    [side setCustomSpacing:18 afterView:_note];
    [card.contentView addSubview:side];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    UIView *inner = card.contentView;
    NSLayoutConstraint *tall = [_picture.heightAnchor constraintEqualToConstant:320];
    tall.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:g.heightAnchor constant:-16], tall,
        [_picture.widthAnchor constraintEqualToAnchor:_picture.heightAnchor multiplier:933.0 / 864.0],
        [_picture.leadingAnchor constraintEqualToAnchor:inner.leadingAnchor constant:16],
        [_picture.topAnchor constraintEqualToAnchor:inner.topAnchor constant:16],
        [_picture.bottomAnchor constraintEqualToAnchor:inner.bottomAnchor constant:-16],
        [side.leadingAnchor constraintEqualToAnchor:_picture.trailingAnchor constant:20],
        [side.trailingAnchor constraintEqualToAnchor:inner.trailingAnchor constant:-20],
        [side.centerYAnchor constraintEqualToAnchor:inner.centerYAnchor],
        [side.widthAnchor constraintEqualToConstant:210],
    ]];

    UIImage *last = [UIImage imageWithContentsOfFile:kept().path];
    if (last)
        [self show:last];
    [self fetch];
}

- (void)show:(UIImage *)picture
{
    _picture.image = picture;
    _note.text = @"สแกนด้วยแอปธนาคารจากอีกเครื่อง หรือบันทึกรูปแล้วเลือกรูปในแอปธนาคาร";
    _save.enabled = YES;
}

- (void)fetch
{
    NSURLRequest *r = [NSURLRequest requestWithURL:[NSURL URLWithString:kPicture]
                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    __weak DJSupport *me = self;
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *u, NSError *e) {
        UIImage *picture = data ? [UIImage imageWithData:data] : nil;       /* an error page is no picture */
        if (picture)
            [data writeToURL:kept() atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{ [me fetched:picture]; });
    }] resume];
}

- (void)fetched:(UIImage *)picture
{
    if (picture)
        [self show:picture];
    else if (!_picture.image)
        _note.text = @"โหลด QR ไม่ได้ ต่ออินเทอร์เน็ตแล้วเปิดใหม่";
}

- (void)save
{
    UIImageWriteToSavedPhotosAlbum(_picture.image, self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)context
{
    _note.text = error ? @"บันทึกไม่ได้ อนุญาตให้แอปเพิ่มรูปในการตั้งค่าของ iPhone ก่อน"
                       : @"บันทึกลงอัลบั้มแล้ว เปิดแอปธนาคารแล้วเลือกรูปนี้ได้เลย";
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

@end
