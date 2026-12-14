function tests = test_score_cosim_bits
tests = functiontests(localfunctions);
end

function testPointOrderAndCounts(testCase)
data = uint8([0 1; 1 1; 0 0]);
for eol = {newline, sprintf('\r\n')}
    text = sprintf(['%d' eol{1}], [0 1 0 1 0 0]);
    [ber, errs] = from_text(text, data);
    verifyEqual(testCase, errs, [0 1]);
    verifyEqual(testCase, ber, [0 1/3]);
end
end

function testRejectIncompleteResults(testCase)
data = uint8([0; 1]);
for bad = {'0\n', '0\n1\n0\n', '01\n', '0\n1'}
    verifyError(testCase, @() from_text(sprintf(bad{1}), data), 'cosim:length');
end
for bad = {'0\nX\n', '2\n1\n'}
    verifyError(testCase, @() from_text(sprintf(bad{1}), data), 'cosim:decision');
end
end

function [ber, errs] = from_text(text, data)
path = tempname;
fid = fopen(path, 'wb');
assert(fid >= 0);
cleanup = onCleanup(@() delete(path));
fwrite(fid, text, 'char');
fclose(fid);
[ber, errs] = score_cosim_bits(path, data);
end
