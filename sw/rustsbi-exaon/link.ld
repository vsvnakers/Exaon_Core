OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS {
    . = 0x80000000;
    .text : {
        *(.text.entry)
        *(.text .text.*)
    }
    .rodata : ALIGN(16) {
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
    }
    .data : ALIGN(16) {
        *(.data .data.*)
        *(.sdata .sdata.*)
    }
    .bss : ALIGN(16) {
        _sbss = .;
        *(.bss .bss.*)
        *(.sbss .sbss.*)
        *(COMMON)
        . = ALIGN(16);
        _ebss = .;
    }
    . = ALIGN(4096);
    _stack_bottom = .;
    . += 16384;
    _stack_top = .;
}
