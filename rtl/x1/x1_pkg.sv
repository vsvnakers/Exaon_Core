// Shared X1 payloads. A fetch group ends at the first control transfer.
package x1_pkg;
    typedef logic [63:0] word_t;
    typedef logic [31:0] ins_t;
    typedef struct packed {
        word_t pc;
        ins_t ins;
        logic compressed;
        logic [3:0] fault;
    } decode_t;
    typedef struct packed {
        word_t target;
        logic [31:0] history;
        logic [5:0] ras;
        logic taken;
    } prediction_t;
    function automatic logic control(input ins_t i);
        return i[6:0]==7'h63 || i[6:0]==7'h67 || i[6:0]==7'h6f;
    endfunction
    // Floating-point results are renamed to their ROB slots. The commit
    // bus has one candidate per retirement lane (at most eight).
    typedef struct packed {
        logic valid;
        logic [7:0] tag;
        ins_t ins;
        word_t a,b,c;
    } fp_request_t;
    typedef struct packed {
        logic [7:0] valid;
        logic [7:0][4:0] dest;
        logic [7:0][63:0] data;
    } fp_commit_t;
    function automatic logic fp_math(input ins_t i);
`ifdef X1_FP_OOO
        case(i[6:0])
            7'h43,7'h47,7'h4b,7'h4f: return 1;
            7'h53: return i[31:27]<=2;
            default: return 0;
        endcase
`else
        return 0;
`endif
    endfunction
    function automatic logic fp_memory(input ins_t i);
`ifdef X1_FP_OOO
`ifndef EXN_X1_SYSTEM
        return (i[6:0]==7'h07 || i[6:0]==7'h27) && (i[14:12]==2 || i[14:12]==3);
`else
        return 0;
`endif
`else
        return 0;
`endif
    endfunction
    function automatic logic pipe_load(input ins_t i);
`ifdef EXN_X1_SYSTEM
        return 0;
`else
        return i[6:0]==7'h03 || (fp_memory(i) && !i[5]);
`endif
    endfunction
    function automatic logic pipe_store(input ins_t i);
`ifdef EXN_X1_SYSTEM
        return 0;
`else
        return i[6:0]==7'h23 || (fp_memory(i) && i[5]);
`endif
    endfunction
    function automatic logic special(input ins_t i);
        if(fp_math(i) || fp_memory(i)) return 0;
        case(i[6:0])
`ifdef EXN_X1_SYSTEM
            7'h03,7'h23: return 1;
`endif
            7'h2f,7'h07,7'h27,7'h43,7'h47,7'h4b,7'h4f,7'h53: return 1;
            default: return 0;
        endcase
    endfunction
    function automatic logic fp_to_int(input ins_t i);
        return i[6:0]==7'h53 && (i[31:27]==20 || i[31:27]==24 || i[31:27]==28);
    endfunction
    function automatic logic serial(input ins_t i);
        return i[6:0]==7'h73 || i[6:0]==7'h0f || special(i);
    endfunction
    function automatic logic muldiv(input ins_t i);
        return (i[6:0]==7'h33 || i[6:0]==7'h3b) && i[31:25]==1;
    endfunction
    function automatic logic [4:0] destination(input ins_t i);
        case(i[6:0])
        7'h03,7'h13,7'h1b,7'h17,7'h37,7'h33,7'h3b,7'h6f,7'h67,7'h73,7'h2f: return i[11:7];
        7'h53: return fp_to_int(i) ? i[11:7] : 0;
        default: return 0;
        endcase
    endfunction
    function automatic logic [4:0] first(input ins_t i);
        if(fp_math(i)) return 0;
        if(special(i) && i[6:0]!=7'h03 && i[6:0]!=7'h23 && i[6:0]!=7'h2f && i[6:0]!=7'h07 && i[6:0]!=7'h27 &&
           !(i[6:0]==7'h53 && (i[31:27]==26 || i[31:27]==30))) return 0;
        return (i[6:0]==7'h37 || i[6:0]==7'h17 || i[6:0]==7'h6f ||
                (i[6:0]==7'h73 && i[14])) ? 0 : i[19:15];
    endfunction
    function automatic logic [4:0] second(input ins_t i);
        case(i[6:0])
        7'h23,7'h33,7'h3b,7'h63,7'h2f: return i[24:20];
        default: return 0;
        endcase
    endfunction
    function automatic word_t nextpc(input decode_t u);
        return u.pc + (u.compressed ? 64'd2 : 64'd4);
    endfunction
    function automatic word_t sext32(input logic [31:0] x);
        return {{32{x[31]}},x};
    endfunction
    function automatic word_t extend(input word_t data, input logic [2:0] offset,funct);
        word_t x;
        x=data >> {offset,3'b0};
        case(funct[1:0])
        0: return {{56{!funct[2] && x[7]}},x[7:0]};
        1: return {{48{!funct[2] && x[15]}},x[15:0]};
        2: return {{32{!funct[2] && x[31]}},x[31:0]};
        default: return x;
        endcase
    endfunction
    function automatic logic [7:0] mask(input word_t addr, input logic [1:0] size);
        return (8'hff >> (8-(1<<size))) << addr[2:0];
    endfunction
endpackage
