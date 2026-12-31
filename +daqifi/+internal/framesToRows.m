function [ticks, codes, isFloat, digital, dropped] = framesToRows(bytes, frames, channels)
%FRAMESTOROWS Make one row for each sample, with a column for each channel.
%   A channel that a message leaves out is NaN. DROPPED counts messages whose values can't
%   be given to a channel: they are left out, because a guess would put a voltage under
%   the wrong name.
n = numel(frames.ticks);
c = numel(channels);
codes = NaN(n, c);
counts = zeros(n, 1);

raw = find(frames.len > 0 & ~frames.isFloat);
[values, counts(raw)] = daqifi.internal.unpackVarints(bytes, frames.first(raw), frames.len(raw));
values = (1 - 2 * mod(values, 2)) .* ceil(values / 2);       % zigzag: 0, -1, 1, -2, 2
codes = place(codes, raw, values, counts(raw), frames.mask(raw));

real = find(frames.len > 0 & frames.isFloat);
if ~isempty(real)
    counts(real) = floor(frames.len(real) / 4);
    values = cell(numel(real), 1);
    for i = 1:numel(real)
        from = frames.first(real(i));
        part = bytes(from:from + 4 * counts(real(i)) - 1);
        values{i} = double(typecast(uint8(part(:)'), 'single'))';
    end
    codes = place(codes, real, cat(1, values{:}), counts(real), frames.mask(real));
end

lost = frames.len > 0 & all(isnan(codes), 2) & counts > 0;
dropped = sum(lost);
% The board can send the inputs and the digital lines of one moment in two messages.
digital = frames.digital;
hasInputs = counts > 0 & ~lost;
pair = find(frames.ticks(1:end-1) == frames.ticks(2:end) & hasInputs(1:end-1) ~= hasInputs(2:end) ...
    & isnan(digital(1:end-1)) ~= isnan(digital(2:end)) & ~lost(1:end-1) & ~lost(2:end));
second = false(n, 1);
for i = pair'
    if hasInputs(i + 1)
        codes(i, :) = codes(i + 1, :);
        frames.isFloat(i) = frames.isFloat(i + 1);
    else
        digital(i) = digital(i + 1);
    end
    second(i + 1) = true;
end
keep = ~second & ~(lost & isnan(digital));
ticks = frames.ticks(keep);
codes = codes(keep, :);
isFloat = frames.isFloat(keep);
digital = digital(keep);
end

function codes = place(codes, rows, values, counts, masks)
c = size(codes, 2);
starts = cumsum([0; counts(1:end-1)]);
full = counts == c & masks == 0 & c > 0;
if any(full)
    from = bsxfun(@plus, starts(full), 1:c);
    codes(rows(full), :) = reshape(values(from), [], c);
end
% From firmware 3.10.0, a message with fewer values says which channels it has.
for i = find(~full & masks > 0)'
    columns = find(bitget(masks(i), 1:32));
    if numel(columns) == counts(i) && columns(end) <= c
        codes(rows(i), columns) = values(starts(i) + (1:counts(i)))';
    end
end
end
