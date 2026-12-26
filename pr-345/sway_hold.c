/* LD_PRELOAD for the nested sway: SIGTERM and SIGINT do not end it.
 * A stopped session signals every process at once; a sway that went first
 * made the slots' gamescopes abort on the hang-up. The session ends sway
 * over IPC once the games are gone. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>
#include <stddef.h>

struct wl_event_loop;
struct wl_event_source;
typedef int (*wl_signal_fn)(int, void *);

struct wl_event_source *wl_event_loop_add_signal(struct wl_event_loop *loop, int sig, wl_signal_fn fn, void *data)
{
    static struct wl_event_source *(*real)(struct wl_event_loop *, int, wl_signal_fn, void *);
    if (sig == SIGTERM || sig == SIGINT) {
        signal(sig, SIG_IGN);
        return NULL;
    }
    if (!real)
        real = (struct wl_event_source * (*)(struct wl_event_loop *, int, wl_signal_fn, void *))
            dlsym(RTLD_NEXT, "wl_event_loop_add_signal");
    return real(loop, sig, fn, data);
}
