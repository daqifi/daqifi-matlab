function [values, counts] = unpackVarints(bytes, first, len)
%UNPACKVARINTS Read the packed varints of many protobuf fields at once.
%   Field i is BYTES(first(i) : first(i)+len(i)-1). VALUES holds the values of all
%   fields in order, and COUNTS how many each field has.
len = len(:);
first = first(:);
counts = zeros(numel(len), 1);
total = sum(len);
values = zeros(0, 1);
if total == 0
    return
end
used = find(len > 0);
% The position in BYTES of each byte of each field, without a loop.
starts = cumsum([1; len(used(1:end-1))]);
step = ones(total, 1);
step(1) = first(used(1));
step(starts(2:end)) = first(used(2:end)) - (first(used(1:end-1)) + len(used(1:end-1)) - 1);
b = bytes(cumsum(step));
b = b(:);
field = zeros(total, 1);
field(starts) = 1;
field = used(cumsum(field));

last = b < 128;
number = cumsum([1; last(1:end-1)]);
firstByte = find([true; last(1:end-1)]);
place = (1:total)' - firstByte(number);
values = accumarray(number, mod(b, 128) .* 128 .^ place);
counts = accumarray(field(last), 1, [numel(len) 1]);
values = values(1:sum(last));
end
