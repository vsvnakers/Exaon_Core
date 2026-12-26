import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge


# Minimal RV32I program at 0x8000_0000:
#   0x8000_0000: addi a0, zero, 0  (0x00000513)
#   0x8000_0004: ebreak            (0x00100073)
PROG = {
    0x80000000: 0x00000513,
    0x80000004: 0x00100073,
}


async def axi4_rom_responder(dut):
    """Minimal single-beat AXI4 read responder for smoke verification."""
    dut.m_axi_awready.value = 1
    dut.m_axi_wready.value = 1
    dut.m_axi_bvalid.value = 0
    dut.m_axi_bid.value = 0
    dut.m_axi_bresp.value = 0
    dut.m_axi_arready.value = 1
    dut.m_axi_rvalid.value = 0
    dut.m_axi_rid.value = 0
    dut.m_axi_rdata.value = 0
    dut.m_axi_rresp.value = 0
    dut.m_axi_rlast.value = 0

    while True:
        await RisingEdge(dut.clk)
        if dut.m_axi_rvalid.value and dut.m_axi_rready.value:
            dut.m_axi_rvalid.value = 0
            dut.m_axi_rlast.value = 0

        if dut.m_axi_arvalid.value and dut.m_axi_arready.value:
            addr = int(dut.m_axi_araddr.value)
            word = PROG.get(addr, 0x00000013)  # default nop
            dut.m_axi_rid.value = int(dut.m_axi_arid.value)
            dut.m_axi_rdata.value = word
            dut.m_axi_rresp.value = 0
            dut.m_axi_rlast.value = 1
            dut.m_axi_rvalid.value = 1


@cocotb.test()
async def test_reset_and_ebreak(dut):
    """Verify reset, initial fetch from 0x8000_0000, and clean EBREAK retirement."""
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    cocotb.start_soon(axi4_rom_responder(dut))

    dut.rst_n.value = 0
    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1

    saw_ebreak = False
    for _ in range(200):
        await RisingEdge(dut.clk)
        assert int(dut.bus_fault.value) == 0, "Unexpected AXI bus fault"
        if int(dut.retire_ebreak.value) == 1:
            saw_ebreak = True
            break

    assert saw_ebreak, "Timed out waiting for EBREAK retirement"
    assert int(dut.debug_a0.value) == 0, f"Expected a0=0, got {int(dut.debug_a0.value)}"
