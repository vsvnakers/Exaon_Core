// Sixteen entries cover IF through COMMIT, one per accepted fetch group.
// The tail may hold the next prediction while the instruction stream is
// stalled. EX consumes in order. Only retirement releases training metadata.
// The in-order pipeline also tracks the store-only spill slots on a delayed B.
module exn_ftq64(
    input clk,rst,clear,
    input [15:1] pc,
    input accept,
    output taken,
    output [20:1] target,
    output [20:0] ex_hint,
    input issue,trap,flush,mem_fault,store_push,store_done,store_error,retire,
    input control,conditional,direction,local_target,call,pop,
    input [20:1] destination,link
);
    reg [3:0] tail,resolve,head,mem_token;
    reg [3:0] store_token[0:3];
    reg [1:0] sb_front,sb_back;
    reg [20:0] prediction[0:15];
    reg [15:1] source[0:15];
    reg [15:0] histories[0:15];
    reg [2:0] choice[0:15];
    reg [24:0] outcome[0:15];
    reg [15:0] eligible;
    reg held;
    reg [15:0] history,mem_history,store_history[0:3];
    reg [20:1] ras[0:7];
    reg [2:0] top;
    reg [3:0] depth;
    wire raw_taken,alternate;
    wire [1:0] provider;
    wire [20:1] raw_target;
    wire [20:0] current=held ? prediction[tail] : {raw_taken,raw_target};
    assign {taken,target}=current;
    assign ex_hint=prediction[resolve];
    wire [3:0] resume=store_error ? store_token[sb_front] : mem_fault ? mem_token :
                      trap ? resolve : resolve+1'b1;
    reg train,trained_predicted;
    reg [15:1] trained_pc;
    reg [15:0] trained_history;
    reg [2:0] trained_choice;
    reg [24:0] trained;
    exn_btb64 predictor(.clk(clk),.rst(rst),.clear(clear),
        .index_pc(pc),.history(history),.ras_top(ras[top]),.ras_valid(depth!=0),
        .taken(raw_taken),.target(raw_target),.provider(provider),.alternate(alternate),
        .train(train),.control(trained[24]),.conditional(trained[23]),.is_return(trained[22]),
        .direction(trained[21]),.local_target(trained[20]),.destination(trained[19:0]),
        .source(trained_pc),.snapshot(trained_history),.used(trained_choice[2:1]),
        .predicted(trained_predicted),.other(trained_choice[0]));

    always @(posedge clk) begin
        if(rst) begin
            tail<=0; resolve<=0; head<=0; held<=0; sb_front<=0; sb_back<=0;
        end else begin
            if(!held) begin
                prediction[tail]<={raw_taken,raw_target};
                source[tail]<=pc;
                histories[tail]<=history;
                choice[tail]<={provider,alternate};
            end
            held<=!accept && !flush;
            if(accept) tail<=tail+1'b1;
            if(issue) begin
                outcome[resolve]<={control,conditional,pop,direction,local_target,destination};
                mem_token<=resolve;
                resolve<=resolve+1'b1;
            end
            if(store_push) begin
                store_token[sb_back]<=mem_token;
                sb_back<=sb_back+1'b1;
            end
            if(store_done) sb_front<=sb_front+1'b1;
            if(store_error) begin sb_front<=0; sb_back<=0; end
            if(flush) begin tail<=resume; resolve<=resume; end
            if(retire) head<=head+1'b1;
        end
        if(rst || clear) eligible<=0;
        else if(accept) eligible[tail]<=1;
        train<=!rst && !clear && retire && eligible[head] &&
               (outcome[head][24] || prediction[head][20]);
        trained_pc<=source[head]; trained_history<=histories[head];
        trained_choice<=choice[head]; trained_predicted<=prediction[head][20];
        trained<=outcome[head];
    end

    // Use resolved outcomes, so a wrong-path fetch cannot move the RAS.
    // A secondary branch may share a group with a faulting memory head.
    // Restore the corresponding pre-issue history on a late exception.
    always @(posedge clk) begin
        if(rst || clear) begin history<=0; top<=0; depth<=0; end
        else begin
            if(store_push) store_history[sb_back]<=mem_history;
            if(store_error) history<=store_history[sb_front];
            else if(mem_fault) history<=mem_history;
            else if(issue && !trap) begin
                mem_history<=history;
                if(conditional) history<={history[14:0],direction};
                if(call) begin
                    if(pop && depth!=0) ras[top]<=link;
                    else begin
                        ras[top+1'b1]<=link; top<=top+1'b1;
                        if(depth<8) depth<=depth+1'b1;
                    end
                end else if(pop && depth!=0) begin
                    top<=top-1'b1; depth<=depth-1'b1;
                end
            end
        end
    end
endmodule
