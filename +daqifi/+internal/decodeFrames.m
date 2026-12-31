function [frames, used, skipped, infos] = decodeFrames(bytes)
%DECODEFRAMES Find the messages of a DAQiFi stream or recording.
%   BYTES is a row of doubles from 0 to 255, in the board's binary format: each message
%   is a protobuf DaqifiOutMessage with its length in front.
%
%   FRAMES describes the messages with samples: ticks, where the values of the inputs are
%   (first, len, isFloat), the mask of the channels in a short message, and the digital
%   lines (NaN when absent). Its bytes, with the length, are FROM to TO. USED is how many bytes were taken. The rest is the start of a
%   message that has not arrived completely. SKIPPED counts bytes that belong to no
%   message. INFOS is a cell array with the bytes of each message about the board.
total = numel(bytes);
bodies = zeros(1, 1024);
ends = zeros(1, 1024);
n = 0;
p = 1;
skipped = 0;
synced = true;
while p <= total
    [state, body, last] = messageAt(bytes, p, total);
    if state > 0 && ~synced && last < total
        % After damaged bytes, believe a message only when another one follows it.
        state = min(state, messageAt(bytes, last + 1, total) * 2);
    end
    if state == 0
        skipped = skipped + 1;
        p = p + 1;
        synced = false;
        continue
    elseif state == 1
        break
    end
    synced = true;
    n = n + 1;
    if n > numel(bodies)
        bodies(2 * n) = 0;
        ends(2 * n) = 0;
    end
    bodies(n) = body;
    ends(n) = last;
    p = last + 1;
end
used = p - 1;
bodies = bodies(1:n)';
ends = ends(1:n)';

ticks = zeros(n, 1);
first = ones(n, 1);
len = zeros(n, 1);
isFloat = false(n, 1);
mask = zeros(n, 1);
digital = NaN(n, 1);
isInfo = false(n, 1);
isBad = false(n, 1);
at = bodies;
open = (1:n)';
while ~isempty(open)
    [tag, value] = daqifi.internal.readVarints(bytes, at(open));
    field = floor(tag / 8);
    type = mod(tag, 8);
    where = value;                       % after the tag
    [value, after] = daqifi.internal.readVarints(bytes, where);
    fixed = type == 5;
    value(fixed) = 0;
    after(fixed) = where(fixed) + 4;
    fixed = type == 1;
    value(fixed) = 0;
    after(fixed) = where(fixed) + 8;
    packed = type == 2;
    next = after;
    next(packed) = after(packed) + value(packed);
    bad = isnan(tag) | isnan(value) | field == 0 | ~(type == 0 | type == 1 | type == 2 | type == 5) ...
        | next > ends(open) + 1;

    hit = ~bad & field == 1 & type == 0;
    ticks(open(hit)) = value(hit);
    hit = ~bad & (field == 2 | field == 3) & packed & value > 0;
    first(open(hit)) = after(hit);
    len(open(hit)) = value(hit);
    isFloat(open(hit)) = field(hit) == 3;
    hit = ~bad & field == 5 & packed & value > 0;
    lines = zeros(size(value));
    for k = 1:4
        more = hit & value >= k;
        lines(more) = lines(more) + reshape(bytes(after(more) + k - 1), [], 1) * 256 ^ (k - 1);
    end
    digital(open(hit)) = lines(hit);
    hit = ~bad & field == 76 & type == 0;
    mask(open(hit)) = value(hit);
    isInfo(open(~bad & field >= 16 & field ~= 76)) = true;

    isBad(open(bad)) = true;
    at(open) = next;
    open = open(~bad & next <= ends(open));
end

infos = cell(1, 0);
for i = find(isInfo & ~isBad)'
    infos{end + 1} = bytes(bodies(i):ends(i)); %#ok<AGROW>
end
lengthBytes = 1 + (ends - bodies + 1 >= 128);
skipped = skipped + sum(ends(isBad) - bodies(isBad) + 1 + lengthBytes(isBad));
keep = ~isBad & ~isInfo & (len > 0 | ~isnan(digital));
frames = struct('ticks', ticks(keep), 'first', first(keep), 'len', len(keep), ...
    'isFloat', isFloat(keep), 'mask', mask(keep), 'digital', digital(keep), ...
    'from', bodies(keep) - 1, 'to', ends(keep));     % a sample has one byte for its length
end

function [state, body, last] = messageAt(bytes, p, total)
% State 0: no message starts here. 1: maybe, but its end is missing. 2: yes.
state = 0;
body = 0;
last = 0;
size = bytes(p);
body = p + 1;
if size >= 128
    if p == total
        state = 1;
        return
    end
    if bytes(p + 1) >= 128
        return                           % no message is longer than 16383 bytes
    end
    size = size - 128 + 128 * bytes(p + 1);
    body = p + 2;
end
if size < 2
    return
end
last = body + size - 1;
if body > total
    state = 1;
    return
end
tag = bytes(body);
% A sample starts with its time (field 1), or with values when the time is 0.
isSample = tag == 8 || tag == 18 || tag == 26 || tag == 42;
isInfo = tag >= 128 && (body == total || (bytes(body + 1) >= 1 && bytes(body + 1) <= 5));
% Even 16 inputs and the digital lines take less than 100 bytes.
if ~(isSample && size < 128) && ~(isInfo && size <= 4096)
    return
end
state = 1 + (last <= total);
end
