OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS {
    . = 0x80000000;
    .text : {
        *(.text.init)
        *(.text*)
    }
    .rodata : ALIGN(4) {
        *(.rodata*)
    }
    .data : ALIGN(4) {
        *(.data*)
    }
    .bss : ALIGN(4) {
        *(.bss*)
        *(COMMON)
    }
}
