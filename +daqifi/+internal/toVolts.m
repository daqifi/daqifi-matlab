function [data, unit, scaling] = toVolts(codes, channels, info)
%TOVOLTS Convert the codes of the converter to volts, one column for each channel.
%   With INFO from a board, its own calibration is used. A recording of a Nyquist 1 names
%   no calibration, and then its converter's 12 bits and 5 V are used.
unit = 'V';
if info.resolution > 0
    scaling = 'calibrated';
    resolution = info.resolution;
elseif strcmpi(info.model, 'Nq1')
    scaling = 'nominal';
    resolution = 4096;
    info.range = 5 * ones(1, 16);
else
    data = codes;
    unit = 'code';
    scaling = 'none';
    return
end
m = pick(info.range, channels) .* pick(info.scale, channels) .* pick(info.calM, channels) / resolution;
b = pick(info.calB, channels, 0);
data = bsxfun(@plus, bsxfun(@times, codes, m), b);
end

function values = pick(list, channels, default)
if nargin < 3
    default = 1;
end
values = default * ones(1, numel(channels));
known = channels + 1 <= numel(list);
values(known) = list(channels(known) + 1);
end
