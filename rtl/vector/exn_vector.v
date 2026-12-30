// Vector execution for RV32, VLEN=128, ELEN=32. The core holds EX inputs
// until done. A single-register arithmetic producer can outlive EX.
module exn_vector (
    input clk, rst, valid, finish, enabled,
    input [31:0] inst, rs1, rs2,
    input [6:0] vstart,
    input [1:0] vxrm,
    output reg saturated,
    output reg [7:0] vl,
    output [31:0] vtype,
    output reg [31:0] scalar_result,
    output legal, done, suppress_fault,
    output reg busy,
    input pack_ok,
    output reg [3:0] fault,
    output [6:0] index,
    output req, waiting, store,
    output [31:0] addr, wdata,
    output [3:0] wstrb,
    output [2:0] size,
    input ready, response, page_fault,
    input [1:0] error,
    input [31:0] rdata
);
    localparam IDLE=3'd0, RUN=3'd1, WAIT_RESP=3'd2, DONE=3'd3, DIV_WAIT=3'd4,
               PREP=3'd5, SCALE=3'd6;
    reg [2:0] state;
    reg [127:0] vr [0:31];
    reg [7:0] vtype_lo;
    reg vill;
    reg [6:0] cursor;
    wire [6:0] pos = cursor;
    wire [6:0] op = inst[6:0];
    wire [2:0] form = inst[14:12];
    wire [5:0] fn = inst[31:26];
    wire vm = inst[25];
    wire [4:0] vd = inst[11:7], vs1 = inst[19:15], vs2 = inst[24:20];
    wire opv = op == 7'h57;
    wire cfg = opv && form == 7;
    wire ivli = inst[31:30] == 3;
    wire [31:0] requested = !inst[31] ? {21'b0,inst[30:20]} :
                            ivli ? {22'b0,inst[29:20]} : rs2;
    function [7:0] capacity;
        input [2:0] lm;
        begin
            capacity = lm[2] ? 8'd16 >> (3'd0-lm) : 8'd16 << lm;
        end
    endfunction
    wire [7:0] max_vl = capacity(requested[2:0]) >> requested[5:3];
    wire bad_type = |requested[31:8] || requested[5:3] > 2 || max_vl < 4;
    wire [31:0] avl = ivli ? {27'b0,vs1} : vs1 != 0 ? rs1 :
                      vd != 0 ? 32'hffffffff : {24'b0,vl};
    wire [1:0] sew = vtype_lo[4:3];
    wire [7:0] bytes = capacity(vtype_lo[2:0]);
    wire [7:0] vlmax = bytes >> sew;
    assign vtype = {vill,23'b0,vtype_lo};
    assign done = state == DONE;
    assign waiting = state == WAIT_RESP;
    assign index = pos;

    // A register group uses max(1, EMUL) physical registers.
    function [3:0] span;
        input [1:0] width;
        input [7:0] count;
        reg [9:0] extent;
        begin
            extent = {2'b0,count} << width;
            case (extent)
                4,8,16: span=1;
                32: span=2;
                64: span=4;
                128: span=8;
                default: span=0;
            endcase
        end
    endfunction
    function aligned;
        input [4:0] base;
        input [3:0] count;
        begin
            aligned = count != 0 && (base & ({1'b0,count}-5'd1)) == 0;
        end
    endfunction
    function overlap;
        input [4:0] left, right;
        input [5:0] nl, nr;
        begin
            overlap = {1'b0,left} < {1'b0,right}+nr && {1'b0,right} < {1'b0,left}+nl;
        end
    endfunction
    function [4:0] reg_offset;
        input [6:2] n;
        input [1:0] width;
        begin
            case (width)
                0: reg_offset = {2'b0,n[6:4]};
                1: reg_offset = {1'b0,n[6:3]};
                default: reg_offset = n[6:2];
            endcase
        end
    endfunction

    wire mem = op == 7'h07 || op == 7'h27;
    assign store = op == 7'h27;
    wire [1:0] mop = inst[27:26];
    wire indexed = mem && mop[0];
    wire strided = mem && mop == 2;
    wire unit_stride = mem && mop == 0;
    wire mask_mem = unit_stride && vs2 == 11;
    wire whole_mem = unit_stride && vs2 == 8;
    wire fof = unit_stride && vs2 == 16 && !store;
    wire [3:0] fields = {1'b0,inst[31:29]}+1;
    wire [1:0] eew = form == 0 ? 0 : form == 5 ? 1 : 2;
    wire [1:0] data_width = indexed ? sew : eew;
    wire [3:0] data_regs = span(data_width,vlmax);
    wire [3:0] index_regs = span(eew,vlmax);
    wire [7:0] data_total = fields * data_regs;
    wire [7:0] index_bytes = vlmax << eew;
    wire index_overlap = overlap(vd,vs2,data_total[5:0],{2'b0,index_regs});
    wire index_ok = !indexed || (aligned(vs2,index_regs) &&
        (!index_overlap || (store ? sew == eew : fields == 1 && (sew == eew ||
         (sew < eew && vd == vs2) || (sew > eew && index_bytes >= 16 &&
          vd+{1'b0,data_regs} == vs2+{1'b0,index_regs})))));
    wire mem_ok = mem && !inst[28] && (form == 0 || form == 5 || form == 6) &&
        (whole_mem ? vm && (!store || form == 0) && (fields & (fields-1'b1)) == 0 && aligned(vd,fields) :
         mask_mem ? vm && form == 0 && fields == 1 :
         (!unit_stride || vs2 == 0 || fof) && (store || vm || vd != 0) &&
         aligned(vd,data_regs) && data_total <= 8 && {3'b0,vd}+data_total <= 32 && index_ok);
    wire vi = opv && (form == 3);
    wire mul = opv && (form == 2 || form == 6);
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
    wire iv = opv && (form == 0 || form == 4 || vi);
    wire vv = opv && (form == 0 || form == 2);
    wire widen = mul && fn >= 6'h30 && fn != 6'h39 && (fn != 6'h3e || form == 6);
    wire wide_src = widen && fn[5:2] == 4'hd;
    wire narrow = iv && fn[5:2] == 4'hb;
    wire scale = iv && fn[5:1] == 5'h15;
    wire frac_mul = iv && !vi && fn == 6'h27;
    wire ext = opv && (form == 2 && fn == 6'h12 &&
               ((vs1[4:1] == 3 && sew >= 1) || (vs1[4:1] == 2 && sew == 2)));
    wire wide_sum = opv && (form == 0 && (fn == 6'h30 || fn == 6'h31) && sew < 2);
    wire reduce = wide_sum || (opv && form == 2 && fn < 8);
    wire avg = mul && fn[5:2] == 2;
    wire sat_op = iv && fn[5:2] == 8 && !(vi && fn[1]);
    wire carry = iv && fn[5:2] == 4 && !(vi && fn[1]) && (!vm || fn[0]);
    wire imul = mul && (fn[5:3] == 4 || (fn[5:3] == 5 && fn[0]));
    wire divide = mul && fn[5:2] == 8;
    wire pop = opv && (form == 2 && fn == 16 && vs1[4:1] == 8);
    wire extract = opv && (form == 2 && fn == 16 && vm && vs1 == 0);
    wire insert = opv && (form == 6 && fn == 16 && vm && vs2 == 0);
    wire mask_logic = opv && (form == 2 && fn[5:3] == 3 && vm);
    wire unary = opv && (form == 2 && fn == 20);
    wire prefix = unary && (vs1 == 1 || vs1 == 2 || vs1 == 3);
    wire iota = unary && vs1 == 16;
    wire vid = unary && vs1 == 17 && vs2 == 0;
    wire compress = opv && (form == 2 && fn == 23 && vm);
    wire gather16 = opv && (form == 0 && fn == 14);
    wire gather = (iv && fn == 12) || gather16;
    wire slide = opv && ((form == 3 || form == 4 || form == 6) && fn[5:1] == 7);
    wire whole_move = vi && fn == 6'h27 && vm &&
                      (vs1 == 0 || vs1 == 1 || vs1 == 3 || vs1 == 7);
    wire [3:0] move_regs = vs1[3:0]+1;
    wire mask_dest = (alu_ok && cmp) || (carry && fn[0]) || mask_logic || prefix;
    wire mask_source = mask_logic || prefix || pop || iota;
    wire [1:0] src_width = narrow || wide_src ? sew+1'b1 :
                           ext ? (vs1[1] ? sew-1'b1 : 0) : sew;
    wire [1:0] dst_width = (widen || wide_sum) ? sew+1'b1 : sew;
    wire [1:0] rhs_width = gather16 ? 1 : sew;
    // Each operand can use a different width. Mask registers and scalar
    // reduction operands always occupy a single architectural register.
    wire [3:0] da = mask_dest || reduce || insert ? 1 : span(dst_width,vlmax);
    wire [3:0] sa = mask_source || extract ? 1 : span(src_width,vlmax);
    wire [3:0] sb = mask_logic || compress || reduce ? 1 : span(rhs_width,vlmax);
    wire alias_a = overlap(vd,vs2,{2'b0,da},{2'b0,sa});
    wire alias_b = overlap(vd,vs1,{2'b0,da},{2'b0,sb});
    wire [7:0] src_bytes = vlmax << src_width;
    wire wide_alias_ok = (!alias_a || wide_src || (src_bytes >= 16 &&
        vd+{1'b0,da} == vs2+{1'b0,sa})) && (!widen || !vv || !alias_b ||
        (bytes >= 16 && vd+{1'b0,da} == vs1+{1'b0,sb}));
    wire sources_overlap = overlap(vs1,vs2,{2'b0,sb},{2'b0,sa});
    wire groups_ok = aligned(vd,da) && (vid || insert || aligned(vs2,sa)) &&
        (!vv || ext || unary || aligned(vs1,sb)) &&
        (vm || vd != 0 || reduce || (mask_dest && !prefix)) &&
        (!(widen || narrow) || sew < 2) &&
        (!(widen || ext) || wide_alias_ok) &&
        (!narrow || !alias_a || vd == vs2) &&
        (!(narrow || wide_src || (gather16 && sew != 1)) || !vv || !sources_overlap) &&
        (!(slide && !fn[0]) || !alias_a) &&
        (!gather || (!alias_a && (!vv || !alias_b))) &&
        (!compress || (!alias_a && !alias_b)) &&
        (!(prefix || iota) || !alias_a) &&
        (!(reduce || prefix || iota || compress) || vstart == 0);
    wire other = widen || narrow || scale || frac_mul || ext || reduce || avg ||
        sat_op || carry || imul || mask_logic || prefix || iota || vid || compress ||
        gather || slide || insert;
`ifdef EXN_DP4A
    wire dot = op == 7'h0b && form == 0 && fn == 0 && sew == 2 && bytes <= 16;
`else
    wire dot = 1'b0;
`endif
    wire arithmetic_ok = opv && (whole_move ? aligned(vd,move_regs) && aligned(vs2,move_regs) :
        pop ? vstart == 0 : extract || ((alu_ok || other) && groups_ok));
    assign legal = enabled && (cfg ? (!inst[31] || ivli || inst[31:25] == 7'h40) :
        (whole_mem && mem_ok) || (!vill && (mem_ok || arithmetic_ok || (dot && (vm || vd != 0)))));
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
    reg [2:0] field;
    reg [7:0] count;
    reg [31:0] reduction;
    wire [127:0] mask = vr[0];
    wire [31:0] scalar = vi ? {{27{vs1[4]}},vs1} : rs1;
    wire [31:0] width_mask = sew == 0 ? 255 : sew == 1 ? 65535 : 32'hffffffff;
    wire [7:0] limit = mask_mem ? (vl+8'd7)>>3 :
        whole_mem ? ({fields,4'b0} >> eew) :
        whole_move ? ({move_regs,4'b0} >> sew) : vl;
    wire [1:0] dw = mem ? data_width : dst_width;
    wire [6:0] dst_pos = compress ? count[6:0] : reduce || insert ? 0 : pos;
    wire [4:0] field_offset = {2'b0,field} * {1'b0,data_regs};
    wire [4:0] dest = state == IDLE ? vd : vd + (mask_dest ? 0 : reg_offset(dst_pos[6:2],dw)) +
                      (mem && !whole_mem ? field_offset : 0);
    // The read cursor can lead the mask, destination and fault position.
    // Arithmetic streams never stall in RUN. Indexed memory advances the
    // read cursor only after all fields of the current element complete.
    wire stream = gather || slide || avg || scale || narrow || sat_op || frac_mul;
    reg [6:0] lookahead;
    wire [6:0] src_pos = stream || indexed ? lookahead : pos;
    wire [4:0] rhs_reg = state == IDLE ? vs1 : vs1 +
        (reduce || compress || mask_logic ? 0 : reg_offset(src_pos[6:2],rhs_width));
    wire [127:0] b = vr[rhs_reg], old = vr[dest];
    wire [31:0] y0 = form[2] || vi ? scalar & width_mask : element(b,src_pos[3:0],rhs_width);
    wire [31:0] offset = form == 6 ? 1 : vi ? {27'b0,vs1} : rs1;
    wire [31:0] gather_idx = vv ? y0 : vi ? {27'b0,vs1} : rs1;
    wire [31:0] position = {25'b0,pos};
    wire [31:0] indirect_idx = gather ? gather_idx :
                               fn[0] ? {25'b0,lookahead}+offset : {25'b0,lookahead}-offset;
    // Separate the index read from the data read. EX holds the instruction
    // and scalar operands stable through all microsteps, including DONE.
    reg [31:0] indirect_q;
    wire [31:0] read_idx = gather || slide ? indirect_q : {25'b0,src_pos};
    wire slide_fill = slide && form == 6 && (fn[0] ? {1'b0,pos}+8'd1 == vl : pos == 0);
    wire outside = read_idx >= {24'b0,vlmax} || (slide && fn[0] && read_idx < position);
    wire [1:0] aw = indexed ? eew : src_width;
    wire [4:0] lhs_reg = state == IDLE ? vs2 : vs2 + (mask_source || extract ? 0 : reg_offset(read_idx[6:2],aw));
    wire [127:0] a = vr[lhs_reg];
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
    wire fast = (alu_ok && bytes <= 16) || dot;
    // Only stores and reductions may follow a live producer. A reduction
    // needs its seed immediately and must not compete for the write port.
    wire store_chainable = store && unit_stride && vs2 == 0 && fields == 1 && eew == sew;
    wire blocked = busy && (p_cmp || (!vm && p_vd == 0) ||
                   !(store_chainable || (reduce && p_vd != vs1 && p_vd != vd)));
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

    wire [31:0] x0 = element(chain_reduce ? p_old : a,read_idx[3:0],aw);
    wire signed [31:0] xs = extend_signed(x0,src_width);
    wire signed [31:0] ys = extend_signed(y0,sew);
    wire [31:0] acc = element(old,dst_pos[3:0],dst_width);
    wire sign_x = widen && fn[3] ? (fn == 6'h3a || fn == 6'h3b || fn == 6'h3d || fn == 6'h3e) : fn[0];
    wire sign_y = widen && fn[3] ? (fn == 6'h3b || fn == 6'h3d || fn == 6'h3f) : fn[0];
    wire [31:0] wx = sign_x ? xs : x0;
    wire [31:0] wy = sign_y ? ys : y0;
    wire [31:0] wide_result = fn[1] ? wx - wy : wx + wy;

    // One shared multiplier for serialized integer and fractional operations.
    // Capture each element before multiplying. The final write overlaps DONE.
    wire mul_pipe = (imul && !divide) || (widen && fn[3]);
    wire swap_acc = !widen && (fn == 6'h29 || fn == 6'h2b);
    reg signed [32:0] mx, my;
    reg [31:0] addend;
    reg mul_valid;
    reg [4:0] mul_dest;
    reg [3:0] mul_pos;
    reg [127:0] mul_old;
    wire [63:0] product = mx * my;
    wire [31:0] product_hi = sew == 0 ? product[39:8] : sew == 1 ? product[47:16] : product[63:32];
    wire high_mul = !widen && fn[5:2] == 9 && fn != 6'h25;
    wire [31:0] mul_value = high_mul ? product_hi :
        !widen && fn[1] ? addend - product[31:0] : addend + product[31:0];
    wire [127:0] mul_updated = put(mul_old,mul_pos,dst_width,mul_value);
    // Fixed-point rounding uses the guard, sticky and retained low bits.
    wire [4:0] shift_mask = src_width == 0 ? 7 : src_width == 1 ? 15 : 31;
    wire [4:0] shift_distance = avg ? 1 : frac_mul ? shift_mask : y0[4:0] & shift_mask;
    reg [4:0] distance;
    wire signed [63:0] sat_x = fn[0] ? {{32{xs[31]}},xs} : {32'b0,x0};
    wire signed [63:0] sat_y = fn[0] ? {{32{ys[31]}},ys} : {32'b0,y0};
    wire signed [63:0] sum = fn[1] ? sat_x-sat_y : sat_x+sat_y;
    reg signed [63:0] scaled_input;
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
    wire saturate = ((narrow && fn[1]) || frac_mul) && (rounded > ceiling || rounded < floor_val);
    wire [31:0] fixed_result = !saturate ? rounded[31:0] :
                               rounded > ceiling ? ceiling[31:0] : floor_val[31:0];

    wire [31:0] seed = pos == 0 ? element(b,0,dst_width) : reduction;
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

    // Scalar-width integer operations. The high half is extracted at SEW,
    // including the mixed signed/unsigned vmulhsu case.
    wire [4:0] shift = y0[4:0] & (sew == 0 ? 5'd7 : sew == 1 ? 5'd15 : 5'd31);
    wire div_done;
    wire [31:0] quotient;
    wire active = vm || mask[pos];
    exn_div u_div (
        .clk(clk), .rst(rst), .flush(finish),
        .start(state == RUN && divide && active),
        .operand_a(fn[0] ? xs : x0), .operand_b(fn[0] ? ys : y0),
        .div_op({fn[1],!fn[0]}), .result(quotient), .done(div_done)
    );
    wire [32:0] carry_sum = (fn[1] ? {1'b0,x0}-{1'b0,y0} : {1'b0,x0}+{1'b0,y0}) +
                            (!vm && mask[pos] ? (fn[1] ? -33'd1 : 33'd1) : 0);
    wire carry_out = sew == 0 ? carry_sum[8] : sew == 1 ? carry_sum[16] : carry_sum[32];
    wire clipped = scaled_input > ceiling || scaled_input < floor_val;
    wire [31:0] sat_result = scaled_input > ceiling ? ceiling[31:0] :
                             scaled_input < floor_val ? floor_val[31:0] : scaled_input[31:0];
    reg [31:0] value;
    always @* begin
        if (reduce) value = active ? folded : seed;
        else if (whole_move) value = x0;
        else if (widen) value = wide_result;
        else if (ext) value = vs1[0] ? xs : x0;
        else if (narrow && !fn[1]) value = shifted[31:0];
        else if (avg || scale || narrow || frac_mul) value = fixed_result;
        else if (sat_op) value = sat_result;
        else if (carry) value = fn[0] ? {31'b0,carry_out} : carry_sum[31:0];
        else if (divide) value = quotient;
        else if (insert || slide_fill) value = rs1;
        else if (slide || gather) value = outside ? 0 : x0;
        else if (compress) value = x0;
        else if (vid) value = position;
        else if (iota) value = {24'b0,count};
        else if (prefix) value = {31'b0,count == 0 &&
            (vs1 == 3 || (vs1 == 2 ? a[pos] : !a[pos]))};
        else if (mask_logic) begin
            case (fn[2:0])
                0: value = {31'b0,a[pos] & ~b[pos]};
                1: value = {31'b0,a[pos] & b[pos]};
                2: value = {31'b0,a[pos] | b[pos]};
                3: value = {31'b0,a[pos] ^ b[pos]};
                4: value = {31'b0,a[pos] | ~b[pos]};
                5: value = {31'b0,~(a[pos] & b[pos])};
                6: value = {31'b0,~(a[pos] | b[pos])};
                default: value = {31'b0,~(a[pos] ^ b[pos])};
            endcase
        end else case (fn)
            0: value = x0+y0;
            2: value = x0-y0;
            3: value = y0-x0;
            4: value = x0 < y0 ? x0 : y0;
            5: value = xs < ys ? x0 : y0;
            6: value = x0 > y0 ? x0 : y0;
            7: value = xs > ys ? x0 : y0;
            9: value = x0 & y0;
            10: value = x0 | y0;
            11: value = x0 ^ y0;
            23: value = active ? y0 : x0;
            24: value = {31'b0,x0 == y0};
            25: value = {31'b0,x0 != y0};
            26: value = {31'b0,x0 < y0};
            27: value = {31'b0,xs < ys};
            28: value = {31'b0,x0 <= y0};
            29: value = {31'b0,xs <= ys};
            30: value = {31'b0,x0 > y0};
            31: value = {31'b0,xs > ys};
            37: value = x0 << shift;
            40: value = x0 >> shift;
            default: value = xs >>> shift;
        endcase
    end

    // Segment fields are accessed in ascending order. On a fault vstart
    // identifies the segment, so a restart may repeat its earlier fields.
    wire [31:0] field_bytes = {29'b0,field} << data_width;
    wire [31:0] stride = strided ? rs2 : {28'b0,fields} << data_width;
    // Register the base before translation. Reuse the indexed address for
    // every field and keep it stable for fault reporting and backpressure.
    reg [31:0] base_addr;
    wire [31:0] step = whole_mem ? 32'd1 << data_width : stride;
    assign addr = base_addr + field_bytes;
    wire misaligned = (data_width == 1 && addr[0]) || (data_width == 2 && |addr[1:0]);
    wire [7:0] group_size = 8'd4 >> data_width;
    wire [7:0] group_end = {1'b0,pos}+group_size;
    wire [1:0] word_index = data_width == 0 ? pos[3:2] : pos[2:1];
    wire full_group = data_width == 0 ? (pos[1:0] == 0 && (vm || &mask[pos[6:2]*4+:4])) :
                      data_width == 1 && !pos[0] && (vm || &mask[pos[6:1]*2+:2]);
    reg merged_q;
    wire merged = waiting ? merged_q : unit_stride && fields == 1 && vs2 == 0 &&
                  pack_ok && addr[1:0] == 0 && group_end <= limit && full_group;
    assign size = merged ? 3'd2 : {1'b0,data_width};
    assign wstrb = merged ? 4'hf :
                   (data_width == 0 ? 4'h1 : data_width == 1 ? 4'h3 : 4'hf) << addr[1:0];
    assign wdata = merged ? store_data[word_index*32+:32] :
                   element(store_data,pos[3:0],data_width) << {addr[1:0],3'b0};
    wire [31:0] loaded = rdata >> {addr[1:0],3'b0};
    wire prefix_ready = chain_store ? group_end <= {4'b0,p_pos} :
                        !chain_reduce || pos < {3'b0,p_pos};
    assign req = state == RUN && mem && active && !misaligned && prefix_ready;
    wire accepted = req && ready;
    wire returned = (accepted || waiting) && response;
    wire failed = mem && active && (misaligned || (req && page_fault) || (returned && |error));
    assign suppress_fault = state == RUN && fof && pos != 0 && req && page_fault;
    wire [7:0] next = mem && active && merged ? group_end : {1'b0,pos}+8'd1;
    wire more_fields = mem && active && !whole_mem && {1'b0,field}+4'd1 < fields;
    reg [127:0] p_updated;
    integer i;
    reg [3:0] idx;
    always @* begin
        p_updated = p_old;
        for (i=0;i<4;i=i+1) begin
            idx = p_pos + i[3:0];
            if ({4'b0,p_pos}+i[7:0] < vl && (p_vm || p_mask[idx] || p_fn == 6'h17)) begin
                if (p_cmp) p_updated[{3'b0,idx}] = lane_data[i][0];
                else p_updated = put(p_updated,idx,sew,lane_data[i]);
            end
        end
    end

    wire p_last = {4'b0,p_pos} + 8'd4 >= vl;
    always @(posedge clk) begin
        if (rst) busy <= 0;
        else if (busy) begin
            p_old <= p_updated;
            p_pos <= p_pos + 4'd4;
            busy <= !p_last;
        end else if (state == IDLE && valid && legal && fast && {1'b0,vstart} < vl) begin
            busy <= 1;
            p_pos <= vstart[3:0];
            p_vd <= vd;
            p_a <= a;
            p_b <= b;
            p_old <= old;
            p_fn <= fn;
            p_vm <= vm;
            p_mask <= mask[15:0];
            p_mul <= mul;
            p_cmp <= cmp;
            p_use_scalar <= form[2] || vi;
            p_scalar <= scalar;
`ifdef EXN_DP4A
            p_dot <= dot;
`endif
        end
    end

    // Ascending traversal is safe for legal same-register, low-half
    // narrowing and high-half widening overlaps. Preserve all inactive bits.
    wire write_lane = reduce ? next >= limit : compress ? b[pos] :
        slide && !fn[0] && !slide_fill && position < offset ? 0 :
        (active || carry || (iv && fn == 6'h17));
    reg [127:0] updated;
    always @* begin
        if (mem && merged) updated = put(old,{2'b0,word_index},2,rdata);
        else if (mask_dest) begin
            updated = old;
            updated[pos] = value[0];
        end else updated = put(old,dst_pos[3:0],dw,mem ? loaded : value);
    end
    wire advance = prefix_ready && !failed && (mem ? !active || returned :
                   !divide || !active || div_done);
    wire running = state == RUN || state == WAIT_RESP || state == DIV_WAIT;
    wire [2:0] first_step = stream || indexed ? PREP : RUN;
    wire next_index = indexed && (state == PREP || (running && advance && !more_fields));
    always @(posedge clk) begin
        if (state == IDLE) base_addr <= rs1 + {25'b0,vstart} * step;
        else if (next_index) base_addr <= rs1 + x0;
        else if (running && advance && !more_fields && !indexed)
            base_addr <= base_addr + (active && merged ? 32'd4 : step);

        // Prime one element in PREP, two for fractional multiplication.
        // Thereafter the pipeline consumes one element per cycle, including
        // masked lanes. Reads past the tail never reach a write enable.
        if (state == IDLE) lookahead <= vstart;
        else if (stream || next_index) lookahead <= lookahead + 1'b1;
        if (stream) begin
            indirect_q <= indirect_idx;
            distance <= shift_distance;
            scaled_input <= frac_mul ? product : avg || sat_op ? sum : sat_x;
        end

        if (rst || finish) mul_valid <= 0;
        else mul_valid <= state == RUN && mul_pipe && active;
        if ((state == RUN && mul_pipe) || frac_mul) begin
            mx <= swap_acc ? {1'b0,acc} :
                  frac_mul || (widen ? sign_x : fn[1]) ? {xs[31],xs} : {1'b0,x0};
            my <= frac_mul || (widen ? sign_y : fn[0]) ? {ys[31],ys} : {1'b0,y0};
            addend <= swap_acc ? x0 : fn[2] && (widen || fn[3]) ? acc : 0;
            mul_dest <= dest;
            mul_pos <= dst_pos[3:0];
            // A second element in the same register must preserve the
            // preceding result even before it reaches the register file.
            mul_old <= mul_valid && mul_dest == dest ? mul_updated : old;
        end
    end
    wire write_foreground = running && advance && !mul_pipe && (mem ? !store && active : !pop && write_lane);
    always @(posedge clk) begin
        if (busy && p_last) vr[p_vd] <= p_updated;
        else if (mul_valid) vr[mul_dest] <= mul_updated;
        else if (write_foreground) vr[dest] <= updated;
        if (accepted) merged_q <= merged;
        if (rst) begin
            state <= IDLE;
            vl <= 0;
            vill <= 1;
            vtype_lo <= 0;
            cursor <= 0;
            fault <= 0;
            saturated <= 0;
            field <= 0;
            count <= 0;
            scalar_result <= 0;
        end else if (finish) begin
            state <= IDLE;
            fault <= 0;
            saturated <= 0;
        end else case (state)
            IDLE: if (valid && legal && !blocked) begin
                cursor <= vstart;
                field <= 0;
                count <= 0;
                scalar_result <= extract ? extend_signed(element(a,0,sew),sew) :
                                 pop && vs1[0] ? 32'hffffffff : 0;
                if (cfg) begin
                    vill <= bad_type;
                    vtype_lo <= bad_type ? 0 : requested[7:0];
                    vl <= bad_type ? 0 : avl < {24'b0,max_vl} ? avl[7:0] : max_vl;
                    state <= DONE;
                end else state <= fast || extract || (insert && vstart != 0) ||
                                  {1'b0,vstart} >= limit ? DONE : first_step;
            end
            PREP: state <= frac_mul ? SCALE : RUN;
            SCALE: state <= RUN;
            RUN, WAIT_RESP, DIV_WAIT: begin
                if (failed) begin
                    if (fof && pos != 0) vl <= {1'b0,pos};
                    else fault <= misaligned ? (store ? 6 : 4) :
                             page_fault ? (store ? 15 : 13) : (store ? 7 : 5);
                    state <= DONE;
                end else if (advance) begin
                    if (reduce) reduction <= value;
                    if (active && (saturate || (sat_op && clipped))) saturated <= 1;
                    if ((compress && b[pos]) || ((prefix || iota || pop) && active && a[pos]))
                        count <= count + 1'b1;
                    if (pop && active && a[pos]) begin
                        if (!vs1[0]) scalar_result <= scalar_result + 1;
                        else if (count == 0) scalar_result <= position;
                    end
                    if (more_fields) begin
                        field <= field + 1'b1;
                        state <= RUN;
                    end else if (next >= limit || insert) state <= DONE;
                    else begin
                        field <= 0;
                        cursor <= next[6:0];
                        state <= RUN;
                    end
                end else if (accepted) state <= WAIT_RESP;
                else if (divide) state <= DIV_WAIT;
            end
            default: state <= DONE;
        endcase
    end
endmodule
