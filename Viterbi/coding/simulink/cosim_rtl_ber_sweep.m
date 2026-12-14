function cosim_rtl_ber_sweep(varargin)
% COSIM_RTL_BER_SWEEP  File-based RTL cosim BER sweep for both Viterbi decoders.
%
% Drives ../verilog/viterbi_soft_decoder.v and viterbi_hard_decoder.v with the
% same channel chain that Viterbi_Simulink_Model.slx feeds into the toolbox
% Viterbi blocks (BPSK + AWGN, optionally soft-quantized to signed int8 with
% NOM_LEVEL = 48).  Stimulus is written to text files, ModelSim runs the RTL
% once per branch per sweep, and decoded bits are read back to compute BER
% per Eb/N0 point.  Output goes to plots/cosim_rtl_ber.png and
% plots/cosim_rtl_ber.csv.
%
% Each Eb/N0 point is driven as one continuous N_BITS_PER_POINT-bit payload
% followed by a full traceback window of valid zero-input symbols passed
% through the same encoder and noisy channel. Both decoders use NORMALIZE = 1.
%
% Optional name/value arguments:
%   'EbN0'             [0:1:8]   Eb/N0 grid in dB (length must match the
%                                N_POINTS parameter compiled into the TBs;
%                                this script overrides it via -G).
%   'NBitsPerPoint'    10000     Payload bits per Eb/N0 point.
%   'NomLevel'         48        Soft-input scale factor (matches the AWGN TBs).
%   'Branch'           'both'    'soft' | 'hard' | 'both'
%   'VlogExe'          'vlog'    Path override for ModelSim vlog/vsim.
%   'VsimExe'          'vsim'
%
% Requires: Communications Toolbox (poly2trellis, convenc) and a ModelSim /
% Questa install on PATH (vlib, vlog and vsim).

p = inputParser;
addParameter(p, 'EbN0',           0:1:8);
addParameter(p, 'NBitsPerPoint',  10000);
addParameter(p, 'NomLevel',       48);
addParameter(p, 'Branch',         'both');
addParameter(p, 'VlogExe',        'vlog');
addParameter(p, 'VsimExe',        'vsim');
parse(p, varargin{:});
EbN0_dB         = p.Results.EbN0(:).';
N_BITS_PER_POINT= p.Results.NBitsPerPoint;
NOM_LEVEL       = p.Results.NomLevel;
branch          = lower(p.Results.Branch);
if ~any(strcmp(branch, {'soft','hard','both'}))
    error('cosim:branch', 'Branch must be soft, hard or both.');
end
validateattributes(N_BITS_PER_POINT, {'double'}, {'scalar','finite','integer','positive'});
validateattributes(EbN0_dB, {'numeric'}, {'nonempty','real','finite'});
vlogExe         = p.Results.VlogExe;
vsimExe         = p.Results.VsimExe;

here       = fileparts(mfilename('fullpath'));
verilogDir = fullfile(here, '..', 'verilog');
plotsDir   = fullfile(here, 'plots');
if ~exist(plotsDir, 'dir'); mkdir(plotsDir); end

CODE_RATE = 1/2;
% The hard decoder needs TB_DEPTH-1 lookahead symbols and the pipelined
% soft decoder needs TB_DEPTH. Idle clocks do not advance the survivors.
TB_DEPTH = 12;
TAIL_BITS = TB_DEPTH;
TOTAL_BITS_PER_POINT = N_BITS_PER_POINT + TAIL_BITS;
trellis = poly2trellis(3, [7 5]);

rng(2026);  % reproducible

% Pre-generate per-point payload + AWGN samples.  Same payload used for soft
% & hard so the two BER columns are directly comparable on a common
% Monte-Carlo realization.
N_POINTS = numel(EbN0_dB);
all_data  = zeros(N_BITS_PER_POINT,  N_POINTS, 'uint8');
all_soft0 = zeros(TOTAL_BITS_PER_POINT, N_POINTS, 'int16');
all_soft1 = zeros(TOTAL_BITS_PER_POINT, N_POINTS, 'int16');
all_hard0 = zeros(TOTAL_BITS_PER_POINT, N_POINTS, 'uint8');
all_hard1 = zeros(TOTAL_BITS_PER_POINT, N_POINTS, 'uint8');

for ip = 1:N_POINTS
    EbN0 = EbN0_dB(ip);
    sigma = sqrt(1/(2*CODE_RATE*10^(EbN0/10)));   % real-axis std dev (N0/2)
    data = randi([0 1], N_BITS_PER_POINT, 1);
    coded = convenc([data; zeros(TAIL_BITS,1)], trellis);
    % RTL soft convention (README §3.3): positive soft -> bit 1.
    % BPSK map matches tb_viterbi_soft_decoder_awgn.v: coded=1 -> +NOM, 0 -> -NOM.
    bpsk  = 2*double(coded) - 1;     % 0 -> -1, 1 -> +1
    rx    = bpsk + sigma*randn(size(bpsk));
    rx_pairs = reshape(rx, 2, []).';
    s = round(NOM_LEVEL*rx_pairs);
    s = max(-127, min(127, s));
    h = double(rx_pairs > 0);          % hard slice: rx>0 => sent 1
    all_data (:,ip) = uint8(data);
    all_soft0(:,ip) = int16(s(:,1));
    all_soft1(:,ip) = int16(s(:,2));
    all_hard0(:,ip) = uint8(h(:,1));
    all_hard1(:,ip) = uint8(h(:,2));
end

results = struct('EbN0', EbN0_dB, ...
                 'BER_soft_rtl', nan(1,N_POINTS), ...
                 'err_soft_rtl', nan(1,N_POINTS), ...
                 'BER_hard_rtl', nan(1,N_POINTS), ...
                 'err_hard_rtl', nan(1,N_POINTS), ...
                 'bits',         N_BITS_PER_POINT*ones(1,N_POINTS));

params = struct('N_BITS_PER_POINT', N_BITS_PER_POINT, 'N_POINTS', N_POINTS, ...
                'TB_DEPTH', TB_DEPTH, 'TAIL_BITS', TAIL_BITS);
if any(strcmp(branch, {'soft','both'}))
    [results.BER_soft_rtl, results.err_soft_rtl] = run_branch('soft', ...
        all_soft0, all_soft1, all_data, verilogDir, vlogExe, vsimExe, params);
end
if any(strcmp(branch, {'hard','both'}))
    [results.BER_hard_rtl, results.err_hard_rtl] = run_branch('hard', ...
        all_hard0, all_hard1, all_data, verilogDir, vlogExe, vsimExe, params);
end

% -------------------------------------------------------------------------
% Report + plot
% -------------------------------------------------------------------------
fprintf('\nEb/N0 (dB) | bits     | err_soft | BER_soft_rtl | err_hard | BER_hard_rtl\n');
fprintf('-----------+----------+----------+--------------+----------+--------------\n');
for ip = 1:N_POINTS
    fprintf('  %5.1f    | %8d | %8d | %.3e    | %8d | %.3e\n', ...
            EbN0_dB(ip), results.bits(ip), ...
            results.err_soft_rtl(ip), results.BER_soft_rtl(ip), ...
            results.err_hard_rtl(ip), results.BER_hard_rtl(ip));
end

T = table(EbN0_dB(:), results.bits(:), ...
          results.err_soft_rtl(:), results.BER_soft_rtl(:), ...
          results.err_hard_rtl(:), results.BER_hard_rtl(:), ...
          'VariableNames', {'EbN0_dB','bits','err_soft_rtl','BER_soft_rtl', ...
                            'err_hard_rtl','BER_hard_rtl'});
csvPath = fullfile(plotsDir, 'cosim_rtl_ber.csv');
writetable(T, csvPath);
fprintf('Wrote %s\n', csvPath);

f = figure('Color','w','Position',[100 100 720 480]);
floor_v = 0.5/max(results.bits);
if ~strcmp(branch, 'hard')
    semilogy(EbN0_dB, max(results.BER_soft_rtl, floor_v), '-o', ...
        'LineWidth',1.6, 'DisplayName','Soft RTL');
    hold on;
end
if ~strcmp(branch, 'soft')
    semilogy(EbN0_dB, max(results.BER_hard_rtl, floor_v), '-s', ...
        'LineWidth',1.6, 'DisplayName','Hard RTL');
end
grid on; xlabel('E_b/N_0 (dB)'); ylabel('BER');
title(sprintf('RTL cosim BER (%d bits/point)', results.bits(1)));
legend('Location','southwest'); ylim([floor_v*0.5 1]);
pngPath = fullfile(plotsDir, 'cosim_rtl_ber.png');
exportgraphics(f, pngPath, 'Resolution', 150);
close(f);
fprintf('Wrote %s\n', pngPath);

end

% =========================================================================
function [ber, errs] = run_branch(name, a, b, data, srcDir, vlogExe, vsimExe, params)
% Isolate the simulator library and output. A failed run cannot reuse a
% previous dec_*.txt or remove a developer's existing ModelSim work library.
workDir = tempname;
[ok, msg, id] = mkdir(workDir);
if ~ok || ~isempty(id); error('cosim:workspace', 'Cannot create workspace: %s', msg); end
cleanup = onCleanup(@() rmdir(workDir, 's'));
dut = ['viterbi_' name '_decoder'];
top = ['tb_' dut '_cosim'];
srcFiles = {[dut '.v'], [top '.v']};
for k = 1:numel(srcFiles)
    copyfile(fullfile(srcDir, srcFiles{k}), workDir);
end
fprintf('%s cosim: %d points x %d payload bits/point\n', name, params.N_POINTS, params.N_BITS_PER_POINT);
write_pairs_int(fullfile(workDir, ['stim_' name '.txt']), a, b);
[rc, log] = run_modelsim(workDir, vlogExe, vsimExe, srcFiles, top, params);
if rc ~= 0; error('cosim:simulator', 'ModelSim %s run failed\n%s', name, log); end
[ber, errs] = score_cosim_bits(fullfile(workDir, ['dec_' name '.txt']), data);
end

function write_pairs_int(path, A, B)
% Flatten A and B (same size) into one "a b" decimal-int line per element.
A = double(A(:));
B = double(B(:));
fid = fopen(path, 'w');
if fid < 0; error('Cannot open %s for writing', path); end
fprintf(fid, '%d %d\n', [A.'; B.']);
fclose(fid);
end

function [rc, log] = run_modelsim(workDir, vlogExe, vsimExe, srcFiles, top, gParams)
% Run a ModelSim batch compile + simulate from workDir.  Returns combined log.
oldDir = cd(workDir);
cleaner = onCleanup(@() cd(oldDir));
[rc, l1] = system('vlib work');
if rc ~= 0; log = l1; return; end
src = sprintf(' "%s"', srcFiles{:});
cmd = sprintf('"%s" -quiet -work work%s', vlogExe, src);
[rc, l2] = system(cmd);
if rc ~= 0; log = sprintf('%s\n%s', l1, l2); return; end
gFlags = '';
fn = fieldnames(gParams);
for i = 1:numel(fn)
    gFlags = [gFlags sprintf(' -G%s=%d', fn{i}, gParams.(fn{i}))]; %#ok<AGROW>
end
cmd = sprintf('"%s" -c -quiet%s -do "run -all; quit -f" %s', vsimExe, gFlags, top);
[rc, l3] = system(cmd);
log = sprintf('%s\n%s\n%s', l1, l2, l3);
end
