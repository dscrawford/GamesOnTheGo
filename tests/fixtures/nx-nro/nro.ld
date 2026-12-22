ENTRY(_start)
SECTIONS
{
  . = 0;
  .text : { KEEP(*(.text.start)) *(.text .text.*) }
  . = ALIGN(0x1000);
  __text_size = .;
  __ro_start = .;
  .rodata : { *(.rodata .rodata.*) }
  . = ALIGN(0x1000);
  __ro_size = . - __ro_start;
  __data_start = .;
  .data : { *(.data .data.*) LONG(0) . = ALIGN(0x1000); }
  . = ALIGN(0x1000);
  __data_size = . - __data_start;
  __nro_size = .;
  __bss_start = .;
  .bss (NOLOAD) : { *(.bss .bss.* COMMON) }
  . = ALIGN(0x1000);
  __bss_end = .;
  __bss_size = . - __bss_start;
  /* The asset header after the NRO, which LibHac reads (empty: no icon, NACP or RomFS). */
  .aset 0x10000000 : AT(__nro_size) { KEEP(*(.aset)) }
  /DISCARD/ : { *(.comment .note* .eh_frame*) }
}
