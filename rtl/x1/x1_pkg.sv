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
    function automatic logic serial(input ins_t i);
        return i[6:0]==7'h73 || i[6:0]==7'h0f;
    endfunction
    function automatic logic muldiv(input ins_t i);
        return (i[6:0]==7'h33 || i[6:0]==7'h3b) && i[31:25]==1;
    endfunction
    function automatic logic [4:0] destination(input ins_t i);
        case(i[6:0])
        7'h03,7'h13,7'h1b,7'h17,7'h37,7'h33,7'h3b,7'h6f,7'h67,7'h73: return i[11:7];
        default: return 0;
        endcase
    endfunction
    function automatic logic [4:0] first(input ins_t i);
        return (i[6:0]==7'h37 || i[6:0]==7'h17 || i[6:0]==7'h6f ||
                (i[6:0]==7'h73 && i[14])) ? 0 : i[19:15];
    endfunction
    function automatic logic [4:0] second(input ins_t i);
        case(i[6:0])
        7'h23,7'h33,7'h3b,7'h63: return i[24:20];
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
