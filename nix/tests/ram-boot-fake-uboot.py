#!/usr/bin/env python3
"""A fake of the RAM-only U-Boot's prompt mode on the network console, for nix/tests/ram-boot-mock.nix.

Started by the mock xrock in place of the stage it "transferred". Sends what U-Boot's netconsole would send, as
datagrams to the listener on 127.0.0.1:6666 from a port of its own (real U-Boot sends from its port 6666: the driver
replies to whatever address and port the datagrams come from), reads what the driver types there, echoes it as
U-Boot's readline does and answers as U-Boot would: `setenv` noted, `tftpboot` fetched for real from the tool's TFTP
server with tftpy's client (an independent TFTP implementation, the options blksize 1468 and tsize as U-Boot asks
them), `run oos_ramboot` answered by the mode in $MOCK/uboot-mode:
  normal          the image is valid, "OOS: starting the image of tftp", "Starting kernel ...", then silence
  no-kernel-line  as normal, but U-Boot is gone right after "starting" (no "Starting kernel ..." line)
  header-fail     the header check refuses it and the prompt comes back
  booti-returns   "starting", then "did not start" and the prompt
  slow-fail       "starting", then a line every 3 s for 15 s (longer than the tool's silence window), then "did not
                  start" and the prompt: the hand-over must not be declared
  no-ready        the banner only, no DHCP line, no ready line, nothing more
  no-lease        the ready line with an empty address (DHCP failed)
  A stray datagram from another port (another talker on the link) is sent after the ready line in every mode: the
  driver must ignore it.
`ums 0 mmc 1` (the tool's --ums) answered by the same mode file:
  ums             the UMS line for a 15802368-sector card, and the fake gadget appears on the fake bus: the USB device
                  2207:0010 at the scope's port with a block device sdz of that size under it (as sysfs lays it out); a
                  ctrl-c byte takes it down again ("CTRL+C - Operation aborted", the prompt); `reset` ends the fake
  ums-refused     "Unknown command 'ums' - try 'help'" and the prompt (a U-Boot without the gadget)
  ums-no-device   the UMS line, but nothing appears on the bus (the cable, the host); ctrl-c and reset as above
  ums-wrong-id    the UMS line, and a disk appears at the port under another USB identity (0781:5567, a stick)
  ums-wrong-size  the UMS line, and the gadget appears with a disk of another size (a stale or other device)
  ums-ends-early  the UMS line and the device, then after 3 s "Check USB cable connection" and the prompt: the export
                  ended on the scope's side
What was fetched goes to $MOCK/uboot-fetched, what was typed to $MOCK/uboot-typed (a ctrl-c as the line "^C"), a start
to $MOCK/uboot-booted, a reset to $MOCK/uboot-reset.
"""

import os
import re
import socket
import sys
import time

import tftpy

MOCK = os.environ["MOCK"]
LISTENER = ("127.0.0.1", 6666)
SYSFS = os.environ.get("SYSFS_USB", "")
PORT = "1-3"
UMS_SECTORS = 15802368


def gadget_up(vid="2207", pid="0010", sectors=UMS_SECTORS):
    """The fake gadget on the fake bus: the USB device at the scope's port, a mass storage interface with a SCSI host
    and the block device sdz under it."""
    dev = f"{SYSFS}/{PORT}"
    os.makedirs(dev, exist_ok=True)
    for name, value in (
        ("idVendor", vid),
        ("idProduct", pid),
        ("busnum", "1"),
        ("devpath", "3"),
        ("manufacturer", "OOS RAM boot"),
    ):
        with open(f"{dev}/{name}", "w") as f:
            f.write(value + "\n")
    block = f"{dev}/{PORT}:1.0/host7/target7:0:0/7:0:0:0/block/sdz"
    os.makedirs(block, exist_ok=True)
    with open(f"{block}/size", "w") as f:
        f.write(f"{sectors}\n")


def gadget_down():
    import shutil

    shutil.rmtree(f"{SYSFS}/{PORT}", ignore_errors=True)


def main():
    mode = "normal"
    if os.path.exists(f"{MOCK}/uboot-mode"):
        mode = open(f"{MOCK}/uboot-mode").read().strip()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("127.0.0.1", 0))

    def out(text):
        sock.sendto(text.encode(), LISTENER)
        time.sleep(0.02)

    out("U-Boot 2026.10 (mock)\r\n")
    out("DRAM:  4 GiB")
    out(" (effective 3.9 GiB)\r\n")
    out("Net:   eth0: ethernet@fe300000\r\n")
    out("BOOTP broadcast 1\r\n")
    if mode == "no-ready":
        return 0
    if mode == "no-lease":
        out("Retry time exceeded; starting again\r\n")
        out("OOS RAM boot: ready for commands at  (Ethernet 02:4f:4f:53:00:01, netmask , gateway )\r\n")
    else:
        out("DHCP client bound to address 127.0.0.1 (13 ms)\r\n")
        out("OOS RAM boot: this U-Boot runs from RAM, loaded over USB. Nothing is written.\r\n")
        out("OOS RAM boot: ready for commands at 127.0.0.1 (Ethernet 02:4f:4f:53:00:01, netmask 255.0.0.0, gateway )")
        out("\r\n")
    # another talker on the link: a prompt and a line that would mislead the driver if it listened to every source
    stray = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    stray.bind(("127.0.0.1", 0))
    stray.sendto(b"=> ", LISTENER)
    stray.sendto(b"OOS: the image of tftp did not start\r\n", LISTENER)
    time.sleep(0.05)
    # the prompt split over two datagrams, as netconsole may send it
    out("=")
    out("> ")
    env = {}
    exported = False
    sock.settimeout(60)
    while True:
        try:
            data, _ = sock.recvfrom(65535)
        except TimeoutError:
            if exported and mode == "ums-ends-early":
                # the export ends on the scope's side: the gadget's loop saw an I/O error
                gadget_down()
                exported = False
                sock.settimeout(60)
                out("\rCheck USB cable connection\r\n")
                out("=> ")
                continue
            return 0
        if data == b"\x03":
            # a ctrl-c byte: the gadget's loop reads it from the console and aborts the export
            with open(f"{MOCK}/uboot-typed", "a") as f:
                f.write("^C\n")
            if exported:
                gadget_down()
                exported = False
                sock.settimeout(60)
                out("\rCTRL+C - Operation aborted\r\n")
            out("=> ")
            continue
        for line in data.decode().split("\n"):
            if not line:
                continue
            with open(f"{MOCK}/uboot-typed", "a") as f:
                f.write(line + "\n")
            out(line + "\r\n")
            for cmd in line.split(";"):
                cmd = cmd.strip()
                m = re.match(r"setenv (\S+) (\S+)$", cmd)
                if m:
                    env[m.group(1)] = m.group(2)
                    continue
                if cmd == "ums 0 mmc 1":
                    if mode == "ums-refused":
                        out("Unknown command 'ums' - try 'help'\r\n")
                        continue
                    out(f"UMS: LUN 0, dev mmc 1, hwpart 0, sector 0x0, count {UMS_SECTORS:#x}\r\n")
                    if mode == "ums-wrong-id":
                        gadget_up(vid="0781", pid="5567")
                    elif mode == "ums-wrong-size":
                        gadget_up(sectors=UMS_SECTORS - 8)
                    elif mode != "ums-no-device":
                        gadget_up()
                    exported = True
                    # the export lasts until the ctrl-c (longer than the tool waits for a disk that never appears)
                    sock.settimeout(3 if mode == "ums-ends-early" else 120)
                    # no prompt: the command runs until a ctrl-c
                    break
                if cmd == "reset":
                    out("resetting ...\r\n")
                    open(f"{MOCK}/uboot-reset", "w").close()
                    return 0
                m = re.match(r"tftpboot \$\{oos_buf\} (\S+)$", cmd)
                if m:
                    name = m.group(1)
                    out("Using ethernet@fe300000 device\r\n")
                    out(f"TFTP from server {env.get('serverip')}; our IP address is 127.0.0.1\r\n")
                    out(f"Filename '{name}'.\r\nLoad address: 0x20000000\r\nLoading: ")
                    try:
                        client = tftpy.TftpClient(
                            env["serverip"], int(env["tftpdstp"]), options={"blksize": 1468, "tsize": 0}
                        )
                        client.download(name, f"{MOCK}/uboot-fetched")
                    except tftpy.TftpException as e:
                        out(f"\r\nTFTP error: '{e}' (1)\r\nNot retrying...\r\n")
                        continue
                    n = os.path.getsize(f"{MOCK}/uboot-fetched")
                    out("#" * 50 + "\t 11.2 MiB/s\r\ndone\r\n")
                    out(f"Bytes transferred = {n} ({n:x} hex)\r\n")
                    continue
                if cmd == "run oos_ramboot":
                    out("OOS: checking tftp (filesize 2d0800 at 0x20000000)\r\n")
                    if mode == "header-fail":
                        out("OOS: tftp: header: page size 1000, header version 0 (expected 800, 0)\r\n")
                        out("OOS: the image of tftp did not start\r\n")
                        continue
                    out("OOS: tftp holds a valid image (2d0800 bytes; kernel 2c0000, ramdisk 10000, device tree 400)")
                    out("\r\n")
                    out("OOS: starting the image of tftp\r\n")
                    if mode == "booti-returns":
                        time.sleep(1)
                        out("OOS: the image of tftp did not start\r\n")
                        continue
                    if mode == "slow-fail":
                        for i in range(5):
                            time.sleep(3)
                            out(f"Moving Image from 0x2000800 to 0x2200000, end=0x4800000 (still busy {i})\r\n")
                        out("ERROR: booti: unable to start\r\n")
                        out("OOS: the image of tftp did not start\r\n")
                        continue
                    if mode != "no-kernel-line":
                        out("## Flattened Device Tree blob at 12000000\r\n")
                        out("   Booting using the fdt blob at 0x12000000\r\n")
                        out("\r\nStarting kernel ...\r\n\r\n")
                    open(f"{MOCK}/uboot-booted", "w").close()
                    return 0
                out(f"Unknown command '{cmd}' - try 'help'\r\n")
            if not exported:
                out("=> ")


if __name__ == "__main__":
    sys.exit(main())
