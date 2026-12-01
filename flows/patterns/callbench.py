# Copyright 2026 Thales France
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Original Author: Yannick Casamatta (yannick.casamatta@thalesgroup.com)

# Please refer to flows/README.md to add target

from pathlib import Path
import typer
from flows.recipes.sw_compile import sw_compile
from flows.utils.autocompletion import ToolchainOption, autocompletion_target
from flows.utils.config_loader import is_clang_toolchain

app = typer.Typer()


@app.command()
def callbench(
    target: str = typer.Option(
        ...,
        "--target",
        "-t",
        help="CVA6 user configuration",
        autocompletion=autocompletion_target,
    ),
    toolchain: ToolchainOption = typer.Option(
        ..., "--toolchain", "-c", help="Toolchain defined in $CONFIG_DIR/compiler.yml"
    ),
    march: str = typer.Option(
        None, help="march custom instead of default one from config/target"
    ),
    mabi: str = typer.Option(
        None, help="mabi custom instead of default one from config/target"
    ),
    quiet: bool = typer.Option(
        False, "--quiet", "-q", help="Suppress output (errors only)"
    ),
):
    """
    Build the CALLBENCH pattern: calls and returns, for the return address
    prediction.
    """
    repo_dir = Path.cwd()

    src_files = [
        str(repo_dir / "verif" / "tests" / "custom" / "callbench" / "callbench_main.c"),
        str(repo_dir / "verif" / "tests" / "custom" / "common" / "syscalls.c"),
        str(repo_dir / "verif" / "tests" / "custom" / "common" / "crt.S"),
    ]

    inc_dirs = [
        str(repo_dir / "verif" / "tests" / "custom" / "env"),
        str(repo_dir / "verif" / "tests" / "custom" / "common"),
    ]

    linker_file = str(repo_dir / "config" / "target" / target / "link.ld")

    options = [
        "O2",
        # See coremark.py: keeps GCC from turning the memcpy/memset loops of
        # syscalls.c into self-recursive calls. Clang needs nothing.
        *(
            []
            if is_clang_toolchain(toolchain)
            else ["fno-tree-loop-distribute-patterns"]
        ),
        # The kernels mark their functions noinline: the calls are what is
        # measured. Tail calls would turn the recursions into jumps.
        "fno-optimize-sibling-calls",
        "static",
        "mcmodel=medany",
        "fvisibility=hidden",
        "nostartfiles",
    ]

    # Passes over the four kernels in the GLOBAL_PATTERN timing window,
    # compiled in the binary and recorded in the build manifest
    iterations = 4

    preprocessor_directives = [
        f"ITERATIONS={iterations}",
    ]

    test_name = "callbench"

    sw_compile(
        target=target,
        toolchain=toolchain,
        src_files=src_files,
        inc_dirs=inc_dirs,
        linker_file=linker_file,
        options=options,
        march=march,
        mabi=mabi,
        preprocessor_directives=preprocessor_directives,
        benchmark_iterations=iterations,
        test_name=test_name,
        pk_dir=None,
        quiet=quiet,
    )
