#!/usr/bin/env python3
"""The listener of ram-boot for U-Boot's console over Ethernet (CONFIG_NETCONSOLE, oos.uboot.netconsole), and with
--boot the driver that types at it.

U-Boot's netconsole sends its console output as UDP datagrams, by default broadcast to port 6666, in the pieces
U-Boot writes them (a puts() each, down to single characters), from 0.0.0.0 until DHCP gave it an address. This
binds UDP PORT on every interface (so that broadcasts arrive whatever the address), joins the pieces into lines (the
carriage returns U-Boot puts at either end dropped) and
prints each with a UTC time stamp as ram-boot prints its own; a piece without a newline is printed once nothing
followed it for a moment (a prompt). The source of the first datagram is reported once (then of any other source).
--ready FILE is created after the bind, so that the caller knows the port is taken. Ends on SIGTERM, flushing a
started line. Without --boot nothing is sent back: U-Boot would read it as console input.

--boot NAME drives the RAM-only U-Boot's prompt mode (oos.uboot.ramOnly = "prompt"; boards/mho900/u-boot/ram-boot.env):
U-Boot reads what arrives at its port 6666 as console input (nc_input_packet(), from any source when it broadcasts),
so the driver types there, as datagrams to the address and port U-Boot's own datagrams come from, one line each,
and waits for U-Boot's prompt ("=> ", a piece without a newline) between them. The driver parses its own copy of the
stream, independent of the printing (which flushes a half line after 0.5 s of quiet: a prompt or a ready line split
over datagrams is parsed whole all the same), and once U-Boot has announced itself only datagrams from that address
and port count. The conversation, after the ready line `OOS RAM boot: ready for commands at ADDRESS ...` (from the
leased address; an empty one or 0.0.0.0 means no lease):
  setenv serverip LOCAL; setenv tftpdstp TFTP-PORT   LOCAL: this computer's address on the way to U-Boot's
  tftpboot ${oos_buf} NAME                           the image from ram-boot's TFTP server: "Bytes transferred = N"
  run oos_ramboot                                    boards/common/u-boot/oos-ramboot.env: the checks, then booti
NAME is the fixed wire name ram-boot serves the image under, never a local file name. After `run oos_ramboot` the
milestones are `OOS: starting the image of tftp` (the script's request, before booti), `Starting kernel ...` (U-Boot's
bootm, right before the jump) and `OOS: the image of tftp did not start` (booti returned). The hand-over is declared
only after --silence seconds (default 10) without any datagram from U-Boot since its last one, with no `did not start`
seen; the outcome names the last milestone observed: `started ADDRESS kernel-started` or `started ADDRESS
requested-only` (no `Starting kernel` line was seen). That Linux then runs is not known from here: the panel, OOS's
web page or a ping answered by OOS's address are the evidence. Failures: no ready line within --ready-timeout seconds
of the start file's appearance (--armed FILE, created by ram-boot after the 0x472 transfer; without it, of the
listener's start), no lease, no prompt within 20 s of a command, a tftpboot that ends without "Bytes transferred",
the image refused (U-Boot's OOS: line quoted), `did not start` at any time before the hand-over is declared. The
outcome goes to --status FILE as one line, `started ...` or `failed: WHY`, for ram-boot, which keeps watching; the
listener goes on printing until it is ended.

--ums drives the ums mode (oos.uboot.ramOnly = "ums": the prompt mode with U-Boot's mass storage gadget on the rear
port) the same way, with the ready line, the lease and the prompt as above, and then types `ums 0 mmc 1`: U-Boot
answers `UMS: LUN 0, dev mmc 1, hwpart 0, sector 0x0, count 0xN` (N: the card's sectors) and exports the card in the
slot to the computer on the rear port as a USB disk until a ctrl-c. The status file gets lines appended as the
conversation goes: `ums-up N` (the UMS line seen, N in decimal; the disk's appearance on this computer is ram-boot's
to watch), or `failed: WHY` when the prompt comes back without it (the command refused, no gadget: U-Boot's lines
quoted) or nothing comes in time; then, when ram-boot creates --end FILE (the user is done), a ctrl-c byte is typed,
U-Boot's `CTRL+C - Operation aborted` and prompt are awaited, `reset` is typed and `ended` is appended (the scope then
starts whatever the card holds); `failed: WHY` instead when no prompt follows the ctrl-c, or when U-Boot's prompt
comes back on its own while the disk should be up (its lines quoted: the export ended on the scope's side).
"""

import argparse
import datetime
import os
import re
import signal
import socket
import sys
import time

PROMPT = b"=> "
READY = "OOS RAM boot: ready for commands"
PROMPT_TIMEOUT = 20
TFTP_TIMEOUT = 300
START_TIMEOUT = 60
UMS_COMMAND = "ums 0 mmc 1"
UMS_TIMEOUT = 30
UMS_LINE = re.compile(r"UMS: LUN 0, dev mmc 1, hwpart 0, sector 0x0, count (0x[0-9a-fA-F]+)")


def ts():
    return datetime.datetime.now(datetime.UTC).strftime("%H:%M:%S.%f")[:-3]


def say(text):
    print(f"{ts()} netconsole: {text}", flush=True)


def local_address_towards(host):
    """This computer's address on the route to host (what `ip route get` calls src), without sending anything."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect((host, 6666))
        return s.getsockname()[0]
    finally:
        s.close()


class Driver:
    """The conversation with U-Boot: fed every datagram (`datagram`), it parses lines and prompts from its own buffer,
    types through `send`, and is polled for time limits (`poll`). Two conversations: `boot` (fetch NAME by TFTP and
    start it) and `ums` (export the card, end it when END_FILE appears)."""

    def __init__(self, mode, name, tftp_port, status_file, ready_timeout, silence, armed_file, end_file, send):
        self.mode = mode
        self.name = name
        self.tftp_port = tftp_port
        self.status_file = status_file
        self.ready_timeout = ready_timeout
        self.silence = silence
        self.armed_file = armed_file
        self.end_file = end_file
        self.send = send
        self.state = "ready"
        self.deadline = None if armed_file else time.monotonic() + ready_timeout
        self.uboot = None  # the selected peer (address, port) once U-Boot announced itself
        self.buffer = b""
        self.transferred = None
        self.errors = []
        self.reasons = []
        self.milestone = None
        self.last_activity = None
        self.ums_lines = []

    def report(self, text):
        say(text)
        with open(self.status_file, "a") as f:
            f.write(text + "\n")

    def outcome(self, text):
        self.report(text)
        self.state = "done"

    def fail(self, why):
        self.outcome(f"failed: {why}")

    def type_line(self, line, state, timeout):
        say(f"typing: {line}")
        self.send(line + "\n", self.uboot)
        self.state = state
        self.deadline = time.monotonic() + timeout

    def datagram(self, data, source):
        if self.state == "done":
            return
        if self.uboot is not None and source != self.uboot:
            return
        self.last_activity = time.monotonic()
        if self.state == "started":
            self.deadline = self.last_activity + self.silence
        self.buffer += data
        while b"\n" in self.buffer:
            line, self.buffer = self.buffer.split(b"\n", 1)
            self.line(line.replace(b"\r", b"").decode("utf-8", "replace"), source)
            if self.state == "done":
                return
        if self.buffer == PROMPT:
            self.prompt()

    def line(self, text, source):
        if self.state == "ready":
            if READY in text:
                m = re.search(READY + r" at (\S*) \(", text)
                address = m.group(1) if m else ""
                if address in ("", "0.0.0.0") or source[0] == "0.0.0.0":
                    self.fail("U-Boot has no address: DHCP gave it no lease (its lines above say what happened)")
                    return
                self.uboot = source
                say(f"U-Boot is ready at {address}; its datagrams come from {source[0]}:{source[1]}, typed at there")
                say("only that source counts from now on; waiting for its prompt")
                self.state = "prompt"
                self.deadline = time.monotonic() + PROMPT_TIMEOUT
            return
        if self.state == "ums":
            m = UMS_LINE.search(text)
            if m:
                count = int(m.group(1), 16)
                say(f"U-Boot exports the card: {count} sectors of 512 bytes ({count * 512} bytes)")
                self.report(f"ums-up {count}")
                self.state = "exported"
                self.deadline = None
            elif text.strip() and not text.startswith(PROMPT.decode() + UMS_COMMAND):
                self.ums_lines.append(text.strip())
        elif self.state in ("exported", "ending"):
            if text.strip() and not text.startswith(PROMPT.decode()):
                self.ums_lines.append(text.strip())
        elif self.state == "tftp":
            m = re.search(r"Bytes transferred = (\d+)", text)
            if m:
                self.transferred = int(m.group(1))
            elif re.search(r"TFTP error|Retry count exceeded|Abort|ERROR|error|not found|Invalid|timeout", text, re.I):
                self.errors.append(text.strip())
        elif self.state in ("start", "started"):
            if text.startswith(("OOS: tftp:", "OOS: the memory windows")):
                self.reasons.append(text.strip())
            if "OOS: starting the image of tftp" in text and self.state == "start":
                say(f"the script asks for booti; the hand-over is declared after {self.silence} s without a datagram")
                self.milestone = "requested-only"
                self.state = "started"
                self.deadline = time.monotonic() + self.silence
            elif "Starting kernel" in text and self.state == "started":
                say("U-Boot says 'Starting kernel ...': the jump to the kernel is next")
                self.milestone = "kernel-started"
            elif "did not start" in text and self.state == "started":
                self.fail("; ".join(["booti returned: U-Boot could not start the kernel", *self.reasons]))
            elif "did not start" in text:
                self.fail("U-Boot refused the image: " + ("; ".join(self.reasons) or "no reason given"))

    def ums_why(self):
        return "; ".join(self.ums_lines) or "no reason given"

    def prompt(self):
        if self.state == "prompt" and self.mode == "ums":
            self.type_line(UMS_COMMAND, "ums", UMS_TIMEOUT)
        elif self.state == "ums":
            self.fail(f"'{UMS_COMMAND}' did not export the card (the prompt is back): {self.ums_why()}")
        elif self.state == "exported":
            self.fail(f"U-Boot's prompt is back while the card should be exported: {self.ums_why()}")
        elif self.state == "ending":
            say("U-Boot's prompt is back after the ctrl-c")
            self.type_line("reset", "reset", PROMPT_TIMEOUT)
            self.outcome("ended")
        elif self.state == "prompt":
            try:
                local = local_address_towards(self.uboot[0])
            except OSError as e:
                self.fail(f"no route from this computer to U-Boot at {self.uboot[0]}: {e.strerror}")
                return
            say(f"this computer is {local} towards U-Boot; the TFTP server is on UDP port {self.tftp_port}")
            self.type_line(f"setenv serverip {local}; setenv tftpdstp {self.tftp_port}", "setenv", PROMPT_TIMEOUT)
        elif self.state == "setenv":
            self.type_line(f"tftpboot ${{oos_buf}} {self.name}", "tftp", TFTP_TIMEOUT)
        elif self.state == "tftp":
            if self.transferred is None:
                why = "; ".join(self.errors) if self.errors else "no 'Bytes transferred' line"
                self.fail(f"tftpboot did not fetch {self.name} from this computer's TFTP server: {why}")
            else:
                say(f"U-Boot fetched {self.transferred} bytes")
                self.type_line("run oos_ramboot", "start", START_TIMEOUT)
        elif self.state == "start":
            self.fail("U-Boot refused the image: " + ("; ".join(self.reasons) or "no reason given"))
        elif self.state == "started":
            self.fail("; ".join(["booti returned to U-Boot's prompt", *self.reasons]))

    def poll(self):
        if self.state == "done":
            return
        if self.state == "exported":
            # the disk stays up until ram-boot asks for the end: a ctrl-c byte, which the gadget's loop reads from the
            # console (so from the network too) and answers with its abort line and the prompt
            if os.path.exists(self.end_file):
                say("the end was asked for: typing ctrl-c")
                self.send("\x03", self.uboot)
                self.state = "ending"
                self.deadline = time.monotonic() + PROMPT_TIMEOUT
            return
        if self.deadline is None:
            if self.armed_file and os.path.exists(self.armed_file):
                self.deadline = time.monotonic() + self.ready_timeout
                say(f"the stages are transferred: U-Boot's ready line is expected within {self.ready_timeout} s")
            return
        if time.monotonic() < self.deadline:
            return
        if self.state == "ready":
            self.fail(
                f"no '{READY}' line from U-Boot within {self.ready_timeout} s: no lease, no link, or U-Boot not up"
            )
        elif self.state in ("prompt", "setenv"):
            self.fail(f"no U-Boot prompt within {PROMPT_TIMEOUT} s")
        elif self.state == "ums":
            self.fail(f"neither a 'UMS: LUN 0' line nor a prompt within {UMS_TIMEOUT} s of '{UMS_COMMAND}'")
        elif self.state == "ending":
            self.fail(f"no U-Boot prompt within {PROMPT_TIMEOUT} s of the ctrl-c: the card may still be exported")
        elif self.state == "tftp":
            self.fail(f"tftpboot did not finish within {TFTP_TIMEOUT} s")
        elif self.state == "start":
            self.fail(
                f"neither 'OOS: starting the image of tftp' nor a prompt within {START_TIMEOUT} s of 'run oos_ramboot'"
            )
        elif self.state == "started":
            self.outcome(f"started {self.uboot[0]} {self.milestone}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("port", type=int, nargs="?", default=6666)
    parser.add_argument("--ready", metavar="FILE", help="created once the port is bound")
    parser.add_argument("--boot", metavar="NAME", help="drive U-Boot's prompt mode: fetch NAME by TFTP and start it")
    parser.add_argument(
        "--ums", action="store_true", help="drive U-Boot's ums mode: export the card, end it when --end FILE appears"
    )
    parser.add_argument(
        "--tftp-port", type=int, default=6969, help="the TFTP server's port U-Boot is told (default 6969)"
    )
    parser.add_argument("--status", metavar="FILE", help="where the outcome of --boot or --ums is written")
    parser.add_argument("--armed", metavar="FILE", help="the ready time limit counts from this file's appearance")
    parser.add_argument("--end", metavar="FILE", help="--ums: its appearance asks for the end of the export")
    parser.add_argument(
        "--ready-timeout", type=int, default=180, help="seconds to wait for U-Boot's ready line (default 180)"
    )
    parser.add_argument("--silence", type=int, default=10, help="seconds without a datagram that declare the hand-over")
    args = parser.parse_args()
    if args.boot and args.ums:
        parser.error("--boot or --ums, not both")
    if (args.boot or args.ums) and not args.status:
        parser.error("--boot and --ums need --status FILE")
    if args.ums and not args.end:
        parser.error("--ums needs --end FILE")

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.bind(("0.0.0.0", args.port))
    except OSError as e:
        print(f"ram-boot: cannot listen on UDP port {args.port}: {e.strerror}", file=sys.stderr)
        return 1
    if args.ready:
        open(args.ready, "w").close()
    say(f"listening on UDP port {args.port} (every interface)")

    driver = None
    if args.boot or args.ums:

        def send(text, to):
            sock.sendto(text.encode(), to)

        mode = "ums" if args.ums else "boot"
        driver = Driver(
            mode, args.boot, args.tftp_port, args.status, args.ready_timeout, args.silence, args.armed, args.end, send
        )
        if args.ums:
            say(
                f"driving U-Boot: '{UMS_COMMAND}', the card as a USB disk until the end is asked for; waiting for ready"
            )
        else:
            say(f"driving U-Boot: {args.boot} by TFTP from port {args.tftp_port}, then booti; waiting for its ready")

    partial = b""
    sources = set()

    def flush():
        nonlocal partial
        if partial:
            say(partial.decode("utf-8", "replace"))
            partial = b""

    def stop(signum, frame):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    sock.settimeout(0.5)
    try:
        while True:
            try:
                data, source = sock.recvfrom(65535)
            except TimeoutError:
                flush()
                if driver:
                    driver.poll()
                continue
            if source not in sources:
                sources.add(source)
                which = "first datagram" if len(sources) == 1 else "another source"
                say(f"{which} from {source[0]}:{source[1]}")
            partial += data
            while b"\n" in partial:
                line, partial = partial.split(b"\n", 1)
                say(line.replace(b"\r", b"").decode("utf-8", "replace"))
            if driver:
                driver.datagram(data, source)
                driver.poll()
    finally:
        flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
