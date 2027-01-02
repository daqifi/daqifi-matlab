function run_tests(only)
%RUN_TESTS Test the DAQiFi package. It needs no board.
%   RUN_TESTS runs all tests, RUN_TESTS("record") those with "record" in their name.
%   It works in MATLAB and in GNU Octave with its instrument-control package. A simulated
%   board (simulated_board.py) runs beside it, so Python 3 must be installed.
here = fileparts(mfilename('fullpath'));
addpath(fileparts(here));
if isOctave()
    pkg('load', 'instrument-control');
end
names = regexp(fileread([mfilename('fullpath') '.m']), 'function (test_\w+)\(\)', 'tokens');
names = [names{:}];
if nargin > 0
    names = names(~cellfun('isempty', strfind(names, char(only)))); %#ok<STRCL1>
end
failed = 0;
for k = 1:numel(names)
    warning('off', 'all');
    try
        feval(names{k});
        fprintf('pass  %s\n', names{k});
    catch problem
        failed = failed + 1;
        fprintf('FAIL  %s: %s\n', names{k}, problem.message);
        for s = problem.stack(1:min(end, 3))'
            fprintf('        %s, line %d\n', s.name, s.line);
        end
    end
    warning('on', 'all');
end
fprintf('%d of %d tests passed.\n', numel(names) - failed, numel(names));
if failed > 0
    error('daqifi:TestsFailed', '%d tests failed.', failed);
end
end

% Recordings from an SD card

function test_binary_recording_equals_the_csv_of_the_same_board()
bin = daqifi.readLog(fixture('sd_bin_firmware_3_10_0.bin'));
check(numel(bin.time) == 490 && isequal(bin.channels, [0 1 2]) && isequal(bin.names, {'AI0', 'AI1', 'AI2'}));
check(strcmp(bin.unit, 'V') && strcmp(bin.scaling, 'nominal') && bin.rate == 100 && bin.missing == 0);
check(strcmp(bin.board.model, 'Nq1') && strcmp(bin.board.serial, '0123456789ABCDEF'));
check(strcmp(bin.board.firmware, '3.10.0') && isempty(bin.digital) && bin.skippedBytes == 0);
near(bin.time(end), 4.89, 1e-9);
near(bin.data(1, :), [9 13 0] * 5 / 4096, 1e-12);
csv = daqifi.readLog(fixture('sd_csv_firmware_3_10_0.csv'));
check(isequal(csv.channels, [0 1 2]) && csv.rate == 100 && strcmp(csv.unit, 'V'));
near(csv.data(1, :), [0.0122 0.0159 0], 1e-12);
near(mean(bin.data), mean(csv.data), 0.003);
end

function test_binary_recording_uses_the_calibration_of_the_board()
info = daqifi.internal.decodeInfo([]);
info.serial = '0123456789ABCDEF';
info.resolution = 4096;
info.range = 5 * ones(1, 16);
info.calM = 2 * ones(1, 16);
info.calB = [0 1 0];
rec = daqifi.readLog(fixture('sd_bin_firmware_3_10_0.bin'), info);
near(rec.data(1, :), [9 13 0] * 10 / 4096 + [0 1 0], 1e-12);
check(strcmp(rec.scaling, 'calibrated'));
info.serial = 'FFFFFFFFFFFFFFFF';
fails('daqifi:OtherBoard', @() daqifi.readLog(fixture('sd_bin_firmware_3_10_0.bin'), info));
end

function test_damaged_binary_recording_keeps_the_rest()
bytes = readBytes(fixture('sd_bin_firmware_3_10_0.bin'));
whole = daqifi.readLog(fixture('sd_bin_firmware_3_10_0.bin'));
bytes(2000:2100) = 255;
rec = daqifi.readLog(temporary('.bin', bytes));
check(rec.skippedBytes > 90 && numel(rec.time) >= 478 && numel(rec.time) < 490 && rec.missing >= 1);
near(rec.time(end), whole.time(end), 1e-9);
near(rec.data(end, :), whole.data(end, :), 0);
rec = daqifi.readLog(temporary('.bin', bytes(1:1500)));        % cut off in a message
near(rec.data, whole.data(1:numel(rec.time), :), 0);
end

function test_clock_that_starts_again_at_zero()
[s, clock] = daqifi.internal.ticksToSeconds([4294967290; 4], 10, []);
near(s, [0; 1], 1e-12);
near(daqifi.internal.ticksToSeconds([14; 13], 10, clock), [2; 1.9], 1e-12);
end

function test_older_csv_with_decimal_points_is_in_volts()
rec = daqifi.readLog(fixture('sd_csv_firmware_p4_sample.csv'));
check(isequal(size(rec.data), [434 4]) && strcmp(rec.unit, 'V') && rec.rate == 200);
near(rec.data(1, :), [0.0012 0.0024 0 0], 1e-12);
end

function test_whole_numbers_without_a_unit_are_not_called_volts()
for file = {'sd_csv_pattern_mv.csv', 'sd_csv_pattern_raw.csv', 'sd_json_firmware_sample.json'}
    rec = daqifi.readLog(fixture(file{1}));
    check(strcmp(rec.unit, 'unknown') && size(rec.data, 2) == 4);
end
near(rec.data(2, :), [1 2 0 0], 0);
check(numel(rec.time) == 216 && rec.rate == 100);
end

function test_csv_with_stated_millivolts_digital_lines_and_empty_fields()
head = sprintf('# Device: Nyquist 1\n# Serial Number: 0123456789ABCDEF\n# Timestamp Tick Rate: 1000 Hz\n');
rec = daqifi.readLog(temporary('.csv', uint8([head sprintf(['# Units: mV\n' ...
    'ain0_ts,ain0_val,ain3_ts,ain3_val,dio_ts,dio_val\n10,1500,10,20,10,5\n,,20,30,20,4\n30,1700,30,40,30,1\n40,18'])])));
check(isequal(rec.channels, [0 3]) && strcmp(rec.unit, 'V') && numel(rec.time) == 3);
near(rec.time, [0; 0.01; 0.02], 1e-12);
near(rec.data, [1.5 0.02; NaN 0.03; 1.7 0.04], 1e-12);
near(rec.digital(:, 1:3), [1 0 1; 0 0 1; 1 0 0], 0);
rec = daqifi.readLog(temporary('.csv', uint8([head sprintf(['# Units: raw\r\n' ...
    'timestamp,ain2_val,dio_ts,dio_val\r\n10,7,10,2\r\n20,8,20,0\r\n'])])));
check(isequal(rec.channels, 2) && strcmp(rec.unit, 'code') && isequal(rec.digital(:, 2), [1; 0]));
near(rec.data, [7; 8], 0);
end

function test_json_with_missing_values_and_digital_lines()
text = ['{"meta":{"dev":"Nyquist 1","sn":"0123456789ABCDEF","tick_hz":1000,"units":"V"}}' sprintf('\n') ...
    '{"ts":5,"ai":[{"ch":1, "val":1.5},{"ch":4, "val":null}],"di":[{"ts":0, "mask":65535, "val":3}]}' sprintf('\n') ...
    '{"ts":15,"ai":[{"ch":4, "val":-0.5}]}' sprintf('\n') '{"ts":25,"di":[{"ts":0, "mask":65535, "val":2}]}'];
rec = daqifi.readLog(temporary('.json', uint8(text)));
near(rec.time, [0; 0.01; 0.02], 1e-12);
near(rec.data, [1.5 NaN; NaN -0.5; NaN NaN], 0);
near(rec.digital(:, 1:2), [1 1; NaN NaN; 0 1], 0);
end

% Files that the app exported

function test_app_export_with_relative_time()
rec = daqifi.readLog(temporary('.csv', uint8(sprintf(['Relative Time (s),AI0 (V),"Light, left [AI5] (V)",DIO1 (0/1)\n' ...
    '0.000,1.25,2.5,0\n0.010,1.26,,1\n0.020,1.27,2.7,1\n']))));
check(isequal(rec.names, {'AI0 (V)', 'Light, left [AI5] (V)'}) && isequal(rec.channels, [0 5]) && rec.rate == 100);
near(rec.data, [1.25 2.5; 1.26 NaN; 1.27 2.7], 1e-12);
near(rec.digital(:, 2), [0; 1; 1], 0);
end

function test_app_export_with_absolute_time_and_semicolons()
rec = daqifi.readLog(temporary('.csv', uint8([239 187 191 double(sprintf(['Time;AI0 (V)\n' ...
    '2026-12-31T23:59:59.9900000-07:00;1,25\n2027-01-01T00:00:00.0000000-07:00;1,5\n' ...
    '2027-01-01T00:00:00.0100000-07:00;-2\n']))])));
near(rec.time, [0; 0.01; 0.02], 1e-6);
near(rec.data, [1.25; 1.5; -2], 1e-12);
end

function test_app_export_when_the_clocks_change()
rec = daqifi.readLog(temporary('.csv', uint8(sprintf(['Time,AI0 (V)\n2026-11-01T01:59:59.0000000-06:00,1\n' ...
    '2026-11-01T01:00:00.0000000-07:00,2\n2026-11-01T08:00:01.0000000Z,3\n2026-11-01T13:30:02.0000000+05:30,4\n']))));
near(rec.time, [0; 1; 2; 3], 1e-6);
near(rec.data, [1; 2; 3; 4], 0);
end

function test_app_export_keeps_the_unit_of_each_column()
rec = daqifi.readLog(temporary('.csv', uint8(sprintf('Relative Time (s),AI5 (raw counts)\n0.0,2048\n0.1,2049\n'))));
check(strcmp(rec.unit, 'code') && isequal(rec.units, {'code'}) && strcmp(rec.scaling, 'none') && isequal(rec.channels, 5));
rec = daqifi.readLog(temporary('.csv', uint8(sprintf(['Relative Time (s),AI0 (V),Oven [AI1] (degC),Temp (AI3),DIO0 (0/1)\n' ...
    '0.0,1,200,3,1\n0.1,2,201,4,0\n']))));
check(strcmp(rec.unit, 'mixed') && isequal(rec.units, {'V', 'degC', 'unknown'}) && isequal(rec.channels(1:2), [0 1]));
rec = daqifi.readLog(temporary('.csv', uint8(sprintf('Relative Time (s),AI0 (V),AI1 (V)\n0.0,1,2\n'))));
check(strcmp(rec.unit, 'V') && isequal(rec.units, {'V', 'V'}) && strcmp(rec.scaling, 'calibrated'));
end

function test_a_file_of_DAQiFi_Live()
rec = daqifi.readLog(temporary('.csv', uint8(sprintf(['time_s,"AI0 Pump, left (V)",AI3 (V),DIO0 Door (1),DIO1\r\n' ...
    '0.000000,0.0000,4.8828,0,1\r\n0.010000,0.0012,,1,1\r\n0.020000,0.0024,4.8804,0,\r\n']))));
check(isequal(rec.names, {'Pump, left [AI0] (V)', 'AI3 (V)'}) && isequal(rec.channels, [0 3]) && rec.rate == 100);
check(strcmp(rec.unit, 'V') && strcmp(rec.scaling, 'calibrated'));
near(rec.data, [0 4.8828; 0.0012 NaN; 0.0024 4.8804], 1e-12);
near(rec.digital(:, 1:2), [0 1; 1 1; 0 NaN], 0);
rec = daqifi.readLog(temporary('.csv', uint8(sprintf('time_s simulated,AI0 simulated (V)\r\n0.0,1.5\r\n0.1,1.6\r\n'))));
check(isequal(rec.names, {'simulated [AI0] (V)'}) && isequal(rec.channels, 0));
fails('daqifi:NotARecording', @() daqifi.readLog(temporary('.csv', uint8('time_sent,AI0 (V)'))));
end

function test_app_export_with_other_names()
% These two files come from the tests of the app.
a = daqifi.readLog(fixture('app_export_absolute.csv'));
r = daqifi.readLog(fixture('app_export_relative.csv'));
check(numel(a.names) == 6 && isequal(a.names, r.names) && isequal(a.channels(1:3), [0 2 10]));
check(strcmp(a.names{5}, ['Rig:' native2unicode(uint8([195 132]), 'UTF-8') ':' ...
    native2unicode(uint8([230 151 165 230 156 172]), 'UTF-8') '-1:a,b']) && all(isnan(a.channels(4:6))));
near(a.data, r.data, 0);
near(a.time, r.time, 1e-6);
near(r.data(2, :), [2.5 NaN -0.000246 20.625 3 -2.5e-300], 1e-12);
end

function test_files_that_are_no_recording()
fails('daqifi:FileNotFound', @() daqifi.readLog('no such file.bin'));
fails('daqifi:EmptyRecording', @() daqifi.readLog(temporary('.bin', uint8([]))));
fails('daqifi:NotARecording', @() daqifi.readLog(temporary('.csv', uint8('name,age'))));
fails('daqifi:NotARecording', @() daqifi.readLog(temporary('.bin', uint8(zeros(1, 500)))));
end

% A board

function test_connect_reads_the_description()
b = connect('');
check(strcmp(b.Info.model, 'Nq1') && strcmp(b.Info.serial, '0123456789ABCDEF') && b.Info.inputs == 16);
near(b.Info.calB(3), 0.002, 1e-9);
delete(b);
end

function test_connect_wakes_a_board_in_standby()
b = connect('--standby');
check(strcmp(b.ask('SYSTem:POWer:STATe?'), '1'));
delete(b);
end

function test_record_gives_calibrated_volts_and_digital_lines()
b = connect('');
rec = b.record([0 1 4], 1000, 2, 'Digital', true);
check(numel(rec.time) == 2000 && rec.missing == 0 && strcmp(rec.unit, 'V') && strcmp(rec.scaling, 'calibrated'));
near(rec.time(end), 1.999, 1e-9);
for k = 1:3
    near(rec.data(:, k), 2.5 + 2 * sin(2 * pi * (rec.channels(k) + 1) * rec.time), 0.001);
end
near(rec.digital(1:10, 1:3), [ones(10, 1), zeros(10, 1), ones(10, 1)], 0);
check(~b.IsStreaming);
rec = b.record(2, 100, 0.5);                                   % a second one, other settings
check(numel(rec.time) == 50 && isempty(rec.digital));
near(rec.data, 2.5 + 2 * sin(2 * pi * 3 * rec.time), 0.001);
delete(b);
end

function test_record_over_a_serial_port()
if ispc()
    return                                                     % no virtual serial ports there
end
b = connect('--serial');
check(b.Address(1) == '/');
rec = b.record([0 15], 500, 1);
check(numel(rec.time) == 500);
near(rec.data(:, 2), 2.5 + 2 * sin(2 * pi * 16 * rec.time), 0.001);
delete(b);
end

function test_record_reports_missing_samples()
b = connect('--lose');
rec = b.record(0, 200, 1);
check(rec.missing == 4 && numel(rec.time) == 196);
near(rec.data, 2.5 + 2 * sin(2 * pi * rec.time), 0.001);
delete(b);
end

function test_record_puts_the_values_of_a_short_message_under_their_channel()
b = connect('--short');
rec = b.record([0 1 2], 200, 1);
check(numel(rec.time) == 200 && sum(isnan(rec.data(:, 1))) == 20);
near(rec.data(:, 2), 2.5 + 2 * sin(2 * pi * 2 * rec.time), 0.001);
near(rec.data(:, 3), 2.5 + 2 * sin(2 * pi * 3 * rec.time), 0.001);
delete(b);
end

function test_record_joins_inputs_and_lines_of_one_moment()
b = connect('--split');
rec = b.record([0 1], 200, 1, 'Digital', true);
check(numel(rec.time) == 200 && ~any(isnan(rec.data(:))) && ~any(any(isnan(rec.digital))));
delete(b);
end

function test_record_joins_a_moment_that_arrives_in_two_reads()
b = connect('--late');
rec = b.record([0 1], 20, 1, 'Digital', true);
check(numel(rec.time) == 20 && ~any(isnan(rec.data(:))) && ~any(any(isnan(rec.digital))));
near(rec.data(:, 1), 2.5 + 2 * sin(2 * pi * rec.time), 0.001);
b.start([0 1], 20, 'Digital', true);
rows = 0;
limit = tic;
while rows < 10 && toc(limit) < 5
    part = b.readStream();
    check(size(part.digital, 1) == numel(part.time) && ~any(isnan(part.digital(:))) && ~any(isnan(part.data(:))));
    rows = rows + numel(part.time);
    pause(0.005);
end
check(rows >= 10);
delete(b);
end

function test_record_keeps_a_last_sample_without_its_lines()
b = connect('--late --end 9');
rec = b.record([0 1], 20, 3, 'Digital', true);
check(numel(rec.time) == 10 && all(isnan(rec.digital(10, :))) && ~any(any(isnan(rec.digital(1:9, :)))));
delete(b);
end

function test_record_goes_on_after_damaged_bytes()
b = connect('--damage');
rec = b.record([0 1], 200, 1);
check(rec.skippedBytes == 35 && numel(rec.time) == 200);
near(rec.data(:, 1), 2.5 + 2 * sin(2 * pi * rec.time), 0.001);
delete(b);
end

function test_record_returns_what_arrived_when_the_stream_ends()
b = connect('--end 99');
rec = b.record(0, 100, 3);
check(numel(rec.time) == 100);
delete(b);
end

function test_record_only_digital_lines()
b = connect('');
rec = b.record([], 100, 0.5, 'Digital', true);
check(numel(rec.time) == 50 && size(rec.data, 2) == 0 && all(rec.digital(:, 1) == 1));
delete(b);
end

function test_read_once()
b = connect('');
v = b.read([0 3]);
check(isequal(size(v), [1 2]) && all(v > 0.49 & v < 4.51));
delete(b);
end

function test_stream_in_parts()
b = connect('');
b.start([0 1], 500);
time = zeros(0, 1);
data = zeros(0, 2);
while numel(time) < 1000
    part = b.readStream();
    time = [time; part.time]; %#ok<AGROW>
    data = [data; part.data]; %#ok<AGROW>
    pause(0.05);
end
near(diff(time), 1 / 500 * ones(numel(time) - 1, 1), 1e-9);
near(data(:, 2), 2.5 + 2 * sin(4 * pi * time), 0.001);
fails('daqifi:Streaming', @() b.setDigital(1, 1));
b.stop();
fails('daqifi:NotStreaming', @() b.readStream());
delete(b);
end

function test_digital_lines_and_pwm()
b = connect('');
b.setDigital(3, true);
check(strcmp(b.ask('DIO:PORt:STATe? 3'), '1'));
check(b.readDigital(0) == 1 && b.readDigital(1) == 0);
b.pwm(0, 1000, 25);
b.pwm(0, 0);
fails('daqifi:Refused', @() b.pwm(9, 1000, 50));
fails('daqifi:BadInput', @() b.setDigital(16, 1));
delete(b);
end

function test_wrong_settings_and_a_refused_rate()
b = connect('');
fails('daqifi:BadInput', @() b.record([0 16], 100, 1));
fails('daqifi:BadInput', @() b.record([1 0], 100, 1));
fails('daqifi:BadInput', @() b.record(0, 0.5, 1));
try
    b.record(0, 30000, 1);
    error('daqifi:Check', 'The board took a rate that is too high.');
catch problem
    check(strcmp(problem.identifier, 'daqifi:Refused'));
    check(~isempty(regexp(problem.message, 'refused to stream: -\d+, "[^"*]+"$', 'once')));
end
check(numel(getfield(b.record(0, 100, 0.2), 'time')) == 20); %#ok<GFLD> % the board still works
delete(b);
end

function test_a_running_board_is_left_alone_unless_asked()
address = startBoard('--running 50');
fails('daqifi:Running', @() daqifi.Board(address));
b = daqifi.Board(address, 'StopRunning', true);
near(numel(getfield(b.record(0, 100, 0.2), 'time')), 20, 0); %#ok<GFLD>
delete(b);
end

% Tools

function b = connect(options)
b = daqifi.Board(startBoard(options));
end

function address = startBoard(options)
here = fileparts(mfilename('fullpath'));
ready = [tempname() '.txt'];
python = 'python3';
if ispc()
    python = 'python';
end
line = sprintf('%s "%s" --port 0 --seconds 60 --ready "%s" %s', python, fullfile(here, 'simulated_board.py'), ready, options);
if ispc()
    system(['start /b "" ' line ' > nul 2>&1']);
else
    system([line ' > /dev/null 2>&1 &']);
end
limit = tic;
while exist(ready, 'file') ~= 2
    if toc(limit) > 20
        error('The simulated board did not start.');
    end
    pause(0.05);
end
address = fileread(ready);
delete(ready);
end

function path = fixture(name)
path = fullfile(fileparts(mfilename('fullpath')), 'fixtures', name);
end

function path = temporary(extension, bytes)
path = [tempname() extension];
fid = fopen(path, 'w');
fwrite(fid, bytes, 'uint8');
fclose(fid);
end

function bytes = readBytes(path)
fid = fopen(path, 'r');
bytes = fread(fid, Inf, '*uint8')';
fclose(fid);
end

function check(condition)
if ~condition
    error('daqifi:Check', 'A check failed.');
end
end

function near(actual, expected, tolerance)
if ~isequal(size(actual), size(expected))
    error('daqifi:Check', 'The size is %s, not %s.', mat2str(size(actual)), mat2str(size(expected)));
end
if ~isequal(isnan(actual), isnan(expected))
    error('daqifi:Check', 'NaN is in other places than expected.');
end
off = max(abs(actual(:) - expected(:)));
if off > tolerance
    error('daqifi:Check', 'Off by %g, and %g is allowed.', off, tolerance);
end
end

function fails(identifier, action)
try
    action();
catch problem
    if ~strcmp(problem.identifier, identifier)
        error('daqifi:Check', 'The error is %s (%s), not %s.', problem.identifier, problem.message, identifier);
    end
    return
end
error('daqifi:Check', 'There is no error, but %s was expected.', identifier);
end

function yes = isOctave()
yes = exist('OCTAVE_VERSION', 'builtin') ~= 0;
end
