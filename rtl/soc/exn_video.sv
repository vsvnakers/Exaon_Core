// Two 128x80 RGB332 surfaces. Each single-port surface has a single owner.
// The scan port emits four consecutive pixels per beat, low byte first.
module exn_surface(
    input logic clk, en, input logic [11:0] addr,
    input logic [3:0] mask, input logic [31:0] data,
    output logic [31:0] q
);
    logic [1:0] block_q;
    logic [31:0] value[0:2];
    always_ff @(posedge clk) if (en) block_q <= addr[11:10];
    assign q = value[block_q];
    for (genvar b=0;b<3;b++) begin : block_ram
        wire active = en && addr[11:10]==b;
`ifdef EXN_VIDEO_FAKERAM
        fakeram45_1024x32 mem(.clk, .ce_in(active), .we_in(|mask),
            .addr_in(addr[9:0]), .wd_in(data), .rd_out(value[b]),
            .w_mask_in({{8{mask[3]}},{8{mask[2]}},{8{mask[1]}},{8{mask[0]}}}));
`else
        logic [31:0] words[0:1023];
        always_ff @(posedge clk) if (active) begin
            if (mask==0) value[b] <= words[addr[9:0]];
            for (int i=0;i<4;i++) if (mask[i])
                words[addr[9:0]][8*i+:8] <= data[8*i+:8];
        end
`endif
    end
endmodule

module exn_video(
    input logic clk,rst_n,
    input logic valid, output logic ready,error,
    input logic [13:0] offset, input logic [31:0] data,input logic [3:0] strb,
    input logic [13:0] rd, output logic [31:0] rdata, output logic rd_error,
    input logic [2:0] keys, input logic [1:0] mode,
    output logic pixel_valid, input logic pixel_ready,
    output logic [31:0] pixels, output logic sof,eol,eof
);
    logic front,scanning,busy,sprite;
    logic [11:0] scan,position;
    logic [7:0] color,ink;
    logic [55:0] pattern,rows;
    logic [6:0] x0,x1,y,last_y;
    logic [4:0] col;
    // Back-buffer block transfers operate on aligned four-pixel groups.
    // The single port alternates source read, optional destination read, write.
    typedef enum logic [1:0] {DRAW,SOURCE,DESTINATION,STORE} phase_t;
    phase_t phase;
    logic [31:0] source,src_data;
    logic blend;
    logic [4:0] src_col,src_start;
    logic [6:0] src_y;
    wire [7:0] src_right={1'b0,source[6:0]}+{1'b0,data[22:16]};
    wire [7:0] src_bottom={1'b0,source[14:8]}+{1'b0,data[30:24]};
    logic [31:0] commands,work_cycles,scan_stalls,frames;
    wire step = scanning && (!pixel_valid || pixel_ready);
    wire flip = valid && ready && !error && offset==14'h3000;
    wire raw_write = valid && ready && !error && offset<14'h2800;
    wire [7:0] xmax = {1'b0,data[6:0]}+{1'b0,data[22:16]};
    wire [7:0] ymax = {1'b0,data[14:8]}+{1'b0,data[30:24]};
    always_comb begin
        ready = 1;
        error = |offset[1:0] || strb!=15;
        case (offset)
            14'h3000: ready = !busy && !scanning && !pixel_valid;
            14'h3010,14'h3018,14'h301c: ;
            14'h3030: if (|data[31:16] || data[7] || |data[1:0] || data[15:8]>=80) error=1;
            14'h3034: begin
                ready=!busy;
                if (data[7] || data[15] || data[23] || xmax>=128 || ymax>=80 ||
                    |data[1:0] || data[17:16]!=3 || src_right>=128 || src_bottom>=80 ||
                    !(xmax<source[7:0] || src_right<data[7:0] ||
                      ymax<source[15:8] || src_bottom<data[15:8])) error=1;
            end
            14'h3014: begin
                ready = !busy;
                if (data[7] || data[15] || data[23] || xmax>=128 || ymax>=80 ||
                    (data[31] && data[30:16]!=15'h0606)) error=1;
            end
            default: begin
                ready = !busy;
                if (offset>=14'h2800) error=1;
            end
        endcase
        rd_error=0;
        case (rd)
            14'h3000: rdata=frames;
            14'h3004: rdata={29'd0,keys};
            14'h3008: rdata={30'd0,mode};
            14'h300c: rdata={30'd0,scanning|pixel_valid,busy};
            14'h3020: rdata=commands;
            14'h3024: rdata=work_cycles;
            14'h3028: rdata=scan_stalls;
            default: begin rd_error=1; rdata=0; end
        endcase
    end

    // One aligned span per cycle, including unaligned edges. Sprite bit 6 is left.
    logic [3:0] lanes;
    for (genvar i=0;i<4;i++) begin : raster
        wire [6:0] x={col,i[1:0]};
        wire [2:0] distance_x=x[2:0]-x0[2:0];
        assign lanes[i]=x>=x0 && x<=x1 && (!sprite || rows[{3'b0,3'd6-distance_x}]);
    end
    logic [31:0] surface[0:1];
    wire [31:0] previous=surface[!front];
    logic [31:0] mixed;
    for (genvar j=0;j<4;j++) begin : mix
        // Fixed alpha 1/2, average each RGB332 channel, rounding down.
        wire [7:0] a=src_data[8*j+:8], b=previous[8*j+:8];
        wire [3:0] r={1'b0,a[7:5]}+{1'b0,b[7:5]};
        wire [3:0] g={1'b0,a[4:2]}+{1'b0,b[4:2]};
        wire [2:0] blue={1'b0,a[1:0]}+{1'b0,b[1:0]};
        assign mixed[8*j+:8]={r[3:1],g[3:1],blue[2:1]};
    end
    wire [11:0] dst = !busy ? offset[13:2] : phase==SOURCE ? {src_y,src_col} : {y,col};
    wire [3:0] mask = !busy ? {4{raw_write}} : phase==DRAW ? lanes : {4{phase==STORE}};
    wire [31:0] payload = !busy ? data : phase==DRAW ? {4{ink}} : blend ? mixed : previous;
    for (genvar b=0;b<2;b++) begin : buffers
        wire read_side=front==b;
        exn_surface ram(.clk,.en(read_side ? step : busy || raw_write),
            .addr(read_side ? scan : dst),.mask(read_side ? 4'b0 : mask),
            .data(payload),.q(surface[b]));
    end
    assign pixels=surface[front];
    assign sof=pixel_valid && position==0;
    assign eol=pixel_valid && position[4:0]==31;
    assign eof=pixel_valid && position==2559;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            front<=0; scanning<=0; pixel_valid<=0; scan<=0; position<=0;
            phase<=DRAW; source<=0; busy<=0; color<=0; pattern<=0; frames<=0;
            commands<=0; work_cycles<=0; scan_stalls<=0;
        end else begin
            if (pixel_valid && !pixel_ready) scan_stalls<=scan_stalls+1;
            if (pixel_ready) pixel_valid<=0;
            if (step) begin
                pixel_valid<=1; position<=scan; scan<=scan+1;
                if (scan==2559) scanning<=0;
            end
            if (flip) begin
                front<=!front; scanning<=1; scan<=0; frames<=frames+1;
            end
            if (valid && ready && !error) case (offset)
                14'h3010: color<=data[7:0];
                14'h3018: pattern[31:0]<=data;
                14'h301c: pattern[55:32]<=data[23:0];
                14'h3030: source<=data;
                14'h3014,14'h3034: begin
                    phase<=offset==14'h3034 ? SOURCE : DRAW;
                    blend<=data[31]; src_start<=source[6:2]; src_col<=source[6:2]; src_y<=source[14:8];
                    commands<=commands+1; busy<=1; ink<=color;
                    sprite<=data[31]; rows<=pattern;
                    x0<=data[6:0]; x1<=xmax[6:0]; col<=data[6:2];
                    y<=data[14:8]; last_y<=ymax[6:0];
                end
                default: ;
            endcase
            if (busy) begin
                work_cycles<=work_cycles+1;
                case (phase)
                    SOURCE: phase<=blend ? DESTINATION : STORE;
                    DESTINATION: begin src_data<=previous; phase<=STORE; end
                    default: begin
                        if (phase==STORE) phase<=SOURCE;
                        if (col==x1[6:2]) begin
                            col<=x0[6:2]; y<=y+1; rows<=rows>>8;
                            src_col<=src_start; src_y<=src_y+1;
                            if (y==last_y) busy<=0;
                        end else begin col<=col+1; src_col<=src_col+1; end
                    end
                endcase
            end
        end
    end
endmodule
