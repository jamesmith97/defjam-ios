/* glass.h -- iOS's Liquid Glass, or its older blur before iOS 26, for the launcher. */
#ifndef DEFJAM_GLASS_H
#define DEFJAM_GLASS_H

#import <UIKit/UIKit.h>

/* A pane to put views on, in its contentView. A radius below zero makes a capsule. */
static inline UIVisualEffectView *glass_pane(CGFloat radius, UIColor *tint)
{
    UIVisualEffectView *pane;
    if (@available(iOS 26.0, *)) {
        UIGlassEffect *effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        effect.tintColor = tint;
        pane = [[UIVisualEffectView alloc] initWithEffect:effect];
        pane.cornerConfiguration = radius < 0 ? [UICornerConfiguration capsuleConfiguration]
            : [UICornerConfiguration configurationWithUniformRadius:[UICornerRadius fixedRadius:radius]];
        return pane;
    }
    pane = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    pane.contentView.backgroundColor = tint;
    pane.layer.cornerRadius = radius < 0 ? 16 : radius;
    pane.clipsToBounds = YES;
    return pane;
}

static inline UIButtonConfiguration *glass_button(void)
{
    if (@available(iOS 26.0, *))
        return [UIButtonConfiguration glassButtonConfiguration];
    return [UIButtonConfiguration grayButtonConfiguration];
}

#endif
