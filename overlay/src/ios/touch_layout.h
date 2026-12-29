/*
 * touch_layout.h -- the on-screen Xbox pad: where its controls are and what the fingers on it
 * press. Plain C with no UIKit, so it is tested off the device (tests/ios).
 */
#ifndef DEFJAM_TOUCH_LAYOUT_H
#define DEFJAM_TOUCH_LAYOUT_H

#include <stdint.h>

typedef enum {
    TOUCH_LSTICK, TOUCH_RSTICK, TOUCH_DPAD,
    /* bAnalogButtons order */
    TOUCH_A, TOUCH_B, TOUCH_X, TOUCH_Y, TOUCH_BLACK, TOUCH_WHITE, TOUCH_LT, TOUCH_RT,
    TOUCH_START, TOUCH_BACK, TOUCH_L3, TOUCH_R3,
    TOUCH_SETTINGS,             /* not a pad control: opens the settings screen */
    TOUCH_COUNT
} TouchId;

typedef struct { float x, y, rx, ry; } TouchControl;    /* centre and half size, in points */

#define TOUCH_FINGERS 10

typedef struct {
    const void *finger;         /* NULL: free */
    int control;                /* TouchId, or -1 between controls */
    float x, y;
} TouchFinger;

typedef struct {
    TouchControl control[TOUCH_COUNT];
    TouchFinger finger[TOUCH_FINGERS];
} TouchPad;

typedef struct {
    uint16_t buttons;           /* XBOX_GAMEPAD_* */
    uint8_t analog[8];          /* A B X Y Black White LT RT */
    int16_t lx, ly, rx, ry;     /* up and right are positive */
} TouchReport;

/* Place the controls for a screen of w x h points with these safe-area insets. size: 1 is the
 * normal size, and it is held to what fits (0.8 to 1.06). */
void touch_layout(TouchPad *pad, float w, float h, float left, float right, float bottom, float size);
/* Move one control where the player put it, after touch_layout: its centre as a share of the screen, and
 * its size, 1 as laid out (0.6 to 1.8). All of it stays on the screen. */
void touch_place(TouchPad *pad, int control, float w, float h, float fx, float fy, float scale);
/* The control at a point (its touch area is larger than its picture), or -1. */
int  touch_hit(const TouchPad *pad, float x, float y);
/* Returns the control the finger landed on, or -1. */
int  touch_down(TouchPad *pad, const void *finger, float x, float y);
void touch_move(TouchPad *pad, const void *finger, float x, float y);
void touch_up(TouchPad *pad, const void *finger);
void touch_clear(TouchPad *pad);
int  touch_held(const TouchPad *pad, int control);
void touch_report(const TouchPad *pad, TouchReport *out);

#endif
