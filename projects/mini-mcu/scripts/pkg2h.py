#!/usr/bin/env python3

# -----------------------------------------------------------------------------
# Author: Simone Machetti
# SPDX-License-Identifier: Apache-2.0
# -----------------------------------------------------------------------------

import re
import textwrap
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]

RULE = "// " + "-" * 77

DESCRIPTION = ("Constants of the package {name}, generated from rtl/{name}.sv by "
               "scripts/pkg2h.py (make sw-pkg). Do not edit by hand.")


def literal(match):
    base = {"h": 16, "d": 10, "b": 2, "o": 8}[match.group(1).lower()]
    return str(int(match.group(2).replace("_", ""), base))


def constants(text):
    values = {}
    defines = []
    for kind, name, expr in re.findall(r"localparam\s+([^=;]*?)\s*(\w+)\s*=\s*([^;]+);", text):
        expr = re.sub(r"\d*'s?([hHdDbBoO])([0-9a-fA-F_]+)", literal, expr)
        expr = re.sub(r"\b\w+'\(", "(", expr)
        try:
            values[name] = int(eval(expr, {"__builtins__": {}}, values))
        except Exception:
            continue
        form = "0x{:08X}" if "logic" in kind else "{}"
        defines.append((name, form.format(values[name])))
    return defines


def main():
    for source in sorted((PROJECT / "rtl").glob("*_pkg.sv")):
        name = source.stem
        defines = constants(re.sub(r"//.*", "", source.read_text()))
        if not defines:
            continue
        width = max(len(define) for define, _ in defines)
        guard = f"{name.upper()}_H"
        lines = [RULE, "// Author: Simone Machetti", "// SPDX-License-Identifier: Apache-2.0", "//",
                 "// Description:"]
        lines += textwrap.wrap(DESCRIPTION.format(name=name), 80, initial_indent="//   ",
                               subsequent_indent="//   ")
        lines += [RULE, "", f"#ifndef {guard}", f"#define {guard}", ""]
        lines += [f"#define {define:<{width}} {value}" for define, value in defines]
        (PROJECT / "sw" / "system" / f"{name}.h").write_text("\n".join(lines + ["", "#endif", ""]))


if __name__ == "__main__":
    main()
