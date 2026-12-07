#!/usr/bin/env python3
"""The TFTP server of ram-boot --boot: one file, read only, on an unprivileged port.

Serves FILE under its base name (or --name) to U-Boot's `tftpboot` (net/tftp.c), and nothing else: any other name is
answered with error 1 (file not found), a write request with error 2, another mode than octet with error 0. Read
requests only (RFC 1350), with the options blksize (RFC 2348: the requested size, 8 to 65464; U-Boot asks 1468) and
tsize (RFC 2349: the file's size, so that U-Boot draws a bounded progress bar), answered in an OACK; a request
without options gets 512-byte blocks straight away. The timeout option is not acknowledged (U-Boot refuses a value
other than its own, and tftpy refuses the option). One transfer at a time, from this one socket (the port is the
transfer's identifier as well: U-Boot and tftpy both take the server's port from the first answer): the same peer
asking again starts over (U-Boot retries so), another peer during a transfer gets error 0 "busy". Block numbers wrap
at 65536 as U-Boot's do. A block not acknowledged within one second is sent again, five times, then the transfer is
given up.

PORT defaults to 6969 (no privilege needed, unlike 69); U-Boot is told with `setenv tftpdstp PORT`. --ready FILE is
created after the bind, so that the caller knows the port is taken. Lines are printed with a UTC time stamp as
ram-boot prints its own: the file served, every request and its outcome. Ends on SIGTERM.
"""

import argparse
import datetime
import os
import signal
import socket
import struct
import sys
import time

RRQ, WRQ, DATA, ACK, ERROR, OACK = 1, 2, 3, 4, 5, 6
RETRANSMIT_S = 1.0
RETRIES = 5


def ts():
    return datetime.datetime.now(datetime.UTC).strftime("%H:%M:%S.%f")[:-3]


def say(text):
    print(f"{ts()} tftp: {text}", flush=True)


def error_packet(code, text):
    return struct.pack("!HH", ERROR, code) + text.encode() + b"\0"


def parse_request(payload):
    """(filename, mode, {option: value}) of a request's payload (after the opcode), or None if malformed."""
    fields = payload.split(b"\0")
    if len(fields) < 3 or fields[-1] != b"":
        return None
    fields = fields[:-1]
    filename, mode = fields[0].decode("utf-8", "replace"), fields[1].decode("ascii", "replace").lower()
    opts = fields[2:]
    if len(opts) % 2:
        return None
    options = {}
    for i in range(0, len(opts), 2):
        options[opts[i].decode("ascii", "replace").lower()] = opts[i + 1].decode("ascii", "replace")
    return filename, mode, options


class Transfer:
    def __init__(self, peer, data, blksize):
        self.peer = peer
        self.data = data
        self.blksize = blksize
        self.blocks = len(data) // blksize + 1  # the last block is short, or empty when the size is a multiple
        self.block = 0  # the last block acknowledged
        self.oack = False  # an OACK is out, to be acknowledged as block 0
        self.pending = None  # the packet last sent, to repeat
        self.sent_at = 0.0
        self.retries = 0
        self.started = time.monotonic()

    def data_packet(self, n):
        """DATA block n (from 1): the n-th blksize piece; the last one is shorter (or empty)."""
        piece = self.data[(n - 1) * self.blksize : n * self.blksize]
        return struct.pack("!HH", DATA, n & 0xFFFF) + piece

    def expected_ack(self):
        return 0 if self.oack else (self.block + 1) & 0xFFFF

    def done(self):
        return self.block >= self.blocks


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("file", help="the one file served, read into memory at the start")
    parser.add_argument("--port", type=int, default=6969, help="UDP port (default 6969)")
    parser.add_argument("--name", help="the name it is served under (default: the file's base name)")
    parser.add_argument("--bind", default="0.0.0.0", help="address to bind (default: every interface)")
    parser.add_argument("--ready", metavar="FILE", help="created once the port is bound")
    args = parser.parse_args()

    name = args.name or os.path.basename(args.file)
    try:
        with open(args.file, "rb") as f:
            data = f.read()
    except OSError as e:
        print(f"ram-boot: cannot read {args.file}: {e.strerror}", file=sys.stderr)
        return 1
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.bind((args.bind, args.port))
    except OSError as e:
        print(f"ram-boot: cannot serve TFTP on UDP port {args.port}: {e.strerror}", file=sys.stderr)
        return 1
    if args.ready:
        open(args.ready, "w").close()
    say(f"serving {name} ({len(data)} bytes, {args.file}) on UDP port {args.port}, read only, nothing else")

    def stop(signum, frame):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    sock.settimeout(0.2)
    transfer = None

    def send(pkt, peer):
        sock.sendto(pkt, peer)

    def begin(peer, pkt):
        nonlocal transfer
        transfer.pending = pkt
        transfer.sent_at = time.monotonic()
        transfer.retries = 0
        send(pkt, peer)

    while True:
        try:
            pkt, peer = sock.recvfrom(65535)
        except TimeoutError:
            if transfer and transfer.pending and time.monotonic() - transfer.sent_at > RETRANSMIT_S:
                if transfer.retries >= RETRIES:
                    what = "the options" if transfer.oack else f"block {transfer.block + 1} of {transfer.blocks}"
                    say(
                        f"{transfer.peer[0]}:{transfer.peer[1]} did not acknowledge {what} within {RETRIES} s: "
                        "transfer given up"
                    )
                    transfer = None
                else:
                    transfer.retries += 1
                    transfer.sent_at = time.monotonic()
                    send(transfer.pending, transfer.peer)
            continue
        if len(pkt) < 4:
            continue
        (op,) = struct.unpack_from("!H", pkt)
        who = f"{peer[0]}:{peer[1]}"
        if op == RRQ:
            req = parse_request(pkt[2:])
            if req is None:
                send(error_packet(0, "malformed request"), peer)
                say(f"{who}: malformed read request, refused")
                continue
            filename, mode, options = req
            if filename != name:
                send(error_packet(1, f"only {name} is served"), peer)
                say(f"{who}: read request for '{filename}', refused: only {name} is served")
                continue
            if mode != "octet":
                send(error_packet(0, "octet mode only"), peer)
                say(f"{who}: read request in mode '{mode}', refused: octet only")
                continue
            if transfer and peer != transfer.peer:
                send(error_packet(0, "busy: one transfer at a time"), peer)
                say(
                    f"{who}: read request while the transfer to {transfer.peer[0]}:{transfer.peer[1]} is at block "
                    f"{transfer.block} of {transfer.blocks}: refused (busy)"
                )
                continue
            if transfer:
                say(f"{who}: read request again at block {transfer.block} of {transfer.blocks}: starting over")
            blksize = 512
            acked = []
            if "blksize" in options:
                try:
                    blksize = int(options["blksize"])
                except ValueError:
                    blksize = 0
                if not 8 <= blksize <= 65464:
                    send(error_packet(8, "blksize must be 8 to 65464"), peer)
                    say(f"{who}: blksize {options['blksize']!r} refused")
                    continue
                acked += ["blksize", str(blksize)]
            if "tsize" in options:
                acked += ["tsize", str(len(data))]
            transfer = Transfer(peer, data, blksize)
            say(
                f"{who}: read request for {name} (blksize {blksize}, {transfer.blocks} blocks"
                + (", tsize asked" if "tsize" in options else "")
                + ")"
            )
            if acked:
                transfer.oack = True
                begin(peer, struct.pack("!H", OACK) + b"".join(a.encode() + b"\0" for a in acked))
            else:
                begin(peer, transfer.data_packet(1))
        elif op == ACK:
            if transfer is None or peer != transfer.peer:
                continue
            (n,) = struct.unpack_from("!H", pkt, 2)
            if n != transfer.expected_ack():
                continue  # an old or duplicate acknowledgement
            if transfer.oack:
                transfer.oack = False
            else:
                transfer.block += 1
            if transfer.done():
                took = time.monotonic() - transfer.started
                say(f"{who}: {name} sent, {len(data)} bytes in {transfer.blocks} blocks, {took:.1f} s")
                transfer = None
            else:
                begin(peer, transfer.data_packet(transfer.block + 1))
        elif op == ERROR:
            code = struct.unpack_from("!H", pkt, 2)[0]
            text = pkt[4:].split(b"\0")[0].decode("utf-8", "replace")
            say(f"{who}: error {code} '{text}'" + (": transfer given up" if transfer and peer == transfer.peer else ""))
            if transfer and peer == transfer.peer:
                transfer = None
        elif op == WRQ:
            send(error_packet(2, "read only"), peer)
            say(f"{who}: write request, refused: read only")
        else:
            send(error_packet(4, "read requests only"), peer)
            say(f"{who}: opcode {op}, refused")
    return 0


if __name__ == "__main__":
    sys.exit(main())
