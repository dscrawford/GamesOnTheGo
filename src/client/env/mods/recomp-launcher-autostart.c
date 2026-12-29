/* A recomp launcher that is silent and ignores its arguments holds the game
 * until something presses its focused "Start game". This presses it, as both
 * Return and a controller A (launchers differ in which they take), until the
 * game first queues audio, and never after. */
#define _GNU_SOURCE
#include <SDL2/SDL.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <time.h>

#define FIRST_PRESS 1.0 /* s after its first event poll: the launcher is drawn */
#define EVERY 1.5
#define GIVE_UP 300.0

static atomic_int started;

static double now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

int SDL_QueueAudio(SDL_AudioDeviceID dev, const void *data, Uint32 len) {
    static int (*real)(SDL_AudioDeviceID, const void *, Uint32);
    if (!real) real = dlsym(RTLD_NEXT, "SDL_QueueAudio");
    atomic_store(&started, 1);
    return real(dev, data, len);
}

static void key(int (*push)(SDL_Event *), Uint32 type) {
    SDL_Event e = {0};
    e.type = type;
    e.key.state = type == SDL_KEYDOWN ? SDL_PRESSED : SDL_RELEASED;
    e.key.keysym.scancode = SDL_SCANCODE_RETURN;
    e.key.keysym.sym = SDLK_RETURN;
    push(&e);
}

static void button(int (*push)(SDL_Event *), Uint32 type) {
    SDL_Event e = {0};
    e.type = type;
    e.cbutton.button = SDL_CONTROLLER_BUTTON_A;
    e.cbutton.state = type == SDL_CONTROLLERBUTTONDOWN ? SDL_PRESSED : SDL_RELEASED;
    push(&e);
}

int SDL_PollEvent(SDL_Event *event) {
    static int (*real)(SDL_Event *);
    static int (*push)(SDL_Event *);
    static double first, last;
    if (!real) {
        real = dlsym(RTLD_NEXT, "SDL_PollEvent");
        push = dlsym(RTLD_NEXT, "SDL_PushEvent");
        first = now();
    }
    if (!atomic_load(&started)) {
        double t = now();
        if (t - first > FIRST_PRESS && t - first < GIVE_UP && t - last > EVERY) {
            last = t;
            key(push, SDL_KEYDOWN);
            key(push, SDL_KEYUP);
            button(push, SDL_CONTROLLERBUTTONDOWN);
            button(push, SDL_CONTROLLERBUTTONUP);
        }
    }
    return real(event);
}
