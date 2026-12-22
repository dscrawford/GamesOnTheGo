// The NRO's own header at offset 0 (LibHac NroStart and NroHeader), then MOD0.
  .section .text.start, "ax"
  .global _start
_start:
  b main
  .word __mod0 - _start
  .quad 0
  .ascii "NRO0"
  .word 0, __nro_size, 0
  .word 0, __text_size
  .word __ro_start, __ro_size
  .word __data_start, __data_size
  .word __bss_size, 0
  .space 0x20
  .word 0, 0
  .space 0x18
__mod0:
  .ascii "MOD0"
  .word 0
  .word __bss_start - __mod0
  .word __bss_end - __mod0
  .word 0, 0
  .word 0

  .section .aset, "a"
  .ascii "ASET"
  .word 0
  .space 0x30
