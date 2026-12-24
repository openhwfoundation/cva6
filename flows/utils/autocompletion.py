# Copyright 2026 Thales France
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Original Author: Yannick Casamatta (yannick.casamatta@thalesgroup.com)

# Please refer to flows/README.md to add target

"""
CLI option types and shell autocompletion helpers for cook.py recipes.

Enums define the closed sets of values accepted by recipe options
(compilation mode, trace mode, toolchain...); the autocompletion_*
functions provide dynamic completion based on the project tree
(targets, compiled tests, testlists...).
"""

import re
from enum import Enum
from pathlib import Path
import typer
import yaml
from flows.utils.config_loader import load_techno_config, load_compiler_config

TECHNO_DATA = load_techno_config(verbose=False)
COMPILER_DATA = load_compiler_config(verbose=False)


class CompMode(str, Enum):
    rtl = "rtl"
    gate_wc_power = "gate_wc_power"
    gate_wc_timing = "gate_wc_timing"
    coverage = "coverage"


class TraceMode(str, Enum):
    gui = "gui"
    fast = "fast"
    compact = "compact"
    notrace = "notrace"


class UvmVerbosity(str, Enum):
    none = "NONE"
    low = "LOW"
    medium = "MEDIUM"
    high = "HIGH"
    full = "FULL"
    debug = "DEBUG"


class Cva6Hier(str, Enum):
    obi = "obi"
    axi = "axi"
    l15 = "l15"


class FpgaBoard(str, Enum):
    genesys2 = "genesys2"
    kc705 = "kc705"
    vc707 = "vc707"
    nexys_video = "nexys_video"
    kr260 = "kr260"


class AlteraBoard(str, Enum):
    agilex7 = "agilex7"


# Every board of both vendors, for what is shared between the two flows:
# the bootloader is the same artifact whatever the FPGA family. Derived
# from the two enums rather than listing them again, so a board added to
# either one appears here without a second edit.
AnyBoard = Enum(
    "AnyBoard",
    {b.name: b.value for b in FpgaBoard} | {b.name: b.value for b in AlteraBoard},
    type=str,
)


if TECHNO_DATA is not None:
    TechnoOption = Enum(
        "TechnoOption", {key.upper(): key for key in TECHNO_DATA.keys()}
    )
else:
    TechnoOption = Enum("TechnoOption", [])

if COMPILER_DATA is not None:
    ToolchainOption = Enum(
        "ToolchainOption", {key.upper(): key for key in COMPILER_DATA.keys()}
    )
else:
    ToolchainOption = Enum("ToolchainOption", [])


# Shell completion callbacks. Anything they print to stdout is read by the
# shell as a candidate, so they never print: an empty list is the only way
# to say "nothing to offer".


def autocompletion_target():
    target_path = Path.cwd() / "config" / "target"
    if not target_path.is_dir():
        return []
    return sorted(d.name for d in target_path.iterdir() if d.is_dir())


def autocompletion_testname_compiled(ctx: typer.Context):
    target = ctx.params.get("target")
    if not target:
        return []
    target_build_path = Path.cwd() / "build" / target / "compile"
    if not target_build_path.is_dir():
        return []
    return sorted(d.name for d in target_build_path.iterdir() if d.is_dir())


def autocompletion_testlist(ctx: typer.Context):
    testlist_path_list = [Path.cwd() / "verif" / "tests"]
    target = ctx.params.get("target")
    if target:
        testlist_path_list += [Path.cwd() / "config" / "target" / target / "verif"]
    testlist_list = []
    for path in testlist_path_list:
        if path.is_dir():
            testlist_list += sorted(
                str(file.relative_to(Path.cwd()))
                for file in path.iterdir()
                if file.is_file() and file.suffix in (".yaml", ".yml")
            )
    return testlist_list


def autocompletion_testname_in_testlist(ctx: typer.Context):
    testlist = ctx.params.get("testlist")
    if not testlist:
        return []
    testlist_path = Path.cwd() / testlist
    if not testlist_path.is_file():
        return []
    try:
        with testlist_path.open("r") as f:
            data = yaml.safe_load(f)
        return [v["test"] for v in data["testlist"]]
    except (yaml.YAMLError, KeyError, PermissionError, TypeError):
        return []


def autocompletion_param_config(ctx: typer.Context):
    # Same file as hwconfig-forge reads (target_dir() in target_config.py,
    # not imported here as that module imports this one)
    target = ctx.params.get("target")
    if not target:
        return []
    target_cfg = Path.cwd() / "config" / "target" / target / "rtl_cfg_pkg.sv"
    if not target_cfg.is_file():
        return []
    pattern = re.compile(r"^\s*(\w+)\s*:.*$")
    param_list = []
    with target_cfg.open("r") as f:
        for line in f:
            match = pattern.search(line)
            if match:
                param_list += [match.group(1)]
    return param_list
