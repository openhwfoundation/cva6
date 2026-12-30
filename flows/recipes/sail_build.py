#!/usr/bin/env python3
# Copyright 2026 Thales France
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Original Author: Théo Giovinazzi (theo.giovinazzi@thalesgroup.com)

import re
import shutil
from pathlib import Path

import typer

from flows.utils.recipe_report import RecipeReport
from flows.utils.run_cmd import run_cmd

app = typer.Typer()


@app.command()
def sail_build(
    force: bool = typer.Option(
        False,
        "--force",
        "-f",
        help="Force rebuilding sail even if build directory exists",
    ),
    quiet: bool = typer.Option(
        False, "--quiet", "-q", help="Suppress output (errors only)"
    ),
    sail_dir: Path = typer.Option(
        Path("./tools/sail-riscv"),
        "--sail-dir",
        "-d",
        help="Target directory for Sail installation",
    ),
):
    """Build Sail RISC-V simulator if not already present."""
    report = RecipeReport(
        "sail-build", title="Sail RISC-V Build", context={}, quiet=quiet
    )

    report.set_out_dir(sail_dir)

    source_dir = Path.cwd() / "verif" / "formal-model" / "sail-riscv"
    source_build = source_dir / "build"

    # Clean previous build directories if forced
    if force:
        if source_build.exists():
            shutil.rmtree(source_build)
            report.info(f"Removed '{source_build}'")
        if sail_dir.exists():
            shutil.rmtree(sail_dir)

    # Check if the binary exists to avoid rebuilding
    target_file = sail_dir / "bin" / "sail_riscv_sim"

    if target_file.exists() and not force:
        report.success(
            f"File '{target_file.name}' already exists in {sail_dir}/bin/. Skipping build."
        )
        report.end("Completed")
        return

    # Check if the submodule is initialized
    if not (source_dir / "build_simulator.sh").exists():
        report.error_exit(
            f"{source_dir}: submodule not initialized, run "
            "git submodule update --init verif/formal-model/sail-riscv",
            env=True,
        )

    # Check if Sail is installed
    if shutil.which("sail") is None:
        report.error_exit("sail: Not found in PATH", env=True)

    # Building sail-riscv
    report.step(f"Building simulator in '{source_build}'...")
    sail_dir.mkdir(parents=True, exist_ok=True)
    output = run_cmd(
        ["sh", "build_simulator.sh"],
        report=report,
        cwd=source_dir,
        error_patterns=[r"\berror:", r"Error \d+", r"^CMake Error"],
        warning_patterns=[r"^CMake Warning"],
        highlight_patterns=[r"^\[\s*\d+%\]"],
        log_file=sail_dir / "sail_build.log",
    )

    if "Built target sail_riscv_sim" not in output:
        report.error_exit("Build of sail_riscv_sim failed")

    # Installation via CMake
    report.step(f"Installing simulator to '{sail_dir}'...")

    install_cmd = [
        "cmake",
        "--install",
        str(source_build),
        "--prefix",
        str(sail_dir.resolve()),
    ]

    output = run_cmd(
        install_cmd,
        report=report,
        cwd=source_dir,
        error_patterns=[r"^CMake Error"],
        warning_patterns=None,
        highlight_patterns=None,
    )

    if not re.search(r"(Installing|Up-to-date): .*sail_riscv_sim", output):
        report.error_exit(f"Installation failed: '{target_file}' was not produced")

    report.success(f"Sail successfully built in '{sail_dir}'.")
    report.end("Completed")
