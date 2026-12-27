#![no_std]
#![no_main]

use core::arch::{asm, global_asm};
use core::fmt::{self, Write};
use core::panic::PanicInfo;
use core::ptr::{read_volatile, write_volatile};
use rustsbi::{Console, Fence, HartMask, Ipi, Physical, Reset, RustSBI, SbiRet, Timer};

const UART_BASE: usize     = 0x1000_0000;
const CLINT_BASE: usize    = 0x0200_0000;
const FINISHER_ADDR: usize = 0x0010_0000;
const KERNEL_ADDR: usize   = 0x8040_0000;
const DTB_ADDR: usize      = 0x83e0_0000;

global_asm!(
    r#"
    .section .text.entry
    .globl _start
_start:
    la   sp, _stack_top
    la   t0, _sbss
    la   t1, _ebss
1:
    bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:
    call rust_main
3:
    wfi
    j    3b

    .section .text
    .balign 4
    .globl _m_trap_vector
_m_trap_vector:
    # Swap sp with mscratch (points to M-mode trap stack top)
    csrrw sp, mscratch, sp
    addi  sp, sp, -144
    sw    ra,   0(sp)
    sw    t0,   4(sp)
    sw    t1,   8(sp)
    sw    t2,  12(sp)
    sw    s0,  16(sp)
    sw    s1,  20(sp)
    sw    a0,  24(sp)
    sw    a1,  28(sp)
    sw    a2,  32(sp)
    sw    a3,  36(sp)
    sw    a4,  40(sp)
    sw    a5,  44(sp)
    sw    a6,  48(sp)
    sw    a7,  52(sp)
    sw    s2,  56(sp)
    sw    s3,  60(sp)
    sw    s4,  64(sp)
    sw    s5,  68(sp)
    sw    s6,  72(sp)
    sw    s7,  76(sp)
    sw    s8,  80(sp)
    sw    s9,  84(sp)
    sw    s10, 88(sp)
    sw    s11, 92(sp)
    sw    t3,  96(sp)
    sw    t4, 100(sp)
    sw    t5, 104(sp)
    sw    t6, 108(sp)
    csrr  t0, mepc
    sw    t0, 112(sp)
    csrr  t0, mcause
    sw    t0, 116(sp)
    csrr  t0, mtval
    sw    t0, 120(sp)
    csrr  t0, mstatus
    sw    t0, 124(sp)

    mv    a0, sp
    call  m_trap_handler

    lw    t0, 112(sp)
    csrw  mepc, t0
    lw    t0, 124(sp)
    csrw  mstatus, t0

    lw    ra,   0(sp)
    lw    t0,   4(sp)
    lw    t1,   8(sp)
    lw    t2,  12(sp)
    lw    s0,  16(sp)
    lw    s1,  20(sp)
    lw    a0,  24(sp)
    lw    a1,  28(sp)
    lw    a2,  32(sp)
    lw    a3,  36(sp)
    lw    a4,  40(sp)
    lw    a5,  44(sp)
    lw    a6,  48(sp)
    lw    a7,  52(sp)
    lw    s2,  56(sp)
    lw    s3,  60(sp)
    lw    s4,  64(sp)
    lw    s5,  68(sp)
    lw    s6,  72(sp)
    lw    s7,  76(sp)
    lw    s8,  80(sp)
    lw    s9,  84(sp)
    lw    s10, 88(sp)
    lw    s11, 92(sp)
    lw    t3,  96(sp)
    lw    t4, 100(sp)
    lw    t5, 104(sp)
    lw    t6, 108(sp)
    addi  sp, sp, 144
    csrrw sp, mscratch, sp
    mret
    "#
);

#[repr(C)]
struct TrapFrame {
    ra: usize,
    t0: usize,
    t1: usize,
    t2: usize,
    s0: usize,
    s1: usize,
    a0: usize,
    a1: usize,
    a2: usize,
    a3: usize,
    a4: usize,
    a5: usize,
    a6: usize,
    a7: usize,
    s2: usize,
    s3: usize,
    s4: usize,
    s5: usize,
    s6: usize,
    s7: usize,
    s8: usize,
    s9: usize,
    s10: usize,
    s11: usize,
    t3: usize,
    t4: usize,
    t5: usize,
    t6: usize,
    mepc: usize,
    mcause: usize,
    mtval: usize,
    mstatus: usize,
}

#[inline]
fn uart_putc(c: u8) {
    unsafe {
        while (read_volatile((UART_BASE + 5) as *const u8) & 0x20) == 0 {}
        write_volatile(UART_BASE as *mut u8, c);
    }
}

#[inline]
fn uart_getc() -> Option<u8> {
    unsafe {
        if (read_volatile((UART_BASE + 5) as *const u8) & 0x01) != 0 {
            Some(read_volatile(UART_BASE as *const u8))
        } else {
            None
        }
    }
}

struct UartWriter;
impl Write for UartWriter {
    fn write_str(&mut self, s: &str) -> fmt::Result {
        for b in s.bytes() {
            uart_putc(b);
        }
        Ok(())
    }
}

macro_rules! kprintln {
    ($($arg:tt)*) => {{
        let _ = writeln!(UartWriter, $($arg)*);
    }};
}

#[inline]
fn clint_set_mtimecmp(val: u64) {
    unsafe {
        write_volatile((CLINT_BASE + 0x4004) as *mut u32, u32::MAX);
        write_volatile((CLINT_BASE + 0x4000) as *mut u32, val as u32);
        write_volatile((CLINT_BASE + 0x4004) as *mut u32, (val >> 32) as u32);
    }
}

struct ExaonConsole;
impl Console for ExaonConsole {
    fn write(&self, bytes: Physical<&[u8]>) -> SbiRet {
        let ptr = bytes.phys_addr_lo() as *const u8;
        let len = bytes.num_bytes();
        for i in 0..len {
            unsafe { uart_putc(read_volatile(ptr.add(i))); }
        }
        SbiRet::success(len)
    }

    fn read(&self, bytes: Physical<&mut [u8]>) -> SbiRet {
        let ptr = bytes.phys_addr_lo() as *mut u8;
        let len = bytes.num_bytes();
        let mut n = 0usize;
        while n < len {
            if let Some(ch) = uart_getc() {
                unsafe { write_volatile(ptr.add(n), ch); }
                n += 1;
            } else {
                break;
            }
        }
        SbiRet::success(n)
    }

    fn write_byte(&self, byte: u8) -> SbiRet {
        uart_putc(byte);
        SbiRet::success(0)
    }
}

struct ExaonTimer;
impl Timer for ExaonTimer {
    fn set_timer(&self, stime_value: u64) {
        clint_set_mtimecmp(stime_value);
        unsafe {
            // Clear mip.STIP (bit 5) and enable mie.MTIE (bit 7)
            asm!("csrc mip, {0}", in(reg) (1usize << 5));
            asm!("csrs mie, {0}", in(reg) (1usize << 7));
        }
    }
}

struct ExaonIpi;
impl Ipi for ExaonIpi {
    fn send_ipi(&self, hart_mask: HartMask) -> SbiRet {
        if hart_mask.has_bit(0) {
            unsafe { write_volatile(CLINT_BASE as *mut u32, 1); }
        }
        SbiRet::success(0)
    }
}

struct ExaonFence;
impl Fence for ExaonFence {
    fn remote_fence_i(&self, _hart_mask: HartMask) -> SbiRet {
        unsafe { asm!("fence.i"); }
        SbiRet::success(0)
    }
    fn remote_sfence_vma(&self, _hart_mask: HartMask, _start_addr: usize, _size: usize) -> SbiRet {
        unsafe { asm!("sfence.vma"); }
        SbiRet::success(0)
    }
    fn remote_sfence_vma_asid(
        &self,
        _hart_mask: HartMask,
        _start_addr: usize,
        _size: usize,
        _asid: usize,
    ) -> SbiRet {
        unsafe { asm!("sfence.vma"); }
        SbiRet::success(0)
    }
}

struct ExaonReset;
impl Reset for ExaonReset {
    fn system_reset(&self, reset_type: u32, _reset_reason: u32) -> SbiRet {
        let code: u32 = match reset_type {
            sbi_spec::srst::RESET_TYPE_SHUTDOWN => 0x5555,
            _ => 0x5555,
        };
        unsafe {
            write_volatile(FINISHER_ADDR as *mut u32, code);
        }
        loop {
            unsafe { asm!("wfi"); }
        }
    }
}

#[derive(RustSBI)]
struct ExaonSbi {
    console: ExaonConsole,
    timer: ExaonTimer,
    ipi: ExaonIpi,
    fence: ExaonFence,
    srst: ExaonReset,
}

static SBI: ExaonSbi = ExaonSbi {
    console: ExaonConsole,
    timer: ExaonTimer,
    ipi: ExaonIpi,
    fence: ExaonFence,
    srst: ExaonReset,
};

#[no_mangle]
extern "C" fn m_trap_handler(tf: &mut TrapFrame) {
    let cause = tf.mcause;
    // Machine Timer Interrupt (0x8000_0007): delegate to S-mode via mip.STIP
    if cause == 0x8000_0007 {
        unsafe {
            asm!("csrc mie, {0}", in(reg) (1usize << 7));
            asm!("csrs mip, {0}", in(reg) (1usize << 5));
        }
        return;
    }
    // Machine Software Interrupt (0x8000_0003): clear msip and inject SSIP
    if cause == 0x8000_0003 {
        unsafe {
            write_volatile(CLINT_BASE as *mut u32, 0);
            asm!("csrs mip, {0}", in(reg) (1usize << 1));
        }
        return;
    }
    // Supervisor ECALL (SBI call, mcause = 9)
    if cause == 9 {
        tf.mepc = tf.mepc.wrapping_add(4);
        let eid = tf.a7;
        let fid = tf.a6;
        // Handle legacy SBI v0.1 calls used by Linux earlycon=sbi / legacy timer
        match eid {
            0x00 => {
                // Legacy SET_TIMER (RV32 passes 64-bit stime in a0=lo, a1=hi)
                let stime = (tf.a0 as u64) | ((tf.a1 as u64) << 32);
                ExaonTimer.set_timer(stime);
                tf.a0 = 0;
                return;
            }
            0x01 => {
                // Legacy CONSOLE_PUTCHAR
                uart_putc(tf.a0 as u8);
                tf.a0 = 0;
                return;
            }
            0x02 => {
                // Legacy CONSOLE_GETCHAR
                tf.a0 = match uart_getc() {
                    Some(c) => c as usize,
                    None => usize::MAX,
                };
                return;
            }
            0x03 => {
                // Legacy CLEAR_IPI
                unsafe { asm!("csrc mip, {0}", in(reg) (1usize << 1)); }
                tf.a0 = 0;
                return;
            }
            0x04 => {
                // Legacy SEND_IPI
                unsafe { asm!("csrs mip, {0}", in(reg) (1usize << 1)); }
                tf.a0 = 0;
                return;
            }
            0x05 | 0x06 | 0x07 => {
                // Legacy REMOTE_FENCE_I / SFENCE_VMA
                unsafe { asm!("fence.i", "sfence.vma"); }
                tf.a0 = 0;
                return;
            }
            0x08 => {
                // Legacy SHUTDOWN
                unsafe { write_volatile(FINISHER_ADDR as *mut u32, 0x5555); }
                loop { unsafe { asm!("wfi"); } }
            }
            _ => {}
        }

        let params = [tf.a0, tf.a1, tf.a2, tf.a3, tf.a4, tf.a5];
        let ret = SBI.handle_ecall(eid, fid, params);
        tf.a0 = ret.error;
        tf.a1 = ret.value;
        return;
    }

    kprintln!(
        "\n[RustSBI-Exaon] Unhandled M-mode trap: mcause=0x{:08x} mepc=0x{:08x} mtval=0x{:08x}",
        cause, tf.mepc, tf.mtval
    );
    unsafe { write_volatile(FINISHER_ADDR as *mut u32, 0x3333); }
    loop { unsafe { asm!("wfi"); } }
}

extern "C" {
    static _stack_top: u8;
    fn _m_trap_vector();
}

#[no_mangle]
extern "C" fn rust_main() -> ! {
    // Initialize NS16550A UART (8N1, FIFO enabled)
    unsafe {
        write_volatile((UART_BASE + 1) as *mut u8, 0x00); // IER = 0
        write_volatile((UART_BASE + 3) as *mut u8, 0x03); // LCR = 8N1
        write_volatile((UART_BASE + 2) as *mut u8, 0x07); // FCR = FIFO enable + clear
    }

    kprintln!("{}", rustsbi::LOGO);
    kprintln!("[rustsbi] RustSBI version {} (Exaon Core RV32IMAC)", rustsbi::VERSION);
    kprintln!("[rustsbi] Platform: Exaon Core Sv32 | Hart: 0 | Kernel: 0x{:08x} | DTB: 0x{:08x}",
              KERNEL_ADDR, DTB_ADDR);

    unsafe {
        // Configure PMP: full 32-bit address space RWX for S/U mode
        asm!("csrw pmpaddr0, {0}", in(reg) 0x3fff_ffffusize);
        asm!("csrw pmpcfg0, {0}", in(reg) 0x1fusize);

        // Delegate exceptions to S-mode:
        //   0 (inst misaligned), 2 (illegal), 3 (ebreak), 4/6 (load/store misaligned),
        //   8 (U-ecall), 12 (inst PF), 13 (load PF), 15 (store PF)
        // Keep 9 (S-ecall) in M-mode for SBI!
        let medeleg: usize = (1 << 0) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 6) |
                             (1 << 8) | (1 << 12) | (1 << 13) | (1 << 15);
        asm!("csrw medeleg, {0}", in(reg) medeleg);

        // Delegate SSIP(1), STIP(5), SEIP(9) to S-mode
        let mideleg: usize = (1 << 1) | (1 << 5) | (1 << 9);
        asm!("csrw mideleg, {0}", in(reg) mideleg);

        // Enable cycle/time/instret for S/U modes
        asm!("csrw mcounteren, {0}", in(reg) 7usize);

        // Initialize S-mode CSRs cleanly
        asm!("csrw satp, zero");
        asm!("csrw sie, zero");
        asm!("csrw stvec, zero");

        // Setup M-mode trap vector & mscratch (trap stack)
        let trap_sp = (&_stack_top as *const u8 as usize) - 4096;
        asm!("csrw mscratch, {0}", in(reg) trap_sp);
        asm!("csrw mtvec, {0}", in(reg) (_m_trap_vector as *const () as usize));

        // Enable M-mode software interrupt (MSIE); timer enabled on first sbi_set_timer
        asm!("csrs mie, {0}", in(reg) (1usize << 3));

        // Prepare MRET to S-mode (MPP = 01, MPIE = 0)
        let mut mstatus: usize;
        asm!("csrr {0}, mstatus", out(reg) mstatus);
        mstatus = (mstatus & !(3usize << 11)) | (1usize << 11);
        mstatus &= !(1usize << 7);
        asm!("csrw mstatus, {0}", in(reg) mstatus);
        asm!("csrw mepc, {0}", in(reg) KERNEL_ADDR);

        // Handoff to S-mode payload/Linux: a0 = hartid (0), a1 = DTB address
        asm!(
            "mret",
            in("a0") 0usize,
            in("a1") DTB_ADDR,
            options(noreturn)
        );
    }
}

#[panic_handler]
fn panic(info: &PanicInfo) -> ! {
    kprintln!("[rustsbi] PANIC: {}", info);
    unsafe { write_volatile(FINISHER_ADDR as *mut u32, 0x3333); }
    loop { unsafe { asm!("wfi"); } }
}
