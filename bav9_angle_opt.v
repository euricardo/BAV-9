`timescale 1ns/1ps
//=============================================================================
// bav9_angle_opt.v — bloco de angulo BAV-9 otimizado para sintese (SEM DIVISOR)
// k (1-base) -> w0 = (k-1) mod 800 por deslocamento-subtração (32 ciclos,
// um subtrator de 11 bits). Indices por arvore de comparadores + shift-add.
// Angulo em decimos de grau: 9*(w0+1), com 7200 -> 0 (720 graus = identidade).
//=============================================================================
module bav9_angle_opt (
    input  wire        clk,
    input  wire        rst,          // sincrono, ativo alto
    input  wire        start,
    input  wire [31:0] step_index,   // k, 1-base (0 e invalido)
    output wire        busy,
    output reg         done,
    output reg         error,        // k = 0
    output reg  [15:0] angle_ddeg,   // 0..7199
    output reg  [7:0]  quadrant,     // 1..80
    output reg  [5:0]  track,        // 1..20
    output reg  [6:0]  sector        // 1..40
);
    localparam [1:0] A_IDLE = 2'd0, A_RED = 2'd1, A_OUT = 2'd2, A_DONE = 2'd3;

    reg [1:0]  st;
    reg [31:0] shreg;
    reg [10:0] rem;
    reg [5:0]  cnt;
    reg [9:0]  w0;

    assign busy = (st == A_RED) || (st == A_OUT);

    //--- reducao mod 800: um subtrator de 11 bits, MSB-first ---
    wire [10:0] rem_shift = {rem[9:0], shreg[31]};      // 2*rem + bit (< 1600)
    wire [10:0] rem_next  = (rem_shift >= 11'd800)
                          ? (rem_shift - 11'd800) : rem_shift;

    //--- trilha = w0/40 por arvore de comparadores (sem divisor) ---
    reg [5:0] trk_w;
    always @* begin
        if (w0 < 10'd400) begin
            if (w0 < 10'd200) begin
                if (w0 < 10'd120) begin
                    if      (w0 < 10'd40)  trk_w = 6'd0;
                    else if (w0 < 10'd80)  trk_w = 6'd1;
                    else                   trk_w = 6'd2;
                end else begin
                    if (w0 < 10'd160) trk_w = 6'd3; else trk_w = 6'd4;
                end
            end else begin
                if (w0 < 10'd320) begin
                    if      (w0 < 10'd240) trk_w = 6'd5;
                    else if (w0 < 10'd280) trk_w = 6'd6;
                    else                   trk_w = 6'd7;
                end else begin
                    if (w0 < 10'd360) trk_w = 6'd8; else trk_w = 6'd9;
                end
            end
        end else begin
            if (w0 < 10'd600) begin
                if (w0 < 10'd520) begin
                    if      (w0 < 10'd440) trk_w = 6'd10;
                    else if (w0 < 10'd480) trk_w = 6'd11;
                    else                   trk_w = 6'd12;
                end else begin
                    if (w0 < 10'd560) trk_w = 6'd13; else trk_w = 6'd14;
                end
            end else begin
                if (w0 < 10'd720) begin
                    if      (w0 < 10'd640) trk_w = 6'd15;
                    else if (w0 < 10'd680) trk_w = 6'd16;
                    else                   trk_w = 6'd17;
                end else begin
                    if (w0 < 10'd760) trk_w = 6'd18; else trk_w = 6'd19;
                end
            end
        end
    end

    //--- demais indices por shift-add (sem multiplicador DSP) ---
    wire [10:0] trk_x40   = {trk_w, 5'b00000} + {2'b00, trk_w, 3'b000}; // 40*trk
    wire [9:0]  sec0_full = w0 - trk_x40[9:0];                         // 0..39
    wire [5:0]  sec0      = sec0_full[5:0];
    wire [1:0]  q10 = (sec0 >= 6'd30) ? 2'd3 :
                      (sec0 >= 6'd20) ? 2'd2 :
                      (sec0 >= 6'd10) ? 2'd1 : 2'd0;                   // sec0/10
    wire [7:0]  quad_w   = {trk_w, 2'b00} + {6'd0, q10} + 8'd1;        // 1..80
    wire [5:0]  track_w  = trk_w + 6'd1;                               // 1..20
    wire [6:0]  sector_w = {1'b0, sec0} + 7'd1;                        // 1..40
    wire [12:0] w0x9     = {w0, 3'b000} + {3'd0, w0};                  // 9*w0
    wire [12:0] nine     = w0x9 + 13'd9;                               // 9*(w0+1)
    wire [12:0] angle_w  = (w0 == 10'd799) ? 13'd0 : nine;             // wrap 7200

    always @(posedge clk) begin
        if (rst) begin
            st <= A_IDLE; shreg <= 32'd0; rem <= 11'd0; cnt <= 6'd0; w0 <= 10'd0;
            done <= 1'b0; error <= 1'b0;
            angle_ddeg <= 16'd0; quadrant <= 8'd0; track <= 6'd0; sector <= 7'd0;
        end else begin
            case (st)
                A_IDLE, A_DONE: begin
                    if (start) begin
                        done <= 1'b0; error <= 1'b0;
                        if (step_index == 32'd0) begin
                            error <= 1'b1; st <= A_DONE;
                        end else begin
                            shreg <= step_index - 32'd1;
                            rem <= 11'd0; cnt <= 6'd0;
                            st <= A_RED;
                        end
                    end
                end
                A_RED: begin
                    rem   <= rem_next;
                    shreg <= {shreg[30:0], 1'b0};
                    if (cnt == 6'd31) begin
                        w0 <= rem_next[9:0];
                        st <= A_OUT;
                    end else begin
                        cnt <= cnt + 6'd1;
                    end
                end
                A_OUT: begin
                    angle_ddeg <= {3'd0, angle_w};
                    quadrant   <= quad_w;
                    track      <= track_w;
                    sector     <= sector_w;
                    done <= 1'b1; st <= A_DONE;
                end
                default: st <= A_IDLE;
            endcase
        end
    end
endmodule
