// =============================================================================
// tb_bav9_parallel_scan.sv — testbench autossuficiente da Semântica B
// Valores esperados (aritmética inteira exata, sem ponto flutuante):
//   soma dos 800 pesos     = 2883600000000
//   soma dos 80 quadrantes = 2883600000000
//   soma combinada (A)     = 5767200000000  (apenas referência)
// =============================================================================
`timescale 1ns/1ps
module tb_bav9_parallel_scan;

    localparam integer WEIGHT_COUNT   = 800;
    localparam integer QUADRANT_COUNT = 80;
    localparam integer ADDR_W         = 10;
    localparam integer DATA_W         = 64;
    localparam integer ACC_W          = 520;

    // Constante esperada da Semântica B, escrita por extenso:
    localparam [ACC_W-1:0] EXPECTED_TOTAL = 520'd2883600000000;

    reg clk, rst, start, dataset_ready;
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Dataset exato: peso(i) = i × 9000000, i = 1..800;
    // quadrante(g) = soma de 10 pesos consecutivos.
    reg [DATA_W-1:0] weight_mem   [0:WEIGHT_COUNT-1];
    reg [DATA_W-1:0] quadrant_mem [0:QUADRANT_COUNT-1];
    integer i, g, k;
    reg [DATA_W-1:0] acc64;
    initial begin
        for (i = 1; i <= WEIGHT_COUNT; i = i + 1)
            weight_mem[i-1] = i * 64'd9000000;
        for (g = 0; g < QUADRANT_COUNT; g = g + 1) begin
            acc64 = 64'd0;
            for (k = 1; k <= 10; k = k + 1)
                acc64 = acc64 + weight_mem[g*10 + k - 1];
            quadrant_mem[g] = acc64;
        end
    end

    // DUT principal (ACC_W = 520) + portas de leitura síncronas (latência 1)
    wire [ADDR_W-1:0] w_addr, q_addr;
    wire              w_en, q_en;
    reg  [DATA_W-1:0] w_data, q_data;
    reg               w_valid, q_valid;
    wire              busy, done, error, overflow;
    wire [3:0]        error_code;
    wire [ACC_W-1:0]  total;

    bav9_parallel_scan #(
        .WEIGHT_COUNT(WEIGHT_COUNT), .QUADRANT_COUNT(QUADRANT_COUNT),
        .ADDR_W(ADDR_W), .DATA_W(DATA_W), .ACC_W(ACC_W)
    ) dut (
        .clk(clk), .rst(rst), .start(start), .dataset_ready(dataset_ready),
        .weight_rd_addr(w_addr), .weight_rd_en(w_en),
        .weight_rd_data(w_data), .weight_rd_valid(w_valid),
        .quadrant_rd_addr(q_addr), .quadrant_rd_en(q_en),
        .quadrant_rd_data(q_data), .quadrant_rd_valid(q_valid),
        .busy(busy), .done(done), .error(error), .error_code(error_code),
        .total(total), .overflow(overflow)
    );

    always @(posedge clk) begin
        w_valid <= w_en;
        q_valid <= q_en;
        if (w_en) w_data <= weight_mem[w_addr];
        if (q_en) q_data <= quadrant_mem[q_addr];
    end

    // DUT estreito (ACC_W = 41) para exercitar overflow de verdade:
    // 2^41 = 2199023255552 < 2883600000000, logo o acumulador estoura.
    reg start_small;
    wire [ADDR_W-1:0] w_addr_s, q_addr_s;
    wire              w_en_s, q_en_s;
    reg  [DATA_W-1:0] w_data_s, q_data_s;
    reg               w_valid_s, q_valid_s;
    wire busy_s, done_s, error_s, overflow_s;
    wire [3:0]  error_code_s;
    wire [40:0] total_s;

    bav9_parallel_scan #(
        .WEIGHT_COUNT(WEIGHT_COUNT), .QUADRANT_COUNT(QUADRANT_COUNT),
        .ADDR_W(ADDR_W), .DATA_W(DATA_W), .ACC_W(41)
    ) dut_small (
        .clk(clk), .rst(rst), .start(start_small), .dataset_ready(dataset_ready),
        .weight_rd_addr(w_addr_s), .weight_rd_en(w_en_s),
        .weight_rd_data(w_data_s), .weight_rd_valid(w_valid_s),
        .quadrant_rd_addr(q_addr_s), .quadrant_rd_en(q_en_s),
        .quadrant_rd_data(q_data_s), .quadrant_rd_valid(q_valid_s),
        .busy(busy_s), .done(done_s), .error(error_s), .error_code(error_code_s),
        .total(total_s), .overflow(overflow_s)
    );

    always @(posedge clk) begin
        w_valid_s <= w_en_s;
        q_valid_s <= q_en_s;
        if (w_en_s) w_data_s <= weight_mem[w_addr_s];
        if (q_en_s) q_data_s <= quadrant_mem[q_addr_s];
    end

    integer failures, n;

    task automatic check(input cond, input [8*64-1:0] name);
        begin
            if (cond === 1'b1) $display("[PASS] %0s", name);
            else begin
                $display("[FAIL] %0s", name);
                failures = failures + 1;
            end
        end
    endtask

    task automatic pulse_start;
        begin
            @(negedge clk); start = 1'b1;
            @(negedge clk); start = 1'b0;
        end
    endtask

    task automatic wait_finish;
        begin
            n = 0;
            while ((busy !== 1'b1) && (n < 20)) begin
                @(negedge clk); n = n + 1;
            end
            n = 0;
            while ((busy === 1'b1) && (n < 5000)) begin
                @(negedge clk); n = n + 1;
            end
        end
    endtask

    initial begin
        failures      = 0;
        rst           = 1'b1;
        start         = 1'b0;
        start_small   = 1'b0;
        dataset_ready = 1'b0;
        repeat (4) @(negedge clk);
        rst = 1'b0;
        @(negedge clk);

        $display("Total esperado (Semantica B): %0d", EXPECTED_TOTAL);

        // TESTE 1 — partida antes de dataset_ready -> erro 4'h5
        pulse_start;
        wait_finish;
        check(error === 1'b1,      "T1: error=1 sem dataset_ready");
        check(error_code === 4'h5, "T1: error_code=5 (E_DATA_NOT_READY)");
        check(done === 1'b0,       "T1: done=0");
        check(busy === 1'b0,       "T1: busy=0");

        // TESTE 2 — varredura completa -> total exato
        dataset_ready = 1'b1;
        pulse_start;
        wait_finish;
        $display("Total obtido: %0d (ciclos com busy=1: %0d)", total, n);
        check(done === 1'b1,            "T2: done=1");
        check(error === 1'b0,           "T2: error=0");
        check(overflow === 1'b0,        "T2: overflow=0");
        check(total === EXPECTED_TOTAL, "T2: total=2883600000000");

        // TESTE 3 — reinicio apos FINISHED
        pulse_start;
        wait_finish;
        check((done === 1'b1) && (total === EXPECTED_TOTAL),
              "T3: restart reproduz 2883600000000");

        // TESTE 4 — quadrante corrompido (+1) -> erro 4'h6
        @(negedge clk);
        quadrant_mem[0] = quadrant_mem[0] + 64'd1;
        pulse_start;
        wait_finish;
        check(error === 1'b1,      "T4: error=1 com particao corrompida");
        check(error_code === 4'h6, "T4: error_code=6 (E_PARTITION_MISMATCH)");
        check(done === 1'b0,       "T4: done=0");
        @(negedge clk);
        quadrant_mem[0] = quadrant_mem[0] - 64'd1;  // restaura o dataset

        // TESTE 5 — instancia ACC_W=41 -> overflow real
        @(negedge clk); start_small = 1'b1;
        @(negedge clk); start_small = 1'b0;
        n = 0;
        while ((busy_s !== 1'b1) && (n < 20)) begin
            @(negedge clk); n = n + 1;
        end
        n = 0;
        while ((busy_s === 1'b1) && (n < 5000)) begin
            @(negedge clk); n = n + 1;
        end
        check(overflow_s === 1'b1,   "T5: overflow=1 com ACC_W=41");
        check(error_s === 1'b1,      "T5: error=1");
        check(error_code_s === 4'h2, "T5: error_code=2 (E_OVERFLOW)");
        check(done_s === 1'b0,       "T5: done=0");

        if (failures == 0) $display("TODOS OS TESTES PASSARAM");
        else               $display("FALHAS: %0d", failures);
        $finish;
    end

    initial begin
        #200000;
        $display("TIMEOUT GLOBAL");
        $finish;
    end

endmodule
