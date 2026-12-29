/* performance_hud.m -- see performance_hud.h; after the one of the WWE 2K17 port. It looks twice a second. */
#import "performance_hud.h"
#import "launcher_ui.h"

#include <mach/mach.h>
#include <os/proc.h>
#include <stdatomic.h>

#include "ios_bridge.h"

NSString *const kHideStats = @"HidePerformanceHUD";

static atomic_uint s_frames;

void ios_frame_shown(void) { atomic_fetch_add_explicit(&s_frames, 1, memory_order_relaxed); }

static NSString *gigabytes(double bytes)
{
    return bytes <= 0 ? @"—" : [NSString stringWithFormat:@"%.2f GB", bytes / (1 << 30)];
}

static double memory_used(void)
{
    task_vm_info_data_t info = { 0 };
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;

    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS || count < TASK_VM_INFO_REV1_COUNT)
        return 0;
    return (double)info.phys_footprint;
}

@implementation DJPerformanceHUD {
    UILabel *_frames, *_memory, *_battery, *_clock, *_thermal;
    UIView *_case, *_tip, *_fill, *_dot;
    NSDateFormatter *_time;
    NSTimer *_timer;
    CGFloat _level;
    unsigned _last;
    CFTimeInterval _lastAt;
}

+ (CGSize)size { return CGSizeMake(168, 72); }

- (UILabel *)words
{
    UILabel *l = label(10, UIFontWeightSemibold, [UIColor colorWithWhite:.98 alpha:.96]);
    l.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightSemibold];
    [self addSubview:l];
    return l;
}

- (UIView *)shape:(CGFloat)radius
{
    UIView *v = [UIView new];
    v.layer.cornerRadius = radius;
    [self addSubview:v];
    return v;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    if (!(self = [super initWithFrame:frame]))
        return nil;
    self.accessibilityIdentifier = @"performance-hud";
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor colorWithWhite:.045 alpha:.62];
    self.layer.cornerRadius = 10;
    self.layer.borderWidth = 1;
    self.layer.borderColor = [UIColor colorWithWhite:1 alpha:.12].CGColor;
    _frames = [self words];
    _frames.textAlignment = NSTextAlignmentCenter;
    _memory = [self words];
    _battery = [self words];
    _clock = [self words];
    _thermal = [self words];
    _case = [self shape:2];
    _case.layer.borderWidth = 1;
    _case.layer.borderColor = [UIColor colorWithWhite:1 alpha:.9].CGColor;
    _tip = [self shape:.75];
    _tip.backgroundColor = [UIColor colorWithWhite:1 alpha:.9];
    _fill = [self shape:1];
    _dot = [self shape:4];
    _time = [NSDateFormatter new];                  /* 24 hours, whatever the phone is set to */
    _time.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    _time.dateFormat = @"HH:mm";
    UIDevice.currentDevice.batteryMonitoringEnabled = YES;
    return self;
}

- (void)layoutSubviews
{
    CGFloat w = self.bounds.size.width;

    [super layoutSubviews];
    _frames.frame = CGRectMake(8, 3, w - 16, 21);
    _memory.frame = CGRectMake(9, 24, w - 18, 15);
    _case.frame = CGRectMake(9, 42.5, 16, 8);
    _tip.frame = CGRectMake(25.5, 45, 1.5, 3);
    _fill.frame = CGRectMake(10.5, 44, 13 * MIN(MAX(_level, 0), 1), 5);
    _battery.frame = CGRectMake(32, 39, 54, 15);
    _clock.frame = CGRectMake(88, 39, w - 96, 15);
    _dot.frame = CGRectMake(9, 58, 8, 8);
    _thermal.frame = CGRectMake(24, 54, w - 32, 16);
}

/* It runs only while it can be seen; the timer holds it weakly. */
- (void)setHidden:(BOOL)hidden { [super setHidden:hidden]; [self run]; }
- (void)didMoveToWindow { [super didMoveToWindow]; [self run]; }

- (void)run
{
    BOOL on = self.window && !self.hidden;

    if (on == (_timer != nil))
        return;
    [_timer invalidate];
    _timer = nil;
    if (!on)
        return;
    __weak DJPerformanceHUD *me = self;
    _last = atomic_load(&s_frames);
    _lastAt = CACurrentMediaTime();
    [self show:0];
    _timer = [NSTimer timerWithTimeInterval:.5 repeats:YES block:^(NSTimer *t) { [me count]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)dealloc { [_timer invalidate]; }

- (void)count
{
    unsigned now = atomic_load(&s_frames);
    CFTimeInterval at = CACurrentMediaTime();

    [self show:at > _lastAt ? (now - _last) / (at - _lastAt) : 0];
    _last = now;
    _lastAt = at;
}

- (void)show:(double)fps
{
    NSProcessInfoThermalState heat = NSProcessInfo.processInfo.thermalState;
    NSString *names[] = { T(@"ปกติ", @"Normal"), T(@"อุ่น", @"Warm"), T(@"ร้อน", @"Hot"), T(@"ร้อนจัด", @"Very hot") };
    UIColor *colors[] = { UIColor.systemGreenColor, UIColor.systemYellowColor, UIColor.systemOrangeColor, UIColor.systemRedColor };
    NSUInteger h = MIN((NSUInteger)heat, 3);
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%.0f FPS", fps]
        attributes:@{ NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightBold],
                      NSForegroundColorAttributeName: UIColor.whiteColor }];

    if (fps > 0)
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"  %.1f ms", 1000 / fps]
            attributes:@{ NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular],
                          NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.6] }]];
    _frames.attributedText = line;
    /* Free is what iOS still lets this app have, not what the phone has. */
    _memory.text = [NSString stringWithFormat:T(@"แรมแอป %@  ว่าง %@", @"App %@  free %@"),
                    gigabytes(memory_used()), gigabytes((double)os_proc_available_memory())];
    _level = UIDevice.currentDevice.batteryLevel;       /* below zero when unknown */
    _fill.backgroundColor = _level <= .2 ? UIColor.systemRedColor : UIColor.systemGreenColor;
    _battery.text = _level < 0 ? T(@"แบต —", @"Bat —") : [NSString stringWithFormat:T(@"แบต %.0f%%", @"Bat %.0f%%"), _level * 100];
    _clock.text = [T(@"เวลา ", @"Time ") stringByAppendingString:[_time stringFromDate:NSDate.date]];
    _dot.backgroundColor = _thermal.textColor = colors[h];
    _thermal.text = [T(@"อุณหภูมิ: ", @"Heat: ") stringByAppendingString:names[h]];
    [self setNeedsLayout];
}

@end
