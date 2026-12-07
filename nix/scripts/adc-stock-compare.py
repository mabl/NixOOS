#!/usr/bin/env python3
"""adc-stock-compare.py LOG --mask FILE (--host HOST | --stock FILE): compare an OOS census with the stock system's.

LOG is the saved output of `oos-fpgad bringup` on the owner's machine: the lines `census <pass> ADC <n>: rr=vvvv ...`
of one pass (`--pass`, default 4: the census right after the first acquisition's ADC channel-mode writes, CH4 alone;
3: the census after the ADC start), with its header `census <pass> (...): ... each read twice back to back; ...`.
`rr=vvvv` is a register whose two reads came back valid and the same (raw wire words), `rr=vvvv/vvvv` one whose two
reads differ (live), `-(word)` a read that was not valid.

The stock side is the stock system's own read of each ADC register, `:CALibration:ADC:REG? <unit>,0x<reg>`, over its
raw SCPI port (`--host HOST`, `--port`, default 5555), for registers 0x00 to 0x7f of both ADCs except the OTP/fuse group
0x5f to 0x65, which is never queried (G-ACQ-11); or the replies saved by an earlier run (`--stock FILE`, lines `ADC REG
REPLY`; `--save-stock FILE` writes them, on the owner's machine). The stock read returns the stock software's logical
word, the wire word XOR a fixed mask per register; MASK FILE, supplied by the owner and kept on the owner's machine,
holds that mask, one line `REG MASK` (hexadecimal) for every queried register, `#` starts a comment. Stock's own masks
cover registers 0x00 to 0x67 only; its reply for 0x68 to 0x7f is XORed all the same, with words that are no mask of
those registers (they follow the mask table where the stock system keeps it): the file must hold, for 0x68 to 0x7f,
the words stock actually applies there, not 0, or those registers compare as differing. The tool compares
`reply XOR mask` with the census word, per ADC and register:

  equal       the census read it valid and live in neither read, with the same word
  differ      ... with another word
  live        its two census reads differ: compared with nothing
  not read    the census holds a read of it that is not valid
  ambiguous   the reply equals the mask: the wire word 0, or a stock read that failed (it returns the mask then)

It prints counts and register addresses only, never a word of the census, the replies or the masks (`--bits` adds,
for each register that differs, the bits that differ: the XOR of the two words, no word itself).

The comparison is meant with stock in the ADC channel mode of the census's acquisition, CH4 alone (OOS's mode 3).
Stock's channel mode follows every channel in use, not the display alone: the channels shown, the trigger's source, the
frequency counter's, the DVM's and the mask test's source. So the stock system is asked, besides the register queries,
for its setting: `:CHANnel<n>:DISPlay?` for CH1 to CH4, `:TRIGger:MODE?` (an edge trigger), `:TRIGger:EDGE:SOURce?`,
`:COUNter:ENABle?`, `:DVM:ENABle?` and `:MASK:ENABle?`; the run is refused unless CH4 alone is shown, the edge trigger's
source is CH4 and the counter, the DVM and the mask test are off (`--any-channels` compares anyway). Then, before the
comparison, it reads ADC 0's input mux (registers 0x54 and 0x55): the run is refused unless they are OOS's own CH4-alone
mux words (mode 3, `adc_start::MUX_MODE3`, logical words as stock replies them), which says stock applied that channel
mode. The owner sets the state on stock by hand, or `--set-ch4-alone` does it: it reads the setting, turns CH1 to CH3
off and CH4 on, the edge trigger's source to CH4 and the counter, the DVM and the mask test off, writing only the parts
that differ (the trigger mode is never changed: not an edge trigger is refused; a trigger source other than CH1 to CH4
is refused, as it could not be written back), waits `--settle` seconds, queries, and puts every part back as read (the
switches first), also after a failure (best effort: each write is tried and the setting read back; when it does not read
as before, it names the parts to set by hand and exits 1). Nothing else is written to the stock system. Exit 0 when the
comparison ran, 1 when an input or the stock state is refused, the stock system does not answer or the setting was not
put back (the reason names a line number, a register or a setting, never a word).
--self-test runs against a fake stock system it starts on a local port.
"""

import argparse
import re
import socket
import sys
import threading
import time
from pathlib import Path

ADC_REGS = range(0x80)
OTP_FUSE = range(0x5F, 0x66)
QUERIED = [r for r in ADC_REGS if r not in OTP_FUSE]
ADCS = (0, 1)
CLASSES = ("equal", "differ", "live", "not read", "ambiguous")
LIVE = "live"
READ = r"[0-9a-f]{4}|-\(0x[0-9a-f]+\)"
TOKEN = re.compile(rf"([0-9a-f]{{2}})=({READ})(?:/({READ}))?")


def word_of(read):
    return None if read.startswith("-") else int(read, 16)


def parse_census(text, pass_no):
    """{adc: {register: word, None (not valid) or LIVE}} of census `pass_no` in `text`; ValueError naming a line."""
    line_re = re.compile(rf"census {pass_no} ADC ([01]): (.*)$")
    header = re.compile(rf"census {pass_no} \([^)]*\): registers .* each read twice back to back;")
    reads, seen_header = {0: {}, 1: {}}, False
    for n, line in enumerate(text.splitlines(), 1):
        if header.search(line):
            if seen_header:
                raise ValueError(f"log line {n}: a second census {pass_no}: give a log of one run")
            seen_header = True
        m = line_re.search(line)
        if not m:
            continue
        adc = reads[int(m.group(1))]
        for token in m.group(2).split():
            t = TOKEN.fullmatch(token)
            if not t:
                raise ValueError(f"log line {n}: a read is not `rr=vvvv`, `rr=vvvv/vvvv` or one with `-(word)`")
            reg, first = int(t.group(1), 16), word_of(t.group(2))
            if t.group(3) is None:
                word = first
            else:
                second = word_of(t.group(3))
                word = None if None in (first, second) else LIVE if first != second else first
            if reg in OTP_FUSE:
                raise ValueError(f"log line {n}: a read of register {reg:#04x}, in the OTP/fuse group (never read)")
            if reg in adc:
                raise ValueError(f"log line {n}: register {reg:#04x} twice in census {pass_no}")
            adc[reg] = word
    if not seen_header:
        raise ValueError(f"no census {pass_no} header (`census {pass_no} (...): ... each read twice back to back`)")
    for a in ADCS:
        if sorted(reads[a]) != QUERIED:
            raise ValueError(f"census {pass_no} ADC {a}: {len(reads[a])} registers, not {len(QUERIED)}")
    return reads


def parse_masks(text):
    """{register: mask} for every queried register; ValueError naming a line."""
    masks = {}
    for n, line in enumerate(text.splitlines(), 1):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        f = line.split()
        try:
            reg, mask = int(f[0], 16), int(f[1], 16)
        except (ValueError, IndexError):
            raise ValueError(f"mask line {n}: not `REG MASK` in hexadecimal") from None
        if len(f) != 2 or reg not in ADC_REGS or not 0 <= mask <= 0xFFFF:
            raise ValueError(f"mask line {n}: not `REG MASK`, a register below 0x80 and a 16-bit mask")
        if reg in OTP_FUSE:
            raise ValueError(f"mask line {n}: register {reg:#04x} is in the OTP/fuse group, never queried")
        if reg in masks:
            raise ValueError(f"mask line {n}: register {reg:#04x} twice")
        masks[reg] = mask
    missing = [r for r in QUERIED if r not in masks]
    if missing:
        raise ValueError(f"the mask file has no mask for {len(missing)} register(s), the first {missing[0]:#04x}")
    return masks


def parse_reply(text):
    """The integer of a stock reply: decimal, 0x-hexadecimal or #H-hexadecimal; None when it is none of them."""
    t = text.strip()
    try:
        if t[:2].lower() == "0x":
            v = int(t[2:], 16)
        elif t[:2].upper() == "#H":
            v = int(t[2:], 16)
        else:
            v = int(t, 10)
    except ValueError:
        return None
    return v if 0 <= v <= 0xFFFF else None


def parse_stock(text):
    """{(adc, register): reply} from saved replies; ValueError naming a line."""
    out = {}
    for n, line in enumerate(text.splitlines(), 1):
        f = line.split("#", 1)[0].split()
        if not f:
            continue
        if len(f) != 3 or f[0] not in ("0", "1"):
            raise ValueError(f"stock line {n}: not `ADC REG REPLY`")
        reg, v = int(f[1], 16), parse_reply(f[2])
        if reg in OTP_FUSE or reg not in ADC_REGS or v is None:
            raise ValueError(f"stock line {n}: a register outside the queried ones or a reply that is not a number")
        if (int(f[0]), reg) in out:
            raise ValueError(f"stock line {n}: ADC {f[0]} register {reg:#04x} twice")
        out[int(f[0]), reg] = v
    missing = [(a, r) for a in ADCS for r in QUERIED if (a, r) not in out]
    if missing:
        raise ValueError(
            f"the saved replies lack {len(missing)} register(s), the first ADC {missing[0][0]} {missing[0][1]:#04x}"
        )
    return out


class Scpi:
    """A raw SCPI connection: one line out, one line back for a query."""

    def __init__(self, host, port, timeout=5.0):
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.buf = b""

    def write(self, cmd):
        self.sock.sendall(cmd.encode() + b"\n")

    def query(self, cmd):
        self.write(cmd)
        while b"\n" not in self.buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise OSError(f"the stock system closed the connection after `{cmd.split()[0]}`")
            self.buf += chunk
        line, self.buf = self.buf.split(b"\n", 1)
        return line.decode(errors="replace").strip()

    def close(self):
        self.sock.close()


CH4_ALONE = [False, False, False, True]
# OOS's own CH4-alone input mux of ADC 0 (channel mode 3, adc_start::MUX_MODE3): logical words, as stock replies them
MUX_CH4 = {0x54: 0x1084, 0x55: 0x0002}
# the parts of the stock setting that make stock use a channel, besides the display: (name, command, wanted)
SWITCHES = [
    ("the edge trigger's source", ":TRIGger:EDGE:SOURce", "CHAN4"),
    ("the frequency counter", ":COUNter:ENABle", "OFF"),
    ("the DVM", ":DVM:ENABle", "OFF"),
    ("the mask test", ":MASK:ENABle", "OFF"),
]


def display_states(scpi):
    """CH1 to CH4's display states as the stock system answers them (True: on)."""
    states = []
    for ch in range(1, 5):
        r = scpi.query(f":CHANnel{ch}:DISPlay?")
        if r not in ("0", "1", "ON", "OFF"):
            raise OSError(f"CH{ch}'s display state is not 0, 1, ON or OFF")
        states.append(r in ("1", "ON"))
    return states


def norm(name, reply):
    """A switch's reply as compared and written back: the source as CHANn (another source is refused before anything
    is written: it could not be written back as read), a state as ON or OFF."""
    r = reply.strip().upper()
    if name == SWITCHES[0][0]:
        m = re.fullmatch(r"CHAN(?:NEL)?([1-4])", r)
        if not m:
            raise OSError(f"{name} is not CH1 to CH4: set it to CH4 by hand")
        return f"CHAN{m.group(1)}"
    if r in ("1", "ON"):
        return "ON"
    if r in ("0", "OFF"):
        return "OFF"
    raise OSError(f"{name}'s state is not 0, 1, ON or OFF")


def read_setting(scpi):
    """The stock setting the channel mode follows: the display states, the trigger mode, the switches."""
    return {
        "display": display_states(scpi),
        "mode": scpi.query(":TRIGger:MODE?").strip().upper(),
        "switches": [norm(name, scpi.query(q + "?")) for name, q, _ in SWITCHES],
    }


def unmet(setting):
    """The parts of `setting` that make stock use another channel than CH4 alone, by name."""
    out = [] if setting["display"] == CH4_ALONE else ["CH4 alone shown"]
    if setting["mode"] != "EDGE":
        out.append("an edge trigger")
    out += [f"{name} {want}" for (name, _, want), got in zip(SWITCHES, setting["switches"], strict=True) if got != want]
    return out


def setting_text(setting):
    shown = " ".join(f"CH{ch} {'on' if on else 'off'}" for ch, on in enumerate(setting["display"], 1))
    parts = [f"{name} {got}" for (name, _, _), got in zip(SWITCHES, setting["switches"], strict=True)]
    return f"{shown}; trigger mode {setting['mode']}; " + ", ".join(parts)


def write_setting(scpi, now, display, switches, switches_first=False):
    """Writes the parts of the setting that differ from `now` (the setting as read): the display states and the
    switches, the switches first when restoring; each write tried even after one failed."""
    shown = [
        f":CHANnel{ch}:DISPlay {'ON' if on else 'OFF'}"
        for ch, (on, was) in enumerate(zip(display, now["display"], strict=True), 1)
        if on != was
    ]
    switched = [f"{q} {v}" for (_, q, _), v, was in zip(SWITCHES, switches, now["switches"], strict=True) if v != was]
    for c in switched + shown if switches_first else shown + switched:
        try:
            scpi.write(c)
        except OSError:
            pass


def restore(scpi, saved, out):
    """Puts the setting `saved` back (the switches first, then the display) and reads it back: whether it is as read
    before. Best effort: when not, the setting to restore by hand is printed."""
    try:
        now = read_setting(scpi)
    except OSError:
        now = {"display": [None] * 4, "switches": [None] * len(SWITCHES)}
    write_setting(scpi, now, saved["display"], saved["switches"], switches_first=True)
    try:
        back = read_setting(scpi)
    except OSError:
        back = None
    if back == saved:
        print("stock: the setting put back as read: " + setting_text(back), file=out)
        return True
    print("stock: the setting is NOT confirmed as read before; set it by hand: " + setting_text(saved), file=out)
    return False


def check_mux(scpi, units):
    """ADC 0's input mux as stock replies it: Err unless it is OOS's CH4-alone mux (channel mode 3)."""
    for reg, want in MUX_CH4.items():
        v = parse_reply(scpi.query(f":CALibration:ADC:REG? {units[0]},0x{reg:02x}"))
        if v != want:
            raise ValueError(
                f"stock's ADC 0 register {reg:#04x} is not OOS's CH4-alone mux word (channel mode 3): stock uses "
                "another channel (the trigger's, the counter's, the DVM's or the mask test's source?), or its "
                "acquisition has not applied the setting (RUN)"
            )


def query_stock(scpi, units):
    """{(adc, register): reply} from the stock system; the OTP/fuse group is never asked."""
    out = {}
    for a in ADCS:
        for reg in QUERIED:
            assert reg not in OTP_FUSE  # never a query of the OTP/fuse group
            v = parse_reply(scpi.query(f":CALibration:ADC:REG? {units[a]},0x{reg:02x}"))
            if v is None:
                raise OSError(f"the reply for ADC {a} register {reg:#04x} is not a number")
            out[a, reg] = v
    return out


def classify(census, stock, masks):
    """{adc: {register: class}} and {adc: {register: xor}} for the registers that differ."""
    classes, xors = {a: {} for a in ADCS}, {a: {} for a in ADCS}
    for a in ADCS:
        for reg in QUERIED:
            c, reply = census[a][reg], stock[a, reg]
            if c is LIVE:
                k = "live"
            elif c is None:
                k = "not read"
            elif reply == masks[reg]:
                k = "ambiguous"
            elif c == reply ^ masks[reg]:
                k = "equal"
            else:
                k = "differ"
                xors[a][reg] = c ^ reply ^ masks[reg]
            classes[a][reg] = k
    return classes, xors


def report(classes, xors, pass_no, bits=False):
    out = [
        f"census {pass_no} against the stock system's :CALibration:ADC:REG? (reply XOR the owner's mask), registers "
        "0x00 to 0x7f of both ADCs but 0x5f to 0x65"
    ]
    total = dict.fromkeys(CLASSES, 0)
    for a in ADCS:
        n = {k: sum(1 for v in classes[a].values() if v == k) for k in CLASSES}
        for k in CLASSES:
            total[k] += n[k]
        out.append(f"ADC {a}: " + ", ".join(f"{n[k]} {k}" for k in CLASSES))
    out.append(f"both: {sum(total.values())} registers, " + ", ".join(f"{total[k]} {k}" for k in CLASSES))
    for k in CLASSES[1:]:
        regs = [f"ADC {a} {r:#04x}" for a in ADCS for r in QUERIED if classes[a][r] == k]
        if k == "differ" and bits:
            regs = [f"ADC {a} {r:#04x} (bits {xors[a][r]:#06x})" for a in ADCS for r in QUERIED if r in xors[a]]
        out.append(f"{k}: " + (", ".join(regs) if regs else "none"))
    return out


def run(args, out=sys.stdout):
    census = parse_census(Path(args.log).read_text(errors="replace"), args.pass_no)
    masks = parse_masks(Path(args.mask).read_text())
    try:
        units = [int(u) for u in args.units.split(",")]
    except ValueError:
        raise ValueError("--units takes two unit numbers, ADC 0's and ADC 1's") from None
    if len(units) != 2 or units[0] == units[1] or min(units) < 0:
        raise ValueError("--units takes two different unit numbers, ADC 0's and ADC 1's")
    restored = True
    if args.stock:
        stock = parse_stock(Path(args.stock).read_text())
    else:
        scpi = Scpi(args.host, args.port)
        saved = None
        try:
            setting = read_setting(scpi)
            print("stock: " + setting_text(setting), file=out)
            missing = unmet(setting)
            if args.set_ch4_alone and missing:
                if setting["mode"] != "EDGE":
                    raise ValueError("the stock trigger is not an edge trigger: set an edge trigger by hand")
                saved = setting
                write_setting(scpi, setting, CH4_ALONE, [want for _, _, want in SWITCHES])
                time.sleep(args.settle)
                if unmet(read_setting(scpi)):
                    raise OSError("the stock system does not read CH4 alone, its trigger on CH4 and the rest off")
                print(
                    "stock: CH4 alone, the edge trigger on CH4, counter, DVM and mask test off for the queries (the "
                    "setting as read is put back afterwards)",
                    file=out,
                )
            elif missing and not args.any_channels:
                raise ValueError(
                    "the stock system uses another channel than CH4 alone; it needs: "
                    + ", ".join(missing)
                    + ". Set it by hand, or give --set-ch4-alone or --any-channels"
                )
            if not args.any_channels:
                check_mux(scpi, units)
                print("stock: ADC 0's input mux reads OOS's CH4-alone words (channel mode 3)", file=out)
            stock = query_stock(scpi, units)
        finally:
            try:
                if saved is not None:
                    restored = restore(scpi, saved, out)
            finally:
                scpi.close()
        if args.save_stock:
            Path(args.save_stock).write_text(
                "".join(f"{a} {r:02x} {stock[a, r]:#06x}\n" for a in ADCS for r in QUERIED)
            )
    classes, xors = classify(census, stock, masks)
    for line in report(classes, xors, args.pass_no, args.bits):
        print(line, file=out)
    if not restored:
        raise OSError("the setting was not put back as read (above): set it by hand")


def self_test():
    import io
    import tempfile

    wire = {(a, r): (0x1000 * a + 37 * r + 5) & 0xFFFF for a in ADCS for r in QUERIED}
    masks = {r: (0x0101 * r) & 0xFFFF for r in QUERIED}
    masks[0x0D] = 0x3000
    # the census: ADC 0's mux the CH4-alone words, ADC 0's 0x56 differs, ADC 1's 0x70 is live, ADC 0's 0x20 not
    # valid, ADC 1's 0x01 wire 0
    census_words = dict(wire)
    for r, logical in MUX_CH4.items():
        census_words[0, r] = logical ^ masks[r]
    census_words[1, 0x01] = 0
    stock_wire = dict(census_words)
    stock_wire[0, 0x56] ^= 0x0C30

    def log(pass_no=4, twice=True):
        lines = ["bringup: ---- first-frame"]
        lines.append(
            f"bringup: census {pass_no} (after the ADC channel-mode writes, before the arm): registers 0x00 "
            "to 0x7f of both ADCs, each read twice back to back; 0x5f to 0x65 not read (the OTP/fuse group)"
            if twice
            else f"bringup: census {pass_no} (x): registers 0x00 to 0x7f of both ADCs; ..."
        )
        for a in ADCS:
            toks = []
            for r in QUERIED:
                w = census_words[a, r]
                if (a, r) == (1, 0x70):
                    toks.append(f"{r:02x}={w:04x}/{w ^ 1:04x}")
                elif (a, r) == (0, 0x20):
                    toks.append(f"{r:02x}=-(0x0)/{w:04x}")
                else:
                    toks.append(f"{r:02x}={w:04x}")
            for k in range(0, len(toks), 16):
                lines.append(f"bringup: census {pass_no} ADC {a}: " + " ".join(toks[k : k + 16]))
        return "\n".join(lines) + "\n"

    ch4 = {"mode": "EDGE", "source": "CHAN4", "counter": "0", "dvm": "0", "mask": "0"}

    class Fake:
        """A fake stock system: answers the queries, records every command, applies the setting's writes."""

        def __init__(self, shown, stuck_after_queries=False, close_after=None, mux_ch1=False, **setting):
            self.shown, self.cmds, self.mux_ch1 = list(shown), [], mux_ch1
            self.setting = dict(ch4, **setting)
            # setting writes after the first register query are ignored; the connection closes after N commands
            self.stuck, self.close_after, self.queried = stuck_after_queries, close_after, False
            self.srv = socket.create_server(("127.0.0.1", 0))
            self.port = self.srv.getsockname()[1]
            threading.Thread(target=self.serve, daemon=True).start()

        def serve(self):
            keys = {
                ":TRIGger:MODE": "mode",
                ":TRIGger:EDGE:SOURce": "source",
                ":COUNter:ENABle": "counter",
                ":DVM:ENABle": "dvm",
                ":MASK:ENABle": "mask",
            }
            conn, _ = self.srv.accept()
            f = conn.makefile("rwb")
            for raw in f:
                cmd = raw.decode().strip()
                self.cmds.append(cmd)
                if self.close_after is not None and len(self.cmds) > self.close_after:
                    conn.close()
                    return
                m = re.fullmatch(r":CALibration:ADC:REG\? (\d),0x([0-9a-f]{2})", cmd)
                d = re.fullmatch(r":CHANnel(\d):DISPlay(\?| ON| OFF)", cmd)
                k = re.fullmatch(r"(:[A-Za-z:]+)(\?| (\S+))", cmd)
                frozen = self.stuck and self.queried
                if m:
                    self.queried = True
                    a, r = int(m.group(1)), int(m.group(2), 16)
                    v = stock_wire[a, r] ^ masks[r]
                    if self.mux_ch1 and (a, r) == (0, 0x54):
                        v = 0x8421
                    f.write(f"{v}\n".encode())
                elif d and d.group(2) == "?":
                    f.write(b"1\n" if self.shown[int(d.group(1)) - 1] else b"0\n")
                elif d and not frozen:
                    self.shown[int(d.group(1)) - 1] = d.group(2) == " ON"
                elif k and k.group(1) in keys and k.group(2) == "?":
                    f.write(f"{self.setting[keys[k.group(1)]]}\n".encode())
                elif k and k.group(1) in keys and not frozen:
                    self.setting[keys[k.group(1)]] = k.group(3)
                f.flush()

    tmp = Path(tempfile.mkdtemp())
    (tmp / "log").write_text(log())
    (tmp / "mask").write_text("# reg mask\n" + "".join(f"{r:02x} {m:04x}\n" for r, m in masks.items()))

    def go(*extra, shown=(False, False, False, True), fake=None, **setting):
        fake = fake or Fake(shown, **setting)
        p = parser()
        a = p.parse_args(
            [
                str(tmp / "log"),
                "--mask",
                str(tmp / "mask"),
                "--host",
                "127.0.0.1",
                "--port",
                str(fake.port),
                "--settle",
                "0",
                *extra,
            ]
        )
        buf = io.StringIO()
        run(a, buf)
        return buf.getvalue(), fake

    text, fake = go("--save-stock", str(tmp / "saved"))
    assert "ADC 0: 119 equal, 1 differ, 0 live, 1 not read, 0 ambiguous" in text, text
    assert "ADC 1: 119 equal, 0 differ, 1 live, 0 not read, 1 ambiguous" in text, text
    assert "differ: ADC 0 0x56\n" in text and "live: ADC 1 0x70\n" in text and "ambiguous: ADC 1 0x01\n" in text
    assert "ADC 0's input mux reads OOS's CH4-alone words" in text, text
    assert "not read: ADC 0 0x20\n" in text, text
    queried = [c for c in fake.cmds if c.startswith(":CAL")]
    assert len(queried) == 2 * len(QUERIED) + 2, "the mux first, then every register"
    assert queried[:2] == [":CALibration:ADC:REG? 0,0x54", ":CALibration:ADC:REG? 0,0x55"], queried[:2]
    assert not any(int(c.rsplit("0x", 1)[1], 16) in OTP_FUSE for c in queried), "never the OTP/fuse group"
    assert all("?" in c for c in fake.cmds), "nothing but queries without --set-ch4-alone"
    for c in [":TRIGger:MODE?", ":TRIGger:EDGE:SOURce?", ":COUNter:ENABle?", ":DVM:ENABle?", ":MASK:ENABle?"]:
        assert c in fake.cmds, c
    for w in (set(wire.values()) | set(masks.values())) - {0x1084, 0x0002}:
        assert f"{w:04x}" not in text and f"{w:#06x}" not in text, f"a word is printed: {w:#06x}"
    print("self-test: CH4 alone already: queries only, counts and addresses, no word, never the OTP/fuse group")

    text, _ = go("--bits")
    assert "differ: ADC 0 0x56 (bits 0x0c30)" in text, text
    a = parser().parse_args([str(tmp / "log"), "--mask", str(tmp / "mask"), "--stock", str(tmp / "saved")])
    buf = io.StringIO()
    run(a, buf)
    assert "ADC 0: 119 equal, 1 differ" in buf.getvalue() and "stock:" not in buf.getvalue()
    print("self-test: --bits gives the differing bits only; saved replies compare offline")

    for kw, why in [
        ({"shown": (True, False, False, True)}, "CH4 alone shown"),
        ({"source": "CHAN1"}, "the edge trigger's source CHAN4"),
        ({"counter": "1"}, "the frequency counter OFF"),
        ({"dvm": "ON"}, "the DVM OFF"),
        ({"mask": "1"}, "the mask test OFF"),
        ({"mode": "PULSe"}, "an edge trigger"),
    ]:
        try:
            go(**kw)
        except ValueError as e:
            assert "uses another channel than CH4 alone" in str(e) and why in str(e), (why, str(e))
        else:
            raise AssertionError(f"not refused: {why}")
    try:
        go("--set-ch4-alone", mode="PULSe", source="CHAN1")
    except ValueError as e:
        assert "not an edge trigger" in str(e), str(e)
    else:
        raise AssertionError("the trigger mode changed by --set-ch4-alone")
    try:
        go(fake=Fake((False, False, False, True), mux_ch1=True))
    except ValueError as e:
        assert "register 0x54 is not OOS's CH4-alone mux word" in str(e), str(e)
    else:
        raise AssertionError("not refused: stock's mux not CH4 alone")
    text, _ = go("--any-channels", fake=Fake((True, False, False, True), mux_ch1=True, source="CHAN1"))
    assert "ADC 0: 118 equal, 2 differ" in text and "input mux reads" not in text, text
    print(
        "self-test: another channel in use (shown, trigger source, counter, DVM, mask test, no edge trigger) or a mux "
        "not CH4 alone's refused; --any-channels compares anyway"
    )
    text, fake = go("--set-ch4-alone", shown=(True, False, True, True), source="CHAN1", counter="1")
    writes = [c for c in fake.cmds if "?" not in c]
    want_set = [":CHANnel1:DISPlay OFF", ":CHANnel3:DISPlay OFF", ":TRIGger:EDGE:SOURce CHAN4", ":COUNter:ENABle OFF"]
    want_back = [":TRIGger:EDGE:SOURce CHAN1", ":COUNter:ENABle ON", ":CHANnel1:DISPlay ON", ":CHANnel3:DISPlay ON"]
    assert writes == want_set + want_back, writes
    assert fake.shown == [True, False, True, True] and fake.setting == dict(ch4, source="CHAN1", counter="ON"), (
        fake.setting
    )
    assert "put back as read: CH1 on CH2 off CH3 on CH4 on" in text, text
    first_query = next(i for i, c in enumerate(fake.cmds) if c.startswith(":CAL"))
    assert fake.cmds.index(":COUNter:ENABle OFF") < first_query
    assert not any(c.startswith(":TRIGger:MODE ") for c in fake.cmds), "the trigger mode is never written"
    try:
        go("--set-ch4-alone", source="EXT")
    except OSError as e:
        assert "not CH1 to CH4" in str(e), str(e)
    else:
        raise AssertionError("a source that cannot be written back taken")
    print(
        "self-test: --set-ch4-alone changes only what differs (CH4 alone, the trigger on CH4, the rest off), puts it "
        "back as read (the switches first), and refuses a source it could not write back"
    )

    for fake, why in [
        (Fake((True, False, True, True), stuck_after_queries=True), "not put back as read"),
        (Fake((True, False, True, True), close_after=20), "closed the connection"),
    ]:
        buf = io.StringIO()
        a = parser().parse_args(
            [
                str(tmp / "log"),
                "--mask",
                str(tmp / "mask"),
                "--host",
                "127.0.0.1",
                "--port",
                str(fake.port),
                "--settle",
                "0",
                "--set-ch4-alone",
            ]
        )
        try:
            run(a, buf)
        except OSError as e:
            assert why in str(e), (why, str(e))
        else:
            raise AssertionError(f"not a failure: {why}")
        assert "NOT confirmed as read before; set it by hand: CH1 on CH2 off CH3 on CH4 on" in buf.getvalue(), (
            buf.getvalue()
        )
    print("self-test: a restore the stock system ignores and a connection lost mid-run fail and name the states")

    # a census read not valid is not read even where the reply equals the mask; duplicate saved rows, one unit for both
    # ADCs refused
    stock_wire[0, 0x20] = 0
    text, _ = go()
    assert "not read: ADC 0 0x20\n" in text and "ambiguous: ADC 1 0x01\n" in text, text
    saved_rows = (tmp / "saved").read_text()
    (tmp / "dup").write_text(saved_rows + saved_rows.splitlines()[0] + "\n")
    for extra, fault in [
        (["--stock", str(tmp / "dup")], "twice"),
        (["--stock", str(tmp / "saved"), "--units", "0,0"], "two different unit numbers"),
    ]:
        a = parser().parse_args([str(tmp / "log"), "--mask", str(tmp / "mask"), *extra])
        try:
            run(a, io.StringIO())
        except ValueError as e:
            assert fault in str(e), (fault, str(e))
        else:
            raise AssertionError(fault)
    print("self-test: an invalid census read is not read before ambiguous; duplicate rows and one unit refused")

    bad_masks = masks.copy()
    del bad_masks[0x30]
    for text_in, fault in [
        ("".join(f"{r:02x} {m:04x}\n" for r, m in bad_masks.items()), "no mask for 1 register(s), the first 0x30"),
        ("5f 0000\n", "OTP/fuse group"),
        ("zz 0\n", "not `REG MASK`"),
    ]:
        try:
            parse_masks(text_in)
        except ValueError as e:
            assert fault in str(e), (fault, str(e))
        else:
            raise AssertionError(fault)
    for text_in, fault in [
        (log().replace(" 5e=", " 5f=", 1), "OTP/fuse group"),
        (log(twice=False), "no census 4 header"),
        (log(3), "no census 4 header"),
        (log() + log(), "a second census 4"),
        (re.sub(r" 01=[0-9a-f]{4}", "", log(), count=1), "120 registers, not 121"),
    ]:
        try:
            parse_census(text_in, 4)
        except ValueError as e:
            assert fault in str(e), (fault, str(e))
            assert not any(f"{w:04x}" in str(e) for w in wire.values())
        else:
            raise AssertionError(fault)
    assert parse_census(log(3), 3)[0][0x00] == wire[0, 0]
    assert (parse_reply("0x1a"), parse_reply("#H1A"), parse_reply("26"), parse_reply("x"), parse_reply("70000")) == (
        26,
        26,
        26,
        None,
        None,
    )
    print(
        "self-test: a short or OTP mask file, an OTP read, a census without its header, two censuses, a short "
        "census refused; replies in decimal and hexadecimal"
    )
    print("self-test passed")


def parser():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("log", nargs="?", help="the saved output of `oos-fpgad bringup`")
    p.add_argument("--mask", help="the owner's per-register mask file (REG MASK a line)")
    p.add_argument("--pass", dest="pass_no", type=int, default=4, choices=(3, 4), help="the census to compare")
    p.add_argument("--host", help="the scope under the stock system")
    p.add_argument("--port", type=int, default=5555, help="its raw SCPI port (default 5555)")
    p.add_argument("--units", default="0,1", help="the unit numbers of ADC 0 and ADC 1 in the query (default 0,1)")
    p.add_argument("--stock", help="replies saved by --save-stock instead of the queries")
    p.add_argument("--save-stock", help="write the replies here (the owner's machine only)")
    p.add_argument(
        "--set-ch4-alone",
        action="store_true",
        help="CH4 alone, the trigger on CH4, counter, DVM and mask test off on stock for the queries, then restore",
    )
    p.add_argument("--any-channels", action="store_true", help="compare whatever channels stock uses")
    p.add_argument("--settle", type=float, default=2.0, help="seconds after --set-ch4-alone (default 2)")
    p.add_argument("--bits", action="store_true", help="name the differing bits (XOR) of each register that differs")
    p.add_argument("--self-test", action="store_true", help="run against a fake stock system")
    return p


def main():
    p = parser()
    args = p.parse_args()
    if args.self_test:
        self_test()
        return
    if not args.log or not args.mask or bool(args.host) == bool(args.stock):
        p.error("give LOG, --mask and one of --host or --stock (or --self-test)")
    try:
        run(args)
    except (OSError, ValueError) as exc:
        p.exit(1, f"adc-stock-compare: {exc}\n")


if __name__ == "__main__":
    main()
