// Experimental RVV integer subset. EX owns inst/rs1/rs2 until release.
// Four arithmetic elements per cycle, one outstanding scalar LSU transfer.
// Only LMUL=1 and EEW=SEW. Inactive mask and tail elements are preserved.
module exn_vector (
    input clk, rst, valid, finish, enabled,
    input [31:0] inst, rs1, rs2,
    input [3:0] vstart,
    output reg [4:0] vl,
    output [31:0] vtype,
    output legal, done,
    output reg [3:0] fault,
    output [3:0] index,
    output req, waiting, store,
    output [31:0] addr, wdata,
    output [3:0] wstrb,
    output [2:0] size,
    input ready, response, page_fault,
    input [1:0] error,
    input [31:0] rdata
);
    localparam IDLE=2'd0, RUN=2'd1, WAIT_RESP=2'd2, DONE=2'd3;
    reg [1:0] state;
    reg [127:0] vr [0:31];
    reg [127:0] result;
    reg [7:0] vtype_lo;
    reg vill;
    reg [3:0] pos;
    wire [6:0] op = inst[6:0];
    wire [2:0] form = inst[14:12];
    wire [5:0] fn = inst[31:26];
    wire vm = inst[25];
    wire [4:0] vd = inst[11:7], vs1 = inst[19:15], vs2 = inst[24:20];
    wire cfg = op == 7'h57 && form == 7;
    wire ivli = inst[31:30] == 3;
    wire [31:0] requested = !inst[31] ? {21'b0,inst[30:20]} :
                            ivli ? {22'b0,inst[29:20]} : rs2;
    wire bad_type = |requested[31:8] || requested[5:3] > 2 || |requested[2:0];
    wire [4:0] max_vl = 5'd16 >> requested[4:3];
    wire [31:0] avl = ivli ? {27'b0,vs1} : vs1 != 0 ? rs1 :
                      vd != 0 ? 32'hffffffff : {27'b0,vl};
    wire [1:0] sew = vtype_lo[4:3];
    assign vtype = {vill,23'b0,vtype_lo};
    wire mem = op == 7'h07 || op == 7'h27;
    assign store = op == 7'h27;
    wire width_ok = form == (sew == 0 ? 3'd0 : sew == 1 ? 3'd5 : 3'd6);
    wire mem_ok = mem && inst[31:26] == 0 && vs2 == 0 && width_ok;
    wire vi = form == 3;
    wire mul = form == 2 || form == 6;
    wire cmp = !mul && fn[5:3] == 3;
    reg supported;
    always @* begin
        case (fn)
            6'h00,6'h09,6'h0a,6'h0b,6'h18,6'h19,6'h1c,6'h1d,
            6'h25,6'h28,6'h29: supported = 1;
            6'h02,6'h04,6'h05,6'h06,6'h07,6'h1a,6'h1b: supported = !vi;
            6'h03,6'h1e,6'h1f: supported = form != 0;
            6'h17: supported = !vm || vs2 == 0;
            default: supported = 0;
        endcase
    end
    wire alu_ok = op == 7'h57 && (mul ? (fn == 6'h25 || fn == 6'h2d) :
                  ((form == 0 || vi || form == 4) && supported));
    assign legal = enabled && (cfg ? (!inst[31] || ivli || inst[31:25] == 7'h40) :
                   !vill && (mem_ok || alu_ok) && (vm || vd != 0 || store || (alu_ok && cmp)));
    assign done = state == DONE;
    assign waiting = state == WAIT_RESP;
    assign index = pos;

    function [31:0] element;
        input [127:0] data;
        input [3:0] n;
        input [1:0] width;
        begin
            case (width)
                0: element = {24'b0,data[n*8+:8]};
                1: element = {16'b0,data[n[2:0]*16+:16]};
                default: element = data[n[1:0]*32+:32];
            endcase
        end
    endfunction
    function [31:0] extend_signed;
        input [31:0] value;
        input [1:0] width;
        begin
            case (width)
                0: extend_signed = {{24{value[7]}},value[7:0]};
                1: extend_signed = {{16{value[15]}},value[15:0]};
                default: extend_signed = value;
            endcase
        end
    endfunction
    wire [15:0] mask = vr[0][15:0];
    wire [127:0] a = vr[vs2], b = vr[vs1], old = vr[vd];
    wire [31:0] scalar = vi ? {{27{vs1[4]}},vs1} : rs1;
    wire [31:0] width_mask = sew == 0 ? 255 : sew == 1 ? 65535 : 32'hffffffff;
    wire [31:0] lane_data [0:3];
    genvar lane;
    generate for (lane=0;lane<4;lane=lane+1) begin : lanes
        wire [3:0] n = pos + lane[3:0];
        wire [31:0] x = element(a,n,sew);
        wire [31:0] y = form[2] || vi ? scalar & width_mask : element(b,n,sew);
        wire signed [31:0] sx = extend_signed(x,sew);
        wire signed [31:0] sy = extend_signed(y,sew);
        wire [4:0] sh = y[4:0] & (sew == 0 ? 5'd7 : sew == 1 ? 5'd15 : 5'd31);
        reg [31:0] z;
        always @* begin
            case (fn)
                6'h00: z = x + y;
                6'h02: z = x - y;
                6'h03: z = y - x;
                6'h04: z = x < y ? x : y;
                6'h05: z = sx < sy ? x : y;
                6'h06: z = x > y ? x : y;
                6'h07: z = sx > sy ? x : y;
                6'h09: z = x & y;
                6'h0a: z = x | y;
                6'h0b: z = x ^ y;
                6'h17: z = vm || mask[n] ? y : x;
                6'h18: z = {31'b0,x == y};
                6'h19: z = {31'b0,x != y};
                6'h1a: z = {31'b0,x < y};
                6'h1b: z = {31'b0,sx < sy};
                6'h1c: z = {31'b0,x <= y};
                6'h1d: z = {31'b0,sx <= sy};
                6'h1e: z = {31'b0,x > y};
                6'h1f: z = {31'b0,sx > sy};
                6'h28: z = x >> sh;
                6'h29: z = sx >>> sh;
                default: z = mul ? x*y + (fn == 6'h2d ? element(old,n,sew) : 0) : x << sh;
            endcase
        end
        assign lane_data[lane] = z;
    end endgenerate

    // The address and store payload remain stable until an element completes.
    assign size = {1'b0,sew};
    assign addr = rs1 + ({28'b0,pos} << sew);
    wire misaligned = (sew == 1 && addr[0]) || (sew == 2 && |addr[1:0]);
    assign wstrb = (sew == 0 ? 4'h1 : sew == 1 ? 4'h3 : 4'hf) << addr[1:0];
    assign wdata = element(old,pos,sew) << {addr[1:0],3'b0};
    wire [31:0] loaded = rdata >> {addr[1:0],3'b0};
    wire active = vm || mask[pos];
    assign req = state == RUN && mem && active && !misaligned;
    wire accepted = req && ready;
    wire returned = (accepted || waiting) && response;
    wire [4:0] next = {1'b0,pos} + (mem ? 5'd1 : 5'd4);

    // Accumulate before writeback so destination/source aliases are safe.
    reg [127:0] updated;
    integer i;
    reg [3:0] idx;
    reg [31:0] value;
    always @* begin
        updated = result;
        for (i=0;i<4;i=i+1) begin
            idx = pos + i[3:0];
            value = mem ? loaded : lane_data[i];
            if ({1'b0,pos}+i[4:0] < vl && (mem ? (i == 0 && active) :
                (vm || mask[idx] || fn == 6'h17))) begin
                if (!mem && cmp) updated[{3'b0,idx}] = value[0];
                else case (sew)
                    0: updated[idx*8+:8] = value[7:0];
                    1: updated[idx[2:0]*16+:16] = value[15:0];
                    default: updated[idx[1:0]*32+:32] = value;
                endcase
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            vl <= 0;
            vill <= 1;
            vtype_lo <= 0;
            pos <= 0;
            fault <= 0;
        end else if (finish) begin
            state <= IDLE;
            fault <= 0;
        end else case (state)
            IDLE: if (valid && legal) begin
                pos <= vstart;
                result <= old;
                if (cfg) begin
                    vill <= bad_type;
                    vtype_lo <= bad_type ? 0 : requested[7:0];
                    vl <= bad_type ? 0 : avl < {27'b0,max_vl} ? avl[4:0] : max_vl;
                    state <= DONE;
                end else state <= {1'b0,vstart} >= vl ? DONE : RUN;
            end
            RUN, WAIT_RESP: begin
                if (mem && active && (misaligned || (req && page_fault) || (returned && |error))) begin
                    fault <= misaligned ? (store ? 6 : 4) :
                             page_fault ? (store ? 15 : 13) : (store ? 7 : 5);
                    if (!store) vr[vd] <= result;
                    state <= DONE;
                end else if (!mem || !active || returned) begin
                    result <= updated;
                    if (next >= vl) begin
                        if (!store) vr[vd] <= updated;
                        state <= DONE;
                    end else begin
                        pos <= next[3:0];
                        state <= RUN;
                    end
                end else if (accepted) state <= WAIT_RESP;
            end
            default: state <= DONE;
        endcase
    end
endmodule
