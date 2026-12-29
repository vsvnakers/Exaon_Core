// Experimental RVV integer subset. EX owns inst/rs1/rs2 until release.
// Four arithmetic elements per cycle, one outstanding scalar LSU transfer.
// LMUL=1 or fractional, EEW=SEW for memory. Inactive mask and tail elements are preserved.
module exn_vector (
    input clk, rst, valid, finish, enabled,
    input [31:0] inst, rs1, rs2,
    input [3:0] vstart,
    input [1:0] vxrm,
    output reg saturated,
    output reg [4:0] vl,
    output [31:0] vtype,
    output legal, done,
    output reg busy,
    input pack_ok,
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
    localparam IDLE=3'd0, RUN=3'd1, WAIT_RESP=3'd2, DONE=3'd3, WRITE_HI=3'd4;
    reg [2:0] state;
    reg [127:0] vr [0:31];
    reg [127:0] result, high;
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
    // ELEN=32 permits mf2 for e8/e16 and mf4 for e8.
    wire [2:0] frac = 3'd0 - requested[2:0];
    wire bad_type = |requested[31:8] || requested[5:3] > 2 ||
                    frac > 2 || (frac + requested[5:3]) > 2;
    wire [4:0] max_vl = 5'd16 >> (requested[5:3] + frac);
    wire pair = vtype_lo[2:0] == 0;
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
    // Mixed-width instructions use a single element pipeline. A 2-register
    // group always starts on an even register. Widening may alias only the
    // high half and narrowing only the low half (RVV overlap rules).
    wire opv = op == 7'h57;
    wire integer_form = form == 0 || vi || form == 4;
    wire widen = opv && mul && (fn == 6'h38 || fn == 6'h3a || fn == 6'h3b ||
                 fn == 6'h3c || fn == 6'h3d || (fn == 6'h3e && form == 6) || fn == 6'h3f);
    wire narrow = opv && integer_form && (fn == 6'h2e || fn == 6'h2f);
    wire scale = opv && integer_form && (fn == 6'h2a || fn == 6'h2b);
    wire frac_mul = opv && (form == 0 || form == 4) && fn == 6'h27;
    wire ext = opv && form == 2 && fn == 6'h12 &&
               ((vs1[4:1] == 3 && sew >= 1) || (vs1[4:1] == 2 && sew == 2));
    wire wide_sum = opv && form == 0 && (fn == 6'h30 || fn == 6'h31) && sew < 2;
    wire reduce = wide_sum || (opv && form == 2 && fn < 8);
    wire special = widen || narrow || scale || frac_mul || ext || reduce;
    wire wide_ok = widen && sew < 2 && (!pair || !vd[0]) &&
                   vd != vs2 && (form == 6 || vd != vs1);
    wire narrow_ok = narrow && sew < 2 &&
                     (!pair || (!vs2[0] && vd != (vs2 | 5'd1))) &&
                     (form != 0 || (vs1 != vs2 && (!pair || vs1 != (vs2 | 5'd1))));
    wire special_ok = wide_ok || narrow_ok || scale || frac_mul ||
                      (ext && vd != vs2) || (reduce && vstart == 0);
`ifdef EXN_DP4A
    // CUSTOM-0: signed dot of four byte pairs added to each e32 destination.
    wire dot = op == 7'h0b && form == 0 && fn == 0 && sew == 2;
`else
    wire dot = 1'b0;
`endif
    assign legal = enabled && (cfg ? (!inst[31] || ivli || inst[31:25] == 7'h40) :
                   !vill && (mem_ok || alu_ok || special_ok || dot) &&
                   (vm || vd != 0 || store || reduce || (alu_ok && cmp)));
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
    // One non-trapping producer. Snapshot both operands, accumulator and
    // predicate so younger scalar instructions can reuse EX immediately.
    reg [127:0] p_a, p_b, p_old;
    reg [31:0] p_scalar;
    reg [15:0] p_mask;
    reg [5:0] p_fn;
    reg [4:0] p_vd;
    reg [3:0] p_pos;
    reg p_vm, p_use_scalar, p_mul, p_cmp;
`ifdef EXN_DP4A
    reg p_dot;
`endif
    wire fast = alu_ok || dot;
    // Only stores and reductions may follow a live producer. A reduction
    // needs its seed immediately and must not compete for the write port.
    wire blocked = busy && (p_cmp || (!vm && p_vd == 0) ||
                   !(store || (reduce && p_vd != vs1 && p_vd != vd)));
    wire chain_reduce = busy && reduce && p_vd == vs2;
    wire chain_store = busy && store && p_vd == vd;
    wire [127:0] store_data = chain_store ? p_old : old;
    wire [31:0] lane_data [0:3];
    genvar lane;
`ifdef EXN_DP4A
    genvar j;
`endif
    generate for (lane=0;lane<4;lane=lane+1) begin : lanes
        wire [3:0] n = p_pos + lane[3:0];
        wire [31:0] x = element(p_a,n,sew);
        wire [31:0] y = p_use_scalar ? p_scalar & width_mask : element(p_b,n,sew);
        wire signed [31:0] sx = extend_signed(x,sew);
        wire signed [31:0] sy = extend_signed(y,sew);
        wire [4:0] sh = y[4:0] & (sew == 0 ? 5'd7 : sew == 1 ? 5'd15 : 5'd31);
        reg [31:0] z;
        always @* begin
            case (p_fn)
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
                6'h17: z = p_vm || p_mask[n] ? y : x;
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
                default: z = p_mul ? x*y + (p_fn == 6'h2d ? element(p_old,n,sew) : 0) : x << sh;
            endcase
        end
`ifdef EXN_DP4A
        wire signed [15:0] product [0:3];
        for (j=0;j<4;j=j+1) begin : bytes
            assign product[j] = $signed(x[j*8+:8]) * $signed(y[j*8+:8]);
        end
        wire [31:0] dot_value = element(p_old,n,sew) +
            {{16{product[0][15]}},product[0]} + {{16{product[1][15]}},product[1]} +
            {{16{product[2][15]}},product[2]} + {{16{product[3][15]}},product[3]};
        assign lane_data[lane] = p_dot ? dot_value : z;
`else
        assign lane_data[lane] = z;
`endif
    end endgenerate

    function [127:0] put;
        input [127:0] data;
        input [3:0] n;
        input [1:0] width;
        input [31:0] value_in;
        begin
            put = data;
            case (width)
                0: put[n*8+:8] = value_in[7:0];
                1: put[n[2:0]*16+:16] = value_in[15:0];
                default: put[n[1:0]*32+:32] = value_in;
            endcase
        end
    endfunction

    wire upper = sew == 0 ? pos[3] : pos[2];
    wire [127:0] extra = vr[{narrow ? vs2[4:1] : vd[4:1],1'b1}];
    wire [1:0] src_width = narrow ? sew+1'b1 : ext ? (vs1[1] ? sew-1'b1 : 0) : sew;
    wire [1:0] dst_width = (widen || wide_sum) ? sew+1'b1 : sew;
    wire [31:0] x0 = element(narrow && upper ? extra : chain_reduce ? p_old : a,pos,src_width);
    wire [31:0] y0 = form[2] || vi ? scalar & width_mask : element(b,pos,sew);
    wire signed [31:0] xs = extend_signed(x0,src_width);
    wire signed [31:0] ys = extend_signed(y0,sew);
    wire [31:0] acc = element(upper ? high : result,pos,dst_width);
    // vwmulsu signs vs2. vwmaccsu signs vs1/rs1, vwmaccus signs vs2.
    wire sign_x = fn == 6'h3a || fn == 6'h3b || fn == 6'h3d || fn == 6'h3e;
    wire sign_y = fn == 6'h3b || fn == 6'h3d || fn == 6'h3f;
    wire [31:0] wx = sign_x ? xs : x0;
    wire [31:0] wy = sign_y ? ys : y0;
    wire [31:0] wide_result = wx * wy + (fn[2] ? acc : 0);

    // Fixed-point rounding uses the guard, sticky and retained low bits.
    wire [4:0] shift_mask = src_width == 0 ? 7 : src_width == 1 ? 15 : 31;
    wire [4:0] distance = frac_mul ? shift_mask : y0[4:0] & shift_mask;
    wire signed [63:0] frac_product = xs * ys;
    wire signed [63:0] scaled_input = frac_mul ? frac_product :
        fn[0] ? {{32{xs[31]}},xs} : {32'b0,x0};
    wire signed [63:0] shifted = scaled_input >>> distance;
    wire [31:0] discarded = scaled_input[31:0] & ((32'd1 << distance)-1);
    wire [31:0] guard_bit = (32'd1 << distance) >> 1;
    wire guard_set = |(discarded & guard_bit);
    wire sticky = |(discarded & ~guard_bit);
    wire increment = vxrm == 0 ? guard_set :
                     vxrm == 1 ? guard_set && (sticky || shifted[0]) :
                     vxrm == 3 && !shifted[0] && |discarded;
    wire signed [63:0] rounded = shifted + $signed({63'b0,increment});
    wire signed [63:0] ceiling = $signed({32'b0,width_mask}) >>> fn[0];
    wire signed [63:0] floor_val = fn[0] ? ~ceiling : 64'sd0;
    wire saturate = (narrow || frac_mul) && (rounded > ceiling || rounded < floor_val);
    wire [31:0] fixed_result = !saturate ? rounded[31:0] :
                               rounded > ceiling ? ceiling[31:0] : floor_val[31:0];

    wire [31:0] seed = element(pos == 0 ? b : result,0,dst_width);
    wire signed [31:0] signed_seed = extend_signed(seed,sew);
    reg [31:0] folded;
    always @* begin
        case (fn)
            1: folded = seed & x0;
            2: folded = seed | x0;
            3: folded = seed ^ x0;
            4: folded = seed < x0 ? seed : x0;
            5: folded = signed_seed < xs ? seed : x0;
            6: folded = seed > x0 ? seed : x0;
            7: folded = signed_seed > xs ? seed : x0;
            default: folded = seed + (wide_sum && fn[0] ? xs : x0);
        endcase
    end
    wire [31:0] special_value = widen ? wide_result :
        ext ? (vs1[0] ? xs : x0) : fixed_result;

    // Merge only fully active, naturally aligned RAM words. Keep the
    // accepted width across translation changes while waiting for data.
    assign addr = rs1 + ({28'b0,pos} << sew);
    wire misaligned = (sew == 1 && addr[0]) || (sew == 2 && |addr[1:0]);
    wire [4:0] group_size = 5'd4 >> sew;
    wire [4:0] group_end = {1'b0,pos} + group_size;
    wire [1:0] word_index = sew == 0 ? pos[3:2] : pos[2:1];
    wire full_group = sew == 0 ? (pos[1:0] == 0 && (vm || &mask[pos[3:2]*4+:4])) :
                      sew == 1 && !pos[0] && (vm || &mask[pos[3:1]*2+:2]);
    reg merged_q;
    wire merged = waiting ? merged_q :
                  pack_ok && addr[1:0] == 0 && group_end <= vl && full_group;
    assign size = merged ? 3'd2 : {1'b0,sew};
    assign wstrb = merged ? 4'hf :
                   (sew == 0 ? 4'h1 : sew == 1 ? 4'h3 : 4'hf) << addr[1:0];
    assign wdata = merged ? store_data[word_index*32+:32] :
                   element(store_data,pos,sew) << {addr[1:0],3'b0};
    wire [31:0] loaded = rdata >> {addr[1:0],3'b0};
    wire active = vm || mask[pos];
    wire prefix_ready = chain_store ? group_end <= {1'b0,p_pos} :
                        !chain_reduce || pos < p_pos;
    assign req = state == RUN && mem && active && !misaligned && prefix_ready;
    wire accepted = req && ready;
    wire returned = (accepted || waiting) && response;
    wire [4:0] next = mem && active && merged ? group_end : {1'b0,pos} + 5'd1;

    reg [127:0] p_updated;
    integer i;
    reg [3:0] idx;
    always @* begin
        p_updated = p_old;
        for (i=0;i<4;i=i+1) begin
            idx = p_pos + i[3:0];
            if ({1'b0,p_pos}+i[4:0] < vl && (p_vm || p_mask[idx] || p_fn == 6'h17)) begin
                if (p_cmp) p_updated[{3'b0,idx}] = lane_data[i][0];
                else p_updated = put(p_updated,idx,sew,lane_data[i]);
            end
        end
    end

    wire p_last = {1'b0,p_pos} + 5'd4 >= vl;
    always @(posedge clk) begin
        if (rst) busy <= 0;
        else if (busy) begin
            p_old <= p_updated;
            p_pos <= p_pos + 4'd4;
            busy <= !p_last;
        end else if (state == IDLE && valid && legal && fast && {1'b0,vstart} < vl) begin
            busy <= 1;
            p_pos <= vstart;
            p_vd <= vd;
            p_a <= a;
            p_b <= b;
            p_old <= old;
            p_fn <= fn;
            p_vm <= vm;
            p_mask <= mask;
            p_mul <= mul;
            p_cmp <= cmp;
            p_use_scalar <= form[2] || vi;
            p_scalar <= scalar;
`ifdef EXN_DP4A
            p_dot <= dot;
`endif
        end
    end

    reg [127:0] updated, updated_high;
    always @* begin
        updated = result;
        updated_high = high;
        if (mem && active)
            updated = merged ? put(result,{2'b0,word_index},2,rdata) : put(result,pos,sew,loaded);
        if (special) begin
            updated = result;
            if (reduce) updated = put(result,0,dst_width,active ? folded : seed);
            else if (active) begin
                if (widen && upper) updated_high = put(high,pos,dst_width,special_value);
                else updated = put(result,pos,dst_width,special_value);
            end
        end
    end

    always @(posedge clk) begin
        if (busy && p_last) vr[p_vd] <= p_updated;
        if (accepted) merged_q <= merged;
        if (rst) begin
            state <= IDLE;
            vl <= 0;
            vill <= 1;
            vtype_lo <= 0;
            pos <= 0;
            fault <= 0;
            saturated <= 0;
        end else if (finish) begin
            state <= IDLE;
            fault <= 0;
            saturated <= 0;
        end else case (state)
            IDLE: if (valid && legal && !blocked) begin
                pos <= vstart;
                result <= old;
                high <= extra;
                if (cfg) begin
                    vill <= bad_type;
                    vtype_lo <= bad_type ? 0 : requested[7:0];
                    vl <= bad_type ? 0 : avl < {27'b0,max_vl} ? avl[4:0] : max_vl;
                    state <= DONE;
                end else state <= fast || {1'b0,vstart} >= vl ? DONE : RUN;
            end
            RUN, WAIT_RESP: begin
                if (mem && active && (misaligned || (req && page_fault) || (returned && |error))) begin
                    fault <= misaligned ? (store ? 6 : 4) :
                             page_fault ? (store ? 15 : 13) : (store ? 7 : 5);
                    if (!store) vr[vd] <= result;
                    state <= DONE;
                end else if (prefix_ready && (!mem || !active || returned)) begin
                    result <= updated;
                    high <= updated_high;
                    if (active && saturate) saturated <= 1;
                    if (next >= vl) begin
                        if (!store) vr[vd] <= updated;
                        state <= widen && pair ? WRITE_HI : DONE;
                    end else begin
                        pos <= next[3:0];
                        state <= RUN;
                    end
                end else if (accepted) state <= WAIT_RESP;
            end
            WRITE_HI: begin
                vr[vd | 5'd1] <= high;
                state <= DONE;
            end
            default: state <= DONE;
        endcase
    end
endmodule
