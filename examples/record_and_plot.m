% Record two inputs for 10 seconds, plot them, and save them.
port = "COM5";                          % or "/dev/ttyACM0", or an IP address
b = daqifi.Board(port);
rec = b.record([0 1], 1000, 10);        % AI0 and AI1, 1000 samples a second, 10 seconds
clear b

plot(rec.time, rec.data)
legend(rec.names)
xlabel('Time (s)')
ylabel('Voltage (V)')
save('recording.mat', 'rec')
