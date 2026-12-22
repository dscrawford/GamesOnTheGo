/* A GameCube program for checks.settings-dolphin that draws only through the
 * GPU: each frame copies the EFB to the XFB the VI shows, in two halves of
 * cleared colour. Dolphin scales EFB copies by its internal resolution, so
 * its screenshot of this is 640x480 times the IR, shaped by its aspect
 * setting. No libogc: the registers are written directly, as Dolphin 2609
 * names them (HW/VideoInterface.h, VideoCommon/BPMemory.h). */
typedef unsigned int u32;
typedef unsigned short u16;
typedef unsigned char u8;

#define VI ((volatile u16 *)0xCC002000)
#define CP ((volatile u16 *)0xCC000000)
#define PI ((volatile u32 *)0xCC003000)
#define WGP8 (*(volatile u8 *)0xCC008000)
#define WGP32 (*(volatile u32 *)0xCC008000)

#define XFB 0x00800000u
#define SPARE 0x00a00000u
#define FIFO 0x00400000u
#define FIFO_SIZE 0x10000u

static void cp32(int at, u32 v) { CP[at / 2] = v & 0xffff; CP[at / 2 + 1] = v >> 16; }
static void vi32(int at, u32 v) { VI[at / 2] = v >> 16; VI[at / 2 + 1] = v & 0xffff; }
static u32 sent;
static void bp(u32 reg, u32 value) { WGP8 = 0x61; WGP32 = reg << 24 | (value & 0xffffff); sent += 5; }
static void flush(void) { while (sent % 32) { WGP8 = 0; sent++; } }

void run(void)
{
  PI[0x0c / 4] = FIFO;
  PI[0x10 / 4] = FIFO + FIFO_SIZE;
  PI[0x14 / 4] = FIFO;
  CP[0x02 / 2] = 0;
  cp32(0x20, FIFO);
  cp32(0x24, FIFO + FIFO_SIZE - 32);
  cp32(0x28, FIFO_SIZE - 0x4000);
  cp32(0x2c, FIFO_SIZE / 2);
  cp32(0x30, 0);
  cp32(0x34, FIFO);
  cp32(0x38, FIFO);
  CP[0x02 / 2] = 0x11; /* GP read, linked to the CPU's FIFO */

  /* NTSC 480i: 240 active lines a field, and the blanking that makes
   * 525 half-line pairs of them (libogc's TVNtsc480IntDf). */
  VI[0x00 / 2] = 240 << 4 | 6;           /* VTR */
  VI[0x0c / 2] = 3;                      /* odd field: PSB */
  VI[0x0e / 2] = 24;                     /*            PRB */
  VI[0x10 / 2] = 2;                      /* even field: PSB */
  VI[0x12 / 2] = 25;                     /*             PRB */
  VI[0x48 / 2] = 40 << 8 | 80;           /* PICCONF: 40 x 16 pixels a line, stride 80 */
  vi32(0x1c, XFB);                       /* TFBL */
  vi32(0x24, XFB + 1280);                /* BFBL: the next line */

  bp(0xfe, 0xffffff);                    /* BP mask: it starts at 0, which drops a write */
  bp(0x41, 1 << 4 | 1 << 3);              /* BLENDMODE: a clear writes colour and alpha */
  bp(0x53, 21 << 12 | 22 << 18);          /* copy filter 0, 0, 21, 22, 21, 0, 0 (of 64): */
  bp(0x54, 21);                          /* none, where all zeros copies black */
  for (;;) {
    /* The EFB to the XFB, cleared to blue after; then its left half copied
     * off as a texture, cleared to orange: two halves for the next frame. */
    bp(0x49, 0);                         /* EFB_TL */
    bp(0x4a, 639 | 479 << 10);           /* EFB_WH */
    bp(0x4b, XFB >> 5);                  /* EFB_ADDR */
    bp(0x4d, 40);                        /* stride, 32-byte units */
    bp(0x4e, 0x100);                     /* Y scale 1.0 */
    bp(0x4f, 0xff << 8 | 0x20);          /* clear AR */
    bp(0x50, 0x60 << 8 | 0xd0);          /* clear GB */
    bp(0x51, 0xffffff);                  /* clear Z */
    bp(0x52, 1 << 14 | 1 << 11 | 3);     /* copy to XFB, clear, clamp */
    bp(0x4a, 319 | 479 << 10);
    bp(0x4b, SPARE >> 5);
    bp(0x4d, 80);                        /* 320 RGB565 texels a row */
    bp(0x4f, 0xff << 8 | 0xf0);
    bp(0x50, 0x90 << 8 | 0x20);
    bp(0x52, 1 << 11 | 8 << 3 | 3);      /* copy as RGB565, clear, clamp */
    flush();
    for (volatile u32 n = 0; n < 2000000; n++)
      ;
  }
}

__asm__(".section .text.start\n"
        ".globl _start\n"
        "_start:\n"
        " lis 1, 0x8170\n ori 1, 1, 0xfff0\n li 0, 0\n stwu 0, -16(1)\n b run\n"
        ".previous");
