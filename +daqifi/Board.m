classdef Board < handle
%BOARD A DAQiFi Nyquist board, over USB or WiFi.
%   B = daqifi.Board(PORT) connects over USB. PORT is a name from serialportlist, such as
%   "COM5" or "/dev/ttyACM0".
%
%   B = daqifi.Board(ADDRESS) connects over WiFi. ADDRESS is the IP address of the board,
%   such as "192.168.1.20". The DAQiFi app shows it.
%
%   B = daqifi.Board(..., "StopRunning", true) stops a stream or an SD card recording that
%   the board is already doing. Without it, such a board gives an error and goes on.
%
%   Example:
%       b = daqifi.Board("COM5");
%       v = b.read(0)                       % volts at AI0, once
%       rec = b.record([0 1], 1000, 10);    % AI0 and AI1, 1000 Hz, 10 seconds
%       plot(rec.time, rec.data)
%       clear b                             % disconnect
%
%   Methods: read, record, start, readStream, stop, setDigital, readDigital, pwm, command, ask.
%
%   See also daqifi.readLog, daqifi.toTimetable.

    properties (SetAccess = private)
        Address = ''        % the port or IP address
        Info = []           % what the board says about itself, with its calibration
        IsStreaming = false
    end

    properties (Access = private)
        Link = []
        Interface = 0       % where a stream goes: 0 is USB, 1 is WiFi
        Channels = []
        Digital = false
        Rate = 0
        Buffer = zeros(1, 0)
        Clock = []
        HasData = false
    end

    methods
        function obj = Board(address, varargin)
            stopRunning = false;
            if numel(varargin) == 2 && strcmpi(char(varargin{1}), 'StopRunning')
                stopRunning = logical(varargin{2});
            elseif ~isempty(varargin)
                error('daqifi:BadInput', 'The only option is "StopRunning", with true or false.');
            end
            obj.Address = char(address);
            host = regexp(obj.Address, '^(\d+\.\d+\.\d+\.\d+)(?::(\d+))?$', 'tokens', 'once');
            if isempty(host)
                obj.Link = serialport(obj.Address, 115200);
                setDTR(obj.Link, true);
            else
                port = 9760;
                if numel(host) > 1 && ~isempty(host{2})
                    port = str2double(host{2});
                end
                obj.Link = tcpclient(host{1}, port);
                obj.Interface = 1;
            end
            obj.findSession(stopRunning);
            obj.writeLine('SYSTem:ECHO -1');
            pause(0.2);
            obj.discard();
            obj.wake();
            obj.clearErrors();
            obj.Info = obj.readInfo();
        end

        function delete(obj)
            if obj.IsStreaming
                try
                    obj.stop();
                catch
                    % The board is gone, so there is nothing to stop.
                end
            end
            obj.Link = [];
        end

        function volts = read(obj, channels)
            %READ The voltage at each of CHANNELS, once.
            %   V = B.READ([0 1]) reads AI0 and AI1. V has one value for each channel.
            channels = obj.checkChannels(channels);
            rec = obj.capture(channels, 100, 0.05, false);
            volts = NaN(1, numel(channels));
            for k = 1:numel(channels)
                column = rec.data(~isnan(rec.data(:, k)), k);
                if ~isempty(column)
                    volts(k) = column(end);
                end
            end
        end

        function rec = record(obj, channels, rate, duration, varargin)
            %RECORD Record for a number of seconds.
            %   REC = B.RECORD([0 1], 1000, 10) records AI0 and AI1 at 1000 Hz for 10 seconds.
            %   REC = B.RECORD(..., "Digital", true) also records the digital lines.
            %   daqifi.readLog describes the fields of REC.
            rec = obj.capture(channels, rate, duration, digitalOption(varargin));
            if rec.missing > 0
                warning('daqifi:MissingSamples', ['%d samples did not arrive. Use a lower rate or fewer ' ...
                    'channels, or USB in place of WiFi.'], rec.missing);
            end
        end

        function start(obj, channels, rate, varargin)
            %START Start a stream, and return at once. Get its samples with readStream.
            %   B.START([0 1], 100) streams AI0 and AI1 at 100 Hz.
            %   B.START(..., "Digital", true) also streams the digital lines.
            obj.requireIdle();
            digital = digitalOption(varargin);
            channels = obj.checkChannels(channels, digital);
            if ~(isscalar(rate) && rate >= 1 && rate == round(rate))
                error('daqifi:BadInput', 'The rate must be a whole number of samples in a second, 1 or more.');
            end
            % With the card still on, the firmware can write a stream over the last recording.
            obj.command('SYSTem:STORage:SD:ENAble 0');
            obj.command(sprintf('SYSTem:STReam:INTerface %d', obj.Interface));
            obj.command('SYSTem:STReam:FORmat 0');
            obj.command(sprintf('DIO:PORt:ENAble %d', digital));
            obj.command(sprintf('ENAble:VOLTage:DC %d', sum(2 .^ channels)));
            obj.Channels = channels;
            obj.Digital = digital;
            obj.Rate = double(rate);
            obj.Buffer = zeros(1, 0);
            obj.Clock = [];
            obj.HasData = false;
            obj.discard();
            obj.IsStreaming = true;
            obj.writeLine(sprintf('SYSTem:StartStreamData %d', rate));
        end

        function rec = readStream(obj)
            %READSTREAM The samples that arrived since the last call.
            %   REC has the same fields as a recording. REC.time goes on from call to call, and
            %   REC.missing counts only the samples missing inside this part.
            if ~obj.IsStreaming
                error('daqifi:NotStreaming', 'No stream is running. Start one with start.');
            end
            rec = obj.takeSamples(false);
        end

        function stop(obj)
            %STOP Stop the stream. Samples that were not read are lost.
            if ~obj.IsStreaming
                return
            end
            obj.IsStreaming = false;
            obj.endSession();
        end

        function setDigital(obj, line, value)
            %SETDIGITAL Make a digital line an output, and set it to 0 or 1.
            line = checkLine(line);
            obj.requireIdle();
            obj.command(sprintf('DIO:PORt:DIRection %d,1', line));
            obj.command(sprintf('DIO:PORt:STATe %d,%d', line, logical(value)));
        end

        function value = readDigital(obj, line)
            %READDIGITAL Make a digital line an input, and read it.
            line = checkLine(line);
            obj.requireIdle();
            obj.command(sprintf('DIO:PORt:DIRection %d,0', line));
            value = str2double(obj.ask(sprintf('DIO:PORt:STATe? %d', line)));
            if isnan(value)
                error('daqifi:NoAnswer', 'The board did not say what DIO%d is.', line);
            end
        end

        function pwm(obj, line, frequency, duty)
            %PWM Put a square wave on a digital line. PWM(LINE, 0) switches it off.
            %   B.PWM(0, 1000, 25) gives 1000 Hz, high for 25 percent of the time.
            line = checkLine(line);
            obj.requireIdle();
            if frequency == 0
                obj.command(sprintf('PWM:CHannel:ENable %d,0', line));
                return
            end
            obj.command(sprintf('PWM:CHannel:FREQuency %d,%d', line, round(frequency)));
            obj.command(sprintf('PWM:CHannel:DUTY %d,%d', line, round(duty)));
            obj.command(sprintf('PWM:CHannel:ENable %d,1', line));
        end

        function command(obj, text)
            %COMMAND Send a SCPI command, and give an error when the board refuses it.
            obj.requireIdle();
            obj.clearErrors();              % an older one would be taken for this command's
            obj.writeLine(char(text));
            answer = obj.ask('SYSTem:ERRor?', '^-?\d+,');
            if isempty(answer)
                error('daqifi:NoAnswer', 'The board does not answer.');
            elseif isempty(regexp(answer, '^0,', 'once'))
                error('daqifi:Refused', 'The board refused "%s": %s', char(text), answer);
            end
        end

        function answer = ask(obj, question, pattern)
            %ASK Send a SCPI question, and return the first line of the answer.
            %   ANSWER is '' when nothing comes within 2 seconds.
            obj.requireIdle();
            if nargin < 3
                pattern = '.';
            end
            obj.discard();
            obj.writeLine(char(question));
            answer = '';
            text = '';
            limit = tic;
            while toc(limit) < 2
                text = [text, printable(obj.take())]; %#ok<AGROW>
                lines = regexp(text, '[\r\n]+', 'split');
                for k = 1:numel(lines) - 1
                    line = strtrim(regexprep(lines{k}, '^(DAQiFi> ?)+', ''));
                    if ~isempty(line) && ~strncmp(line, '**ERROR', 7) && ~isempty(regexp(line, pattern, 'once'))
                        answer = line;
                        return
                    end
                end
                pause(0.005);
            end
        end
    end

    methods (Access = private)
        function rec = capture(obj, channels, rate, duration, digital)
            if ~(isscalar(duration) && duration > 0)
                error('daqifi:BadInput', 'The duration must be more than 0 seconds.');
            end
            obj.start(channels, rate, 'Digital', digital);
            cleanup = onCleanup(@() obj.stop());   % also after Ctrl+C
            wanted = max(1, round(duration * rate));
            last = (wanted - 1) / rate;
            parts = {};
            silent = tic;
            while true
                ended = toc(silent) > 5 + 1 / rate;
                part = obj.takeSamples(ended);
                if ~isempty(part.time)
                    parts{end + 1} = part; %#ok<AGROW>
                    silent = tic;
                    if part.time(end) >= last - 0.25 / rate
                        break
                    end
                elseif ended
                    if isempty(parts)
                        error('daqifi:NoData', 'The board started, but no samples arrive.');
                    end
                    warning('daqifi:StreamEnded', ...
                        'The samples stopped after %.1f seconds. This is what arrived.', parts{end}.time(end));
                    break
                end
                pause(0.01);
            end
            clear cleanup
            parts = [parts{:}];
            time = cat(1, parts.time);
            keep = time < last + 0.5 / rate;
            digitalRows = cat(1, parts.digital);
            if digital
                digitalRows = digitalRows(keep, :);
            end
            data = cat(1, parts.data);
            rec = daqifi.internal.makeRecording(time(keep), data(keep, :), obj.Channels, parts(1).names, ...
                digitalRows, 'V', obj.Rate, obj.Info, obj.Address);
            rec.scaling = parts(1).scaling;
            rec.skippedBytes = sum([parts.skippedBytes]);
        end

        function rec = takeSamples(obj, final)
            % FINAL also takes a sample whose digital lines, or inputs, did not arrive yet.
            obj.Buffer = [obj.Buffer, obj.take()];
            [frames, used, skipped] = daqifi.internal.decodeFrames(obj.Buffer);
            if isempty(frames.ticks) && ~obj.HasData
                refusal = regexp(printable(obj.Buffer), '\*\*ERROR[^\r\n]*(?=[\r\n])', 'match', 'once');
                if ~isempty(refusal)
                    obj.stop();
                    error('daqifi:Refused', 'The board refused to stream: %s', ...
                        regexprep(refusal, '^\*\*ERROR: *', ''));
                end
            end
            held = zeros(1, 0);
            isHalf = (frames.len > 0) == isnan(frames.digital);
            if ~final && obj.Digital && ~isempty(obj.Channels) && ~isempty(isHalf) && isHalf(end) ...
                    && ~(numel(isHalf) > 1 && isHalf(end - 1) && frames.ticks(end - 1) == frames.ticks(end))
                % The other half of this sample can be in the next bytes, so it waits for them.
                held = obj.Buffer(frames.from(end):frames.to(end));
                frames = structfun(@(column) column(1:end - 1), frames, 'UniformOutput', false);
            end
            [ticks, codes, isFloat, digital, dropped] = ...
                daqifi.internal.framesToRows(obj.Buffer, frames, obj.Channels);
            obj.Buffer = [held, obj.Buffer(used + 1:end)];
            obj.HasData = obj.HasData || ~isempty(ticks);
            if dropped > 0
                warning('daqifi:ShortMessages', ['%d samples were left out, because the board did not say ' ...
                    'which inputs their values belong to.'], dropped);
            end
            [data, unit, scaling] = daqifi.internal.toVolts(codes, obj.Channels, obj.Info);
            data(isFloat, :) = codes(isFloat, :);
            [time, obj.Clock] = daqifi.internal.ticksToSeconds(ticks, obj.Info.tickHz, obj.Clock);
            names = arrayfun(@(c) sprintf('AI%d', c), obj.Channels, 'UniformOutput', false);
            rec = daqifi.internal.makeRecording(time, data, obj.Channels, names, digital, unit, obj.Rate, ...
                obj.Info, obj.Address);
            if ~obj.Digital
                rec.digital = [];
            elseif isempty(rec.digital)
                rec.digital = NaN(numel(time), 16);     % so that parts can be put together
            end
            rec.scaling = scaling;
            rec.skippedBytes = skipped;
        end

        function findSession(obj, stopRunning)
            % The board sends nothing unasked, and its slowest stream is 1 Hz.
            pause(1.2);
            running = ~isempty(obj.take());
            if running
                pause(1.2);                 % the rest of an old answer, or a stream?
                running = ~isempty(obj.take());
            end
            if ~running
                answer = obj.ask('SYSTem:StreamData?', '^[01]$');
                if isempty(answer)
                    error('daqifi:NoAnswer', ['Nothing at "%s" answers like a DAQiFi board. Check the port or ' ...
                        'address, and close other programs that use the board.'], obj.Address);
                end
                running = strcmp(answer, '1');
            end
            if running && ~stopRunning
                error('daqifi:Running', ['The board is already streaming or recording to its SD card. To stop ' ...
                    'that, connect with daqifi.Board("%s", "StopRunning", true).'], obj.Address);
            elseif running
                obj.endSession();
            end
        end

        function endSession(obj)
            obj.writeLine('SYSTem:StopStreamData');
            limit = tic;
            quiet = tic;
            while toc(quiet) < 0.3 && toc(limit) < 10
                if ~isempty(obj.take())
                    quiet = tic;
                end
                pause(0.01);
            end
            if ~strcmp(obj.ask('SYSTem:StreamData?', '^[01]$'), '0')
                error('daqifi:NotStopped', 'The board did not confirm that its stream stopped.');
            end
        end

        function wake(obj)
            % 0 is standby. The inputs are not measured there.
            if ~strcmp(obj.ask('SYSTem:POWer:STATe?', '^\d$'), '0')
                return
            end
            obj.writeLine('SYSTem:POWer:STATe 1');
            limit = tic;
            while toc(limit) < 5
                pause(0.25);
                if strcmp(obj.ask('SYSTem:POWer:STATe?', '^\d$'), '1')
                    return
                end
            end
            error('daqifi:Standby', 'The board stays in standby. Switch it on with its button.');
        end

        function info = readInfo(obj)
            obj.discard();
            obj.writeLine('SYSTem:SYSInfoPB?');
            bytes = zeros(1, 0);
            limit = tic;
            while toc(limit) < 3
                bytes = [bytes, obj.take()]; %#ok<AGROW>
                if numel(bytes) > 2
                    [len, body] = daqifi.internal.readVarints(bytes, 1);
                    if numel(bytes) >= body + len - 1
                        info = daqifi.internal.decodeInfo(bytes(body:body + len - 1));
                        if info.tickHz > 0 && info.inputs > 0
                            return
                        end
                        break
                    end
                end
                pause(0.005);
            end
            error('daqifi:NoAnswer', 'The board did not describe itself.');
        end

        function clearErrors(obj)
            for k = 1:40
                answer = obj.ask('SYSTem:ERRor?', '^-?\d+,');
                if isempty(answer) || ~isempty(regexp(answer, '^0,', 'once'))
                    return
                end
            end
        end

        function channels = checkChannels(obj, channels, mayBeEmpty)
            channels = double(channels(:)');
            if isempty(channels) && nargin > 2 && mayBeEmpty
                channels = zeros(1, 0);
                return
            end
            if isempty(channels) || any(channels ~= round(channels)) || any(channels < 0) ...
                    || any(channels >= obj.Info.inputs)
                error('daqifi:BadInput', 'This board has the inputs 0 to %d.', obj.Info.inputs - 1);
            elseif any(diff(channels) <= 0)
                error('daqifi:BadInput', 'Name each input once, with the lowest number first.');
            end
        end

        function requireIdle(obj)
            if obj.IsStreaming
                error('daqifi:Streaming', 'A stream is running. Stop it first.');
            end
        end

        function writeLine(obj, text)
            write(obj.Link, uint8([text, sprintf('\r\n')]), 'uint8');
        end

        function bytes = take(obj)
            % What has arrived, without waiting.
            count = obj.Link.NumBytesAvailable;
            bytes = zeros(1, 0);
            if count > 0
                bytes = double(read(obj.Link, count, 'uint8'));
                bytes = bytes(:)';
            end
        end

        function discard(obj)
            while ~isempty(obj.take())
                pause(0.005);
            end
        end
    end
end

function line = checkLine(line)
line = double(line);
if ~isscalar(line) || line < 0 || line > 15 || line ~= round(line)
    error('daqifi:BadInput', 'The digital lines are 0 to 15.');
end
end

function text = printable(bytes)
% A late message of a stream can be among the text, and regexp refuses some of its bytes.
bytes(bytes > 126 | bytes < 9) = 32;
text = char(bytes);
end

function digital = digitalOption(options)
digital = false;
if numel(options) == 2 && strcmpi(char(options{1}), 'Digital')
    digital = logical(options{2});
elseif ~isempty(options)
    error('daqifi:BadInput', 'The only option is "Digital", with true or false.');
end
end
