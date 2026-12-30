OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
    . = 0x100000000;
    .text : { *(.text.init) *(.text .text.*) }
    .rodata ALIGN(4096) : { *(.rodata .rodata.*) }
    .data ALIGN(8192) : { *(.data .data.* .sdata .sdata.*) }
    .bss ALIGN(4096) : { *(.bss .bss.* .sbss .sbss.*) }
    ASSERT(. <= 0x100010000, "image overlaps signature")
    . = 0x100010000;
    .signature (NOLOAD) : { *(.signature) }
    .stack (NOLOAD) : { . += 0x4000; stack_top = .; }
}
