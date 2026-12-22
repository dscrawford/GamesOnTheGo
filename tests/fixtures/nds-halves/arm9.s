@ Each DS screen in two halves, from registers alone: a backdrop colour, and
@ window 0 over the left part with a brightness effect on it. The window's
@ right edge moves a pixel every 16 frames, so speed can be seen.
    .arm
    .global _start
_start:
    adr r2, writes
1:  ldmia r2!, {r0, r1}
    cmp r0, #0
    strne r1, [r0]
    bne 1b

    ldr r3, =0x04000006             @ VCOUNT
    ldr r5, =0x04000040             @ WIN0H, engine A
    ldr r6, =0x04001040             @ WIN0H, engine B
    mov r4, #0
frame:
    ldrh r0, [r3]
    cmp r0, #192
    beq frame
2:  ldrh r0, [r3]
    cmp r0, #192
    bne 2b
    add r4, r4, #1
    mov r0, r4, lsr #4
    and r0, r0, #0xff
    strh r0, [r5]
    strh r0, [r6]
    b frame

writes:
    .word 0x04000304, 0x8203        @ POWCNT1: LCDs, both engines, engine A on top
    .word 0x05000000, 0x001f        @ engine A backdrop: red
    .word 0x04000000, 0x00012000    @ DISPCNT A: graphics, window 0
    .word 0x04000044, 0x000000c0    @ WIN0V: y 0 to 192
    .word 0x04000048, 0x00000020    @ WININ: effects inside window 0 only
    .word 0x04000050, 0x000000e0    @ BLDCNT: backdrop, brightness down
    .word 0x04000054, 0x00000008    @ BLDY: by half
    .word 0x05000400, 0x7c00        @ engine B backdrop: blue
    .word 0x04001000, 0x00012000
    .word 0x04001044, 0x000000c0
    .word 0x04001048, 0x00000020
    .word 0x04001050, 0x000000a0    @ BLDCNT B: brightness up
    .word 0x04001054, 0x00000008
    .word 0, 0
    .pool
