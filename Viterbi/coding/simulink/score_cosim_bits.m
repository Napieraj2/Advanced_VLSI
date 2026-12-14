function [ber, errs] = score_cosim_bits(path, data)
% SCORE_COSIM_BITS  Require one binary decision per transmitted payload bit.
% Each column of data is one Eb/N0 point. The testbench writes points in
% order, one decimal bit per line. Never let X padding shrink a denominator.
raw = strrep(fileread(path), sprintf('\r\n'), newline);
if numel(raw) ~= 2*numel(data) || any(raw(2:2:end) ~= newline)
    error('cosim:length', 'Expected %d one-bit lines in %s.', numel(data), path);
end
bits = raw(1:2:end);
if any(bits ~= '0' & bits ~= '1')
    error('cosim:decision', 'Missing or invalid decoded bit in %s.', path);
end
dec = reshape(bits == '1', size(data));
errs = sum(dec ~= data, 1);
ber = errs / size(data, 1);
end
