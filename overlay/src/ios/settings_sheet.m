/*
 * settings_sheet.m -- see settings_sheet.h. The values are the ones of src/hooks/pc_settings_catalog.c, kept in the
 * same settings.ini; the game applies what it can at once, and the rows marked with an arrow when it next starts.
 */
#import "settings_sheet.h"
#import "launcher_ui.h"
#import "performance_hud.h"

#include "ios_bridge.h"
#include "recomp_settings.h"

/* display.aspect here is only 1 ("stretch"), the whole screen, or anything else, inside the safe area. */
enum { PICTURE_FULL = 1, PICTURE_FITS = 2 };

int settings_picture_fits(void) { return recomp_settings_get("display", "aspect", PICTURE_FITS) != PICTURE_FULL; }

typedef struct {
    const char *section, *key;
    const char *thai, *english;
    const char *thai_help, *english_help;
    BOOL restart;
    struct { int value; const char *thai, *english; } choice[5];    /* none: a switch, or a slider for a number */
} Row;

static const Row k_rows[] = {
    { "display", "aspect", "ขนาดภาพ", "Picture", "พอดี: ไม่โดนติ่งจอ · เต็มจอ: เต็มทั้งจอ", "Fit: clear of the notch · Full: the whole screen", YES,
      { { PICTURE_FITS, "พอดี", "Fit" }, { PICTURE_FULL, "เต็มจอ", "Full" } } },
    { "display", "render_scale", "ความละเอียด", "Resolution", "ยิ่งสูงยิ่งคม แต่กินแรงเครื่อง", "Higher is sharper and works the phone harder", YES,
      { { 1, "480p", "480p" }, { 2, "960p", "960p" }, { 3, "1440p", "1440p" }, { 4, "1920p", "1920p" } } },
    { "display", "brightness", "ความสว่าง", "Brightness", NULL, NULL, NO, { { 0 } } },
    { "display", "msaa", "ลบรอยหยัก", "Smooth edges", NULL, NULL, YES,
      { { 0, "ปิด", "Off" }, { 1, "2×", "2×" }, { 2, "4×", "4×" }, { 3, "8×", "8×" } } },
    { "display", "anisotropy", "ความคมของพื้น", "Sharp floors", NULL, NULL, NO,
      { { 0, "ปิด", "Off" }, { 2, "4×", "4×" }, { 3, "8×", "8×" }, { 4, "16×", "16×" } } },
    { "language", "subtitle_size", "ขนาดซับไตเติล", "Subtitles", NULL, NULL, NO,
      { { 0, "ปกติ", "Normal" }, { 1, "ใหญ่", "Large" }, { 2, "ใหญ่มาก", "Largest" } } },
    { "display", "vignette", "ขอบจอมืดแบบหนัง", "Dark screen edges", NULL, NULL, NO, { { 0 } } },
    { "display", "scratches", "รอยขีดฟิล์มเก่า", "Film scratches", NULL, NULL, NO, { { 0 } } },
};

static UILabel *text(NSString *s, CGFloat size, UIFontWeight weight, UIColor *color)
{
    UILabel *l = label(size, weight, color);
    l.text = s;
    l.numberOfLines = 0;
    return l;
}

static UIControl *control_for(const Row *r, const RecompSetting *s)
{
    const char *section = r->section, *key = r->key;

    if (r->choice[0].thai) {
        UISegmentedControl *c = [UISegmentedControl new];
        int now = !strcmp(key, "aspect") ? (settings_picture_fits() ? PICTURE_FITS : PICTURE_FULL) : s->stored;
        c.selectedSegmentIndex = UISegmentedControlNoSegment;
        for (int i = 0; i < 5 && r->choice[i].thai; i++) {
            [c insertSegmentWithTitle:T(@(r->choice[i].thai), @(r->choice[i].english)) atIndex:i animated:NO];
            if (r->choice[i].value == now)
                c.selectedSegmentIndex = i;
        }
        c.selectedSegmentTintColor = gold();
        [c setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightMedium],
                                     NSForegroundColorAttributeName: UIColor.whiteColor } forState:UIControlStateNormal];
        [c setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightBold],
                                     NSForegroundColorAttributeName: UIColor.blackColor } forState:UIControlStateSelected];
        [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
            NSInteger i = ((UISegmentedControl *)a.sender).selectedSegmentIndex;
            if (i >= 0)
                recomp_settings_set(section, key, r->choice[i].value);
        }] forControlEvents:UIControlEventValueChanged];
        [c.widthAnchor constraintEqualToConstant:264].active = YES;
        [c.heightAnchor constraintEqualToConstant:36].active = YES;
        return c;
    }
    if (s->type == RECOMP_SETTING_BOOL) {
        UISwitch *c = [UISwitch new];
        c.on = s->stored != 0;
        c.onTintColor = gold();
        [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
            recomp_settings_set(section, key, ((UISwitch *)a.sender).isOn);
        }] forControlEvents:UIControlEventValueChanged];
        return c;
    }
    UISlider *c = [UISlider new];
    c.minimumValue = 50;
    c.maximumValue = 150;                               /* 100, the console's own, is in the middle */
    c.value = s->stored;
    c.minimumTrackTintColor = gold();
    c.minimumValueImage = symbol(@"sun.min", 14, UIColor.secondaryLabelColor);
    c.maximumValueImage = symbol(@"sun.max", 14, UIColor.secondaryLabelColor);
    [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
        recomp_settings_set(section, key, (int)lroundf(((UISlider *)a.sender).value / 5) * 5);
    }] forControlEvents:UIControlEventValueChanged];
    [c.widthAnchor constraintEqualToConstant:264].active = YES;
    return c;
}

static UIView *in_row(UIView *words, UIControl *c)
{
    [c setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [c setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ words, c ]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    return row;
}

/* The app's own, not one of the game's settings. */
static UIView *stats_row(void)
{
    UISwitch *c = [UISwitch new];
    NSString *name = T(@"แถบประสิทธิภาพ (FPS)", @"Performance panel (FPS)");

    c.on = ![NSUserDefaults.standardUserDefaults boolForKey:kHideStats];
    c.onTintColor = gold();
    c.accessibilityLabel = name;
    [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
        [NSUserDefaults.standardUserDefaults setBool:!((UISwitch *)a.sender).isOn forKey:kHideStats];
    }] forControlEvents:UIControlEventValueChanged];
    return in_row(text(name, 17, UIFontWeightSemibold, UIColor.whiteColor), c);
}

static UIView *setting_row(const Row *r, const RecompSetting *s, BOOL in_game)
{
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[
        text(T(@(r->thai), @(r->english)), 17, UIFontWeightSemibold, UIColor.whiteColor) ]];
    UIControl *c = control_for(r, s);

    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 1;
    if (r->thai_help)
        [words addArrangedSubview:text(T(@(r->thai_help), @(r->english_help)), 12, UIFontWeightRegular, UIColor.secondaryLabelColor)];
    if (in_game && r->restart)
        [words addArrangedSubview:text(T(@"↻ มีผลเมื่อเปิดเกมใหม่", @"↻ From the next start"), 12, UIFontWeightRegular, UIColor.systemOrangeColor)];
    c.accessibilityLabel = T(@(r->thai), @(r->english));
    c.accessibilityIdentifier = [NSString stringWithFormat:@"%s.%s", r->section, r->key];
    return in_row(words, c);
}

static UIButton *wide_button(NSString *title, NSString *icon, void (^tapped)(void))
{
    UIButtonConfiguration *c = UIButtonConfiguration.grayButtonConfiguration;
    c.image = symbol(icon, 15, gold());
    c.imagePadding = 8;
    c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) { tapped(); }]];
    set_title(b, title, 15, UIColor.whiteColor);
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:46].active = YES;
    return b;
}

static void fill(UIStackView *rows, BOOL in_game)
{
    for (size_t i = 0; i < sizeof k_rows / sizeof *k_rows; i++) {
        const RecompSetting *s = recomp_settings_find(k_rows[i].section, k_rows[i].key);
        if (s)
            [rows insertArrangedSubview:setting_row(&k_rows[i], s, in_game) atIndex:rows.arrangedSubviews.count];
    }
    [rows addArrangedSubview:stats_row()];
}

UIView *settings_panel(UIView *parent, void (^closed)(void), void (^arrange)(void), void (^more)(void))
{
    BOOL in_game = arrange != nil;
    UIView *back = [[UIView alloc] initWithFrame:parent.bounds];
    UIControl *outside = [[UIControl alloc] initWithFrame:back.bounds];
    UIView *card = [UIView new];
    UIScrollView *scroll = [UIScrollView new];
    UIStackView *rows = [UIStackView new], *all = [UIStackView new];
    __weak UIView *panel = back;
    void (^leave)(void (^)(void)) = ^(void (^then)(void)) {
        UIView *keep __attribute__((objc_precise_lifetime)) = panel;     /* and with it the blocks that run now */

        pc_settings_save();
        [keep removeFromSuperview];
        if (closed) closed();
        if (then) then();
    };

    back.autoresizingMask = outside.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    back.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    back.accessibilityViewIsModal = YES;
    back.accessibilityIdentifier = @"settings-panel";
    outside.backgroundColor = [UIColor colorWithWhite:0 alpha:.5];
    [outside addAction:[UIAction actionWithHandler:^(UIAction *a) { leave(nil); }] forControlEvents:UIControlEventTouchUpInside];
    [back addSubview:outside];
    /* Plain, not glass: glass over the running game takes time from its own drawing. */
    card.backgroundColor = [UIColor colorWithWhite:.085 alpha:.97];
    card.layer.cornerRadius = 24;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [UIColor colorWithWhite:1 alpha:.12].CGColor;
    [back addSubview:card];

    UILabel *title = text(T(@"ตั้งค่า", @"Settings"), 22, UIFontWeightBold, UIColor.whiteColor);
    title.accessibilityTraits |= UIAccessibilityTraitHeader;
    UIButton *done = [UIButton buttonWithConfiguration:UIButtonConfiguration.filledButtonConfiguration
                                         primaryAction:[UIAction actionWithHandler:^(UIAction *a) { leave(nil); }]];
    UIButtonConfiguration *gilt = done.configuration;
    gilt.baseBackgroundColor = gold();
    gilt.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    done.configuration = gilt;
    set_title(done, T(@"เสร็จ", @"Done"), 16, UIColor.blackColor);
    done.accessibilityIdentifier = @"settings-done";
    [done setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [done setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[ title, done ]];
    head.alignment = UIStackViewAlignmentCenter;

    rows.axis = all.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 6;
    all.spacing = 10;
    fill(rows, in_game);
    [all addArrangedSubview:rows];
    if (arrange)
        [all addArrangedSubview:wide_button(T(@"จัดปุ่มควบคุม", @"Arrange the buttons"), @"hand.draw", ^{ leave(arrange); })];
    __weak UIStackView *shown = rows;
    [all addArrangedSubview:wide_button(T(@"คืนค่าแนะนำ", @"Recommended settings"), @"arrow.counterclockwise", ^{
        for (size_t i = 0; i < sizeof k_rows / sizeof *k_rows; i++)
            recomp_settings_reset_to_default(k_rows[i].section, k_rows[i].key);
        UIStackView *r = shown;
        for (UIView *v in r.arrangedSubviews)
            [v removeFromSuperview];
        if (r) fill(r, in_game);
    })];
    if (more)
        [all addArrangedSubview:wide_button(T(@"เมนูละเอียดของเกม (ภาษาอังกฤษ)", @"The game's full settings"), @"ellipsis.circle", ^{ leave(more); })];
    [scroll addSubview:all];
    [card addSubview:head];
    [card addSubview:scroll];
    for (UIView *v in @[ card, head, scroll, all ])
        v.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:back];

    UILayoutGuide *safe = back.safeAreaLayoutGuide, *in = scroll.contentLayoutGuide;
    NSLayoutConstraint *wide = [card.widthAnchor constraintEqualToConstant:560];
    NSLayoutConstraint *tall = [card.heightAnchor constraintEqualToAnchor:safe.heightAnchor constant:-20];
    wide.priority = tall.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        wide, tall,
        [card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-20],
        [card.heightAnchor constraintLessThanOrEqualToConstant:520],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [head.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [head.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20],
        [head.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20],
        [scroll.topAnchor constraintEqualToAnchor:head.bottomAnchor constant:8],
        [scroll.leadingAnchor constraintEqualToAnchor:head.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:head.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10],
        [all.topAnchor constraintEqualToAnchor:in.topAnchor],
        [all.bottomAnchor constraintEqualToAnchor:in.bottomAnchor],
        [all.leadingAnchor constraintEqualToAnchor:in.leadingAnchor],
        [all.trailingAnchor constraintEqualToAnchor:in.trailingAnchor],
        [all.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];
    return back;
}
