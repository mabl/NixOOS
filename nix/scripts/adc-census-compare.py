#!/usr/bin/env python3
"""adc-census-compare.py CENSUS --table TABLE [--counts-only]: class the ADC bootstrap's writes against a census.

CENSUS is the output of `oos-fpgad bringup --until census` (OOS 0029) as saved on the owner's machine: the lines
`census <pass> ADC <n>: rr=vvvv ...` (other lines, and a `bringup: ` prefix, are passed over). The census reads each
register twice back to back: `rr=vvvv` is a register whose two reads came back valid and the same, `rr=vvvv/vvvv` one
whose two reads differ (live: it changes on its own, so it is compared with nothing), and a read written `-(word)` was
not valid. Each pass used needs its header `census <pass> (...): registers ... each read twice back to back; ...`; a
census of an earlier OOS 0029, read once, is refused, as its live registers are not known. A pass that failed (a read
not valid) still parses, its reads not valid are `not readable`; the bring-up procedure classifies only a run that
passed in full. Census 1 and 2 are the state of both
ADCs after the stock-shaped supply cycle with the FPGA configured: the powered re-entry state, not the ADCs' reset
state; census 1 is needed, census 2 is used when there. Census 0, read before the cycle, is not that
state and is passed over, as is any other pass. The census never reads the OTP/fuse group 0x5f..0x65; a census that
holds a read there is refused.

TABLE is the stock software's ADC bootstrap table as CSV, kept on the owner's machine: rows
`table,index,adc_register,value,consumed`, of which the `raw` rows with `consumed` = `yes` are the bootstrap's ordered
raw wire writes (110, both ADCs alike, no XOR). The census's words are raw wire words too, so the two compare directly.

Each bootstrap entry is classed per ADC as
  equal                 the census read that register valid, with the entry's word, in every pass
  differs               the census read it valid, with another word
  live: not comparable  its two reads differed in census 1 or 2 (OOS names it live)
  settles at each power-up: not comparable
                        a register of one ADC that holds within a census but reads another value after every supply
                        cycle (ADC_ROLES, as OOS's `bringup::ADC_ROLES`: ADC 0's 0x37)
  not read              the register is in the OTP/fuse group (the census never reads it: G-ACQ-11)
  not readable          the census holds a read of it that is not valid, or its passes disagree
and the same by register, with the table's last write of each register. The bits the stock software reads as status
(STATUS_BITS, as OOS's `bringup::STATUS_BITS`) are left out of both the comparison with the entry's word and that
between passes, as OOS's census leaves them out between censuses. The output names the entries by their index
and register and gives the counts; **it never prints a word of the table or of the census**, so the output can go into
the build's docs (the counts) while both inputs stay on the owner's machine. Exit 0 when both inputs parse, 1 when
one is refused (the reason names a line number, never its words). --self-test runs on synthetic inputs it builds.
"""

import argparse
import csv
import io
import re
import sys
from pathlib import Path

ADC_REGS = range(0x80)
OTP_FUSE = range(0x5F, 0x66)
CENSUS_REGS = [r for r in ADC_REGS if r not in OTP_FUSE]
BOOTSTRAP_ENTRIES = 110  # the stock bootstrap writes the first 110 raw pairs
SETTLES = "settles at each power-up"
CLASSES = ("equal", "differs", "live: not comparable", f"{SETTLES}: not comparable", "not read", "not readable")
HEADER = ["table", "index", "adc_register", "value", "consumed"]

# Bits the stock software reads as a status, not as a setting it wrote (register: bits): bit 1 of 0x07, the feedback
# of its SYNC-delay scan; bit 6 of 0x16 + 8k for the eight cores, which its QADC calibration polls as done. OOS
# 0029's `bringup::STATUS_BITS` holds the same.
STATUS_BITS = {0x07: 0x0002, **{0x16 + 8 * k: 0x0040 for k in range(8)}}
LIVE = "live"  # a register whose two back-to-back reads differed
# Registers of one ADC with a role found at the bench, left out as OOS 0029's `bringup::ADC_ROLES` leaves them out
# between censuses: ADC 0's 0x37 read the same in both reads of each census and another value after every supply cycle
# on unit 2, while ADC 1's held (docs/bringup.md S2, docs/mainline-gaps.md G-ACQ-13). (ADC, register): role.
ADC_ROLES = {(0, 0x37): SETTLES}

LINE = re.compile(r"census ([012]) ADC ([01]): (.*)$")
TWICE = re.compile(r"census ([012]) \([^)]*\): registers .* each read twice back to back;")
READ = r"[0-9a-f]{4}|-\(0x[0-9a-f]+\)"
TOKEN = re.compile(rf"([0-9a-f]{{2}})=({READ})(?:/({READ}))?")


def word_of(read):
    """The word of one read as printed: an int, or None when it was not valid."""
    return None if read.startswith("-") else int(read, 16)


def parse_census(text):
    """{pass: {adc: {register: word, None or LIVE}}} from the census lines of `text`; ValueError naming a line."""
    passes, twice = {}, set()
    for n, line in enumerate(text.splitlines(), 1):
        if t := TWICE.search(line):
            twice.add(t.group(1))
        m = LINE.search(line)
        if not m or m.group(1) == "0":
            continue  # census 0 is the state before the cycle, not the re-entry state
        reads = passes.setdefault(m.group(1), {0: {}, 1: {}})[int(m.group(2))]
        for token in m.group(3).split():
            t = TOKEN.fullmatch(token)
            if not t:
                raise ValueError(f"census line {n}: a read is not `rr=vvvv`, `rr=vvvv/vvvv` or one with `-(word)`")
            reg, first = int(t.group(1), 16), word_of(t.group(2))
            if t.group(3) is None:
                word = first
            else:
                second = word_of(t.group(3))
                word = None if None in (first, second) else LIVE if first != second else first
            if reg in OTP_FUSE:
                raise ValueError(f"census line {n}: a read of register {reg:#04x}, in the OTP/fuse group (never read)")
            if reg in reads:
                raise ValueError(f"census line {n}: register {reg:#04x} read twice in one pass")
            reads[reg] = word
    if "1" not in passes:
        raise ValueError("no census 1 lines (`census 1 ADC <n>: ...`)")
    for p, adcs in passes.items():
        if p not in twice:
            raise ValueError(
                f"census {p}: its header does not say each register was read twice back to back (a census of an "
                "earlier OOS 0029): its live registers are not known"
            )
        for adc, reads in adcs.items():
            if sorted(reads) != CENSUS_REGS:
                raise ValueError(f"census {p} ADC {adc}: {len(reads)} registers, not the census's {len(CENSUS_REGS)}")
    return passes


def parse_table(text):
    """The bootstrap's ordered writes [(index, register, word)] from the table's CSV; ValueError naming a line."""
    rows = csv.reader(io.StringIO(text))
    if next(rows, None) != HEADER:
        raise ValueError(f"table line 1: not the header {','.join(HEADER)}")
    writes = []
    for n, row in enumerate(rows, 2):
        if len(row) != len(HEADER):
            raise ValueError(f"table line {n}: not {len(HEADER)} fields")
        if row[0] != "raw" or row[4] != "yes":
            continue
        try:
            index, reg, word = int(row[1], 0), int(row[2], 0), int(row[3], 0)
        except ValueError:
            raise ValueError(f"table line {n}: index, register or value is not a number") from None
        if reg not in ADC_REGS or not 0 <= word <= 0xFFFF:
            raise ValueError(f"table line {n}: the register is not below 0x80 or the value not 16 bits")
        writes.append((index, reg, word))
    if [w[0] for w in writes] != list(range(BOOTSTRAP_ENTRIES)):
        raise ValueError(
            f"the table's consumed raw rows are not the indices 0..{BOOTSTRAP_ENTRIES - 1} in order "
            f"({len(writes)} rows): not the stock ADC bootstrap"
        )
    return writes


def classify(reg, word, passes, adc):
    """The class of a write of `word` to register `reg` of ADC `adc` against every pass of the census."""
    if reg in OTP_FUSE:
        return "not read"
    reads = {p[adc][reg] for p in passes.values()}
    if LIVE in reads:
        return "live: not comparable"
    if (adc, reg) in ADC_ROLES:
        return f"{ADC_ROLES[adc, reg]}: not comparable"
    if None in reads:
        return "not readable"
    keep = 0xFFFF & ~STATUS_BITS.get(reg, 0)
    reads = {r & keep for r in reads}
    if len(reads) != 1:
        return "not readable"
    return "equal" if reads == {word & keep} else "differs"


def compare(writes, passes):
    """Lines of the report: per entry, per register (the last write of each), the counts per ADC. No words."""
    out = [
        f"census: {len(passes)} pass(es), both ADCs, {len(CENSUS_REGS)} registers each, each read twice "
        "(0x5f..0x65 not read)"
    ]
    out.append(f"table: {len(writes)} bootstrap writes to {len({w[1] for w in writes})} registers")
    counts = {key: {adc: dict.fromkeys(CLASSES, 0) for adc in (0, 1)} for key in ("entries", "registers")}
    for index, reg, word in writes:
        c = [classify(reg, word, passes, adc) for adc in (0, 1)]
        for adc in (0, 1):
            counts["entries"][adc][c[adc]] += 1
        out.append(f"entry {index:3d} register {reg:#04x}: ADC 0 {c[0]}, ADC 1 {c[1]}")
    last = {reg: word for _, reg, word in writes}
    for reg, word in sorted(last.items()):
        for adc in (0, 1):
            counts["registers"][adc][classify(reg, word, passes, adc)] += 1

    def live(adc, r):
        return any(p[adc][r] == LIVE for p in passes.values())

    def unstable(adc, r):
        reads = {p[adc][r] for p in passes.values()}
        if LIVE in reads or None in reads or (adc, r) in ADC_ROLES:
            return False
        return len({w & ~STATUS_BITS.get(r, 0) for w in reads}) > 1

    pairs = [(adc, r) for adc in (0, 1) for r in CENSUS_REGS]
    for key, what in (("entries", "bootstrap entries"), ("registers", "registers (the last write of each)")):
        for adc in (0, 1):
            c = counts[key][adc]
            out.append(f"ADC {adc}, {what}: " + ", ".join(f"{c[k]} {k}" for k in CLASSES))
    out.append(
        f"live (ADC, register) pairs (two reads differ in census 1 or 2): {sum(live(*p) for p in pairs)} of "
        f"{len(pairs)}, {sum(live(*p) for p in pairs if p[1] in last)} of them the table's registers"
    )
    out.append(
        "(ADC, register) pairs of the table's registers, live in no pass, whose census passes disagree (not readable): "
        f"{sum(unstable(*p) for p in pairs if p[1] in last)}"
    )
    out.append(
        "registers by role, not compared: "
        + ", ".join(f"ADC {a} {r:#04x} ({role})" for (a, r), role in sorted(ADC_ROLES.items()))
    )
    out.append(
        "equal/differs are against the powered re-entry state after the supply cycle, not reset defaults; the status "
        "bits and the registers by role are not compared"
    )
    return out


def run(census_text, table_text, counts_only=False):
    """The report for the two inputs' texts; ValueError when one is refused."""
    lines = compare(parse_table(table_text), parse_census(census_text))
    return [line for line in lines if not (counts_only and line.startswith("entry "))]


def self_test():
    """Builds a synthetic table and census, checks the classes and counts, that no word is printed and refusals."""
    # synthetic addresses: repeated ones and both edges of the OTP/fuse group, then an ascending run
    regs = [0x30, 0x5E, 0x5F, 0x65, 0x66, 0x30, 0x41, 0x41, *range(0x01, 0x6F)][:BOOTSTRAP_ENTRIES]
    words = [0xA000 | i * 7 for i in range(BOOTSTRAP_ENTRIES)]
    table = [",".join(HEADER)]
    table += [f"raw,{i},{r:#04x},{w:#06x},yes" for i, (r, w) in enumerate(zip(regs, words, strict=True))]
    table += [f"raw,{BOOTSTRAP_ENTRIES},0x0d,0x1234,no", "seed,0,0x00,0x0,", "xor_mask,0,0x00,0x0,"]
    table_text = "\n".join(table) + "\n"
    last = dict(zip(regs, words, strict=True))

    TWICE_LINE = (
        "census {} (after the cycle): registers 0x00 to 0x7f of both ADCs, each read twice back to back; 0x5f to 0x65 "
        "not read (the OTP/fuse group)\n"
    )

    def token(r, word):
        """`word`: an int, None (not valid) or a pair of the two reads."""
        if isinstance(word, tuple):
            return f"{r:02x}=" + "/".join("-(0x0)" if w is None else f"{w:04x}" for w in word)
        return f"{r:02x}=-(0x0)" if word is None else f"{r:02x}={word:04x}"

    def census(changes=None, passes=("0", "1"), twice=True):
        changes = changes or {}
        lines = ["bringup: ---- census"]
        for p in passes:
            if twice:
                lines.append("bringup: " + TWICE_LINE.format(p))
            for adc in (0, 1):
                tokens = []
                for r in CENSUS_REGS:
                    tokens.append(token(r, changes.get((p, adc, r), 0x0BAD if p == "0" else last.get(r, 0x5A5A))))
                for k in range(0, len(tokens), 16):
                    lines.append(f"bringup: census {p} ADC {adc}: " + " ".join(tokens[k : k + 16]))
            # OOS prints the pass's summary only when every read came back valid; a failed pass ends without it
            valid = [
                w is not None and (not isinstance(w, tuple) or None not in w) for k, w in changes.items() if k[0] == p
            ]
            if twice and all(valid):
                lines.append(f"bringup: census {p}: 484 of 484 reads valid (every register read twice, back to back)")
        lines.append("bringup: census 9 ADC 0: 00=0bad")
        return "\n".join(lines) + "\n"

    def disagree(out):
        return next(line for line in out if "whose census passes disagree" in line)

    def refused(fault, census_text, table=table_text):
        try:
            run(census_text, table)
        except ValueError as exc:
            assert fault in str(exc), (fault, str(exc))
            for w in words:
                assert f"{w:04x}" not in str(exc), str(exc)
        else:
            raise AssertionError(f"not refused: {fault}")

    out = run(census(), table_text)
    repeated = sum(1 for i, r in enumerate(regs) if r not in OTP_FUSE and last[r] != words[i])
    otp_entries = sum(r in OTP_FUSE for r in regs)
    readable = BOOTSTRAP_ENTRIES - otp_entries
    settles = regs.count(0x37)
    want = f"{readable - repeated - settles} equal, {repeated} differs, 0 live: not comparable, {settles} {SETTLES}: "
    want += f"not comparable, {otp_entries} not read, 0 not readable"
    assert f"ADC 0, bootstrap entries: {want}" in out, out[-8:]
    want = f"{readable - repeated} equal, {repeated} differs, 0 live: not comparable, 0 {SETTLES}: not comparable, "
    want += f"{otp_entries} not read, 0 not readable"
    assert f"ADC 1, bootstrap entries: {want}" in out, out[-8:]
    print("self-test: a census equal to the table's last writes classes every other write of a register as differs")

    # ADC 1: one register differs, one reads not valid (a failed pass: no summary line); ADC 0 unchanged
    two = census({("1", 1, 0x10): 0x0001, ("1", 1, 0x20): None})
    assert "census 1: 484 of 484" not in two
    out = run(two, table_text)
    assert any(line.endswith("register 0x10: ADC 0 equal, ADC 1 differs") for line in out), out
    assert any(line.endswith("register 0x20: ADC 0 equal, ADC 1 not readable") for line in out)
    regs_line = next(line for line in out if line.startswith("ADC 1, registers"))
    n_regs = len(last)
    n_otp = len([r for r in last if r in OTP_FUSE])
    want = f"{n_regs - n_otp - 2} equal, 1 differs, 0 live: not comparable, 0 {SETTLES}: not comparable, {n_otp} not "
    want += "read, 1 not readable"
    assert regs_line.endswith(want), regs_line
    print("self-test: a differing and an invalid read are classed per ADC and per register")

    # two passes that disagree at one register
    out = run(census({("2", 0, 0x30): 0x0002}, passes=("0", "1", "2")), table_text)
    assert any(line.endswith("register 0x30: ADC 0 not readable, ADC 1 equal") for line in out)
    assert disagree(out).endswith(": 1"), disagree(out)
    print("self-test: passes that disagree make the register not readable")

    # live registers: two reads that differ in census 1 or in census 2 only, or with a read not valid; a register
    # live in no pass that differs between the passes still disagrees
    live = census(
        {("1", 0, 0x30): (0x0001, 0x0002), ("2", 1, 0x41): (0x0003, 0x0004), ("2", 0, 0x10): (last[0x10], None)},
        passes=("0", "1", "2"),
    )
    out = run(live, table_text)
    assert any(line.endswith("register 0x30: ADC 0 live: not comparable, ADC 1 equal") for line in out), out
    assert any(line.endswith("register 0x41: ADC 0 equal, ADC 1 live: not comparable") for line in out)
    assert any(line.endswith("register 0x10: ADC 0 not readable, ADC 1 equal") for line in out)
    entries = next(line for line in out if line.startswith("ADC 0, bootstrap entries"))
    assert f", {regs.count(0x30)} live: not comparable, " in entries, entries
    entries = next(line for line in out if line.startswith("ADC 1, bootstrap entries"))
    assert f", {regs.count(0x41)} live: not comparable, " in entries, entries
    assert "live (ADC, register) pairs (two reads differ in census 1 or 2): 2 of 242, 2 of them the table's" in out[-4]
    assert disagree(out).endswith(": 0"), disagree(out)
    out = run(census({("2", 1, 0x50): 0x0002, ("1", 0, 0x30): (1, 2)}, passes=("0", "1", "2")), table_text)
    assert any(line.endswith("register 0x50: ADC 0 equal, ADC 1 not readable") for line in out)
    assert disagree(out).endswith(": 1"), "a register live in no pass that differs between passes counts"
    print("self-test: live registers are not comparable; a settled register that differs between passes still counts")

    # status bits by role: not compared with the word nor between the passes; the other bits of the register are
    status = census({("1", 0, 0x07): last[0x07] ^ 0x0002, ("2", 0, 0x16): last[0x16] ^ 0x0040}, passes=("1", "2"))
    out = run(status, table_text)
    assert any(line.endswith("register 0x07: ADC 0 equal, ADC 1 equal") for line in out), out
    assert any(line.endswith("register 0x16: ADC 0 equal, ADC 1 equal") for line in out)
    assert disagree(out).endswith(": 0"), disagree(out)
    out = run(census({("1", 0, 0x07): last[0x07] ^ 0x0001}, passes=("1",)), table_text)
    assert any(line.endswith("register 0x07: ADC 0 differs, ADC 1 equal") for line in out)
    assert STATUS_BITS == {0x07: 2, 0x16: 64, 0x1E: 64, 0x26: 64, 0x2E: 64, 0x36: 64, 0x3E: 64, 0x46: 64, 0x4E: 64}
    print("self-test: the status bits by role are left out, the other bits of their registers are compared")

    # ADC 0's 0x37 settles at each power-up: another word in each pass is not comparable, not a disagreement; ADC 1's
    # 0x37 is compared
    settle = census({("1", 0, 0x37): 0x0001, ("2", 0, 0x37): 0x0002}, passes=("1", "2"))
    out = run(settle, table_text)
    assert any(line.endswith(f"register 0x37: ADC 0 {SETTLES}: not comparable, ADC 1 equal") for line in out), out
    assert disagree(out).endswith(": 0"), disagree(out)
    assert out[-2] == "registers by role, not compared: ADC 0 0x37 (settles at each power-up)", out[-2]
    out = run(census({("1", 1, 0x37): 0x0001, ("2", 1, 0x37): 0x0002}, passes=("1", "2")), table_text)
    assert any(line.endswith(f"register 0x37: ADC 0 {SETTLES}: not comparable, ADC 1 not readable") for line in out)
    assert disagree(out).endswith(": 1"), disagree(out)
    assert ADC_ROLES == {(0, 0x37): SETTLES}
    print("self-test: ADC 0's 0x37 settles at each power-up and is not comparable; ADC 1's is compared")

    text = "\n".join(run(two, table_text) + run(live, table_text) + run(settle, table_text))
    for w in set(words) | {0x0001, 0x0002, 0x0003, 0x0004, 0x5A5A, 0x0BAD}:
        assert f"{w:04x}" not in text and f"{w:#06x}" not in text, f"a word is printed: {w:#06x}"
    assert not any(line.startswith("entry ") for line in run(two, table_text, counts_only=True))
    print("self-test: no word of the table or the census is printed")

    refused("in the OTP/fuse group", census(passes=("1",)).replace("5e=", "5f=", 1))
    refused("not `rr=vvvv`", census(passes=("1",)).replace("00=", "00:", 1))
    refused("not `rr=vvvv`", census(passes=("1",)).replace(" 01=", " 01=0001/0002/", 1))
    refused("read twice back to back", census(passes=("1", "2"), twice=False))
    once = "census 2 (after the second cycle): registers 0x00 to 0x7f of both ADCs; 0x5f to 0x65 not read\n"
    refused("census 2: its header", census(passes=("1", "2")).replace(TWICE_LINE.format("2"), once, 1))
    refused("not the census's 121", re.sub(r" 01=[0-9a-f]{4}", "", census(passes=("1",)), count=1))
    refused("no census 1 lines", "bringup: done up to adc\n")
    refused("no census 1 lines", census(passes=("0",)))
    refused("not the header", census(), "x" + table_text)
    refused("indices 0..109", census(), "\n".join(table[:-4] + table[-3:]) + "\n")
    bad = table[:]
    bad[5] = bad[5].rsplit(",", 2)[0] + ",0x12345,yes"
    refused("table line 6", census(), "\n".join(bad) + "\n")
    print(
        "self-test: an OTP read, a bad token, a census read once, a short census, no census, a wrong header, a short "
        "or bad table refused"
    )
    print("self-test passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("census", type=Path, nargs="?", help="the saved output of `oos-fpgad bringup --until census`")
    parser.add_argument("--table", type=Path, help="the stock ADC bootstrap table as CSV")
    parser.add_argument("--counts-only", action="store_true", help="print the counts, not each entry's classes")
    parser.add_argument("--self-test", action="store_true", help="run on synthetic inputs")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    if args.census is None or args.table is None:
        parser.error("supply a census and --table, or --self-test")
    try:
        census_text = args.census.read_text(errors="replace")
        table_text = args.table.read_text()
        lines = run(census_text, table_text, args.counts_only)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"adc-census-compare: {exc}\n")
    sys.stdout.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
