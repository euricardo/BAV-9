// =============================================================================
// bav9_parallel_scan.sv — BAV-9 V2.5.1 — Semântica B
// total      = soma dos 800 pesos = 2883600000000
// quadrantes = fluxo redundante: soma dos 80 quadrantes deve ser igual
// overflow   = carry além do bit ACC_W-1 em qualquer acumulador
// FSM        : IDLE -> RUN -> FINISHED | FAILED (restart após FINISHED/FAILED)
// Erros      : 4'h2 = overflow ; 4'h5 = dataset não pronto ;
//              4'h6 = falha de partição (Σ quadrantes != Σ pesos)
// RAM        : leitura síncrona, latência de 1 ciclo
// =============================================================================
`timescale 1ns/1ps
module bav9_parallel_scan #(
    parameter integer WEIGHT_COUNT   = 800,
    parameter integer QUADRANT_COUNT = 80,
    parameter integer ADDR_W         = 10,
    parameter integer DATA_W         = 64,
    parameter integer ACC_W          = 520
)(
    input  wire                 clk,
    input  wire                 rst,               // síncrono, ativo em nível alto
    input  wire                 start,             // ignorado enquanto busy = 1
    input  wire                 dataset_ready,

    output reg  [ADDR_W-1:0]    weight_rd_addr,
    output reg                  weight_rd_en,
    input  wire [DATA_W-1:0]    weight_rd_data,
    input  wire                 weight_rd_valid,

    output reg  [ADDR_W-1:0]    quadrant_rd_addr,
    output reg                  quadrant_rd_en,
    input  wire [DATA_W-1:0]    quadrant_rd_data,
    input  wire                 quadrant_rd_valid,

    output wire                 busy,
    output reg                  done,
    output reg                  error,
    output reg  [3:0]           error_code,
    output reg  [ACC_W-1:0]     total,
    output reg                  overflow
);

    localparam [1:0] S_IDLE     = 2'd0;
    localparam [1:0] S_RUN      = 2'd1;
    localparam [1:0] S_FINISHED = 2'd2;
    localparam [1:0] S_FAILED   = 2'd3;

    localparam [3:0] E_OVERFLOW           = 4'h2;
    localparam [3:0] E_DATA_NOT_READY     = 4'h5;
    localparam [3:0] E_PARTITION_MISMATCH = 4'h6;

    reg [1:0]       state;
    reg [ACC_W-1:0] weight_acc;
    reg [ACC_W-1:0] quadrant_acc;
    reg [15:0]      w_issued, w_received, q_issued, q_received;

    wire w_take = (state == S_RUN) && weight_rd_valid;
    wire q_take = (state == S_RUN) && quadrant_rd_valid;

    // Extensão de largura por atribuição (zero-extension quando ACC_W > DATA_W)
    reg [ACC_W-1:0] w_data_ext;
    reg [ACC_W-1:0] q_data_ext;
    always @* begin
        w_data_ext = weight_rd_data;
        q_data_ext = quadrant_rd_data;
    end

    // Somas com um bit extra para detectar carry (overflow)
    wire [ACC_W:0] w_add = {1'b0, weight_acc}
                         + (w_take ? {1'b0, w_data_ext} : {(ACC_W+1){1'b0}});
    wire [ACC_W:0] q_add = {1'b0, quadrant_acc}
                         + (q_take ? {1'b0, q_data_ext} : {(ACC_W+1){1'b0}});

    wire w_last = w_take && (w_received == WEIGHT_COUNT - 1);
    wire q_last = q_take && (q_received == QUADRANT_COUNT - 1);
    wire both_complete = (w_last || (w_received == WEIGHT_COUNT))
                      && (q_last || (q_received == QUADRANT_COUNT));
    wire overflow_now  = w_add[ACC_W] | q_add[ACC_W];
    wire mismatch_now  = both_complete
                      && (w_add[ACC_W-1:0] != q_add[ACC_W-1:0]);

    assign busy = (state == S_RUN);

    always @(posedge clk) begin
        if (rst) begin
            state            <= S_IDLE;
            weight_rd_addr   <= {ADDR_W{1'b0}};
            weight_rd_en     <= 1'b0;
            quadrant_rd_addr <= {ADDR_W{1'b0}};
            quadrant_rd_en   <= 1'b0;
            weight_acc       <= {ACC_W{1'b0}};
            quadrant_acc     <= {ACC_W{1'b0}};
            w_issued         <= 16'd0;
            w_received       <= 16'd0;
            q_issued         <= 16'd0;
            q_received       <= 16'd0;
            done             <= 1'b0;
            error            <= 1'b0;
            error_code       <= 4'h0;
            total            <= {ACC_W{1'b0}};
            overflow         <= 1'b0;
        end else begin
            case (state)
                S_IDLE, S_FINISHED, S_FAILED: begin
                    weight_rd_en   <= 1'b0;
                    quadrant_rd_en <= 1'b0;
                    if (start) begin
                        done       <= 1'b0;
                        error      <= 1'b0;
                        error_code <= 4'h0;
                        total      <= {ACC_W{1'b0}};
                        overflow   <= 1'b0;
                        if (!dataset_ready) begin
                            state      <= S_FAILED;
                            error      <= 1'b1;
                            error_code <= E_DATA_NOT_READY;
                        end else begin
                            weight_acc       <= {ACC_W{1'b0}};
                            quadrant_acc     <= {ACC_W{1'b0}};
                            w_issued         <= 16'd1;
                            w_received       <= 16'd0;
                            q_issued         <= 16'd1;
                            q_received       <= 16'd0;
                            weight_rd_addr   <= {ADDR_W{1'b0}};
                            weight_rd_en     <= 1'b1;
                            quadrant_rd_addr <= {ADDR_W{1'b0}};
                            quadrant_rd_en   <= 1'b1;
                            state            <= S_RUN;
                        end
                    end
                end
                S_RUN: begin
                    weight_rd_en   <= 1'b0;
                    quadrant_rd_en <= 1'b0;
                    if (w_issued < WEIGHT_COUNT) begin
                        weight_rd_addr <= w_issued[ADDR_W-1:0];
                        weight_rd_en   <= 1'b1;
                        w_issued       <= w_issued + 16'd1;
                    end
                    if (q_issued < QUADRANT_COUNT) begin
                        quadrant_rd_addr <= q_issued[ADDR_W-1:0];
                        quadrant_rd_en   <= 1'b1;
                        q_issued         <= q_issued + 16'd1;
                    end
                    if (w_take) begin
                        weight_acc <= w_add[ACC_W-1:0];
                        w_received <= w_received + 16'd1;
                    end
                    if (q_take) begin
                        quadrant_acc <= q_add[ACC_W-1:0];
                        q_received   <= q_received + 16'd1;
                    end
                    if (overflow_now) begin
                        state      <= S_FAILED;
                        error      <= 1'b1;
                        error_code <= E_OVERFLOW;
                        overflow   <= 1'b1;
                    end else if (both_complete) begin
                        if (mismatch_now) begin
                            state      <= S_FAILED;
                            error      <= 1'b1;
                            error_code <= E_PARTITION_MISMATCH;
                        end else begin
                            state <= S_FINISHED;
                            total <= w_add[ACC_W-1:0];
                            done  <= 1'b1;
                        end
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
