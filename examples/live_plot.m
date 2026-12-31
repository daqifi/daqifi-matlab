% Show AI0 while it is measured. Close the window to stop.
port = "COM5";                          % or "/dev/ttyACM0", or an IP address
b = daqifi.Board(port);
window = figure;
ax = axes(window);
time = zeros(0, 1);
volts = zeros(0, 1);
b.start(0, 100);
while ishandle(window)
    part = b.readStream();
    time = [time; part.time]; %#ok<AGROW>
    volts = [volts; part.data]; %#ok<AGROW>
    recent = time > max([time; 0]) - 10;     % the last 10 seconds
    time = time(recent);
    volts = volts(recent);
    if ishandle(window)
        plot(ax, time, volts)
        xlabel(ax, 'Time (s)')
        ylabel(ax, 'AI0 (V)')
    end
    pause(0.1)
end
b.stop();
clear b
