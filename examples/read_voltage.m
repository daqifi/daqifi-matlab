% Read the voltage at AI0 once.
port = "COM5";                          % or "/dev/ttyACM0", or an IP address
b = daqifi.Board(port);
volts = b.read(0);
fprintf('AI0 is at %.3f V.\n', volts);
clear b                                 % disconnect
