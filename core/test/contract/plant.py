#!/usr/bin/env python3
"""plant.py PROJECT_COPY: break each rule of the contract once, in a scratch copy of examples/shop. Never run on the example itself."""
import os, sys


def add(root: str, path: str, text: str) -> None:
    with open(os.path.join(root, path), "a") as f:  # makes the file when it is not there
        f.write("\n" + text + "\n")


def main() -> int:
    root = sys.argv[1]
    if "scratchpad" not in os.path.realpath(root):
        sys.exit("plant.py: %s is not a scratch copy" % root)
    add(root, "shop/stock/_impl/__init__.py", "import shop.payments.interface  # no arrow stock -> payments")
    add(root, "shop/orders/_impl/__init__.py", "from shop.store._impl import build as planted_build  # behind the interface")
    add(root, "shop/api/_impl/__init__.py", "import fakes  # a fake in built code")
    add(root, "tests/api/test_contract.py", "def test_planted_over_the_cap() -> None:\n    assert True")
    add(root, "shop/payments/_impl/__init__.py", "def planted_untyped(a, b):\n    return a")
    long_body = "\n".join("    total += %d" % i for i in range(45))
    add(root, "shop/store/_impl/__init__.py", "def planted_long() -> int:\n    total = 0\n%s\n    return total" % long_body)
    branches = "\n".join("    if n == %d:\n        return %d" % (i, i) for i in range(11))
    add(root, "shop/store/_impl/__init__.py", "def planted_branched(n: int) -> int:\n%s\n    return n" % branches)
    add(root, "tests/orders/test_planted_gates.py", "\n\n".join("def test_gate_%d() -> None:\n    assert True" % i for i in range(7)))
    add(root, "shop/orders/_impl/planted_long.py", "\n".join("N%d: int = %d" % (i, i) for i in range(301)))
    add(root, "shop/stock/_impl/planted_broken.py", "def broken(:\n    pass")
    return 0


if __name__ == "__main__":
    sys.exit(main())
