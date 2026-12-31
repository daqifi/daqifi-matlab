#!/usr/bin/env python3
"""A simulated Nyquist 1, to try the MATLAB examples without a board.

    python tests/simulated_board.py                 listens on 127.0.0.1:9760
    python tests/simulated_board.py --serial        a virtual serial port (Linux, macOS)

Then connect with daqifi.Board("127.0.0.1"), or with the name of the port that it prints.
It needs only Python 3.9 or newer. Each input has a sine wave from 0.5 to 4.5 V, AI0 with 1 Hz,
AI1 with 2 Hz and so on. Commands are refused as firmware 3.10.0 refuses them, but it says
nothing about how a real board behaves under load or after a fault.

The options after --serial make the faults that the tests need.
"""

import argparse
import math
import os
import re
import select
import socket
import struct
import sys
import threading
import time

TICK_HZ = 42_000_000
SERIAL = 0x0123456789ABCDEF
RESOLUTION = 4096


def varint(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def field(number, value):
    """One protobuf field: an int as a varint, bytes with their length."""
    if isinstance(value, int):
        return varint(number << 3) + varint(value)
    return varint(number << 3 | 2) + varint(len(value)) + value


def message(*fields):
    body = b"".join(fields)
    return varint(len(body)) + body


def zigzag(value):
    return value << 1 if value >= 0 else (-value << 1) - 1


def floats(values):
    return struct.pack(f"<{len(values)}f", *values)


class Board:
    def __init__(self, options, interface):
        self.options = options
        self.interface = interface      # the one that this client is on: 0 USB, 1 WiFi
        self.target = 0
        self.power = 0 if options.standby else 1
        self.card = 1
        self.enabled = 0
        self.lines = 0
        self.outputs = 0
        self.levels = 0
        self.errors = []
        self.rate = options.running
        self.ticks = 0
        self.count = 0
        self.start = time.monotonic()
        self.out = b""
        self.later = None               # (when, bytes)

    def say(self, text):
        self.out += (text + "\r\n").encode()

    def refuse(self, code, text):
        self.errors.append(f'{code},"{text}"')
        if not self.rate:
            self.say(f'**ERROR: {code}, "{text}"')

    def answer(self, line):
        name, _, value = line.partition(" ")
        name = name.upper()
        if self.options.log:
            print(line, file=self.options.log, flush=True)
        if name == "SYSTEM:STREAMDATA?":
            self.say(str(int(self.rate > 0)))
        elif name == "SYSTEM:STOPSTREAMDATA":
            self.rate = 0
        elif name == "SYSTEM:ERROR?":
            self.say(self.errors.pop(0) if self.errors else '0,"No error"')
        elif name == "SYSTEM:POWER:STATE?":
            self.say(str(self.power))
        elif name == "DIO:PORT:STATE?":
            line_number = int(value)
            source = self.levels if self.outputs >> line_number & 1 else self.options.high
            self.say(str(source >> line_number & 1))
        elif name == "SYSTEM:ECHO" and value == "-1":
            pass
        elif self.rate:
            self.refuse(-221, "Settings conflict")
        elif name == "SYSTEM:POWER:STATE":
            self.power = int(value)
        elif name == "SYSTEM:SYSINFOPB?":
            self.describe()
        elif name == "SYSTEM:STORAGE:SD:ENABLE":
            self.card = int(value)
        elif name == "SYSTEM:STREAM:INTERFACE":
            self.target = int(value)
        elif name == "SYSTEM:STREAM:FORMAT":
            pass
        elif name == "DIO:PORT:ENABLE":
            self.lines = int(value)
        elif name in ("DIO:PORT:DIRECTION", "DIO:PORT:STATE"):
            number, state = (int(part) for part in value.split(","))
            old = self.outputs if name.endswith("DIRECTION") else self.levels
            new = old | 1 << number if state else old & ~(1 << number)
            if name.endswith("DIRECTION"):
                self.outputs = new
            else:
                self.levels = new
        elif name == "ENABLE:VOLTAGE:DC":
            self.enabled = int(value)
        elif name.startswith("PWM:CHANNEL:"):
            if int(value.split(",")[0]) not in (0, 3, 4, 5, 6, 7):
                self.refuse(-222, "Data out of range")
        elif name == "SYSTEM:STARTSTREAMDATA":
            if self.card or self.target != self.interface or int(value) > 20000:
                self.refuse(-200, "Execution error")
                return
            self.rate = int(value)
            self.count = 0
            self.start = time.monotonic()
        else:
            self.refuse(-113, "Undefined header")

    def describe(self):
        # The calibration differs from channel to channel, so that a mix-up shows.
        self.out += message(
            field(16, TICK_HZ), field(17, 16), field(22, struct.pack("<H", self.enabled)),
            field(25, floats([5.0] * 16)), field(27, RESOLUTION), field(29, floats([1.0] * 16)),
            field(31, floats([1 + 0.01 * c for c in range(16)])),
            field(32, floats([0.001 * c for c in range(16)])),
            field(35, 16), field(66, b"Nq1"), field(68, b"3.10.0"), field(69, SERIAL)) + b"\r\n"

    def stream(self):
        """The samples that are due."""
        if self.later and time.monotonic() >= self.later[0]:
            self.out += self.later[1]
            self.later = None
        while self.rate and time.monotonic() >= self.start + self.count / self.rate:
            seconds = self.count / self.rate
            number = self.count
            self.count += 1
            if self.options.lose and number % 50 == 7:
                continue
            channels = [c for c in range(16) if self.enabled >> c & 1]
            mask = 0
            if self.options.short and number % 10 == 3 and len(channels) > 1:
                mask = (1 << len(channels)) - 1 - 1     # without the first channel
                channels = channels[1:]
            codes = []
            for c in channels:
                volts = 2.5 + 2 * math.sin(2 * math.pi * (c + 1) * seconds)
                codes.append(round((volts - 0.001 * c) / (5 * (1 + 0.01 * c)) * RESOLUTION))
            ticks = (4_294_967_296 - TICK_HZ // 4 + round(seconds * TICK_HZ)) % 2**32
            parts = [field(1, ticks)]
            if codes:
                parts.append(field(2, b"".join(varint(zigzag(code)) for code in codes)))
            lines = []
            if self.lines:
                lines = [field(5, struct.pack("<H", self.options.high | (number // 5 % 2) << 2))]
            if self.options.late and lines and codes:
                self.out += message(*parts)
                if self.options.end and number == self.options.end:
                    self.rate = 0           # and the lines of the last sample never come
                    continue
                self.later = (time.monotonic() + 0.02, message(field(1, ticks), *lines))
                continue
            if self.options.split and lines and codes:
                self.out += message(*parts) + message(field(1, ticks), *lines)
                continue
            parts += lines
            if mask:
                parts.append(field(76, mask))
            self.out += message(*parts)
            if self.options.damage and number == 40:
                self.out += b"\xff\x03\x12\x00\x09" * 7
            if self.options.end and number == self.options.end:
                self.rate = 0


def serve(board, read, write, wait):
    """Until the client is gone."""
    received = b""
    while True:
        if wait(0.002):
            data = read()
            if not data:
                return
            received += data
            *lines, received = re.split(rb"[\r\n]+", received)
            for line in lines:
                if line.strip():
                    board.answer(line.decode("ascii", "replace").strip())
        board.stream()
        if board.out:
            write(board.out)
            board.out = b""


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=9760, help="the TCP port")
    parser.add_argument("--serial", action="store_true", help="a virtual serial port in place of TCP")
    parser.add_argument("--ready", help="write the address to this file when the board can be used")
    parser.add_argument("--log", type=lambda name: open(name, "w"), help="write each command to this file")
    parser.add_argument("--high", type=int, default=0b101, help="the digital lines that are high, as a number")
    parser.add_argument("--standby", action="store_true", help="start in standby")
    parser.add_argument("--running", type=int, default=0, help="stream already, at this rate")
    parser.add_argument("--short", action="store_true", help="leave a channel out of some messages")
    parser.add_argument("--split", action="store_true", help="send the digital lines in messages of their own")
    parser.add_argument("--late", action="store_true", help="like --split, with the lines 20 ms later")
    parser.add_argument("--lose", action="store_true", help="lose a sample in 50")
    parser.add_argument("--damage", action="store_true", help="put bytes between two messages that belong to none")
    parser.add_argument("--end", type=int, default=0, help="stop by itself after this many samples")
    parser.add_argument("--seconds", type=float, default=0, help="end after this time")
    options = parser.parse_args()
    if options.seconds:
        timer = threading.Timer(options.seconds, os._exit, [0])
        timer.daemon = True
        timer.start()

    def ready(address):
        print(f"A simulated Nyquist 1 is at {address}. Stop it with Ctrl+C.", flush=True)
        if options.ready:
            with open(options.ready + ".part", "w") as file:
                file.write(address)
            os.replace(options.ready + ".part", options.ready)

    if options.serial:
        import pty
        import tty

        near, far = pty.openpty()
        tty.setraw(far)
        ready(os.ttyname(far))
        serve(Board(options, 0), lambda: os.read(near, 4096), lambda data: os.write(near, data),
              lambda seconds: select.select([near], [], [], seconds)[0])
        return
    with socket.socket() as server:
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind(("127.0.0.1", options.port))
        server.listen()
        ready("127.0.0.1:%d" % server.getsockname()[1])
        while True:
            client, _ = server.accept()
            with client:
                try:
                    serve(Board(options, 1), lambda: client.recv(4096), client.sendall,
                          lambda seconds: select.select([client], [], [], seconds)[0])
                except OSError:
                    pass                    # the client went away


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
