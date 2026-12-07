#!/usr/bin/env python3
"""oos-unittest.py DIR [EXCLUDE...]: every test unittest discovers in DIR (as `python3 -m unittest discover -s DIR`),
less those whose id (module.Class.method) is an EXCLUDE or starts with EXCLUDE followed by a dot. An EXCLUDE that
matches no test fails the run, so a renamed test is not silently run again."""

import sys
import unittest


def tests(suite):
    for t in suite:
        if isinstance(t, unittest.TestSuite):
            yield from tests(t)
        else:
            yield t


def main():
    start, excludes = sys.argv[1], sys.argv[2:]
    found = list(tests(unittest.defaultTestLoader.discover(start)))

    def excluded(t):
        return any(t.id() == e or t.id().startswith(e + ".") for e in excludes)

    unused = [e for e in excludes if not any(t.id() == e or t.id().startswith(e + ".") for t in found)]
    if unused:
        print("oos-unittest.py: no such test: " + ", ".join(unused), file=sys.stderr)
        return 1
    run = [t for t in found if not excluded(t)]
    print(f"{len(found) - len(run)} tests excluded: " + ", ".join(excludes))
    result = unittest.TextTestRunner(verbosity=2).run(unittest.TestSuite(run))
    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main())
