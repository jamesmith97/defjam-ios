/* touch_layout.c -- see touch_layout.h. */
#include "touch_layout.h"

#include <math.h>
#include <string.h>

enum { PAD_UP = 1, PAD_DOWN = 2, PAD_LEFT = 4, PAD_RIGHT = 8, PAD_START = 16, PAD_BACK = 32,
       PAD_L3 = 64, PAD_R3 = 128 };

static void place(TouchPad *p, int id, float x, float y, float rx, float ry)
{
    TouchControl c = { x, y, rx, ry };
    p->control[id] = c;
}

void touch_layout(TouchPad *p, float w, float h, float left, float right, float bottom, float size)
{
    /* Sized for a phone held sideways (375-440 points high), a little larger on an iPad. */
    float u = h / 390.0f;
    float l, r, b, fx, fy;

    u = u < 0.9f ? 0.9f : u > 1.35f ? 1.35f : u;
    u *= size < 0.8f ? 0.8f : size > 1.06f ? 1.06f : size;
    l = left > 8 ? left : 8;
    r = w - (right > 8 ? right : 8);
    b = h - bottom * 0.5f;

    place(p, TOUCH_LSTICK, l + 88 * u, b - 92 * u, 62 * u, 62 * u);
    place(p, TOUCH_DPAD,   l + 62 * u, b - 232 * u, 48 * u, 48 * u);
    place(p, TOUCH_L3,     l + 186 * u, b - 46 * u, 21 * u, 21 * u);
    place(p, TOUCH_LT,     l + 56 * u, 34 * u, 46 * u, 21 * u);

    fx = r - 92 * u;
    fy = b - 96 * u;
    place(p, TOUCH_A, fx, fy + 48 * u, 27 * u, 27 * u);
    place(p, TOUCH_B, fx + 48 * u, fy, 27 * u, 27 * u);
    place(p, TOUCH_X, fx - 48 * u, fy, 27 * u, 27 * u);
    place(p, TOUCH_Y, fx, fy - 48 * u, 27 * u, 27 * u);
    place(p, TOUCH_BLACK, fx - 112 * u, fy + 44 * u, 22 * u, 22 * u);
    place(p, TOUCH_WHITE, fx - 118 * u, fy - 14 * u, 22 * u, 22 * u);
    place(p, TOUCH_RSTICK, r - 58 * u, b - 246 * u, 44 * u, 44 * u);
    place(p, TOUCH_R3,     r - 136 * u, b - 232 * u, 21 * u, 21 * u);
    place(p, TOUCH_RT,     r - 56 * u, 34 * u, 46 * u, 21 * u);

    place(p, TOUCH_BACK,  w * 0.5f - 44 * u, b - 20 * u, 32 * u, 13 * u);
    place(p, TOUCH_START, w * 0.5f + 44 * u, b - 20 * u, 32 * u, 13 * u);
    place(p, TOUCH_SETTINGS, w * 0.5f, 22 * u, 17 * u, 17 * u);
}

static float hold(float v, float low, float high) { return v < low ? low : v > high ? high : v; }

void touch_place(TouchPad *p, int id, float w, float h, float fx, float fy, float scale)
{
    TouchControl *c = &p->control[id];

    scale = hold(scale, 0.6f, 1.8f);
    c->rx *= scale;
    c->ry *= scale;
    c->x = hold(fx * w, c->rx, w - c->rx);
    c->y = hold(fy * h, c->ry, h - c->ry);
}

int touch_hit(const TouchPad *p, float x, float y)
{
    /* The nearest control whose area, grown by a margin, holds the point. */
    float best = 1.0f;
    int id, found = -1;

    for (id = 0; id < TOUCH_COUNT; id++) {
        const TouchControl *c = &p->control[id];
        float grow = id == TOUCH_SETTINGS ? 6.0f : id <= TOUCH_DPAD ? 14.0f : 9.0f;
        float dx, dy, d;
        if (c->rx <= 0)
            continue;
        dx = (x - c->x) / (c->rx + grow);
        dy = (y - c->y) / (c->ry + grow);
        d = c->rx == c->ry ? sqrtf(dx * dx + dy * dy) : fmaxf(fabsf(dx), fabsf(dy));
        if (d < best) {
            best = d;
            found = id;
        }
    }
    return found;
}

static TouchFinger *find(TouchPad *p, const void *finger)
{
    int i;
    for (i = 0; i < TOUCH_FINGERS; i++)
        if (p->finger[i].finger == finger)
            return &p->finger[i];
    return NULL;
}

/* A control that keeps its finger wherever it goes; the rest are buttons a finger slides between. */
static int captures(int id) { return id >= 0 && (id <= TOUCH_DPAD || id == TOUCH_SETTINGS); }

int touch_down(TouchPad *p, const void *finger, float x, float y)
{
    int id = touch_hit(p, x, y);
    TouchFinger *f;

    if (id < 0 || !finger || !(f = find(p, NULL)))
        return -1;
    f->finger = finger;
    f->control = id;
    f->x = x;
    f->y = y;
    return id;
}

void touch_move(TouchPad *p, const void *finger, float x, float y)
{
    TouchFinger *f = finger ? find(p, finger) : NULL;

    if (!f)
        return;
    f->x = x;
    f->y = y;
    if (!captures(f->control)) {
        int id = touch_hit(p, x, y);
        f->control = captures(id) ? -1 : id;
    }
}

void touch_up(TouchPad *p, const void *finger)
{
    TouchFinger *f = finger ? find(p, finger) : NULL;
    if (f)
        memset(f, 0, sizeof *f);
}

void touch_clear(TouchPad *p) { memset(p->finger, 0, sizeof p->finger); }

int touch_held(const TouchPad *p, int control)
{
    int i;
    for (i = 0; i < TOUCH_FINGERS; i++)
        if (p->finger[i].finger && p->finger[i].control == control)
            return 1;
    return 0;
}

/* Full deflection at the ring; past it the direction is kept. */
static void stick(const TouchControl *c, const TouchFinger *f, int16_t *ox, int16_t *oy)
{
    float dx = (f->x - c->x) / c->rx, dy = (c->y - f->y) / c->ry;
    float len = sqrtf(dx * dx + dy * dy);

    if (len > 1.0f) {
        dx /= len;
        dy /= len;
    }
    *ox = (int16_t)(dx * 32767.0f);
    *oy = (int16_t)(dy * 32767.0f);
}

void touch_report(const TouchPad *p, TouchReport *out)
{
    int i;

    memset(out, 0, sizeof *out);
    for (i = 0; i < TOUCH_FINGERS; i++) {
        const TouchFinger *f = &p->finger[i];
        if (!f->finger || f->control < 0)
            continue;
        switch (f->control) {
        case TOUCH_LSTICK: stick(&p->control[TOUCH_LSTICK], f, &out->lx, &out->ly); break;
        case TOUCH_RSTICK: stick(&p->control[TOUCH_RSTICK], f, &out->rx, &out->ry); break;
        case TOUCH_DPAD: {
            /* Eight directions: a diagonal within 22.5 degrees of 45 presses both. */
            const TouchControl *c = &p->control[TOUCH_DPAD];
            float dx = (f->x - c->x) / c->rx, dy = (f->y - c->y) / c->ry;
            float ax = fabsf(dx), ay = fabsf(dy);
            if (dx * dx + dy * dy < 0.04f)
                break;
            if (ax > ay * 0.4142f) out->buttons |= dx < 0 ? PAD_LEFT : PAD_RIGHT;
            if (ay > ax * 0.4142f) out->buttons |= dy < 0 ? PAD_UP : PAD_DOWN;
            break;
        }
        case TOUCH_START: out->buttons |= PAD_START; break;
        case TOUCH_BACK:  out->buttons |= PAD_BACK; break;
        case TOUCH_L3:    out->buttons |= PAD_L3; break;
        case TOUCH_R3:    out->buttons |= PAD_R3; break;
        case TOUCH_SETTINGS: break;
        default: out->analog[f->control - TOUCH_A] = 255; break;
        }
    }
}
