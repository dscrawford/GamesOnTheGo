ENTRY(_start)
SECTIONS {
  . = 0x80003100;
  .text : { *(.text.start) *(.text*) }
  .data : { *(.rodata*) *(.data*) *(.sdata*) *(.sbss*) *(.bss*) }
}
