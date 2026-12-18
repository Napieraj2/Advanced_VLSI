// Compile one copy of each DUT. From this directory:
// $ verilator --binary --timing --top-module tb_fir_valid -Wno-fatal --unroll-count 256 fir_basic.v fir_pipelined.v tb_fir_valid.sv
// ./obj_dir/Vtb_fir_valid
`timescale 1ns/1ps
module tb_fir_valid;
    bit clk, rst_n, din_valid;
    logic signed [15:0] din;
    wire signed [31:0] basic_data, pipe_data;
    wire basic_valid, pipe_valid;
    fir_basic basic (.clk, .rst_n, .din, .din_valid,
                     .dout(basic_data), .dout_valid(basic_valid));
    fir_pipelined piped (.clk, .rst_n, .din, .din_valid,
                         .dout(pipe_data), .dout_valid(pipe_valid));
    always #5 clk = ~clk;

    // A sample captured at edge n reaches the basic output at n+1.
    // Product capture and seven registered adds extend this to n+9.
    bit pending [0:8];
    logic signed [31:0] expected [0:8];
    logic signed [15:0] history [0:191];
    int basic_count, pipe_count, errors;
    bit clipped_hi, clipped_lo;

    task automatic cycle(input bit reset, input bit accept,
                         input logic signed [15:0] sample);
        longint signed total;
        @(negedge clk);
        rst_n = !reset;
        din_valid = accept;
        din = sample;
        @(posedge clk);
        #1;
        if (reset) begin
            if ({basic_valid, pipe_valid, basic_data, pipe_data} !== '0)
                $fatal(1, "Reset failed");
            for (int i = 0; i < 9; i++) pending[i] = 0;
            for (int i = 0; i < 192; i++) history[i] = 0;
        end else begin
            if (basic_valid !== pending[0] || (pending[0] && basic_data !== expected[0])) begin
                if (errors < 8) $display("basic at %t: got %b/%d expected %b/%d", $time,
                                        basic_valid, basic_data, pending[0], expected[0]);
                errors++;
            end
            if (pipe_valid !== pending[8] || (pending[8] && pipe_data !== expected[8])) begin
                if (errors < 8) $display("pipeline at %t: got %b/%d expected %b/%d", $time,
                                        pipe_valid, pipe_data, pending[8], expected[8]);
                errors++;
            end
            if (basic_valid) basic_count++;
            if (pipe_valid) pipe_count++;
            for (int i = 8; i > 0; i--) begin
                pending[i] = pending[i-1];
                expected[i] = expected[i-1];
            end
            pending[0] = accept;
            if (accept) begin
                // Direct convolution, independent of the folded adder trees.
                for (int i = 191; i > 0; i--) history[i] = history[i-1];
                history[0] = sample;
                total = 0;
                for (int i = 0; i < 192; i++)
                    total += longint'(history[i]) * longint'(basic.coeff[i < 96 ? i : 191-i]);
                if (total > 64'sd2147483647) begin
                    expected[0] = 32'sh7fffffff;
                    clipped_hi = 1;
                end else if (total < -64'sd2147483648) begin
                    expected[0] = 32'sh80000000;
                    clipped_lo = 1;
                end else expected[0] = total[31:0];
            end
        end
    endtask

    initial begin
        cycle(1, 0, 0);
        cycle(0, 1, -77);
        cycle(1, 1, 123);  // cancel in-flight data and ignore input during reset
        cycle(0, 1, 1);
        repeat (12) cycle(0, 0, -99);
        repeat (191) cycle(0, 1, 0);
        for (int i = 0; i < 300; i++)
            cycle(0, i % 7 < 4, 16'(i * 137 - 21000));
        repeat (200) cycle(0, 1, 16'sh7fff);
        repeat (200) cycle(0, 1, 16'sh8000);
        repeat (12) cycle(0, 0, 42);
        if (errors != 0 || !clipped_hi || !clipped_lo || basic_count != 764 || pipe_count != 764)
            $fatal(1, "errors=%0d basic=%0d pipeline=%0d clips=%b%b",
                   errors, basic_count, pipe_count, clipped_hi, clipped_lo);
        $display("PASS: %0d samples per FIR, including both saturation limits", basic_count);
        $finish;
    end
endmodule
