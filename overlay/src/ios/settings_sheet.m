/*
 * settings_sheet.m -- see settings_sheet.h. The values are the ones of src/hooks/pc_settings_catalog.c, kept in the
 * same settings.ini; the game applies what it can at once, and the rows marked with an arrow when it next starts.
 */
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "settings_sheet.h"
#import "launcher_ui.h"
#import "performance_hud.h"

#include "hooks/song_convert.h"
#include "hooks/song_library.h"
#include "ios_bridge.h"
#include "patches/battle_cpu.h"
#include "patches/cheats.h"
#include "patches/song_cursor.h"
#include "recomp_settings.h"

/* input_map.h, which cannot be included beside UIKit: its Win32 types are Objective-C's too. */
extern const char *xbox_InputMap_ControlName(int control);
extern const char *xbox_InputMap_SourceName(int source);
extern int xbox_InputMap_SourceFromName(const char *name);

/* display.aspect here is only 1 ("stretch"), the whole screen, or anything else, inside the safe area. */
enum { PICTURE_FULL = 1, PICTURE_FITS = 2 };

int settings_picture_fits(void) { return recomp_settings_get("display", "aspect", PICTURE_FITS) != PICTURE_FULL; }

enum { PICTURE, BUTTONS, SONGS, WORDS, CHEATS, OTHER, PAGES };

static const struct { const char *thai, *english, *icon; } k_pages[PAGES] = {
    { "ภาพ", "Picture", "photo" }, { "ปุ่มควบคุม", "Controls", "gamecontroller" }, { "เพลง", "Songs", "music.note.list" },
    { "ภาษา", "Language", "captions.bubble" }, { "สูตรโกง", "Cheats", "wand.and.stars" }, { "อื่นๆ", "Other", "ellipsis.circle" },
};

typedef struct {
    int page;
    const char *section, *key;                      /* no section: a heading */
    const char *thai, *english;
    const char *thai_help, *english_help;
    BOOL restart;
    struct { int value; const char *thai, *english; } choice[8];    /* none: a switch, or a slider for a number */
    int low, high, step;                            /* of a slider, in percent */
} Row;

#define HEAD(page, thai, english) { page, NULL, NULL, thai, english, NULL, NULL, NO, { { 0 } }, 0, 0, 0 }

static const Row k_rows[] = {
    { PICTURE, "display", "aspect", "ขนาดภาพ", "Picture", "พอดี: ไม่โดนติ่งจอ · เต็มจอ: เต็มทั้งจอ", "Fit: clear of the notch · Full: the whole screen", YES,
      { { PICTURE_FITS, "พอดี", "Fit" }, { PICTURE_FULL, "เต็มจอ", "Full" } } },
    { PICTURE, "display", "render_scale", "ความละเอียด", "Resolution", "ยิ่งสูงยิ่งคม แต่กินแรงเครื่อง", "Higher is sharper and works the phone harder", YES,
      { { 1, "480p", "480p" }, { 2, "960p", "960p" }, { 3, "1440p", "1440p" }, { 4, "1920p", "1920p" } } },
    { PICTURE, "display", "brightness", "ความสว่าง", "Brightness", NULL, NULL, NO, { { 0 } }, 50, 150, 5 },
    HEAD(PICTURE, "ความคมชัด", "Sharpness"),
    { PICTURE, "display", "msaa", "ลบรอยหยัก", "Smooth edges", NULL, NULL, YES,
      { { 0, "ปิด", "Off" }, { 1, "2×", "2×" }, { 2, "4×", "4×" }, { 3, "8×", "8×" } } },
    { PICTURE, "display", "anisotropy", "ความคมของพื้น", "Sharp floors", "พื้นและกำแพงที่มองเอียงๆ", "Floors and walls seen at an angle", NO,
      { { 0, "ปิด", "Off" }, { 2, "4×", "4×" }, { 3, "8×", "8×" }, { 4, "16×", "16×" } } },
    { PICTURE, "display", "filter", "การขยายภาพ", "Scaling", NULL, NULL, NO,
      { { 0, "นุ่ม", "Smooth" }, { 1, "คม", "Sharp" }, { 2, "ละเอียด", "Fine" } } },
    { PICTURE, "display", "texture_mips", "ลดภาพระยิบไกลๆ", "Calm distant textures", NULL, NULL, NO, { { 0 } } },
    { PICTURE, "display", "vsync", "ภาพลื่นตามจอ (VSync)", "Vertical sync", NULL, NULL, NO, { { 0 } } },
    HEAD(PICTURE, "เอฟเฟกต์ของเกม", "The game's effects"),
    { PICTURE, "display", "vignette", "ขอบจอมืดแบบหนัง", "Dark screen edges", NULL, NULL, NO, { { 0 } } },
    { PICTURE, "display", "vignette_strength", "ความมืดของขอบจอ", "How dark", NULL, NULL, NO, { { 0 } }, 0, 100, 5 },
    { PICTURE, "display", "color_tint", "โทนสีของฉาก", "Colour tint", "0% = สีจริงไม่ย้อม", "0%: no tint", NO, { { 0 } }, 0, 100, 5 },
    { PICTURE, "display", "scratches", "รอยขีดฟิล์มเก่า", "Film scratches", NULL, NULL, NO, { { 0 } } },
    HEAD(PICTURE, "จอกว้าง", "Wide screen"),
    { PICTURE, "display", "widescreen_hud", "หลอดเลือดตอนสู้", "Fight display", NULL, NULL, YES,
      { { 0, "อัตโนมัติ", "Auto" }, { 1, "ชิดขอบ", "Edges" }, { 2, "กลางจอ", "Centred" } } },
    { PICTURE, "display", "widescreen_cutscenes", "ฉากเนื้อเรื่อง", "Cutscenes", NULL, NULL, YES,
      { { 0, "ตามต้นฉบับ", "Original" }, { 1, "เต็มจอ", "Fill" } } },
    { PICTURE, "display", "widescreen_side_fill", "ข้างภาพที่เป็นจอเก่า", "Beside 4:3 pictures", NULL, NULL, YES,
      { { 0, "เบลอ", "Blur" }, { 1, "ดำ", "Black" } } },

    { BUTTONS, "input", "rumble", "แรงสั่นของจอย", "Rumble", NULL, NULL, NO, { { 0 } }, 0, 100, 10 },
    { BUTTONS, "input", "rumble_on_connect", "สั่นเมื่อต่อจอย", "Rumble on connecting", NULL, NULL, NO, { { 0 } } },
    { BUTTONS, "input", "keyboard_player", "ปุ่มบนจอเล่นเป็น", "The touch buttons play as", "รวมคีย์บอร์ดด้วย", "And the keyboard", YES,
      { { 2, "ร่วมกับผู้เล่น 1", "With player 1" }, { 0, "คนถัดจากจอย", "After the controllers" }, { 3, "ผู้เล่น 1", "Player 1" },
        { 4, "ผู้เล่น 2", "Player 2" }, { 5, "ผู้เล่น 3", "Player 3" }, { 6, "ผู้เล่น 4", "Player 4" } } },
    HEAD(BUTTONS, "ก้านและไกของจอย", "The controller's sticks and triggers"),
    { BUTTONS, "gamepad", "left_deadzone", "ระยะเผื่อก้านซ้าย", "Left stick dead zone", "เพิ่มถ้าตัวละครเดินเอง", "Raise it if the fighter walks by itself", NO, { { 0 } }, 0, 90, 5 },
    { BUTTONS, "gamepad", "right_deadzone", "ระยะเผื่อก้านขวา", "Right stick dead zone", NULL, NULL, NO, { { 0 } }, 0, 90, 5 },
    { BUTTONS, "gamepad", "trigger_threshold", "ระยะกดไก", "Trigger travel", NULL, NULL, NO, { { 0 } }, 0, 90, 5 },
    { BUTTONS, "gamepad", "left_stick", "ก้านซ้ายของเกม", "The game's left stick", NULL, NULL, NO,
      { { 0, "ซ้าย", "Left" }, { 1, "ขวา", "Right" }, { 2, "ไม่ใช้", "None" } } },
    { BUTTONS, "gamepad", "right_stick", "ก้านขวาของเกม", "The game's right stick", NULL, NULL, NO,
      { { 0, "ซ้าย", "Left" }, { 1, "ขวา", "Right" }, { 2, "ไม่ใช้", "None" } } },

    { SONGS, "songs", "restored", "เพลง 2Pac ที่ถูกตัดออก", "The cut 2Pac song", "Holler If Ya Hear Me", "Holler If Ya Hear Me", YES, { { 0 } } },
    { SONGS, "songs", "custom", "ใช้เพลงของเราเอง", "Your own music", "MP3, FLAC, Ogg, WAV", "MP3, FLAC, Ogg, WAV", YES, { { 0 } } },

    { WORDS, "language", "subtitle_size", "ขนาดซับไตเติล", "Subtitle size", NULL, NULL, NO,
      { { 0, "ปกติ", "Normal" }, { 1, "ใหญ่", "Large" }, { 2, "ใหญ่มาก", "Largest" } } },
    { WORDS, "language", "story_subtitles", "ซับฉากเนื้อเรื่อง", "Story subtitles", "อัตโนมัติ: ขึ้นทุกฉากเมื่อใช้ภาษาไทย", "Auto: in every scene with a translation", YES,
      { { 0, "อัตโนมัติ", "Auto" }, { 1, "ทุกฉาก", "All" }, { 2, "ตามเกม", "As the game" } } },
    { WORDS, "language", "voice_subtitles", "ซับเสียงพูดอื่นๆ", "Other voices", "เปิดตัว ชนะ เยาะเย้ย ร้านค้า ข้อความเสียง", "Intros, wins, taunts, shops, voicemail", NO,
      { { 0, "อัตโนมัติ", "Auto" }, { 1, "เปิด", "On" }, { 2, "ปิด", "Off" } } },
    { WORDS, "language", "game", "ภาษาเดิมของเกม", "The game's own language", "ใช้เมื่อปิดภาษาไทยในหน้ามอด", "Used when no language mod is on", YES,
      { { 0, "อังกฤษ", "English" }, { 1, "ฝรั่งเศส", "French" } } },

    { CHEATS, "cheats", "infinite_health", "เลือดไม่ลด", "Endless health", NULL, NULL, NO,
      { { 0, "ปิด", "Off" }, { 1, "ผู้เล่น 1", "Player 1" }, { 2, "ทุกผู้เล่น", "Players" }, { 3, "ทุกคน", "All" } } },
    { CHEATS, "cheats", "max_blazin", "Blazin' เต็มตลอด", "Full Blazin'", "หลอดเต็มหลังเริ่มสู้ 5 วินาที", "Full five seconds into a fight", NO,
      { { 0, "ปิด", "Off" }, { 1, "ผู้เล่น 1", "Player 1" }, { 2, "ทุกผู้เล่น", "Players" }, { 3, "ทุกคน", "All" } } },
    { CHEATS, "cheats", "no_regen", "ไม่มีใครฟื้นเลือดเอง", "No health regained", NULL, NULL, NO, { { 0 } } },
    { CHEATS, "cheats", "fighter_size", "ขนาดตัวละคร", "Fighter size", "เปลี่ยนแค่ภาพ ระยะต่อยเท่าเดิม", "Only the picture; reach stays the same", NO,
      { { 0, "ปกติ", "Normal" }, { 1, "ยักษ์", "Giant" }, { 2, "จิ๋ว", "Tiny" } } },
    { CHEATS, "cheats", "instant_ko", "น็อกทันที", "Instant KO", "จอยจริงเท่านั้น: กดค้าง R3 + R1 + R2 1 วินาที", "On a controller: hold R3 + R1 + R2 for a second", NO, { { 0 } } },
    { CHEATS, "cheats", "battle_cpu_p1", "ให้คอมเล่นแทนผู้เล่น 1", "The computer plays for player 1", "เฉพาะโหมด Battle", "Battle mode only", NO, { { 0 } } },
    HEAD(CHEATS, "สุ่มคู่ต่อสู้ในเนื้อเรื่อง", "Story randomizer"),
    { CHEATS, "cheats", "story_randomizer", "สุ่มคู่ต่อสู้", "Random opponents", "มีผลกับ User ID ใหม่ในโหมดเนื้อเรื่อง", "For a new User ID in Story", NO, { { 0 } } },
    { CHEATS, "cheats", "story_randomizer_all", "สุ่มคู่สำคัญด้วย", "Major fights too", NULL, NULL, NO, { { 0 } } },
    { CHEATS, "cheats", "story_randomizer_native_scaling", "ใช้ความเก่งตามเนื้อเรื่อง", "Story's own strength", "ปิดแล้วจะยากขึ้นมาก", "Off is much harder", NO, { { 0 } } },

    { OTHER, "debug", "skip_intro", "ข้ามหนังเปิดเกม", "Skip the opening films", NULL, NULL, YES, { { 0 } } },
};
#define ROWS (sizeof k_rows / sizeof *k_rows)

static const char *const k_control[16][2] = {
    { "ทิศทาง ขึ้น", "D-pad up" }, { "ทิศทาง ลง", "D-pad down" }, { "ทิศทาง ซ้าย", "D-pad left" }, { "ทิศทาง ขวา", "D-pad right" },
    { "START", "Start" }, { "BACK", "Back" }, { "L3", "L3" }, { "R3", "R3" }, { "A", "A" }, { "B", "B" }, { "X", "X" }, { "Y", "Y" },
    { "ปุ่มดำ", "Black" }, { "ปุ่มขาว", "White" }, { "LT", "LT" }, { "RT", "RT" },
};
/* In the order of input_map.h's InputSource. */
static const char *const k_source[32][2] = {
    { "ไม่ใช้", "None" }, { "A / กากบาท", "A / Cross" }, { "B / วงกลม", "B / Circle" }, { "X / สี่เหลี่ยม", "X / Square" },
    { "Y / สามเหลี่ยม", "Y / Triangle" }, { "Back / Share", "Back / Share" }, { "Home", "Home" }, { "Start / Options", "Start / Options" },
    { "L3", "L3" }, { "R3", "R3" }, { "LB / L1", "LB / L1" }, { "RB / R1", "RB / R1" },
    { "ทิศทาง ขึ้น", "D-pad up" }, { "ทิศทาง ลง", "D-pad down" }, { "ทิศทาง ซ้าย", "D-pad left" }, { "ทิศทาง ขวา", "D-pad right" },
    { "ปุ่มพิเศษ", "Extra button" }, { "ทัชแพด", "Touchpad" }, { "แพดเดิล 1", "Paddle 1" }, { "แพดเดิล 2", "Paddle 2" },
    { "แพดเดิล 3", "Paddle 3" }, { "แพดเดิล 4", "Paddle 4" }, { "LT / L2", "LT / L2" }, { "RT / R2", "RT / R2" },
    { "ก้านซ้าย ขึ้น", "Left stick up" }, { "ก้านซ้าย ลง", "Left stick down" }, { "ก้านซ้าย ซ้าย", "Left stick left" }, { "ก้านซ้าย ขวา", "Left stick right" },
    { "ก้านขวา ขึ้น", "Right stick up" }, { "ก้านขวา ลง", "Right stick down" }, { "ก้านขวา ซ้าย", "Right stick left" }, { "ก้านขวา ขวา", "Right stick right" },
};
static const char *const k_style[CHEAT_STYLE_COUNT] = { "Kickboxing", "Street Fighting", "Martial Arts", "Wrestling", "Submissions" };

/* ── Pieces ── */

static NSString *TC(const char *thai, const char *english) { return T(@(thai), @(english)); }

static UILabel *text(NSString *s, CGFloat size, UIFontWeight weight, UIColor *color)
{
    UILabel *l = label(size, weight, color);
    l.text = s;
    l.numberOfLines = 0;
    return l;
}

static UIView *heading(NSString *s)
{
    UILabel *l = text(s, 13, UIFontWeightBold, gold());
    l.accessibilityTraits |= UIAccessibilityTraitHeader;
    UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:@[ l ]];
    v.layoutMarginsRelativeArrangement = YES;
    v.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(12, 0, 0, 0);
    return v;
}

static UIView *note(NSString *s) { return text(s, 12, UIFontWeightRegular, UIColor.secondaryLabelColor); }

static UIView *in_row(NSString *name, NSString *help, BOOL restart, UIView *c)
{
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[ text(name, 16, UIFontWeightSemibold, UIColor.whiteColor) ]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 1;
    if (help.length)
        [words addArrangedSubview:note(help)];
    if (restart)
        [words addArrangedSubview:text(T(@"↻ มีผลเมื่อเปิดเกมใหม่", @"↻ From the next start"), 11, UIFontWeightRegular, UIColor.systemOrangeColor)];
    c.accessibilityLabel = name;
    [c setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [c setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ words, c ]];
    row.spacing = 10;
    row.alignment = UIStackViewAlignmentCenter;
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    return row;
}

static UISwitch *switch_(BOOL on, void (^changed)(BOOL on))
{
    UISwitch *c = [UISwitch new];
    c.on = on;
    c.onTintColor = gold();
    [c addAction:[UIAction actionWithHandler:^(UIAction *a) { changed(((UISwitch *)a.sender).isOn); }] forControlEvents:UIControlEventValueChanged];
    return c;
}

static UIButton *button(NSString *title, NSString *icon, void (^tapped)(void))
{
    UIButtonConfiguration *c = UIButtonConfiguration.grayButtonConfiguration;
    c.image = icon ? symbol(icon, 14, gold()) : nil;
    c.imagePadding = 8;
    c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:tapped ? [UIAction actionWithHandler:^(UIAction *a) { tapped(); }] : nil];
    set_title(b, title, 15, UIColor.whiteColor);
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:42].active = YES;
    return b;
}

/* A list to pick one from. */
static UIButton *picker(NSArray<NSString *> *names, NSInteger now, void (^chosen)(NSInteger i))
{
    UIButton *b = button(now >= 0 && now < (NSInteger)names.count ? names[now] : @"–", @"chevron.up.chevron.down", nil);
    __weak UIButton *shown = b;
    NSMutableArray<UIAction *> *all = [NSMutableArray array];

    [names enumerateObjectsUsingBlock:^(NSString *n, NSUInteger i, BOOL *stop) {
        UIAction *a = [UIAction actionWithTitle:n image:nil identifier:nil handler:^(UIAction *x) {
            UIButton *s = shown;
            if (s) set_title(s, n, 15, UIColor.whiteColor);
            chosen((NSInteger)i);
        }];
        a.state = (NSInteger)i == now ? UIMenuElementStateOn : UIMenuElementStateOff;
        [all addObject:a];
    }];
    b.menu = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsSingleSelection children:all];
    b.showsMenuAsPrimaryAction = YES;
    [b.widthAnchor constraintLessThanOrEqualToConstant:230].active = YES;
    return b;
}

static UIView *control_for(const Row *r, const RecompSetting *s)
{
    const char *section = r->section, *key = r->key;
    int now = !strcmp(key, "aspect") ? (settings_picture_fits() ? PICTURE_FITS : PICTURE_FULL) : s->stored, count = 0, at = -1;

    while (count < 8 && r->choice[count].thai) {
        if (r->choice[count].value == now)
            at = count;
        count++;
    }
    if (count > 4) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (int i = 0; i < count; i++)
            [names addObject:TC(r->choice[i].thai, r->choice[i].english)];
        return picker(names, at, ^(NSInteger i) { recomp_settings_set(section, key, r->choice[i].value); });
    }
    if (count) {
        UISegmentedControl *c = [UISegmentedControl new];
        for (int i = 0; i < count; i++)
            [c insertSegmentWithTitle:TC(r->choice[i].thai, r->choice[i].english) atIndex:i animated:NO];
        c.selectedSegmentIndex = at < 0 ? UISegmentedControlNoSegment : at;
        c.selectedSegmentTintColor = gold();
        [c setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightMedium],
                                     NSForegroundColorAttributeName: UIColor.whiteColor } forState:UIControlStateNormal];
        [c setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightBold],
                                     NSForegroundColorAttributeName: UIColor.blackColor } forState:UIControlStateSelected];
        [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
            NSInteger i = ((UISegmentedControl *)a.sender).selectedSegmentIndex;
            if (i >= 0)
                recomp_settings_set(section, key, r->choice[i].value);
        }] forControlEvents:UIControlEventValueChanged];
        [c.widthAnchor constraintEqualToConstant:count == 4 ? 262 : count == 3 ? 232 : 180].active = YES;
        [c.heightAnchor constraintEqualToConstant:34].active = YES;
        return c;
    }
    if (s->type == RECOMP_SETTING_BOOL)
        return switch_(s->stored != 0, ^(BOOL on) { recomp_settings_set(section, key, on); });

    UISlider *c = [UISlider new];
    UILabel *value = text([NSString stringWithFormat:@"%d%%", s->stored], 14, UIFontWeightMedium, UIColor.whiteColor);
    int step = r->step;
    value.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightMedium];
    value.textAlignment = NSTextAlignmentRight;
    c.minimumValue = r->low;
    c.maximumValue = r->high;
    c.value = s->stored;
    c.minimumTrackTintColor = gold();
    c.accessibilityLabel = TC(r->thai, r->english);
    __weak UILabel *shown = value;
    [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
        int v = (int)lroundf(((UISlider *)a.sender).value / step) * step;
        shown.text = [NSString stringWithFormat:@"%d%%", v];
        recomp_settings_set(section, key, v);
    }] forControlEvents:UIControlEventValueChanged];
    [c.widthAnchor constraintEqualToConstant:200].active = YES;
    [value.widthAnchor constraintEqualToConstant:46].active = YES;
    UIStackView *both = [[UIStackView alloc] initWithArrangedSubviews:@[ c, value ]];
    both.spacing = 8;
    return both;
}

/* ── The panel ── */

@interface DJSettingsPanel : UIView <UIDocumentPickerDelegate>
@property (nonatomic, copy) void (^closed)(void);
@property (nonatomic, copy) void (^arrange)(void);
@property (nonatomic, copy) void (^more)(void);
- (void)build;
- (void)show:(int)page;
@end

@implementation DJSettingsPanel {
    int _page;
    NSMutableArray<UIButton *> *_tabs;
    UILabel *_title;
    UIScrollView *_scroll;
    UIStackView *_rows;
    SongPool _adding;
    NSInteger _profile;                         /* of the Beatbox */
    int _style[3];                              /* chosen for the Story fighter; -1 until read */
}

- (BOOL)inGame { return self.arrange != nil; }

- (void)leave:(void (^)(void))then
{
    DJSettingsPanel *keep __attribute__((objc_precise_lifetime)) = self;
    void (^closed)(void) = self.closed;

    pc_settings_save();
    [keep removeFromSuperview];
    if (closed) closed();
    if (then) then();
}

- (void)ask:(NSString *)title about:(NSString *)message yes:(NSString *)yes then:(void (^)(void))then
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];

    [a addAction:[UIAlertAction actionWithTitle:T(@"ยกเลิก", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:yes style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { then(); }]];
    [self.window.rootViewController presentViewController:a animated:YES completion:nil];
}

- (void)add:(UIView *)v { [_rows addArrangedSubview:v]; }

- (void)show:(int)page
{
    BOOL same = page == _page && _rows.arrangedSubviews.count;
    CGPoint at = _scroll.contentOffset;

    _page = page;
    for (UIView *v in _rows.arrangedSubviews)
        [v removeFromSuperview];
    for (int i = 0; i < PAGES; i++) {
        UIButtonConfiguration *c = _tabs[i].configuration;
        c.baseBackgroundColor = i == page ? gold() : UIColor.clearColor;
        c.image = symbol(@(k_pages[i].icon), 15, i == page ? UIColor.blackColor : gold());
        _tabs[i].configuration = c;
        set_title(_tabs[i], TC(k_pages[i].thai, k_pages[i].english), 15, i == page ? UIColor.blackColor : UIColor.whiteColor);
        _tabs[i].selected = i == page;
    }
    _title.text = TC(k_pages[page].thai, k_pages[page].english);
    __weak DJSettingsPanel *me = self;
    if (page == BUTTONS && self.arrange)
        [self add:button(T(@"จัดปุ่มบนจอ (ย้าย / ขนาด / ความจาง)", @"Arrange the touch buttons"), @"hand.draw", ^{ [me leave:me.arrange]; })];
    for (size_t i = 0; i < ROWS; i++) {
        const Row *r = &k_rows[i];
        if (r->page != page)
            continue;
        if (!r->section) {
            [self add:heading(TC(r->thai, r->english))];
            continue;
        }
        const RecompSetting *s = recomp_settings_find(r->section, r->key);
        if (!s)
            continue;
        UIView *c = control_for(r, s);
        c.accessibilityIdentifier = [NSString stringWithFormat:@"%s.%s", r->section, r->key];
        [self add:in_row(TC(r->thai, r->english), r->thai_help ? TC(r->thai_help, r->english_help) : nil, self.inGame && r->restart, c)];
    }
    switch (page) {
    case BUTTONS: [self buttonRows]; break;
    case SONGS: [self songRows]; break;
    case CHEATS: [self cheatRows]; break;
    case OTHER: [self otherRows]; break;
    }
    if (page != OTHER && page != SONGS)
        [self add:button(T(@"คืนค่าเดิมของหน้านี้", @"Reset this page"), @"arrow.counterclockwise", ^{ [me reset:page]; })];
    [_scroll layoutIfNeeded];
    _scroll.contentOffset = same ? at : CGPointZero;
}

- (void)reset:(int)page
{
    for (size_t i = 0; i < ROWS; i++)
        if (k_rows[i].section && (page == PAGES || k_rows[i].page == page))
            recomp_settings_reset_to_default(k_rows[i].section, k_rows[i].key);
    if (page == BUTTONS || page == PAGES)
        for (int i = 0; i < 16; i++)
            recomp_settings_reset_to_default("gamepad", xbox_InputMap_ControlName(i));
    if (page == CHEATS || page == PAGES)
        recomp_settings_reset_to_default("cheats", "story_hero");
    pc_settings_save();
    [self show:_page];
}

/* ── Controls: which button of a controller is which of the Xbox's ── */

- (void)buttonRows
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];

    for (int n = 0; n < 32; n++)
        [names addObject:TC(k_source[n][0], k_source[n][1])];
    [self add:heading(T(@"ปุ่มของจอยที่ต่ออยู่", @"The connected controller's buttons"))];
    [self add:note(T(@"ซ้ายคือปุ่มในเกม ขวาคือปุ่มบนจอยที่จะใช้กด", @"The game's control, and the button that presses it"))];
    for (int i = 0; i < 16; i++) {
        const char *key = xbox_InputMap_ControlName(i);
        const RecompSetting *s = recomp_settings_find("gamepad", key);
        if (s)
            [self add:in_row(TC(k_control[i][0], k_control[i][1]), nil, NO,
                             picker(names, MAX(xbox_InputMap_SourceFromName(s->stored_text), 0), ^(NSInteger n) {
                recomp_settings_set_text("gamepad", key, xbox_InputMap_SourceName((int)n));
            }))];
    }
}

/* ── Songs ── */

/* The files of one folder, with a switch each; a stage song also has the loop played during Blazin'. */
- (void)songsOf:(SongPool)pool title:(NSString *)title help:(NSString *)help
{
    const char *root = documents().fileSystemRepresentation;
    NSMutableData *found = [NSMutableData dataWithLength:SONG_LIBRARY_MAX * sizeof(SongEntry)];
    SongEntry *e = found.mutableBytes;
    int n = song_library_scan(root, pool, e, SONG_LIBRARY_MAX, NULL);
    int room = song_library_capacity(pool, recomp_settings_get("songs", "restored", 1));
    __weak DJSettingsPanel *me = self;
    void (^save)(void) = ^{ song_library_save(documents().fileSystemRepresentation, pool, found.bytes, n); };

    [self add:heading(title)];
    [self add:note(help)];
    for (int i = 0; i < n; i++) {
        SongTags tags = { "" };
        BOOL read = song_read_tags(e[i].path, &tags);
        UISwitch *c = switch_(e[i].on, ^(BOOL on) {
            SongEntry *all = found.mutableBytes;
            int used = 0;
            for (int k = 0; k < n; k++)
                used += all[k].on != 0;
            all[i].on = on && used < room;
            save();
            if (on && !all[i].on)
                [me show:SONGS];                /* no room for one more */
        });
        [self add:in_row(read ? @(tags.title) ?: @"?" : @(e[i].path).lastPathComponent,
                         read ? @(tags.artist) : T(@"อ่านไฟล์นี้ไม่ได้", @"This file cannot be read"), NO, c)];
        if (pool == SONG_STAGE) {
            size_t count = 0;
            const SongRetailCue *cue = song_retail_cues(&count);
            NSMutableArray<NSString *> *names = [NSMutableArray array], *keys = [NSMutableArray array];
            for (size_t k = 0; k < count; k++) {
                [names addObject:@(cue[k].label)];
                [keys addObject:[@"r:" stringByAppendingString:@(cue[k].id)]];
            }
            NSMutableData *own = [NSMutableData dataWithLength:256 * sizeof(SongEntry)];
            SongEntry *loop = own.mutableBytes;
            int loops = song_library_scan(root, SONG_BLAZIN, loop, 256, NULL);
            for (int k = 0; k < loops; k++) {
                [names addObject:@(loop[k].path).lastPathComponent.stringByDeletingPathExtension ?: @"?"];
                [keys addObject:[@"c:" stringByAppendingString:@(loop[k].id)]];
            }
            NSInteger now = e[i].cue[0] ? [keys indexOfObject:@(e[i].cue)] : 0;
            [self add:in_row(T(@"   เพลงตอน Blazin'", @"   Blazin' loop"), nil, NO, picker(names, now == NSNotFound ? -1 : now, ^(NSInteger k) {
                SongEntry *all = found.mutableBytes;
                snprintf(all[i].cue, sizeof all[i].cue, "%s", keys[k].UTF8String);
                save();
            }))];
        }
    }
    [self add:button(T(@"เพิ่มเพลงจากไฟล์", @"Add music files"), @"plus", ^{ [me addSongs:pool]; })];
}

- (void)addSongs:(SongPool)pool
{
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeAudio, UTTypeItem ] asCopy:YES];

    _adding = pool;
    p.delegate = self;
    p.allowsMultipleSelection = YES;
    [self.window.rootViewController presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    NSFileManager *fm = NSFileManager.defaultManager;
    char folder[SONG_LIBRARY_PATH];

    song_library_folder(documents().fileSystemRepresentation, _adding, folder, sizeof folder);
    [fm createDirectoryAtPath:@(folder) withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSURL *u in urls) {
        NSString *to = [@(folder) stringByAppendingPathComponent:u.lastPathComponent];
        if (song_is_music_file(u.fileSystemRepresentation) && ![fm fileExistsAtPath:to])
            [fm moveItemAtURL:u toURL:[NSURL fileURLWithPath:to] error:nil];
        else
            [fm removeItemAtURL:u error:nil];       /* the picker's copy, not the player's file */
    }
    [self show:SONGS];
}

/* The Beatbox of a profile: song-state/<profile>.txt, which the game writes when it loads the profile and reads
 * back at the next load if it has a "launcher" line (bb_load and bb_save in src/hooks/pc_ui.cpp). */
- (void)beatboxRows
{
    NSString *dir = [documents() stringByAppendingPathComponent:@"song-state"];
    NSMutableArray<NSString *> *profiles = [NSMutableArray array], *lines = [NSMutableArray array], *retail = [NSMutableArray array];
    __weak DJSettingsPanel *me = self;

    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])
        if ([n hasSuffix:@".txt"] && ![n isEqualToString:@"library.txt"] && ![n isEqualToString:@"stage-library.txt"])
            [profiles addObject:n.stringByDeletingPathExtension];
    [profiles sortUsingSelector:@selector(compare:)];
    [self add:heading(@"Beatbox")];
    if (!profiles.count) {
        [self add:note(T(@"โหลดโปรไฟล์ในเกมหนึ่งครั้งก่อน แล้วรายการเพลงจะขึ้นที่นี่", @"Load a profile in the game once, and its songs appear here."))];
        return;
    }
    if (_profile >= (NSInteger)profiles.count)
        _profile = 0;
    [self add:in_row(T(@"โปรไฟล์", @"Profile"), T(@"มีผลเมื่อโหลดโปรไฟล์ครั้งหน้า", @"From the next time it is loaded"), NO, picker(profiles, _profile, ^(NSInteger i) {
        DJSettingsPanel *p = me;
        if (!p) return;
        p->_profile = i;
        [p show:SONGS];
    }))];
    NSString *path = [dir stringByAppendingPathComponent:[profiles[_profile] stringByAppendingString:@".txt"]];
    NSString *all = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    /* Each song: [ id, state, name ]. State: bits 0-1 say on (1, 3), off (2) or never arranged (0), the rest its place. */
    NSMutableArray<NSMutableArray *> *songs = [NSMutableArray array];
    [lines addObjectsFromArray:[all componentsSeparatedByString:@"\n"] ?: @[]];
    for (NSString *line in lines) {
        char id_[32];
        unsigned state;
        int used = 0;
        if (!line.length || [line hasPrefix:@"#"] || [line hasPrefix:@"launcher"])
            continue;
        if ([line hasPrefix:@"retail "]) {
            [retail addObject:line];
            continue;
        }
        const char *c = line.UTF8String;
        if (sscanf(c, "%31s %x %n", id_, &state, &used) < 2 || state >= SONG_BEATBOX_MAX * 4u || songs.count >= SONG_BEATBOX_MAX)
            continue;
        NSString *name = used > 0 ? @(c + used) : @"";
        [songs addObject:[@[ @(id_), @(state), name.length && ![name isEqualToString:@" - "] ? name : @(id_) ] mutableCopy]];
    }
    [songs sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        unsigned x = [a[1] unsignedIntValue], y = [b[1] unsignedIntValue];
        return [@(x & 3 ? x >> 2 : 999) compare:@(y & 3 ? y >> 2 : 999)];
    }];
    void (^save)(void) = ^{
        NSMutableString *out = [NSMutableString stringWithFormat:@"# The Beatbox of profile %@, changed in the app: the next load of the profile follows it.\n",
                                path.lastPathComponent.stringByDeletingPathExtension];
        for (NSString *r in retail)
            [out appendFormat:@"%@\n", r];
        [out appendString:@"launcher 1\n"];
        [songs enumerateObjectsUsingBlock:^(NSMutableArray *s, NSUInteger k, BOOL *stop) {
            s[1] = @((unsigned)(k << 2) | ([s[1] unsignedIntValue] & 1 ? 3u : 2u));
            [out appendFormat:@"%@ %02X %@\n", s[0], [s[1] unsignedIntValue], s[2]];
        }];
        [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    };
    [songs enumerateObjectsUsingBlock:^(NSMutableArray *s, NSUInteger i, BOOL *stop) {
        UISwitch *c = switch_([s[1] unsignedIntValue] & 1, ^(BOOL on) {
            s[1] = @(([s[1] unsignedIntValue] & ~3u) | (on ? 3u : 2u));
            save();
        });
        UIButton *up = button(@"", @"arrow.up", ^{
            [songs exchangeObjectAtIndex:i withObjectAtIndex:i - 1];
            save();
            [me show:SONGS];
        });
        up.enabled = i > 0;
        up.accessibilityLabel = T(@"เลื่อนขึ้น", @"Move up");
        UIStackView *both = [[UIStackView alloc] initWithArrangedSubviews:@[ up, c ]];
        both.spacing = 10;
        both.alignment = UIStackViewAlignmentCenter;
        [me add:in_row(s[2], nil, NO, both)];
    }];
}

- (void)songRows
{
    if (self.inGame) {
        UIStackView *both = [[UIStackView alloc] initWithArrangedSubviews:@[
            button(T(@"เริ่มเพลงใหม่", @"Play again"), @"backward.end.fill", ^{ song_cursor_request(SONG_REQUEST_RESTART, "gear"); }),
            button(T(@"เพลงถัดไป", @"Next song"), @"forward.end.fill", ^{ song_cursor_request(SONG_REQUEST_SKIP, "gear"); }) ]];
        both.spacing = 10;
        both.distribution = UIStackViewDistributionFillEqually;
        [self add:both];
    }
    [self songsOf:SONG_MENU title:T(@"เพลงในเมนูและ Beatbox", @"Menus and Beatbox")
             help:T(@"เพลงที่เพิ่มหรือปิดมีผลเมื่อเปิดเกมใหม่", @"Changes apply from the next start.")];
    [self songsOf:SONG_STAGE title:T(@"เพลงตอนสู้", @"Fights")
             help:T(@"ไม่มีเพลงเลย = ใช้เพลงเดิมของเกม", @"With none, fights play the game's own.")];
    [self beatboxRows];
    [self add:heading(T(@"ปุ่มลัดบนจอย", @"Controller shortcuts"))];
    [self add:note(T(@"เพลงถัดไป: R3 + ทิศทางขวา · เริ่มเพลงใหม่: R3 + ทิศทางซ้าย", @"Next song: R3 + right · Again: R3 + left"))];
}

/* ── Cheats ── */

/* The fighters of the player's own disc: [ id, name ], sorted by name (pcui::roster in pc_ui_model.h). */
static NSArray<NSArray *> *fighters(void)
{
    NSString *xml = [NSString stringWithContentsOfFile:[documents() stringByAppendingPathComponent:@"game/fighter.xml"]
                                              encoding:NSISOLatin1StringEncoding error:nil];
    NSMutableArray<NSArray *> *all = [NSMutableArray array];
    NSString *(^field)(NSString *, NSString *) = ^(NSString *block, NSString *tag) {
        NSRange a = [block rangeOfString:[NSString stringWithFormat:@"<%@>", tag]], b;
        if (a.location == NSNotFound) return @"";
        b = [block rangeOfString:[NSString stringWithFormat:@"</%@>", tag] options:0
                           range:NSMakeRange(NSMaxRange(a), block.length - NSMaxRange(a))];
        if (b.location == NSNotFound) return @"";
        return [[block substringWithRange:NSMakeRange(NSMaxRange(a), b.location - NSMaxRange(a))]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    };

    for (NSString *part in [xml componentsSeparatedByString:@"<fighter>"]) {
        NSRange end = [part rangeOfString:@"</fighter>"];
        if (end.location == NSNotFound)
            continue;
        NSString *block = [part substringToIndex:end.location];
        NSString *id_ = field(block, @"ID"), *name = field(block, @"name"), *shown = field(block, @"dispname");
        if (!id_.length || id_.length > 3 || id_.intValue > CHEAT_FIGHTER_MAX || [name hasPrefix:@"CP "] || !(shown.length || name.length))
            continue;
        [all addObject:@[ @(id_.intValue), shown.length ? shown : name ]];
    }
    [all sortUsingComparator:^(NSArray *a, NSArray *b) { return [(NSString *)a[1] compare:b[1]]; }];
    return all;
}

- (void)storyChange:(int)action what:(NSString *)what
{
    int m = _style[0], a = _style[1], b = _style[2];
    __weak DJSettingsPanel *me = self;

    [self ask:T(@"เปลี่ยนโปรไฟล์เนื้อเรื่อง?", @"Change your Story profile?")
        about:[NSString stringWithFormat:T(@"%@\nพอเกมเซฟแล้วจะย้อนกลับไม่ได้", @"%@\nOnce the game saves, this cannot be undone."), what]
          yes:T(@"เปลี่ยนเลย", @"Change it") then:^{
        cheats_story_request(action, m, a, b);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ [me showIfOn:CHEATS]; });
    }];
}

- (void)showIfOn:(int)page { if (_page == page && self.window) [self show:page]; }

- (void)cheatRows
{
    __weak DJSettingsPanel *me = self;
    const RecompSetting *hero = recomp_settings_find("cheats", "story_hero");
    NSArray<NSArray *> *roster = fighters();

    [self add:heading(T(@"เนื้อเรื่อง", @"Story"))];
    if (hero && roster.count) {
        NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObject:T(@"ตัวของเราเอง", @"Your own fighter")];
        NSInteger now = hero->stored < 0 ? 0 : -1;
        for (NSArray *f in roster) {
            if ([f[0] intValue] == hero->stored)
                now = names.count;
            [names addObject:f[1]];
        }
        [self add:in_row(T(@"สู้ด้วยตัวละคร", @"Fight as"), T(@"เฉพาะตอนสู้ ไม่บันทึกลงเซฟ", @"Only in fights; nothing is saved"), NO, picker(names, now, ^(NSInteger i) {
            recomp_settings_set("cheats", "story_hero", i ? [roster[i - 1][0] intValue] : -1);
        }))];
    }
    CheatStory story;
    if (!self.inGame) {             /* the game's memory is not there yet */
        [self add:note(T(@"เงิน แต้ม และสไตล์การต่อสู้ เปลี่ยนได้จากปุ่มเฟืองระหว่างเล่นเนื้อเรื่อง", @"Cash, points and fighting styles: from the gear while playing Story."))];
    } else if (!cheats_story_info(&story)) {
        _style[0] = -1;
        [self add:note(T(@"เงิน แต้ม และสไตล์การต่อสู้: เข้าโหมดเนื้อเรื่องก่อน", @"Cash, points and fighting styles: start Story first."))];
    } else {
        NSMutableArray<NSString *> *main = [NSMutableArray array];
        [self add:note([NSString stringWithFormat:T(@"ตอนนี้มีเงิน $%u · แต้มพัฒนา %u", @"Cash $%u · development points %u"), story.cash, story.devpts])];
        [self add:button(T(@"เงินเต็ม ($999,999)", @"Max cash ($999,999)"), @"dollarsign.circle", ^{
            [me storyChange:CHEAT_STORY_CASH what:T(@"เงินจะเป็น $999,999", @"$999,999 cash")];
        })];
        [self add:button(T(@"แต้มพัฒนาเต็ม (99,999)", @"Max development points (99,999)"), @"chart.bar.fill", ^{
            [me storyChange:CHEAT_STORY_DEVPTS what:T(@"แต้มพัฒนาจะเป็น 99,999", @"99,999 development points")];
        })];
        if (_style[0] < 0) {
            _style[0] = story.style[0] < CHEAT_STYLE_COUNT ? story.style[0] : 0;
            _style[1] = story.style[1];
            _style[2] = story.style[2];
        }
        for (int i = 0; i < CHEAT_STYLE_COUNT; i++)
            [main addObject:@(k_style[i])];
        NSArray<NSString *> *hybrid = [@[ T(@"ไม่มี", @"None") ] arrayByAddingObjectsFromArray:main];
        NSString *names[] = { T(@"สไตล์หลัก", @"Main style"), T(@"สไตล์ผสม 1", @"First hybrid"), T(@"สไตล์ผสม 2", @"Second hybrid") };
        for (int k = 0; k < 3; k++) {
            NSInteger now = k == 0 ? _style[0] : _style[k] == CHEAT_STYLE_NONE ? 0 : _style[k] + 1;
            [self add:in_row(names[k], nil, NO, picker(k ? hybrid : main, now, ^(NSInteger i) {
                DJSettingsPanel *p = me;
                if (p) p->_style[k] = k == 0 ? (int)i : i == 0 ? CHEAT_STYLE_NONE : (int)i - 1;
            }))];
        }
        [self add:button(T(@"ใช้สไตล์ที่เลือก", @"Use these styles"), @"figure.martial.arts", ^{
            [me storyChange:CHEAT_STORY_STYLES what:T(@"สไตล์การต่อสู้จะเป็นตามที่เลือก", @"The chosen fighting styles")];
        })];
    }
    if (self.inGame && *cheats_story_status())
        [self add:note(@(cheats_story_status()))];

    [self add:heading(T(@"คู่ต่อสู้ที่เราสร้าง (โหมด Battle)", @"Created opponents (Battle)"))];
    BattleCpuProfiles own;
    BOOL any = NO;
    if (self.inGame && battle_cpu_profiles(&own)) {
        NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObject:T(@"ตัวละครปกติ", @"Regular roster")];
        NSMutableArray<NSNumber *> *which = [NSMutableArray arrayWithObject:@(-1)];
        for (int i = 0; i < BATTLE_PROFILES; i++)
            if (own.names[i][0]) {
                [names addObject:@(own.names[i]) ?: @"?"];
                [which addObject:@(i)];
            }
        any = which.count > 1;
        for (unsigned slot = 1; any && slot < BATTLE_FIGHTERS; slot++) {
            NSUInteger now = [which indexOfObject:@(own.choice[slot])];
            [self add:in_row([NSString stringWithFormat:T(@"คอมช่องที่ %u", @"Computer, player %u"), slot + 1], nil, NO,
                             picker(names, now == NSNotFound ? 0 : (NSInteger)now, ^(NSInteger i) { battle_cpu_choose_profile(slot, which[i].intValue); }))];
        }
    }
    [self add:note(any ? T(@"แล้วเลือกช่องตัวที่สร้างของคอมในหน้าเลือกตัวละคร", @"Then pick that slot's created-fighter tile on the select screen.")
                       : T(@"อยู่ที่หน้า Battle ID แล้วแตะเฟือง จะเลือกตัวที่เราสร้างให้คอมใช้ได้", @"Tap the gear on the Battle ID screen to give the computer a saved fighter."))];

    [self add:heading(T(@"ปลดล็อก", @"Unlocks"))];
    UISwitch *c = switch_(recomp_settings_get("debug", "unlock_all", 0), ^(BOOL on) {
        if (!on) {
            recomp_settings_set("debug", "unlock_all", 0);
            return;
        }
        [me show:CHEATS];           /* back to off until the player says yes */
        [me ask:T(@"ปลดล็อกทุกตัวละครและสนาม?", @"Unlock everything?")
          about:T(@"จะบันทึกลงโปรไฟล์ถาวร ปิดทีหลังก็ไม่กลับเป็นเหมือนเดิม", @"This is saved into your profile for good; turning it off later does not undo it.")
            yes:T(@"ปลดล็อก", @"Unlock") then:^{
            recomp_settings_set("debug", "unlock_all", 1);
            [me show:CHEATS];
        }];
    });
    [self add:in_row(T(@"ปลดล็อกทุกตัวละครและสนาม", @"All fighters and venues"), T(@"บันทึกลงเซฟถาวร", @"Saved for good"), self.inGame, c)];
}

/* ── Other ── */

- (void)otherRows
{
    __weak DJSettingsPanel *me = self;

    [self add:in_row(T(@"แถบประสิทธิภาพ (FPS)", @"Performance panel (FPS)"), T(@"FPS แรม แบต เวลา อุณหภูมิ", @"Frame rate, memory, battery, clock, heat"), NO,
                     switch_(![NSUserDefaults.standardUserDefaults boolForKey:kHideStats], ^(BOOL on) {
        [NSUserDefaults.standardUserDefaults setBool:!on forKey:kHideStats];
    }))];
    [self add:button(T(@"คืนค่าทุกหน้า", @"Reset every page"), @"arrow.counterclockwise", ^{
        [me ask:T(@"คืนค่าทุกหน้า?", @"Reset every page?") about:T(@"เซฟ มอด เพลง และตำแหน่งปุ่มไม่หาย", @"Saves, mods, songs and the buttons' places stay.")
            yes:T(@"คืนค่า", @"Reset") then:^{ [me reset:PAGES]; }];
    })];
    if (self.more)
        [self add:button(T(@"เครื่องมือนักพัฒนา (หน้าเดิม ภาษาอังกฤษ)", @"Developer tools (the game's screen)"), @"hammer", ^{ [me leave:me.more]; })];
}

/* ── Frame ── */

- (void)build
{
    UIControl *outside = [[UIControl alloc] initWithFrame:self.bounds];
    UIView *card = [UIView new], *line = [UIView new];
    UIScrollView *side = [UIScrollView new];
    __weak DJSettingsPanel *me = self;

    _style[0] = -1;
    self.autoresizingMask = outside.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.accessibilityViewIsModal = YES;
    self.accessibilityIdentifier = @"settings-panel";
    outside.backgroundColor = [UIColor colorWithWhite:0 alpha:.5];
    [outside addAction:[UIAction actionWithHandler:^(UIAction *a) { [me leave:nil]; }] forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:outside];
    /* Plain, not glass: glass over the running game takes time from its own drawing. */
    card.backgroundColor = [UIColor colorWithWhite:.085 alpha:.97];
    card.layer.cornerRadius = 24;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [UIColor colorWithWhite:1 alpha:.12].CGColor;
    [self addSubview:card];
    line.backgroundColor = [UIColor colorWithWhite:1 alpha:.1];

    _tabs = [NSMutableArray array];
    for (int i = 0; i < PAGES; i++) {
        UIButtonConfiguration *c = UIButtonConfiguration.filledButtonConfiguration;
        c.imagePadding = 8;
        c.contentInsets = NSDirectionalEdgeInsetsMake(0, 12, 0, 8);
        c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
        UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [me show:i]; }]];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
        b.accessibilityIdentifier = [NSString stringWithFormat:@"settings-page-%d", i];
        [b.heightAnchor constraintEqualToConstant:46].active = YES;
        [_tabs addObject:b];
    }
    UIStackView *tabs = [[UIStackView alloc] initWithArrangedSubviews:_tabs];
    tabs.axis = UILayoutConstraintAxisVertical;
    tabs.spacing = 4;
    [side addSubview:tabs];

    _title = text(@"", 21, UIFontWeightBold, UIColor.whiteColor);
    _title.accessibilityTraits |= UIAccessibilityTraitHeader;
    UIButtonConfiguration *gilt = UIButtonConfiguration.filledButtonConfiguration;
    gilt.baseBackgroundColor = gold();
    gilt.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    UIButton *done = [UIButton buttonWithConfiguration:gilt primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [me leave:nil]; }]];
    set_title(done, T(@"เสร็จ", @"Done"), 16, UIColor.blackColor);
    done.accessibilityIdentifier = @"settings-done";
    [done setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [done setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[ _title, done ]];
    head.alignment = UIStackViewAlignmentCenter;

    _scroll = [UIScrollView new];
    _scroll.accessibilityIdentifier = @"settings-scroll";
    _rows = [UIStackView new];
    _rows.axis = UILayoutConstraintAxisVertical;
    _rows.spacing = 6;
    [_scroll addSubview:_rows];
    for (UIView *v in @[ side, line, head, _scroll ])
        [card addSubview:v];
    for (UIView *v in @[ card, side, tabs, line, head, _scroll, _rows ])
        v.translatesAutoresizingMaskIntoConstraints = NO;

    UILayoutGuide *safe = self.safeAreaLayoutGuide, *in = _scroll.contentLayoutGuide, *tin = side.contentLayoutGuide;
    NSLayoutConstraint *wide = [card.widthAnchor constraintEqualToConstant:780];
    NSLayoutConstraint *tall = [card.heightAnchor constraintEqualToAnchor:safe.heightAnchor constant:-14];
    wide.priority = tall.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        wide, tall,
        [card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-12],
        [card.heightAnchor constraintLessThanOrEqualToConstant:620],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [side.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [side.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10],
        [side.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [side.widthAnchor constraintEqualToConstant:156],
        [tabs.topAnchor constraintEqualToAnchor:tin.topAnchor],
        [tabs.bottomAnchor constraintEqualToAnchor:tin.bottomAnchor],
        [tabs.leadingAnchor constraintEqualToAnchor:tin.leadingAnchor],
        [tabs.trailingAnchor constraintEqualToAnchor:tin.trailingAnchor],
        [tabs.widthAnchor constraintEqualToAnchor:side.frameLayoutGuide.widthAnchor],
        [line.leadingAnchor constraintEqualToAnchor:side.trailingAnchor constant:12],
        [line.widthAnchor constraintEqualToConstant:1],
        [line.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [line.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
        [head.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [head.leadingAnchor constraintEqualToAnchor:line.trailingAnchor constant:16],
        [head.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [_scroll.topAnchor constraintEqualToAnchor:head.bottomAnchor constant:6],
        [_scroll.leadingAnchor constraintEqualToAnchor:head.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:head.trailingAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8],
        [_rows.topAnchor constraintEqualToAnchor:in.topAnchor],
        [_rows.bottomAnchor constraintEqualToAnchor:in.bottomAnchor],
        [_rows.leadingAnchor constraintEqualToAnchor:in.leadingAnchor],
        [_rows.trailingAnchor constraintEqualToAnchor:in.trailingAnchor],
        [_rows.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor],
    ]];
    [self show:PICTURE];
}

@end

UIView *settings_panel(UIView *parent, void (^closed)(void), void (^arrange)(void), void (^more)(void))
{
    DJSettingsPanel *p = [[DJSettingsPanel alloc] initWithFrame:parent.bounds];

    p.closed = closed;
    p.arrange = arrange;
    p.more = more;
    [parent addSubview:p];
    [p build];
    return p;
}
