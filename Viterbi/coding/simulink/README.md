# Simulink Cross-Check Model

Both sweeps use the rate-1/2, constraint-length-3 convolutional code
defined by `poly2trellis(3, [7 5])`. Use the [project report](../../README.md)
to compare their results.

| Goal | Entry point | Reference |
|---|---|---|
| Rebuild the toolbox model | [build_viterbi_simulink_model.m](build_viterbi_simulink_model.m) | [Model](Viterbi_Simulink_Model.slx) and [diagram exporter](export_simulink_model_image.m) |
| Measure the toolbox baseline | [run_simulink_ber_sweep.m](run_simulink_ber_sweep.m) | Table 7 and Figure 3 |
| Measure the hard and soft RTL | [cosim_rtl_ber_sweep.m](cosim_rtl_ber_sweep.m) | Table 8 and Figure 4 |
| Test the scoring rules without ModelSim | [test_score_cosim_bits.m](test_score_cosim_bits.m) | [Scoring function](score_cosim_bits.m) |

Both sweeps write under [plots/](plots/) and replace the corresponding CSV
and PNG. Use a separate checkout to preserve the archived results.

## Build the model

Save any open model edits first. The builder closes the existing model and
replaces its file. Run these commands from this directory in MATLAB.

```matlab
build_viterbi_simulink_model      % creates Viterbi_Simulink_Model.slx
open_system('Viterbi_Simulink_Model')
sim('Viterbi_Simulink_Model')
disp(BER_soft); disp(BER_hard)
```

If `add_block` cannot locate a library block, check `block_aliases` in the
builder for the paths used by your MATLAB release.

![Generated Simulink model](plots/simulink_model.png)

| Stage | Settings used by the builder |
|---|---|
| Channel | Bernoulli source, convolutional encoder, BPSK and complex AWGN with variance `1/(CODE_RATE*10^(EbN0_dB/10))` |
| Hard path | BPSK demodulation and continuous hard-decision Viterbi decoding |
| Soft path | Real part, bias, gain, saturation and nearest-integer conversion to 3-bit levels for continuous soft-decision decoding |
| Alignment | Delay the transmitted bits by `TB_DEPTH = 12` samples before each error counter. Read `BER_hard` and `BER_soft` in the workspace. |

The model starts at `EbN0_dB = 4`. Use the sweep below for multiple points.

Requires Simulink, Communications Toolbox, and DSP System Toolbox.

## Toolbox BER sweep — `run_simulink_ber_sweep.m`

The Table 7 run uses a 0.5 dB grid and writes the results to [`plots/simulink_ber_sweep.csv`](plots/simulink_ber_sweep.csv) and
[`plots/simulink_ber_sweep.png`](plots/simulink_ber_sweep.png). The driver defaults to a 1 dB grid and a stop time of 500,000.

```matlab
run_simulink_ber_sweep('EbN0', 0:0.5:8, 'StopTime', 2e6)  % Table 7 settings
```

## RTL cosim BER sweep — `cosim_rtl_ber_sweep.m`

Drives the synthesizable Verilog in [`../verilog/`](../verilog/) through
ModelSim in batch mode using the file-I/O testbenches
[`../verilog/tb_viterbi_soft_decoder_cosim.v`](../verilog/tb_viterbi_soft_decoder_cosim.v)
and
[`../verilog/tb_viterbi_hard_decoder_cosim.v`](../verilog/tb_viterbi_hard_decoder_cosim.v).
For each Eb/N0 point the script generates a single continuous stream of
`NBitsPerPoint` bits in MATLAB (BPSK + AWGN, soft-quantized to 8-bit signed
for the soft branch and sliced to 0 or 1 for the hard branch), writes
`stim_{soft,hard}.txt`, runs ModelSim, reads back `dec_{soft,hard}.txt`, and
counts bit errors. Each branch uses a temporary directory for its ModelSim
library and text files.

The encoder needs two zero bits to terminate. The decoder also needs valid
symbols to advance traceback. With depth 12, hard decoding needs 11 more
symbols after the payload and pipelined soft decoding needs 12. The driver
therefore encodes 12 zero inputs after each payload and passes them through
the same noisy channel. Only payload decisions enter the BER calculation.
An incomplete file or a nonbinary decision stops the sweep before it writes
results. Unrequested branches have NaN values and no curve.

In MATLAB, run the scoring tests without ModelSim. For the sweep, put
`vlib`, `vlog` and `vsim` on PATH and use Communications Toolbox.

```matlab
assertSuccess(runtests('test_score_cosim_bits.m'))
cosim_rtl_ber_sweep                              % default 10,000 bits per point
cosim_rtl_ber_sweep('NBitsPerPoint', 1000000)   % Table 8 payload size
```

The [archived CSV](plots/cosim_rtl_ber.csv) and Table 8 predate the full
traceback tail. Their `bits` field counts generated payload bits. The original
two-symbol tail left 999,990 soft and 999,991 hard decisions per million
payload bits. A fresh run scores every payload bit, and the extra channel
samples also change the random sequence for subsequent points.

## Optional live HDL verification

Use `build_viterbi_simulink_model('IncludeHDLCosim', true)` to add two live
RTL branches. This path needs HDL Verifier, manual `cosimWizard` setup and a
separate ModelSim session for each branch. The file-based Table 8 sweep
only needs MATLAB, Communications Toolbox and ModelSim or Questa.
