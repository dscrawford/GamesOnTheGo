/* Does a press reach SDL_GameControllerGetButton while another X window has focus? */
#include <SDL.h>
#include <SDL_syswm.h>
#include <X11/Xlib.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

static Uint16 crc16(const char *s) {
    Uint16 crc = 0;
    for (; *s; s++) { crc ^= (Uint8)*s; for (int i = 0; i < 8; i++) crc = (crc & 1) ? (crc >> 1) ^ 0xA001 : crc >> 1; }
    return crc;
}
static void mapping(const char *label, Uint16 bus, Uint16 vid, Uint16 pid, Uint16 ver, const char *name) {
    SDL_JoystickGUID g; memset(&g, 0, sizeof g);
    Uint16 *w = (Uint16 *)g.data, c = crc16(name);
    w[0] = SDL_SwapLE16(bus); w[1] = SDL_SwapLE16(c); w[2] = SDL_SwapLE16(vid); w[4] = SDL_SwapLE16(pid); w[6] = SDL_SwapLE16(ver);
    char *m = SDL_GameControllerMappingForGUID(g);
    printf("mapping %-34s %.110s\n", label, m ? m : "(none: SDL builds one from the evdev buttons)");
    SDL_free(m);
}
static void pump(int ms) { Uint32 t = SDL_GetTicks() + ms; SDL_Event e; while (SDL_GetTicks() < t) { while (SDL_PollEvent(&e)) {} SDL_Delay(5); } }

int main(int argc, char **argv) {
    const char *who = argc > 1 ? argv[1] : "game";   /* which window has X input focus */
    if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER) < 0) { printf("init: %s\n", SDL_GetError()); return 1; }
    SDL_version v; SDL_GetVersion(&v);
    SDL_Window *game = SDL_CreateWindow("nectar", 0, 0, 320, 240, SDL_WINDOW_SHOWN);
    Display *dpy = XOpenDisplay(NULL);
    Window picker = XCreateSimpleWindow(dpy, DefaultRootWindow(dpy), 400, 0, 320, 240, 0, 0, 0);
    XMapWindow(dpy, picker); XSync(dpy, False); pump(500);
    SDL_SysWMinfo info; SDL_VERSION(&info.version);
    if (!SDL_GetWindowWMInfo(game, &info)) { printf("wminfo: %s\n", SDL_GetError()); return 1; }
    XSetInputFocus(dpy, strcmp(who, "picker") == 0 ? picker : info.info.x11.window, RevertToParent, CurrentTime);
    XSync(dpy, False); pump(500);

    SDL_VirtualJoystickDesc d; SDL_zero(d);
    d.version = SDL_VIRTUAL_JOYSTICK_DESC_VERSION; d.type = SDL_JOYSTICK_TYPE_GAMECONTROLLER;
    d.naxes = SDL_CONTROLLER_AXIS_MAX; d.nbuttons = SDL_CONTROLLER_BUTTON_MAX; d.vendor_id = 0x045e; d.product_id = 0x028e; d.name = "danstick Player 1";
    int idx = SDL_JoystickAttachVirtualEx(&d);
    SDL_GameController *ctl = SDL_GameControllerOpen(idx);
    SDL_Joystick *joy = SDL_GameControllerGetJoystick(ctl);
    pump(100);
    SDL_JoystickSetVirtualButton(joy, SDL_CONTROLLER_BUTTON_A, 1);
    pump(100);
    printf("SDL %d.%d.%d (%s)  focus=%-6s  SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=%-5s keyboard focus is %-6s  A held -> GetButton(A)=%d\n",
           v.major, v.minor, v.patch, SDL_GetCurrentVideoDriver(), who, getenv("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS") ? getenv("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS") : "unset",
           SDL_GetKeyboardFocus() == game ? "game" : "absent", SDL_GameControllerGetButton(ctl, SDL_CONTROLLER_BUTTON_A));
    if (argc > 2) {
        mapping("mirror of a Deck (28de:1205)", 3, 0x28de, 0x1205, 1, "Valve Software Steam Controller");
        mapping("mirror of Steam Input (28de:11ff)", 3, 0x28de, 0x11ff, 1, "Microsoft X-Box 360 pad 0");
        mapping("xbox360 identity (045e:028e)", 3, 0x045e, 0x028e, 0x0110, "danstick Player 1");
    }
    return 0;
}
