function rec = makeRecording(time, data, channels, names, digital, unit, rate, info, source)
%MAKERECORDING The struct that Board and readLog return.
time = time(:);
if all(isnan(digital(:)))
    digital = [];
elseif size(digital, 2) == 1
    known = ~isnan(digital);
    lines = NaN(numel(digital), 16);
    for k = 1:16
        lines(known, k) = bitget(digital(known), k);
    end
    digital = lines;
end
if isempty(rate) && numel(time) > 2
    rate = 1 / median(diff(time));
    if abs(rate - round(rate)) < 0.001 * rate
        rate = round(rate);
    end
end
missing = 0;
if numel(time) > 1 && ~isempty(rate) && isfinite(rate)
    gaps = round(diff(time) * rate) - 1;
    missing = sum(gaps(gaps > 0));
end
rec = struct('time', time, 'data', data, 'channels', channels, 'names', {names}, ...
    'digital', digital, 'unit', unit, 'units', {repmat({unit}, 1, numel(names))}, ...
    'rate', rate, 'missing', missing, 'skippedBytes', 0, ...
    'board', struct('model', info.model, 'serial', info.serial, 'firmware', info.firmware), ...
    'source', source);
end
