function info = decodeInfo(bytes)
%DECODEINFO Read a message in which the board describes itself.
%   BYTES is one DaqifiOutMessage without its length, a row of doubles from 0 to 255.
bytes = bytes(:)';
info = struct('model', '', 'serial', '', 'firmware', '', 'tickHz', 0, 'inputs', 0, ...
    'enabled', [], 'resolution', 0, 'range', [], 'scale', [], 'calM', [], 'calB', []);
p = 1;
while p <= numel(bytes)
    [tag, p] = daqifi.internal.readVarints(bytes, p);
    [value, after] = daqifi.internal.readVarints(bytes, p);
    switch mod(tag, 8)
        case 0
            data = bytes(p:after - 1);
            p = after;
        case 1
            data = bytes(p:min(p + 7, end));
            p = p + 8;
        case 2
            data = bytes(after:min(after + value - 1, end));
            p = after + value;
        case 5
            data = bytes(p:min(p + 3, end));
            p = p + 4;
        otherwise
            break
    end
    if isnan(p)
        break
    end
    switch floor(tag / 8)
        case 16, info.tickHz = value;
        case 17, info.inputs = value;
        case 22
            bits = zeros(1, 0);
            for k = 1:numel(data)
                bits = [bits, bitget(data(k), 1:8)]; %#ok<AGROW>
            end
            info.enabled = find(bits) - 1;
        case 25, info.range = [info.range, floats(data)];
        case 27, info.resolution = value;
        case 29, info.scale = [info.scale, floats(data)];
        case 31, info.calM = [info.calM, floats(data)];
        case 32, info.calB = [info.calB, floats(data)];
        case 66, info.model = char(data);
        case 68, info.firmware = char(data);
        case 69
            % 64 bits, more than a double holds, so it is put together from its 7-bit groups.
            serial = uint64(0);
            for k = numel(data):-1:1
                serial = bitor(bitshift(serial, 7), uint64(mod(data(k), 128)));
            end
            info.serial = sprintf('%08X%08X', double(bitshift(serial, -32)), ...
                double(bitand(serial, uint64(4294967295))));
    end
end
end

function values = floats(data)
data = data(1:4 * floor(numel(data) / 4));
values = double(typecast(uint8(data), 'single'));
values = values(:)';
end
