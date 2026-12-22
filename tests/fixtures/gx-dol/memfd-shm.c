/* LD_PRELOAD for checks.settings-dolphin and -pcsx2: the emulated memory as a
 * memfd rather than a file in /dev/shm, which a build sandbox may keep to
 * 64 MiB (Dolphin wants 2 GiB and more; Common/MemArenaUnix.cpp). Dolphin
 * unlinks the name at once, so nothing else ever opens it. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/types.h>

static int dolphins(const char *name)
{
  return strncmp(name, "/dolphin", 8) == 0 || strncmp(name, "pcsx2_", 6) == 0;
}

int shm_open(const char *name, int flags, mode_t mode)
{
  if (dolphins(name))
    return memfd_create(name + 1, MFD_CLOEXEC);
  int (*real)(const char *, int, mode_t) = dlsym(RTLD_NEXT, "shm_open");
  return real(name, flags, mode);
}

int shm_unlink(const char *name)
{
  if (dolphins(name))
    return 0;
  int (*real)(const char *) = dlsym(RTLD_NEXT, "shm_unlink");
  return real(name);
}
