function [values, next] = readVarints(bytes, positions)
%READVARINTS Read one protobuf varint at each position.
%   BYTES is a row of doubles from 0 to 255. NEXT is the position after each varint.
%   A varint that runs past the end of BYTES, or is longer than 10 bytes, gives NaN.
values = zeros(size(positions));
next = positions;
open = true(size(positions));
for k = 0:9
    here = find(open);
    if isempty(here)
        return
    end
    past = next(here) > numel(bytes);
    values(here(past)) = NaN;
    open(here(past)) = false;
    here = here(~past);
    b = reshape(bytes(next(here)), size(here));
    values(here) = values(here) + mod(b, 128) * 128 ^ k;
    next(here) = next(here) + 1;
    open(here(b < 128)) = false;
end
values(open) = NaN;
end
