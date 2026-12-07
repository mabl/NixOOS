#!/usr/bin/env python3
"""qemu-driver.py SCRIPT.json LOG: run QEMU on its serial console and walk a script of expectations and inputs.

SCRIPT.json: {"command": [argv...], "steps": [step, ...], "timeout": seconds, "linger": seconds, "exits": bool}
  {"expect": "regex"}          wait until the console output matches (from the end of the previous match on)
  {"reject": "regex"}          fail if the output so far matches
  {"send": "text"}             type text on the console
  {"sleep": seconds}
  {"host": "command"}          run a shell command on the host (QEMU's port forwards, files); fail unless it exits
                               0. CONSOLE_LOG in its environment names LOG (what the guest printed so far)
After the last step QEMU gets `linger` seconds (default 30) to end by itself, then it is stopped (and said so); with
"exits": true a script whose last step powers the guest off fails when QEMU had to be stopped.
The whole console output goes to LOG. Exit status 0 when every step passed and QEMU ended or was stopped.
Each passed expectation is printed with the seconds since QEMU was started.
"""

import json
import os
import re
import select
import subprocess
import sys
import tempfile
import time


def main():
    script = json.load(open(sys.argv[1]))
    log = open(sys.argv[2], "w")
    timeout = script.get("timeout", 300)
    start = time.time()
    p = subprocess.Popen(script["command"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    buf = ""
    pos = 0
    deadline = time.time() + timeout

    def read(wait):
        nonlocal buf
        r, _, _ = select.select([p.stdout], [], [], wait)
        if r:
            chunk = os.read(p.stdout.fileno(), 65536)
            if not chunk:
                return False
            text = chunk.decode("utf-8", "replace").replace("\r", "")
            buf += text
            log.write(text)
            log.flush()
        return True

    def fail(msg):
        print(f"qemu-driver: FAILED: {msg}")
        print("---- last console output ----")
        print(buf[-4000:])
        p.kill()
        sys.exit(1)

    for step in script["steps"]:
        if "expect" in step:
            rx = re.compile(step["expect"], re.M)
            while True:
                m = rx.search(buf, pos)
                if m:
                    pos = m.end()
                    print(f"qemu-driver: ok ({time.time() - start:.1f} s): {step['expect']}")
                    break
                if time.time() > deadline:
                    fail(f"timeout waiting for {step['expect']!r}")
                if not read(1.0) and p.poll() is not None:
                    fail(f"QEMU ended before {step['expect']!r}")
        elif "reject" in step:
            if re.search(step["reject"], buf, re.M):
                fail(f"console shows {step['reject']!r}")
            print(f"qemu-driver: ok, absent: {step['reject']}")
        elif "send" in step:
            p.stdin.write(step["send"].encode())
            p.stdin.flush()
        elif "sleep" in step:
            end = time.time() + step["sleep"]
            while time.time() < end:
                read(0.2)
        elif "host" in step:
            with tempfile.TemporaryFile() as out:
                h = subprocess.Popen(
                    ["sh", "-c", step["host"]],
                    stdout=out,
                    stderr=subprocess.STDOUT,
                    env={**os.environ, "CONSOLE_LOG": sys.argv[2]},
                )
                # the console is read on meanwhile: a guest that blocks on a full serial line would hold it up
                while h.poll() is None:
                    read(0.1)
                    if time.time() > deadline:
                        h.kill()
                        fail(f"timeout in the host command {step['host']!r}")
                out.seek(0)
                text = out.read().decode("utf-8", "replace")
            for line in text.splitlines():
                print(f"qemu-driver: host: {line}")
            if h.returncode != 0:
                fail(f"host command failed (status {h.returncode}): {step['host']!r}")
            print(f"qemu-driver: ok ({time.time() - start:.1f} s), host: {step['host'][:100]}")
    # let QEMU finish (a test may power the guest off), else stop it
    end = time.time() + script.get("linger", 30)
    while p.poll() is None and time.time() < end:
        read(0.5)
    if p.poll() is None:
        p.kill()
        p.wait()
        if script.get("exits", False):
            print(f"qemu-driver: FAILED: QEMU did not end within {script.get('linger', 30)} s after the last step")
            sys.exit(1)
        print("qemu-driver: all steps passed (QEMU did not end by itself; stopped)")
    else:
        print(f"qemu-driver: all steps passed (QEMU ended, status {p.returncode})")


if __name__ == "__main__":
    main()
