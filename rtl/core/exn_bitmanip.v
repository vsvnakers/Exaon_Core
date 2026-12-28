// RV32 Zba + Zbb. The same decode is used for ID legality and EX execution.
// ID ties a/b to zero so only the valid bit is synthesized there.
module exn_bitmanip (
    input [6:0] opcode,
    input [11:0] upper,
    input [2:0] funct3,
    input [31:0] a, b,
    output reg valid,
    output reg [31:0] result
);
    // Use a single right-rotate network for both directions.
    wire [4:0] amount = opcode == 7'h13 ? upper[4:0] :
                        funct3 == 1 ? -b[4:0] : b[4:0];
    wire [4:0] opposite = -amount;    wire [31:0] rotate = (a >> amount) | (a << opposite);
    wire [31:0] reverse, or_bytes;
    genvar j;
    generate
        for (j=0; j<32; j=j+1) begin : reverse_bits
            assign reverse[j] = a[31-j];
        end
        for (j=0; j<4; j=j+1) begin : or_combine
            assign or_bytes[8*j+:8] = {8{|a[8*j+:8]}};
        end
    endgenerate

    function automatic [5:0] leading_zeros(input [31:0] x);
        reg [15:0] half;
        reg [7:0] octet;
        reg [3:0] nibble;
        reg [1:0] pair;
        begin
            half = |x[31:16] ? x[31:16] : x[15:0];
            octet = |half[15:8] ? half[15:8] : half[7:0];
            nibble = |octet[7:4] ? octet[7:4] : octet[3:0];
            pair = |nibble[3:2] ? nibble[3:2] : nibble[1:0];
            leading_zeros = (pair == 2'b00) ? 6'd32 : {1'b0, ~|x[31:16], ~|half[15:8],
                                          ~|octet[7:4], ~|nibble[3:2], !pair[1]};
        end
    endfunction
    wire [5:0] zeros = leading_zeros(upper[0] ? reverse : a);

    // Balanced population count.
    wire [1:0] p2 [0:15];
    wire [2:0] p4 [0:7];
    wire [3:0] p8 [0:3];
    wire [4:0] p16 [0:1];
    generate
        for (j=0; j<16; j=j+1) begin : count2
            assign p2[j] = a[2*j] + a[2*j+1];
        end
        for (j=0; j<8; j=j+1) begin : count4
            assign p4[j] = p2[2*j] + p2[2*j+1];
        end
        for (j=0; j<4; j=j+1) begin : count8
            assign p8[j] = p4[2*j] + p4[2*j+1];
        end
        for (j=0; j<2; j=j+1) begin : count16
            assign p16[j] = p8[2*j] + p8[2*j+1];
        end
    endgenerate
    wire [5:0] population = p16[0] + p16[1];

    always @(*) begin
        valid = 1'b1;
        result = 0;
        if (opcode == 7'h33) begin
            case ({upper[11:5],funct3})
                {7'h10,3'd2}: result = (a << 1) + b;
                {7'h10,3'd4}: result = (a << 2) + b;
                {7'h10,3'd6}: result = (a << 3) + b;
                {7'h20,3'd7}: result = a & ~b;
                {7'h20,3'd6}: result = a | ~b;
                {7'h20,3'd4}: result = ~(a ^ b);
                {7'h05,3'd4}: result = $signed(a) < $signed(b) ? a : b;
                {7'h05,3'd5}: result = a < b ? a : b;
                {7'h05,3'd6}: result = $signed(a) > $signed(b) ? a : b;
                {7'h05,3'd7}: result = a > b ? a : b;
                {7'h30,3'd1}, {7'h30,3'd5}: result = rotate;
                {7'h04,3'd4}: begin
                    valid = upper[4:0] == 0;
                    result = {16'b0, a[15:0]};
                end
                default: valid = 0;
            endcase
        end else if (opcode == 7'h13 && funct3 == 1) begin
            case (upper)
                12'h600, 12'h601: result = {26'b0, zeros};
                12'h602: result = {26'b0, population};
                12'h604: result = {{24{a[7]}},a[7:0]};
                12'h605: result = {{16{a[15]}},a[15:0]};
                default: valid = 0;
            endcase
        end else if (opcode == 7'h13 && funct3 == 5) begin
            if (upper[11:5] == 7'h30) result = rotate;
            else if (upper == 12'h287) result = or_bytes;
            else if (upper == 12'h698) result = {a[7:0],a[15:8],a[23:16],a[31:24]};
            else valid = 0;
        end else valid = 0;
    end
endmodule
