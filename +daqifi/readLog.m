function rec = readLog(file, info)
%READLOG Read a DAQiFi recording from a file.
%   REC = daqifi.readLog(FILE) reads a recording from the board's SD card (.bin, .csv or
%   .json), or a CSV file that the DAQiFi app exported or that DAQiFi Live saved.
%
%   REC.time     seconds since the first sample, one row for each sample
%   REC.data     the values, one column for each channel
%   REC.channels the input numbers, and REC.names what each column is called
%   REC.digital  the 16 digital lines as 0 and 1, or [] when they were not recorded
%   REC.unit     'V', 'code' when the file says too little to convert to volts, 'unknown' when
%                it does not say what the values are, 'mixed' when the columns differ
%   REC.units    the unit of each column
%   REC.rate     samples in a second
%   REC.missing  how many samples are missing between the first and the last
%   REC.board    model, serial number and firmware version, where the file has them
%
%   A .bin recording holds the codes of the converter and no calibration. For a Nyquist 1
%   they are converted with its nominal range of 0 to 5 V. To use the calibration of your
%   board, connect it and pass its description:
%
%       b = daqifi.Board("COM5");
%       rec = daqifi.readLog("log.bin", b.Info);
%
%   Example:
%       rec = daqifi.readLog("log_20261227_205346.bin");
%       plot(rec.time, rec.data)
%       legend(rec.names)
%
%   See also daqifi.Board, daqifi.toTimetable.
file = char(file);
fid = fopen(file, 'r');
if fid < 0
    error('daqifi:FileNotFound', 'The file "%s" can''t be opened.', file);
end
bytes = fread(fid, Inf, '*uint8')';
fclose(fid);
if isempty(bytes)
    error('daqifi:EmptyRecording', 'The file "%s" is empty.', file);
end
marker = uint8('__END_OF_FILE__');       % the board's sign for the end of a transfer
if numel(bytes) >= numel(marker) && isequal(bytes(end - numel(marker) + 1:end), marker)
    bytes = bytes(1:end - numel(marker));
end
if nargin < 2
    info = [];
end

if any(bytes(1:min(end, 2000)) < 9)
    rec = readBinary(double(bytes), file, info);
else
    if numel(bytes) > 3 && isequal(bytes(1:3), uint8([239 187 191]))
        bytes = bytes(4:end);            % the byte order mark
    end
    text = native2unicode(bytes, 'UTF-8');
    start = text(1:min(end, 2000));
    if start(1) == '{'
        rec = readJson(text, file);
    elseif start(1) == '#' || ~isempty(regexp(start, '^(timestamp,|(ain|ch)\d+_ts,|dio_ts,)', 'once'))
        rec = readBoardCsv(text, file);
    elseif ~isempty(regexp(start, '^"?(Time|Relative Time \(s\)|time_s( simulated)?)"?[,;\t]', 'once'))
        rec = readAppCsv(text, file);
    else
        error('daqifi:NotARecording', 'The file "%s" is not a DAQiFi recording.', file);
    end
end
if isempty(rec.time)
    error('daqifi:EmptyRecording', 'The file "%s" has no samples.', file);
end
if rec.skippedBytes > 0
    warning('daqifi:DamagedRecording', ...
        '%d bytes of "%s" are damaged and were left out. Samples may be missing there.', rec.skippedBytes, file);
end
end

function rec = readBinary(bytes, file, given)
[frames, used, skipped, infos] = daqifi.internal.decodeFrames(bytes);
if isempty(frames.ticks)
    error('daqifi:NotARecording', 'The file "%s" is not a DAQiFi recording.', file);
end
info = daqifi.internal.decodeInfo([]);
if ~isempty(infos)
    info = daqifi.internal.decodeInfo(infos{1});
end
tickHz = info.tickHz;
channels = info.enabled;
if ~isempty(given)
    if ~isempty(info.serial) && ~isempty(given.serial) && ~strcmp(info.serial, given.serial)
        error('daqifi:OtherBoard', ...
            'The recording is from another board, so this board''s calibration does not fit it.');
    end
    scale = given;
else
    scale = info;
end
if tickHz == 0
    if isempty(given) || given.tickHz == 0
        error('daqifi:NoClock', 'The file "%s" does not say how fast the board''s clock ran.', file);
    end
    tickHz = given.tickHz;
end
if isempty(channels) && any(frames.len > 0)
    % Older firmware does not name the channels. Then they are counted from 0.
    whole = frames.len > 0 & frames.mask == 0;
    sizes = frames.len(whole);
    if ~all(frames.isFloat(whole))
        [~, sizes] = daqifi.internal.unpackVarints(bytes, frames.first(whole), frames.len(whole));
    else
        sizes = sizes / 4;
    end
    channels = 0:max(sizes) - 1;
    warning('daqifi:UnnamedChannels', ...
        ['The recording does not say which inputs it holds. They are numbered from AI0, so check ' ...
        'the names if you recorded other ones.']);
end
[ticks, codes, isFloat, digital, dropped] = daqifi.internal.framesToRows(bytes, frames, channels);
warnDropped(dropped);
[data, unit, scaling] = daqifi.internal.toVolts(codes, channels, scale);
data(isFloat, :) = codes(isFloat, :);     % these are volts already
if all(isFloat)
    unit = 'V';
    scaling = 'calibrated';
end
if strcmp(unit, 'code') && ~isempty(channels)
    warning('daqifi:NoCalibration', ...
        ['The recording does not say how to convert its values to volts. They are the codes of the ' ...
        'converter. Pass the Info of your board as the second input to convert them.']);
end
time = daqifi.internal.ticksToSeconds(ticks, tickHz, []);
rec = daqifi.internal.makeRecording(time, data, channels, namesOf(channels), digital, unit, [], info, file);
rec.scaling = scaling;
rec.skippedBytes = skipped + numel(bytes) - used;
end

function rec = readBoardCsv(text, file)
info = daqifi.internal.decodeInfo([]);
info.model = firstToken(text, '^# Device: *([^\r\n]*)');
info.serial = firstToken(text, '^# Serial Number: *(\w+)');
info.tickHz = str2double(firstToken(text, '^# Timestamp Tick Rate: *(\d+)'));
stated = firstToken(text, '^# Units: *(\w+)');
[from, to] = regexp(text, '^(timestamp|(ain|ch)\d+_ts|dio_ts),[^\r\n]*', 'start', 'end', 'once', 'lineanchors');
if isempty(from)
    error('daqifi:NotARecording', 'The file "%s" does not name its columns, so it can''t be read.', file);
end
if isnan(info.tickHz) || info.tickHz <= 0
    error('daqifi:NoClock', 'The file "%s" does not say how fast the board''s clock ran.', file);
end
columns = regexp(text(from:to), ',', 'split');
[table, skipped] = readNumbers(text(to + 1:end), numel(columns), ',');

isValue = ~cellfun('isempty', regexp(columns, '^(ain|ch)\d+_val$', 'once'));
channels = cellfun(@(c) str2double(regexp(c, '\d+', 'match', 'once')), columns(isValue));
data = table(:, isValue);
isTime = ~cellfun('isempty', regexp(columns, '(^timestamp|_ts)$', 'once'));
ticks = table(:, isTime);
first = ticks(:, 1);                      % a channel without a value has no time either
for k = 2:size(ticks, 2)
    first(isnan(first)) = ticks(isnan(first), k);
end
digital = NaN(size(table, 1), 1);
if any(strcmp(columns, 'dio_val'))
    digital = table(:, strcmp(columns, 'dio_val'));
end
keep = ~isnan(first);
[data, unit] = textToVolts(data(keep, :), stated, text(to + 1:min(end, to + 4000)), file);
time = daqifi.internal.ticksToSeconds(first(keep), info.tickHz, []);
rec = daqifi.internal.makeRecording(time, data, channels, namesOf(channels), digital(keep), unit, [], info, file);
rec.scaling = scalingOf(unit);
rec.skippedBytes = skipped;
end

function rec = readJson(text, file)
info = daqifi.internal.decodeInfo([]);
info.model = firstToken(text, '"dev": *"([^"]*)"');
info.serial = firstToken(text, '"sn": *"(\w*)"');
info.tickHz = str2double(firstToken(text, '"tick_hz": *(\d+)'));
stated = firstToken(text, '"units": *"(\w*)"');
if isnan(info.tickHz) || info.tickHz <= 0
    error('daqifi:NoClock', 'The file "%s" does not say how fast the board''s clock ran.', file);
end
% A sample is {"ts":…, "ai":[{"ch":0, "val":1.2}, …], "di":[{"ts":0, "mask":…, "val":…}]}.
[at, tokens] = regexp(text, '\{\s*"ts":\s*(\d+),\s*"(?:ai|di)"', 'start', 'tokens');
n = numel(at);
ticks = zeros(0, 1);
if n > 0
    ticks = str2double([tokens{:}])';
end
[valueAt, tokens] = regexp(text, '\{"ch":\s*(\d+),\s*"val":\s*([^}\s]+)\s*\}', 'start', 'tokens');
channels = zeros(1, 0);
data = NaN(n, 0);
if ~isempty(tokens) && n > 0
    tokens = cat(1, tokens{:});
    numbers = str2double(tokens(:, 1));
    values = str2double(tokens(:, 2));    % null gives NaN
    channels = unique(numbers)';
    [~, column] = ismember(numbers, channels);
    row = rowOf(valueAt, at);
    data = NaN(n, numel(channels));
    data(sub2ind(size(data), row(row > 0), column(row > 0))) = values(row > 0);
end
digital = NaN(n, 1);
[lineAt, tokens] = regexp(text, '\{"ts":\s*\d+,\s*"mask":\s*\d+,\s*"val":\s*(\d+)\s*\}', 'start', 'tokens');
if ~isempty(tokens) && n > 0
    row = rowOf(lineAt, at);
    values = str2double([tokens{:}])';
    digital(row(row > 0)) = values(row > 0);
end
sample = '';
if ~isempty(valueAt)
    sample = text(valueAt(1):min(end, valueAt(1) + 4000));
end
[data, unit] = textToVolts(data, stated, regexprep(sample, '"ch":\s*\d+', ''), file);
time = daqifi.internal.ticksToSeconds(ticks, info.tickHz, []);
rec = daqifi.internal.makeRecording(time, data, channels, namesOf(channels), digital, unit, [], info, file);
rec.scaling = scalingOf(unit);
end

function rec = readAppCsv(text, file)
stop = find(text == sprintf('\n'), 1);
header = strtrim(text(1:stop));
delimiter = regexp(header, '^"?(?:Time|Relative Time \(s\)|time_s(?: simulated)?)"?([,;\t])', 'tokens', 'once');
delimiter = delimiter{1};
names = regexp(header, ['("(?:[^"]|"")*"|[^' delimiter ']*)(?:' delimiter '|$)'], 'tokens');
names = strtrim([names{:}]);
names = regexprep(names(~cellfun('isempty', names)), '^"(.*)"$', '$1');
names = strrep(names, '""', '"');
isLive = strncmp(names{1}, 'time_s', 6);
if isLive
    % live.daqifi.com writes "AI0 Pump (V)" and "DIO1 Door". The app writes "Pump [AI0] (V)" and "Door [DIO1] (0/1)".
    names = regexprep(names, '^(AI\d+) (.+) \(V\)$', '$2 [$1] (V)');
    names = regexprep(names, '^(DIO\d+) (.+)$', '$2 [$1]');
end
body = text(stop + 1:end);
if delimiter ~= ','
    body = regexprep(body, '(\d),(\d)', '$1.$2');   % a decimal comma
end
if isLive || strncmp(names{1}, 'Relative', 8)
    [table, skipped] = readNumbers(body, numel(names), delimiter);
    time = table(:, 1);
    data = table(:, 2:end);
else
    % 2026-12-27T20:53:46.1234567-07:00 becomes eight numbers, the last two -07 and -00. The
    % offset can change in a recording, when the clocks change.
    body = regexprep(body, ['^("?\d+-\d+-\d+[T ][\d:.]+)Z?("?' delimiter ')'], '$1+00:00$2', 'lineanchors');
    body = regexprep(body, '^"?(\d+)-(\d+)-(\d+)[T ](\d+):(\d+):([\d.]+)([+-])(\d\d):?(\d\d)"?', ...
        strrep('$1,$2,$3,$4,$5,$6,$7$8,$7$9', ',', delimiter), 'lineanchors');
    [table, skipped] = readNumbers(body, numel(names) + 7, delimiter);
    days = datenum(table(:, 1), table(:, 2), table(:, 3)); %#ok<DATNM>
    time = (days - days(1)) * 86400 + (table(:, 4) - table(:, 7)) * 3600 + ...
        (table(:, 5) - table(:, 8)) * 60 + table(:, 6);
    data = table(:, 9:end);
end
names = names(2:end);
time = time - time(1);
isLine = ~cellfun('isempty', regexp(names, 'DIO\d+\]?( \(0/1\))?$', 'once'));
channels = NaN(1, numel(names));
for k = find(~isLine)
    number = regexp(names{k}, 'AI(\d+)\]?( \([^)]*\))?$', 'tokens', 'once');
    if ~isempty(number)
        channels(k) = str2double(number{1});
    end
end
digital = NaN(numel(time), 16);
for k = find(isLine)
    line = str2double(regexp(names{k}, 'DIO(\d+)', 'tokens', 'once'));
    if line < 16
        digital(:, line + 1) = data(:, k);
    end
end
info = daqifi.internal.decodeInfo([]);
rec = daqifi.internal.makeRecording(time, data(:, ~isLine), channels(~isLine), names(~isLine), ...
    digital, 'V', [], info, file);
rec.units = cellfun(@unitOf, rec.names, 'UniformOutput', false);
rec.unit = 'mixed';
if isempty(rec.units)
    rec.unit = 'V';
elseif all(strcmp(rec.units, rec.units{1}))
    rec.unit = rec.units{1};
end
rec.scaling = 'calibrated';
if any(ismember(rec.units, {'code', 'unknown'}))
    rec.scaling = 'none';
end
rec.skippedBytes = skipped;
end

function unit = unitOf(name)
% The app ends the name of a column with its unit: "Light [AI5] (V)", "AI5 (raw counts)". Older
% versions name no unit. In "Temp (AI3)" the brackets hold the input.
unit = regexp(name, ' \(([^()]+)\)$', 'tokens', 'once');
if isempty(unit) || ~isempty(regexp(unit{1}, '^AI\d+$', 'once'))
    unit = 'unknown';
elseif strcmp(unit{1}, 'raw counts')
    unit = 'code';
else
    unit = unit{1};
end
end

function [table, skipped] = readNumbers(text, columns, delimiter)
% Rows of numbers. An empty field is NaN. A last row that was cut off is left out.
text = strrep(text, sprintf('\r'), '');
lines = regexp(text, '\n', 'split');
lines = lines(~cellfun('isempty', lines));
fields = cellfun(@(l) sum(l == delimiter), lines) + 1;
good = fields == columns;
skipped = sum(cellfun('length', lines(~good)));
text = [strjoin(lines(good), sprintf('\n')) sprintf('\n')];
cells = textscan(text, repmat('%f', 1, columns), 'Delimiter', delimiter, 'EmptyValue', NaN, ...
    'CollectOutput', true);
table = cells{1};
if size(table, 1) ~= sum(good)
    error('daqifi:NotARecording', 'Row %d of the recording has something else than numbers.', size(table, 1) + 1);
end
end

function [data, unit] = textToVolts(data, stated, sample, file)
% From firmware 3.10.0 a recording names its unit. Before, only a decimal point tells volts.
if isempty(stated) && ~isempty(regexp(sample, '\d\.\d', 'once'))
    stated = 'V';
end
switch stated
    case 'V'
        unit = 'V';
    case 'mV'
        data = data / 1000;
        unit = 'V';
    case 'raw'
        unit = 'code';
    case ''
        unit = 'unknown';
        if ~isempty(data)
            warning('daqifi:UnknownUnit', ['"%s" does not say if its whole numbers are millivolts or ' ...
                'codes of the converter. They are left as they are.'], file);
        end
    otherwise
        error('daqifi:UnknownUnit', 'The values of "%s" are in "%s", which is not known here.', file, stated);
end
end

function scaling = scalingOf(unit)
scaling = 'none';
if strcmp(unit, 'V')
    scaling = 'calibrated';
end
end

function row = rowOf(positions, starts)
% The number of the last start at or before each position.
[~, order] = sort([starts(:); positions(:)]);
isStart = order <= numel(starts);
count = cumsum(isStart);
row = zeros(numel(starts) + numel(positions), 1);
row(order) = count;
row = row(numel(starts) + 1:end);
end

function names = namesOf(channels)
names = arrayfun(@(c) sprintf('AI%d', c), channels, 'UniformOutput', false);
end

function token = firstToken(text, pattern)
token = regexp(text(1:min(end, 2000)), pattern, 'tokens', 'once', 'lineanchors');
if isempty(token)
    token = '';
else
    token = strtrim(token{1});
end
end

function warnDropped(dropped)
if dropped > 0
    warning('daqifi:ShortMessages', ...
        '%d samples were left out, because the board did not say which inputs their values belong to.', dropped);
end
end
