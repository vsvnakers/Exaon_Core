package exn_bus_pkg;
    // AXI4 subset. 32-bit INCR transfers, one read and one write per
    // initiator. The fabric prefixes each 4-bit ID with a three-bit slot.
    typedef struct packed {
        logic [31:0] addr;
        logic [7:0] len;
        logic [2:0] size;
        logic [6:0] id;
    } addr_t;
    typedef struct packed {
        addr_t ar, aw;
        logic arvalid, awvalid, wvalid, wlast, rready, bready;
        logic [31:0] wdata;
        logic [3:0] wstrb;
    } req_t;
    typedef struct packed {
        logic arready, awready, wready, rvalid, rlast, bvalid;
        logic [31:0] rdata;
        logic [1:0] rresp, bresp;
        logic [6:0] rid, bid;
    } rsp_t;
    typedef struct packed {
        logic [31:0] reads, writes, rbeats, wbeats, stalls, latency;
    } stats_t;
endpackage
