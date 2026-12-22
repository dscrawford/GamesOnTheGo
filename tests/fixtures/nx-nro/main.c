/* checks.settings-ryujinx's homebrew: two halves, orange and blue, cleared by
 * the GPU (Maxwell 3D) into a frame the size the console asks for (1280x720
 * handheld, 1920x1080 docked) and queued to vi. A render target is what
 * Ryujinx scales, so its screenshot is the resolution scale times that size. */
typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef unsigned long u64;
typedef int s32;

#define CUR_PROCESS 0xFFFF8001u

static u64 svc(u64 n, u64 *x)
{
  register u64 x0 __asm__("x0") = x[0], x1 __asm__("x1") = x[1], x2 __asm__("x2") = x[2],
                                  x3 __asm__("x3") = x[3];
#define SVC(num)                                                                                  \
  __asm__ volatile("svc " #num                                                                    \
                   : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3)                                       \
                   :                                                                              \
                   : "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", \
                     "x16", "x17", "memory")
  switch (n) {
  case 0x0b: SVC(0x0b); break;
  case 0x07: SVC(0x07); break;
  case 0x16: SVC(0x16); break;
  case 0x1f: SVC(0x1f); break;
  case 0x21: SVC(0x21); break;
  case 0x27: SVC(0x27); break;
  }
  x[0] = x0;
  x[1] = x1;
  x[2] = x2;
  x[3] = x3;
  return x0;
}

static u64 len(const char *s)
{
  u64 n = 0;
  while (s[n])
    n++;
  return n;
}

static void say(const char *s)
{
  u64 x[4] = {(u64)s, len(s)};
  svc(0x27, x);
}

static void sleep_ns(u64 ns)
{
  u64 x[4] = {ns};
  svc(0x0b, x);
}

static void hex(char *at, u64 v)
{
  for (int i = 15; i >= 0; i--, v >>= 4)
    at[i] = "0123456789abcdef"[v & 15];
}

static __attribute__((noreturn)) void fail(const char *what, u64 code)
{
  char line[96] = "gotg-nro: failed ";
  u64 n = len(line);
  for (u64 i = 0; what[i] && n < 70; i++)
    line[n++] = what[i];
  line[n++] = ' ';
  hex(line + n, code);
  line[n + 16] = 0;
  say(line);
  for (;;) {
    u64 x[4] = {0};
    svc(0x07, x);
  }
}

static void *copy(void *d, const void *s, u64 n)
{
  u8 *a = d;
  const u8 *b = s;
  while (n--)
    *a++ = *b++;
  return d;
}

void *memcpy(void *d, const void *s, u64 n) { return copy(d, s, n); }

void *memset(void *d, int c, u64 n)
{
  u8 *a = d;
  while (n--)
    *a++ = (u8)c;
  return d;
}

static u32 *tls(void)
{
  u32 *p;
  __asm__ volatile("mrs %0, tpidrro_el0" : "=r"(p));
  return p;
}

/* One CMIF request: A (send) and B (receive) buffers, copied handles, an
 * optional pid; the reply's data after its SFCO header, and a moved handle. */
struct buf {
  void *at;
  u64 size;
};

struct call {
  u32 cmd;
  const void *in;
  u32 in_size;
  int pid;
  u32 copies[2];
  int ncopy;
  struct buf a[1], b[1];
  int na, nb;
  void *out;
  u32 out_size;
  u32 moved;
};

static void desc(u32 *w, struct buf b)
{
  u64 at = (u64)b.at;
  w[0] = (u32)b.size;
  w[1] = (u32)at;
  w[2] = (u32)(((at >> 36) & 7) << 2 | ((b.size >> 32) & 15) << 24 | ((at >> 32) & 15) << 28);
}

static u32 request(u32 session, struct call *c)
{
  u32 *w = tls();
  u32 n = 2;
  int special = c->pid || c->ncopy;
  u32 words = 4 + 4 + (c->in_size + 3) / 4;
  w[0] = 4 | (u32)c->na << 20 | (u32)c->nb << 24;
  w[1] = words | (u32)special << 31;
  if (special) {
    w[n++] = (u32)(c->pid ? 1 : 0) | (u32)c->ncopy << 1;
    if (c->pid) {
      w[n++] = 0;
      w[n++] = 0;
    }
    for (int i = 0; i < c->ncopy; i++)
      w[n++] = c->copies[i];
  }
  for (int i = 0; i < c->na; i++, n += 3)
    desc(w + n, c->a[i]);
  for (int i = 0; i < c->nb; i++, n += 3)
    desc(w + n, c->b[i]);
  u32 *raw = w + ((n * 4 + 15) & ~15u) / 4;
  raw[0] = 0x49434653; /* SFCI */
  raw[1] = 0;
  raw[2] = c->cmd;
  raw[3] = 0;
  copy(raw + 4, c->in, c->in_size);

  u64 x[4] = {session};
  if (svc(0x21, x))
    fail("SendSyncRequest", x[0]);

  n = 2;
  c->moved = 0;
  if (w[1] >> 31) {
    u32 h = w[n++];
    if (h & 1)
      n += 2;
    u32 ncopied = (h >> 1) & 15, nmoved = (h >> 5) & 15;
    if (nmoved)
      c->moved = w[n + ncopied];
    n += ncopied + nmoved;
  }
  n += (w[0] >> 16 & 15) * 2;
  raw = w + ((n * 4 + 15) & ~15u) / 4;
  if (raw[0] != 0x4f434653) /* SFCO */
    fail("reply", raw[0]);
  if (c->out)
    copy(c->out, raw + 4, c->out_size);
  return raw[2];
}

static u32 object(u32 session, u32 cmd, const void *in, u32 in_size, int pid, u32 process)
{
  struct call c = {.cmd = cmd, .in = in, .in_size = in_size, .pid = pid};
  if (process) {
    c.copies[0] = process;
    c.ncopy = 1;
  }
  u32 rc = request(session, &c);
  if (rc || !c.moved)
    fail("object", (u64)cmd << 32 | rc);
  return c.moved;
}

static u32 sm;

static u32 service(const char *name)
{
  u64 id = 0;
  copy(&id, name, len(name));
  return object(sm, 1, &id, 8, 0, 0);
}

/* nvdrv */
static u32 nv;

static s32 nv_open(const char *path)
{
  struct call c = {.cmd = 0, .a = {{(void *)path, len(path)}}, .na = 1};
  u32 out[2];
  c.out = out;
  c.out_size = 8;
  if (request(nv, &c) || out[1])
    fail(path, out[1]);
  return (s32)out[0];
}

#define IOC(dir, type, nr, size) ((u32)(dir) << 30 | (u32)(size) << 16 | (u32)(type) << 8 | (nr))

static void nv_ioctl(s32 fd, u32 cmd, void *arg, u32 size)
{
  u32 in[2] = {(u32)fd, cmd}, status = 0;
  struct call c = {.cmd = 1, .in = in, .in_size = 8, .a = {{arg, size}}, .na = 1,
                   .b = {{arg, size}}, .nb = 1, .out = &status, .out_size = 4};
  if (request(nv, &c) || status)
    fail("ioctl", (u64)cmd << 32 | status);
}

/* Up to 1920x1080 RGBA8, block linear with 16-GOB blocks (128 rows). */
#define FB_BYTES (1920 * 4 * 1152)
static u8 frames[2][FB_BYTES] __attribute__((aligned(0x10000)));
static u32 push[2][256] __attribute__((aligned(0x10000)));

struct map {
  s32 handle;
  u64 gpu;
};

static s32 nvmap, as_gpu, gpu;

static struct map nv_map(void *at, u32 size, u32 kind)
{
  u32 create[2] = {size, 0};
  nv_ioctl(nvmap, IOC(3, 1, 1, 8), create, 8);
  struct {
    s32 handle, heap, flags, align;
    u64 kind, address;
  } alloc = {(s32)create[1], 0, 0, 0x1000, kind, (u64)at};
  nv_ioctl(nvmap, IOC(3, 1, 4, 32), &alloc, 32);
  struct {
    u32 flags;
    s32 kind, handle, page;
    u64 offset, size, va;
  } m = {0, (s32)kind, (s32)create[1], 0x10000, 0, 0, 0x10000};
  nv_ioctl(as_gpu, IOC(3, 0x41, 6, 40), &m, 40);
  return (struct map){(s32)create[1], m.va};
}

static u32 *pb;

static void method(u32 reg, u32 value)
{
  *pb++ = 1u << 29 | 1u << 16 | (reg >> 2);
  *pb++ = value;
}

static u32 f(float v)
{
  union {
    float f;
    u32 u;
  } x = {v};
  return x.u;
}

/* Clears one frame and submits it; the fence is the frame's for vi to wait on. */
static void draw(int slot, struct map fb, struct map cmds, u32 w, u32 h, u32 fence[2])
{
  pb = push[slot];
  method(0x37c, 1); /* RasterizeEnable */
  method(0x800, (u32)(fb.gpu >> 32));
  method(0x804, (u32)fb.gpu);
  method(0x808, w);
  method(0x80c, h);
  method(0x810, 0xd5); /* A8B8G8R8 unorm */
  method(0x814, 0x40); /* 16-GOB blocks, block linear */
  method(0x818, 1);
  /* The layer's size, as vi's present computes it: without it the render
   * target is a different texture from the frame vi shows, and only the
   * render target is scaled. */
  method(0x81c, w * 4 * ((h + 127) & ~127u) / 4);
  method(0x121c, 1); /* one render target, RT0 */
  method(0xff4, w << 16);
  method(0xff8, h << 16);
  method(0x10f8, 0x100); /* the scissor holds for clears */
  static const float half[2][3] = {{240 / 255.f, 144 / 255.f, 32 / 255.f},
                                   {32 / 255.f, 96 / 255.f, 208 / 255.f}};
  for (u32 i = 0; i < 2; i++) {
    method(0xe00, 1);
    method(0xe04, (i * w / 2) | ((i + 1) * w / 2) << 16);
    method(0xe08, h << 16);
    method(0xd80, f(half[i][0]));
    method(0xd84, f(half[i][1]));
    method(0xd88, f(half[i][2]));
    method(0xd8c, f(1));
    method(0x19d0, 0x3c);
  }
  u64 words = (u64)(pb - push[slot]);
  struct {
    u64 address;
    u32 count, flags;
    u32 fence[2];
    u64 entry;
  } submit = {0, 1, 2 /* FenceIncrement */, {0, 0}, (cmds.gpu + (u64)slot * sizeof push[0]) | words << 42};
  nv_ioctl(gpu, IOC(3, 0x48, 8, 32), &submit, 32);
  fence[0] = submit.fence[0];
  fence[1] = submit.fence[1];
}

/* Binder parcels to the layer's IGraphicBufferProducer. */
static u32 binder, producer;
static u32 parcel[0x200], reply[0x200];

static u32 *parcel_begin(void)
{
  static const char token[] = "android.gui.IGraphicBufferProducer";
  memset(parcel, 0, sizeof parcel);
  u32 *p = parcel + 4;
  *p++ = 0x100; /* strict mode policy */
  *p++ = (u32)len(token);
  u16 *s = (u16 *)p;
  for (u64 i = 0; i <= len(token); i++)
    s[i] = (u16)token[i];
  return p + (len(token) + 1 + 1) / 2;
}

static u32 transact(u32 code, u32 *end)
{
  u32 size = (u32)((u8 *)end - (u8 *)(parcel + 4));
  parcel[0] = size;
  parcel[1] = 16;
  parcel[2] = 0;
  parcel[3] = 16 + size;
  u32 in[3] = {producer, code, 0};
  struct call c = {.cmd = 0, .in = in, .in_size = 12, .a = {{parcel, 16 + size}}, .na = 1,
                   .b = {{reply, sizeof reply}}, .nb = 1};
  u32 rc = request(binder, &c);
  if (rc)
    fail("TransactParcel", (u64)code << 32 | rc);
  return reply[1] / 4; /* where the reply's payload starts, in words */
}

static void buffer(int slot, struct map fb, u32 w, u32 h)
{
  u32 *p = parcel_begin();
  *p++ = (u32)slot;
  *p++ = 1; /* has a GraphicBuffer */
  *p++ = 0x28 + 0x144;
  *p++ = 0;
  u32 *g = p;
  memset(g, 0, 0x28 + 0x144);
  g[0] = 0x47424652; /* RFBG */
  g[1] = w;
  g[2] = h;
  g[3] = w;
  g[4] = 1; /* RGBA_8888 */
  g[5] = 0xb00;
  g[9] = 0x144 / 4;
  u32 *nvb = g + 10;
  nvb[1] = (u32)fb.handle;
  nvb[3] = 0xdaffcaff;
  nvb[5] = 0;
  nvb[6] = 0xb00;
  nvb[7] = 1;
  nvb[8] = 1;
  nvb[9] = w;
  nvb[10] = FB_BYTES;
  nvb[11] = 1;
  u32 *s = nvb + 0x34 / 4;
  s[0] = w;
  s[1] = h;
  s[2] = 0x00532120; /* A8B8G8R8 */
  s[3] = 1;
  s[4] = 3; /* block linear */
  s[5] = w * 4;
  s[6] = (u32)fb.handle;
  s[8] = 0xfe;
  s[9] = 4;
  s[14] = FB_BYTES;
  transact(14 /* SetPreallocatedBuffer */, g + (0x28 + 0x144) / 4);
}

void main(void)
{
  u64 x[4] = {0, (u64) "sm:"};
  if (svc(0x1f, x))
    fail("sm:", x[0]);
  sm = (u32)x[1];
  u64 zero = 0;
  struct call init = {.cmd = 0, .in = &zero, .in_size = 8, .pid = 1};
  if (request(sm, &init))
    fail("sm init", 0);

  /* The frame the console asks for: 1920x1080 docked, 1280x720 handheld. */
  u32 am = service("appletOE");
  u32 proxy = object(am, 0, &zero, 8, 1, CUR_PROCESS);
  u32 state = object(proxy, 0, 0, 0, 0, 0);
  u32 self = object(proxy, 1, 0, 0, 0, 0);
  u32 size[2];
  struct call res = {.cmd = 60, .out = size, .out_size = 8};
  if (request(state, &res))
    fail("resolution", 0);
  u32 w = size[0], h = size[1];

  nv = service("nvdrv");
  u64 tsize = 0x100000;
  struct call nvinit = {.cmd = 3, .in = &tsize, .in_size = 8,
                        .copies = {CUR_PROCESS, CUR_PROCESS}, .ncopy = 2};
  if (request(nv, &nvinit))
    fail("nvdrv init", 0);
  nvmap = nv_open("/dev/nvmap");
  as_gpu = nv_open("/dev/nvhost-as-gpu");
  gpu = nv_open("/dev/nvhost-gpu");
  nv_ioctl(as_gpu, IOC(3, 0x41, 1, 4), &gpu, 4);
  nv_ioctl(gpu, IOC(3, 0x48, 1, 4), &nvmap, 4);
  u32 gpfifo[8] = {0x800};
  nv_ioctl(gpu, IOC(3, 0x48, 0x1a, 32), gpfifo, 32);
  u32 obj[4] = {0xb197};
  nv_ioctl(gpu, IOC(3, 0x48, 9, 16), obj, 16);

  struct map fb[2] = {nv_map(frames[0], FB_BYTES, 0xfe), nv_map(frames[1], FB_BYTES, 0xfe)};
  struct map cmds = nv_map(push, sizeof push, 0);

  u32 vi = service("vi:u");
  u32 app = 0;
  u32 display_kind = 0;
  app = object(vi, 0, &display_kind, 4, 0, 0);
  binder = object(app, 100, 0, 0, 0, 0);
  char name[0x40] = "Default";
  u64 display;
  struct call open = {.cmd = 1010, .in = name, .in_size = 0x40, .out = &display, .out_size = 8};
  if (request(app, &open))
    fail("OpenDisplay", 0);
  /* A layer am makes for this process: a frame is looked up by its owner's pid. */
  u64 layer_id;
  struct call managed = {.cmd = 40, .out = &layer_id, .out_size = 8};
  if (request(self, &managed))
    fail("CreateManagedDisplayLayer", 0);
  struct {
    char name[0x40];
    u64 layer, aruid;
  } opening = {"Default", layer_id, 0};
  u8 layer_parcel[0x100];
  u64 parcel_size;
  struct call open_layer = {.cmd = 2020, .in = &opening, .in_size = sizeof opening, .pid = 1,
                            .b = {{layer_parcel, sizeof layer_parcel}}, .nb = 1, .out = &parcel_size,
                            .out_size = 8};
  if (request(app, &open_layer))
    fail("OpenLayer", 0);
  u32 *lp = (u32 *)layer_parcel;
  producer = *(u32 *)(layer_parcel + lp[1] + 8); /* FlatBinderObject.BinderId */

  u32 *p = parcel_begin();
  *p++ = 0;     /* no listener */
  *p++ = 2;     /* api: CPU */
  *p++ = 0;     /* not controlled by app */
  transact(10 /* Connect */, p);
  buffer(0, fb[0], w, h);
  buffer(1, fb[1], w, h);

  char line[64] = "gotg-nro: drawing ";
  hex(line + 18, (u64)w << 32 | h);
  line[34] = 0;
  say(line);
  for (u64 n = 0;; n++) {
    p = parcel_begin();
    *p++ = 0; /* not async */
    *p++ = w;
    *p++ = h;
    *p++ = 1;
    *p++ = 0xb00;
    u32 at = transact(3 /* DequeueBuffer */, p);
    int slot = (int)reply[at];
    if (slot < 0 || slot > 1)
      fail("DequeueBuffer", (u64)slot);
    static int requested[2];
    if (!requested[slot]) {
      requested[slot] = 1;
      p = parcel_begin();
      *p++ = (u32)slot;
      transact(1 /* RequestBuffer */, p);
    }
    u32 fence[2];
    draw(slot, fb[slot], cmds, w, h, fence);

    p = parcel_begin();
    *p++ = (u32)slot;
    *p++ = 0x58;
    *p++ = 0;
    u32 *q = p;
    memset(q, 0, 0x58);
    q[2] = 1;              /* auto timestamp */
    q[5] = w;              /* crop right */
    q[6] = h;              /* crop bottom */
    q[11] = 1;             /* swap interval */
    q[12] = 1; /* one fence */
    q[13] = fence[0];
    q[14] = fence[1];
    transact(7 /* QueueBuffer */, q + 0x58 / 4);
    if (n % 120 == 0) {
      char at[48] = "gotg-nro: frame ";
      hex(at + 16, n);
      at[32] = 0;
      say(at);
    }
    sleep_ns(16000000);
  }
}
