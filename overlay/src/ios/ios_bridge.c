/* ios_bridge.c -- the one iOS file that knows the runtime's types. See ios_bridge.h. */
#include <string.h>

#include "host.h"
#include <xbox/xboxrecomp.h>
#include "input_host.h"
#include "ios_bridge.h"

void ios_bridge_pad(const TouchReport *r)
{
    XBOX_GAMEPAD pad;

    memset(&pad, 0, sizeof pad);
    pad.wButtons = r->buttons;
    memcpy(pad.bAnalogButtons, r->analog, sizeof pad.bAnalogButtons);
    pad.sThumbLX = r->lx;
    pad.sThumbLY = r->ly;
    pad.sThumbRX = r->rx;
    pad.sThumbRY = r->ry;
    xbox_HostInputTouch(&pad);
}
