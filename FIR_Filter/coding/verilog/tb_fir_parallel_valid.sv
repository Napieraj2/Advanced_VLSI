// $ verilator --binary --timing --top-module tb_fir_parallel_valid -Wno-fatal --unroll-count 256 fir_parallel_L2.v fir_parallel_L3.v fir_parallel_L3_pipelined.v tb_fir_parallel_valid.sv
// ./obj_dir/Vtb_fir_parallel_valid
`timescale 1ns/1ps
module tb_fir_parallel_valid;
    bit clk, rst_n, din_valid;
    logic signed [15:0] din_0, din_1, din_2;
    wire signed [31:0] a0, a1, b0, b1, b2, c0, c1, c2;
    wire av, bv, cv;
    fir_parallel_L2 l2 (.clk, .rst_n, .din_0, .din_1, .din_valid,
                        .dout_0(a0), .dout_1(a1), .dout_valid(av));
    fir_parallel_L3 l3 (.clk, .rst_n, .din_0, .din_1, .din_2, .din_valid,
                        .dout_0(b0), .dout_1(b1), .dout_2(b2), .dout_valid(bv));
    fir_parallel_L3_pipelined l3p (.clk, .rst_n, .din_0, .din_1, .din_2, .din_valid,
                                   .dout_0(c0), .dout_1(c1), .dout_2(c2), .dout_valid(cv));
    always #5 clk = ~clk;

    // Serialize each accepted vector in lane order. Symmetry makes the
    // odd coefficients the reverse of the even polyphase ROM.
    logic signed [15:0] history [2:3][0:191];
    function automatic logic signed [31:0] push_sample(input int lanes,
                                                       input logic signed [15:0] x);
        longint signed total;
        for (int i = 191; i > 0; i--) history[lanes][i] = history[lanes][i-1];
        history[lanes][0] = x;
        total = 0;
        for (int i = 0; i < 192; i++)
            total += longint'(history[lanes][i]) * longint'(l2.coeff_e[i%2 == 0 ? i/2 : 95-i/2]);
        if (total > 64'sd2147483647) return 32'sh7fffffff;
        if (total < -64'sd2147483648) return 32'sh80000000;
        return total[31:0];
    endfunction

    bit pending [0:8];
    logic [63:0] two;
    logic [95:0] three [0:8];
    int errors, vectors;
    task automatic cycle(input bit reset, input bit accept,
                         input logic signed [15:0] x, y, z);
        @(negedge clk);
        rst_n = !reset;
        din_valid = accept;
        din_0 = x;
        din_1 = y;
        din_2 = z;
        @(posedge clk);
        #1;
        if (reset) begin
            if ({av,bv,cv,a0,a1,b0,b1,b2,c0,c1,c2} !== '0) $fatal(1, "Reset failed");
            for (int i = 0; i < 9; i++) pending[i] = 0;
            for (int n = 2; n <= 3; n++)
                for (int i = 0; i < 192; i++) history[n][i] = 0;
        end else begin
            if (av !== pending[0] || (pending[0] && {a1,a0} !== two)) begin
                if (errors < 6) $display("L2 mismatch at %t", $time);
                errors++;
            end
            if (bv !== pending[0] || (pending[0] && {b2,b1,b0} !== three[0])) begin
                if (errors < 6) $display("L3 mismatch at %t", $time);
                errors++;
            end
            if (cv !== pending[8] || (pending[8] && {c2,c1,c0} !== three[8])) begin
                if (errors < 6) $display("L3 pipeline mismatch at %t", $time);
                errors++;
            end
            if (cv) vectors++;
            for (int i = 8; i > 0; i--) begin
                pending[i] = pending[i-1];
                three[i] = three[i-1];
            end
            pending[0] = accept;
            if (accept) begin
                two[31:0] = push_sample(2, x);
                two[63:32] = push_sample(2, y);
                three[0][31:0] = push_sample(3, x);
                three[0][63:32] = push_sample(3, y);
                three[0][95:64] = push_sample(3, z);
            end
        end
    endtask

    initial begin
        cycle(1, 0, 0, 0, 0);
        cycle(0, 1, 1, 2, 3);
        cycle(1, 1, 4, 5, 6);
        cycle(0, 1, 1, 0, 0);
        repeat (12) cycle(0, 0, 9, -10, 11);
        repeat (95) cycle(0, 1, 0, 0, 0);
        for (int i = 0; i < 300; i++)
            cycle(0, i % 5 < 3, 16'(i*7), 16'(-3*i), 16'(i*11-900));
        repeat (100) cycle(0, 1, 32767, 32767, 32767);
        repeat (100) cycle(0, 1, -32768, -32768, -32768);
        repeat (12) cycle(0, 0, 0, 0, 0);
        if (errors != 0 || vectors != 476) $fatal(1, "errors=%0d vectors=%0d", errors, vectors);
        $display("PASS: %0d vectors per parallel FIR", vectors);
        $finish;
    end
endmodule
