![DAQiFi for MATLAB: read, stream and record a DAQiFi Nyquist in MATLAB](.github/images/readme-banner.webp)

# DAQiFi for MATLAB

[![Tests](https://img.shields.io/github/actions/workflow/status/daqifi/daqifi-matlab/tests.yml?style=flat-square&label=tests&branch=main)](https://github.com/daqifi/daqifi-matlab/actions)
[![status: beta](https://img.shields.io/badge/status-beta-0083B7?style=flat-square)](https://github.com/daqifi/daqifi-matlab/issues)
[![License: MIT](https://img.shields.io/badge/license-MIT-0083B7?style=flat-square)](LICENSE)

**[Install](#install)** · **[Read a voltage](#read-a-voltage)** · **[Record](#record)** · **[Open a recording](#open-a-recording)** · **[Examples](examples)** · **[Report a problem](https://github.com/daqifi/daqifi-matlab/issues)** · **[daqifi.com](https://daqifi.com/)**

Connect a [DAQiFi Nyquist](https://daqifi.com/) to MATLAB: read voltages, record and stream over USB or WiFi, set digital
outputs, and open recordings from the SD card or the [DAQiFi app](https://github.com/daqifi/daqifi-app).

It is plain MATLAB code and needs no toolbox. You need MATLAB R2020b or newer.

**This package is in beta.** Its tests run in GNU Octave 8.4. Please
[open an issue](https://github.com/daqifi/daqifi-matlab/issues) when something does not work for you.

## Install

Download this repository, and add its folder to the MATLAB path:

```matlab
addpath("C:\Users\me\Documents\daqifi-matlab")
savepath
```

## Read a voltage

Connect the board with a USB cable. `serialportlist` shows the names of the ports. The board is the one
that appears when you plug it in.

```matlab
b = daqifi.Board("COM5");       % on macOS "/dev/cu.usbmodem…", on Linux "/dev/ttyACM0"
b.read(0)                       % volts at AI0
b.read([0 1 2])                 % at three inputs
clear b                         % disconnect
```

For WiFi, use the IP address of the board. The DAQiFi app shows it.

```matlab
b = daqifi.Board("192.168.1.20");
```

Only one program can use a USB port at a time, so close the DAQiFi app first.

## Record

```matlab
rec = b.record([0 1], 1000, 10);     % AI0 and AI1, 1000 samples a second, 10 seconds
plot(rec.time, rec.data)
legend(rec.names)
```

| Field | What it holds |
| --- | --- |
| `time` | Seconds since the first sample |
| `data` | Volts, one column for each input |
| `channels`, `names` | The input numbers, and their names (`AI0`) |
| `digital` | The 16 digital lines as 0 and 1. Add `"Digital", true` to `record` to get them |
| `unit`, `units` | The unit of the values, and of each column |
| `rate`, `missing` | Samples in a second, and how many are missing |
| `board` | Model, serial number and firmware version |

`missing` should be 0. If it isn't, use a lower rate or fewer inputs, or USB in place of WiFi.

A value that the board could not measure is `NaN`.

## Stream

`start` returns at once, and `readStream` gives the samples that arrived since the last call. Call it often:
the samples wait in memory until then.

```matlab
b.start([0 1], 100);
for k = 1:50
    part = b.readStream();
    fprintf('%d new samples\n', numel(part.time));
    pause(0.1)
end
b.stop();
```

[live_plot.m](examples/live_plot.m) draws a graph this way.

## Open a recording

```matlab
rec = daqifi.readLog("log_20261227_205346.bin");
tt = daqifi.toTimetable(rec);        % for stackedplot, retime, synchronize…
```

`readLog` opens the `.bin`, `.csv` and `.json` files of the SD card, and the CSV files that the DAQiFi app
exports or that [DAQiFi Live](https://live.daqifi.com) saves.

A `.bin` file has no calibration in it. For a Nyquist 1, `readLog` uses the nominal range of 0 to 5 V. To use
the calibration of your own board, connect it and pass its description:

```matlab
rec = daqifi.readLog("log_20261227_205346.bin", b.Info);
```

Firmware before 3.10.0 does not always say what the values are. `readLog` then warns you, and `rec.unit` is
`code` or `unknown` in place of `V`. An export of the app can have another unit in each column. Then `rec.unit` is
`mixed`, and `rec.units` has the unit of each one.

## Digital lines

```matlab
b.setDigital(3, true)           % make DIO3 an output, and set it to 1
b.readDigital(4)                % make DIO4 an input, and read it
b.pwm(0, 1000, 25)              % 1000 Hz on DIO0, high for 25 % of the time
b.pwm(0, 0)                     % off
```

A high output is about 5 V, not 3.3 V, so check first that the part you connect can take it.

## Good to know

- **SD card:** a stream to MATLAB switches the board's SD card off. Otherwise the firmware can write the
  stream over your last recording. The DAQiFi app switches it on again when it starts a recording.
- **A board that is already recording** is left alone, and `daqifi.Board` gives an error. To stop it, connect
  with `daqifi.Board("COM5", "StopRunning", true)`.
- **Other commands:** `b.command("...")` sends any SCPI command, and `b.ask("...")` asks a question.

## Try it without a board

[simulated_board.py](tests/simulated_board.py) is a simulated Nyquist 1. It needs Python 3.9 or newer.

```sh
python tests/simulated_board.py
```

Leave it running, and connect with `daqifi.Board("127.0.0.1")`. AI0 has a sine wave of 1 Hz, AI1 of 2 Hz, and
so on.

## GNU Octave

The package also works in GNU Octave 8 or newer with the `instrument-control` package, except for
`toTimetable`. Load it first with `pkg load instrument-control`.

## Tests

```matlab
cd tests
run_tests
```

They need Python 3 for the simulated board. In Octave:
`octave-cli --eval "cd tests; run_tests"`.

## The DAQiFi family

| Project | What it is |
| --- | --- |
| [DAQiFi App](https://github.com/daqifi/daqifi-app) | See, record and analyze live signals on Windows, macOS, Linux, Android and iOS |
| [DAQiFi Live](https://github.com/daqifi/daqifi-live) | The same signals in a web page, with nothing to install: [live.daqifi.com](https://live.daqifi.com/) |
| [DAQiFi Monitor](https://github.com/daqifi/daqifi-monitor) | Long recordings on the device, collected for you and readable from anywhere (beta) |
| [DAQiFi Core](https://github.com/daqifi/daqifi-core) | The .NET SDK, and an MCP server for AI assistants |
| [DAQiFi Python](https://github.com/daqifi/daqifi-python-core) | The Python library, with notebooks, Home Assistant and Node-RED |
| [DAQiFi for LabVIEW](https://github.com/daqifi/daqifi-labview) | A module for the Python Node, and VIs |
| **DAQiFi for MATLAB** (this repository) | A MATLAB package to read, record and stream, and to open recordings (beta) |
| [Nyquist Firmware](https://github.com/daqifi/daqifi-nyquist-firmware) | The firmware that runs on every Nyquist |
| [Nyquist Hardware](https://github.com/daqifi/daqifi-nyquist-hardware) | Open schematics |

---

Made by [DAQiFi](https://daqifi.com/) · [Contact](https://daqifi.com/contact-us/) · [MIT license](LICENSE)

MATLAB is a registered trademark of The MathWorks, Inc. This package is not from MathWorks.
