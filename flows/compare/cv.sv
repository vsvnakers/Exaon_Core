`include "axi_types.svh"
module cv (
    input logic clk, rst_n,
    output logic m_axi_awvalid, m_axi_wvalid, m_axi_bready, m_axi_arvalid, m_axi_rready, m_axi_wlast,
    input logic m_axi_awready, m_axi_wready, m_axi_bvalid, m_axi_arready, m_axi_rvalid, m_axi_rlast,
    output logic [4:0] m_axi_awid, m_axi_arid,
    input logic [4:0] m_axi_bid, m_axi_rid,
    output logic [63:0] m_axi_awaddr, m_axi_araddr,
    output logic [7:0] m_axi_awlen, m_axi_arlen,
    output logic [2:0] m_axi_awsize, m_axi_arsize,
    output logic [1:0] m_axi_awburst, m_axi_arburst,
    input logic [1:0] m_axi_bresp, m_axi_rresp,
    output logic [31:0] m_axi_wdata,
    output logic [3:0] m_axi_wstrb,
    input logic [31:0] m_axi_rdata
);
    function automatic config_pkg::cva6_user_cfg_t paired();
        config_pkg::cva6_user_cfg_t c;
        c = cva6_config_pkg::cva6_cfg;
        c.IcacheByteSize = 4096;
        c.DcacheByteSize = 4096;
        c.IcacheSetAssoc = 2;
        c.DcacheSetAssoc = 2;
        c.AxiDataWidth = 32;
        c.CacheWritePolicy = config_pkg::CACHE_WB;
        return c;
    endfunction
    localparam config_pkg::cva6_cfg_t cfg = build_config_pkg::build_config(paired());
    typedef `AXI_AR_CHAN_T(cfg) axi_ar_chan_t;
    typedef `AXI_AW_CHAN_T(cfg) axi_aw_chan_t;
    typedef `AXI_W_CHAN_T(cfg) axi_w_chan_t;
    typedef `AXI_B_CHAN_T(cfg) axi_b_chan_t;
    typedef `AXI_R_CHAN_T(cfg) axi_r_chan_t;
    typedef `AXI_REQ_T(cfg) req_t;
    typedef `AXI_RSP_T(cfg) rsp_t;
    req_t q;
    rsp_t r;
    cva6_example_axi #(.CVA6Cfg(cfg)) dut(
        .clk_i(clk), .rst_ni(rst_n), .boot_addr_i(32'h80000000),
        .hart_id_i('0), .irq_i('0), .ipi_i('0), .time_irq_i('0),
        .debug_req_i('0), .rvfi_probes_o(), .cvxif_req_o(), .cvxif_resp_i('0),
        .noc_req_o(q), .noc_resp_i(r), .dcls_alarm_o()
    );
    always_comb begin
        r = '0;
        m_axi_awvalid = q.aw_valid;
        m_axi_wvalid = q.w_valid;
        m_axi_bready = q.b_ready;
        m_axi_arvalid = q.ar_valid;
        m_axi_rready = q.r_ready;
        m_axi_wlast = q.w.last;
        m_axi_awid = q.aw.id;
        m_axi_arid = q.ar.id;
        m_axi_awaddr = q.aw.addr;
        m_axi_araddr = q.ar.addr;
        m_axi_awlen = q.aw.len;
        m_axi_arlen = q.ar.len;
        m_axi_awsize = q.aw.size;
        m_axi_arsize = q.ar.size;
        m_axi_awburst = q.aw.burst;
        m_axi_arburst = q.ar.burst;
        m_axi_wdata = q.w.data;
        m_axi_wstrb = q.w.strb;
        r.aw_ready = m_axi_awready;
        r.w_ready = m_axi_wready;
        r.b_valid = m_axi_bvalid;
        r.ar_ready = m_axi_arready;
        r.r_valid = m_axi_rvalid;
        r.r.last = m_axi_rlast;
        r.b.id = m_axi_bid;
        r.r.id = m_axi_rid;
        r.b.resp = m_axi_bresp;
        r.r.resp = m_axi_rresp;
        r.r.data = m_axi_rdata;
    end
endmodule
