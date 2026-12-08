# Copyright 2026 Thales France
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Original Author: Yannick Casamatta (yannick.casamatta@thalesgroup.com)

# Please refer to flows/README.md to add target

import hashlib
import os
import shutil
from pathlib import Path

import typer
import yaml

from flows.utils.run_cmd import run_cmd
from flows.utils.recipe_report import RecipeReport

app = typer.Typer()

# The recipe tells a git failure from its output ("error:", "fatal:"): a
# localised git would print them translated, and a failure would pass
GIT_ENV = {"LC_ALL": "C"}


def _apply_patch(patch_file, patch_cwd, report, repo_dir):
    """
    Apply a patch, doing nothing if it is already applied.

    A submodule is checked out once and patched on every call, so the operation
    has to be idempotent: `git apply --reverse --check` reverts nothing and
    stays silent when the patch is already in place, and complains otherwise.
    Returns True when the tree ends up patched.
    """
    already = run_cmd(
        cmd=["git", "apply", "--reverse", "--check", str(patch_file)],
        cwd=patch_cwd,
        env=GIT_ENV,
        error_patterns=None,
        warning_patterns=None,
        highlight_patterns=None,
        log_file=None,
        timeout=60,
        check=False,
        capture_output=True,
        report=report,
    )
    if not (already or "").strip():
        report.info(f"Patch already applied, skipping: {patch_file.name}")
        return True

    result = run_cmd(
        cmd=["git", "apply", str(patch_file)],
        cwd=patch_cwd,
        env=GIT_ENV,
        error_patterns=None,
        warning_patterns=None,
        highlight_patterns=None,
        log_file=None,
        timeout=60,
        check=False,
        capture_output=True,
        report=report,
    )
    if result is None or "fatal:" in result.lower() or "error:" in result.lower():
        report.error(f"Failed to apply patch: {patch_file.name}")
        return False

    report.success(
        f"Applied patch: {patch_file.name} in {patch_cwd.relative_to(repo_dir)}"
    )
    return True


def submodule_patches(repo_dir):
    """
    Patches of the Git submodules, `(submodule, patch file, directory)`.

    Read from flows/repo_config/dependencies.yml of the repository: the
    patches come with the code they fix.
    """
    config_file = repo_dir / "flows" / "repo_config" / "dependencies.yml"
    with config_file.open("r") as f:
        declared = (yaml.safe_load(f) or {}).get("submodule_patches") or {}
    patches = []
    for sub_path, sub_config in declared.items():
        for patch_spec in (sub_config or {}).get("patches", []):
            patch_file_rel, _, patch_subdir = patch_spec.partition(":")
            patches.append(
                (
                    sub_path,
                    repo_dir / patch_file_rel,
                    repo_dir / sub_path / patch_subdir,
                )
            )
    return patches


def _git_apply_args(patch_file, sub_dir, patch_cwd):
    "Arguments of git apply for a patch run from the submodule root"
    args = [str(patch_file)]
    subdir = patch_cwd.relative_to(sub_dir).as_posix()
    if subdir != ".":
        args.insert(0, f"--directory={subdir}")
    return args


def submodule_patch_series(repo_dir):
    "Patches of each Git submodule, in their declared order"
    series = {}
    for sub_path, patch_file, patch_cwd in submodule_patches(repo_dir):
        series.setdefault(sub_path, []).append((patch_file, patch_cwd))
    return series


# The patches applied on a submodule are recorded in a tracked file of the
# submodule: a checkout that drops the patches drops the record too
WITNESS_FILE = ".gitignore"
WITNESS_BEGIN = "# >>> cook.py git-dependencies: patches applied (do not edit)"
WITNESS_END = "# <<< cook.py git-dependencies"


def _pinned_commit(repo_dir, sub_path, report):
    "Commit of a submodule recorded by the CVA6 commit checked out"
    tree = run_cmd(
        cmd=["git", "ls-tree", "HEAD", "--", sub_path],
        cwd=repo_dir,
        env=GIT_ENV,
        timeout=60,
        check=False,
        capture_output=True,
        report=report,
    ).split()
    return tree[2] if len(tree) > 2 and tree[1] == "commit" else "unknown"


def submodule_on_pinned_commit(repo_dir, sub_path, report):
    """
    True when the submodule is checked out on its pinned commit, or on
    commits made on top of it: False after a pull that bumped it without
    `git submodule update`.
    """
    pinned = _pinned_commit(repo_dir, sub_path, report)
    base = run_cmd(
        cmd=["git", "merge-base", pinned, "HEAD"],
        cwd=repo_dir / sub_path,
        env=GIT_ENV,
        timeout=60,
        check=False,
        capture_output=True,
        report=report,
    ).strip()
    return base == pinned


def patch_witness(repo_dir, sub_path, patches, report):
    "Lines recording a patch series applied on the commit pinned for a submodule"
    pinned = _pinned_commit(repo_dir, sub_path, report)
    lines = [WITNESS_BEGIN, f"# submodule commit {pinned}"]
    for patch_file, _ in patches:
        digest = hashlib.sha1(patch_file.read_bytes()).hexdigest()[:12]
        lines.append(f"# {patch_file.relative_to(repo_dir).as_posix()} {digest}")
    lines.append(WITNESS_END)
    return lines


def _split_witness(sub_dir):
    "Record of the applied patches of a submodule, and the other lines of its file"
    path = sub_dir / WITNESS_FILE
    lines = path.read_text().splitlines() if path.exists() else []
    if WITNESS_BEGIN not in lines:
        return None, lines
    begin = lines.index(WITNESS_BEGIN)
    end = lines.index(WITNESS_END, begin) if WITNESS_END in lines[begin:] else None
    if end is None:
        return lines[begin:], lines[:begin]
    return lines[begin : end + 1], lines[:begin] + lines[end + 1 :]


def patches_applied(repo_dir, sub_path, patches, report):
    """
    True when the submodule is on its pinned commit and its record matches
    its declared patches
    """
    found, _ = _split_witness(repo_dir / sub_path)
    return found == patch_witness(
        repo_dir, sub_path, patches, report
    ) and submodule_on_pinned_commit(repo_dir, sub_path, report)


def _git_apply(sub_dir, patch_file, patch_cwd, report, *options):
    "Run git apply with options from the submodule root, True on success"
    out = run_cmd(
        cmd=["git", "apply", *options]
        + _git_apply_args(patch_file, sub_dir, patch_cwd),
        cwd=sub_dir,
        env=GIT_ENV,
        timeout=60,
        check=False,
        capture_output=True,
        report=report,
    )
    return out is not None and not any(
        word in out.lower() for word in ("error:", "fatal:")
    )


def _submodule_state(repo_dir, sub_path, report):
    "(checked out commit, tracked files changed) of a submodule"
    sub_dir = repo_dir / sub_path
    head = run_cmd(
        cmd=["git", "rev-parse", "HEAD"],
        cwd=sub_dir,
        env=GIT_ENV,
        timeout=60,
        check=False,
        capture_output=True,
        report=report,
    ).strip()
    changed = run_cmd(
        cmd=["git", "status", "--porcelain", "--untracked-files=no"],
        cwd=sub_dir,
        env=GIT_ENV,
        timeout=60,
        check=False,
        capture_output=True,
        report=report,
    ).strip()
    return head, bool(changed)


def _apply_series(report, repo_dir, sub_path, patches):
    """
    Apply the patch series of a submodule and record it.

    The series is only applied on the commit recorded by CVA6, with no
    change in the tracked files: the result is then known. Anything else
    (an older series, a pull that bumped the submodule, local changes) is
    left alone, with the commands to reset the submodule.
    Returns False, with an error, when the series is not in place.
    """
    sub_dir = repo_dir / sub_path
    # The state checks run git several times: keep them off the console
    quiet = RecipeReport("submodule-state", quiet=True)
    expected = patch_witness(repo_dir, sub_path, patches, quiet)
    found, others = _split_witness(sub_dir)
    if found == expected and submodule_on_pinned_commit(repo_dir, sub_path, quiet):
        for patch_file, _ in patches:
            report.info(f"Patch already applied, skipping: {patch_file.name}")
        return True

    head, changed = _submodule_state(repo_dir, sub_path, quiet)
    pinned = _pinned_commit(repo_dir, sub_path, quiet)
    if head != pinned or changed:
        why = []
        if head != pinned:
            why.append(
                "is not on the commit recorded by CVA6 (pull without "
                "submodule update?)"
            )
        if changed:
            why.append("has changes in its tracked files (older patches?)")
        report.error(
            f"{sub_path} {' and '.join(why)}: the patches are only applied on "
            "that commit with no change. Reset it, which drops its "
            "uncommitted changes, then run git-dependencies again:\n"
            f"  git -C {sub_path} checkout -- .\n"
            f"  git submodule update -- {sub_path}\n"
            "  ./cook.py git-dependencies",
            env=True,
        )
        return False

    for patch_file, patch_cwd in patches:
        if not _git_apply(sub_dir, patch_file, patch_cwd, report):
            report.error(
                f"Failed to apply patch: {patch_file.name} on the commit "
                f"recorded for {sub_path}: regenerate it on that commit, on "
                "top of the patches listed before it",
            )
            return False
        report.success(f"Applied patch: {patch_file.name} in {sub_path}")

    (sub_dir / WITNESS_FILE).write_text("\n".join(others + expected) + "\n")
    return True


def _patch_submodules(report, repo_dir):
    """
    Apply the patches declared for the Git submodules.

    Submodules are not cloned by this recipe: they are checked out by
    `git submodule update`. Patches that are not merged upstream yet are kept
    out of the submodule history so its pointer keeps tracking upstream.
    The patches of a submodule are a series applied in their declared order,
    so two of them may touch the same lines. The series applied is recorded
    in a tracked file of the submodule, which a checkout restores together
    with the patched files.
    """
    series = submodule_patch_series(repo_dir)
    if not series:
        return True

    report.step("Patching Git submodules")
    results = report.metric("Submodule patches")
    all_success = True

    for sub_path, patches in series.items():
        sub_dir = repo_dir / sub_path
        sub_ok = True
        if not sub_dir.exists() or not any(sub_dir.iterdir()):
            report.error(
                f"Submodule not initialised: {sub_path}. "
                "Run: git submodule update --init --recursive",
                env=True,
            )
            sub_ok = False
        for patch_file, patch_cwd in patches if sub_ok else []:
            if not patch_file.exists():
                report.error(f"Patch file not found: {patch_file}", env=True)
                sub_ok = False
            elif not patch_cwd.exists():
                report.error(f"Patch subdirectory not found: {patch_cwd}")
                sub_ok = False
        if sub_ok:
            sub_ok = _apply_series(report, repo_dir, sub_path, patches)

        results.add_row(status="pass" if sub_ok else "fail", submodule=sub_path)
        if not sub_ok:
            all_success = False

    return all_success


# ==========================================================
# RECIPE - Git dependencies
# ==========================================================


@app.command()
def git_dependencies(
    repo: list[str] = typer.Option(
        [],
        "--repo",
        "-r",
        help="Specific dependency to install (e.g., 'riscv-tests', 'riscv-compliance'). If empty, install all.",
    ),
    force: bool = typer.Option(
        False, "--force", "-f", help="Force re-clone even if directory exists"
    ),
    submodules_only: bool = typer.Option(
        False,
        "--submodules-only",
        help="Only patch the Git submodules, clone no external repository",
    ),
    quiet: bool = typer.Option(False, "--quiet", "-q", help="Suppress output"),
):
    """
    Install external Git dependencies for CVA6 verification.

    This recipe clones external test repositories (riscv-tests, riscv-compliance, riscv-arch-test)
    as defined in flows/repo_config/dependencies.yml. These are NOT Git submodules.

    It also applies the patches declared under submodule_patches of the
    same file on the Git submodules, which are
    checked out by `git submodule update`. Those patches
    carry fixes that are not merged upstream yet, so the submodule pointer keeps
    tracking upstream. Applying them is idempotent: a patch already in place is
    skipped, so the recipe can be run repeatedly. --submodules-only skips
    the clones, for a job that only needs the patched submodules (the CI
    build of Spike, from the patched verif/core-v-verif).

    Examples:
        # Install all external dependencies
        ./cook.py git-dependencies

        # Install specific dependency
        ./cook.py git-dependencies --repo riscv-tests

        # Force re-install (re-clone even if exists)
        ./cook.py git-dependencies --repo riscv-tests --force

        # Install multiple dependencies
        ./cook.py git-dependencies --repo riscv-tests --repo riscv-compliance

        # Only patch the submodules
        ./cook.py git-dependencies --submodules-only
    """

    report = RecipeReport(
        "git-dependencies",
        out_dir=Path.cwd() / "build" / "git_dependencies",
        title="Git Dependencies",
        context={"repo": repo, "force": force, "submodules_only": submodules_only},
        quiet=quiet,
    )

    # ==========================================================
    # Load dependencies configuration
    # ==========================================================
    report.step("Loading dependencies configuration")

    repo_dir = Path.cwd()
    config_file = repo_dir / "flows" / "repo_config" / "dependencies.yml"
    if not config_file.exists():
        report.error_exit(f"Configuration file not found: {config_file}", env=True)

    try:
        with config_file.open("r") as f:
            dependencies = yaml.safe_load(f)
    except yaml.YAMLError as e:
        report.error_exit(f"Failed to parse YAML configuration: {e}", env=True)

    if not dependencies:
        report.error_exit("No dependencies found in configuration file", env=True)

    # submodule_patches is not a repository to clone: it is applied at the
    # end of the recipe
    clonable = {k: v for k, v in dependencies.items() if k != "submodule_patches"}

    report.success(f"Loaded {len(clonable)} dependency definitions")
    # ==========================================================
    # Select dependencies to install
    # ==========================================================
    if submodules_only:
        if repo:
            report.error_exit("--repo and --submodules-only are exclusive")
        deps_to_install = {}
        report.info("Patching the submodules only, no clone")
    elif repo:
        # Install specific dependencies
        deps_to_install = {}
        for dep_name in repo:
            if dep_name not in clonable:
                report.warning(f"Available dependencies: {', '.join(clonable.keys())}")
                report.error_exit(f"Unknown dependency: {dep_name}", env=True)
            deps_to_install[dep_name] = clonable[dep_name]
        report.info(
            f"Installing {len(deps_to_install)} specific dependency(ies): {', '.join(deps_to_install.keys())}"
        )
    else:
        # Install all dependencies
        deps_to_install = clonable
        report.info(f"Installing all {len(deps_to_install)} dependencies")

    # ==========================================================
    # Install each dependency
    # ==========================================================
    all_success = True
    results = report.metric("Dependencies installation")

    for dep_name, dep_config in deps_to_install.items():
        report.step(f"Processing dependency: {dep_name}")
        dep_ok = True
        # Validate dependency configuration
        if not isinstance(dep_config, dict):
            report.error(
                f"Invalid configuration for {dep_name}: expected dict, got {type(dep_config)}"
            )
            results.add_row(status="fail", dependency=dep_name)
            all_success = False
            continue

        repo_url = dep_config.get("repo")
        branch = dep_config.get("branch", "main")
        commit = dep_config.get("commit")
        destination = dep_config.get("destination")
        patches = dep_config.get("patches", [])
        submodules = dep_config.get("submodules", False)
        post_install = dep_config.get("post_install", {})

        # Validate required fields
        if not repo_url:
            report.error(f"Missing 'repo' field for dependency: {dep_name}")
            results.add_row(status="fail", dependency=dep_name)
            all_success = False
            continue

        if not destination:
            report.error(f"Missing 'destination' field for dependency: {dep_name}")
            results.add_row(status="fail", dependency=dep_name)
            all_success = False
            continue

        dest_path = repo_dir / destination
        # Check if destination exists
        if dest_path.exists():
            if force:
                report.warning(f"Destination exists, forcing re-clone: {dest_path}")
                try:
                    shutil.rmtree(dest_path)
                    report.info(f"Removed existing directory: {dest_path}")
                except Exception as e:
                    report.error(f"Failed to remove directory {dest_path}: {e}")
                    results.add_row(status="fail", dependency=dep_name)
                    all_success = False
                    continue
            else:
                report.warning(f"Destination already exists, skipping: {dest_path}")
                report.info("Use --force to re-clone")
                results.add_row(status="pass", dependency=dep_name)
                continue

        # Create parent directories if needed
        dest_path.parent.mkdir(parents=True, exist_ok=True)

        # Clone repository
        report.info(f"Cloning {repo_url} to {destination}")
        clone_cmd = ["git", "clone", "--branch", branch, repo_url, str(dest_path)]

        try:
            result = run_cmd(
                cmd=clone_cmd,
                cwd=repo_dir,
                env=GIT_ENV,
                error_patterns=None,
                warning_patterns=None,
                highlight_patterns=None,
                log_file=None,
                timeout=300,  # 5 minutes timeout
                check=False,
                capture_output=True,
                report=report,
            )

            if (
                result is None
                or "fatal:" in result.lower()
                or "error:" in result.lower()
            ):
                report.error(f"Failed to clone {dep_name}")
                results.add_row(status="fail", dependency=dep_name)
                all_success = False
                continue

            report.success(f"Successfully cloned {dep_name}")
        except Exception as e:
            report.error(f"Exception during clone: {e}", env=True)
            results.add_row(status="fail", dependency=dep_name)
            all_success = False
            continue

        # Checkout specific commit if specified
        if commit:
            report.info(f"Checking out commit: {commit}")
            checkout_cmd = ["git", "checkout", commit]

            try:
                result = run_cmd(
                    cmd=checkout_cmd,
                    cwd=dest_path,
                    env=GIT_ENV,
                    error_patterns=None,
                    warning_patterns=None,
                    highlight_patterns=None,
                    log_file=None,
                    timeout=60,
                    check=False,
                    capture_output=True,
                    report=report,
                )

                if (
                    result is None
                    or "fatal:" in result.lower()
                    or "error:" in result.lower()
                ):
                    report.error(f"Failed to checkout commit {commit}")
                    results.add_row(status="fail", dependency=dep_name)
                    all_success = False
                    continue

                report.success(f"Checked out commit: {commit}")
            except Exception as e:
                report.error(f"Exception during checkout: {e}", env=True)
                results.add_row(status="fail", dependency=dep_name)
                all_success = False
                continue

        # Initialize submodules if needed
        if submodules:
            report.info("Initializing submodules recursively")
            submodule_cmd = ["git", "submodule", "update", "--init", "--recursive"]

            try:
                result = run_cmd(
                    cmd=submodule_cmd,
                    cwd=dest_path,
                    env=GIT_ENV,
                    error_patterns=None,
                    warning_patterns=None,
                    highlight_patterns=None,
                    log_file=None,
                    timeout=300,
                    check=False,
                    capture_output=True,
                    report=report,
                )

                if (
                    result is None
                    or "fatal:" in result.lower()
                    or "error:" in result.lower()
                ):
                    report.warning(f"Failed to initialize submodules for {dep_name}")
                else:
                    report.success("Submodules initialized")
            except Exception as e:
                report.warning(f"Exception during submodule initialization: {e}")

        # Apply patches if any
        if patches:
            report.info(f"Applying {len(patches)} patch(es)")

            for patch_spec in patches:
                # Parse patch specification
                # Format: "path/to/patch.patch" or "path/to/patch.patch:subdirectory"
                if ":" in patch_spec:
                    patch_file_rel, patch_subdir = patch_spec.split(":", 1)
                    patch_cwd = dest_path / patch_subdir
                else:
                    patch_file_rel = patch_spec
                    patch_cwd = dest_path

                patch_file = repo_dir / patch_file_rel
                if not patch_file.exists():
                    report.error(f"Patch file not found: {patch_file}", env=True)
                    all_success = False
                    dep_ok = False
                    continue

                if not patch_cwd.exists():
                    report.error(f"Patch subdirectory not found: {patch_cwd}")
                    all_success = False
                    dep_ok = False
                    continue

                try:
                    if not _apply_patch(patch_file, patch_cwd, report, repo_dir):
                        all_success = False
                        dep_ok = False
                        continue
                except Exception as e:
                    report.error(f"Exception during patch apply: {e}", env=True)
                    all_success = False
                    dep_ok = False
                    continue

        # Handle post-install steps
        if post_install:
            report.info("Running post-install steps")

            # Special handling for Spike target copy (riscv-arch-test)
            if post_install.get("copy_spike_target", False):
                report.info("Copying Spike target definitions")

                # Get SPIKE_PATH from environment (defined in setenv.sh)
                spike_path = os.getenv("SPIKE_PATH")
                if not spike_path:
                    report.warning(
                        f"SPIKE_PATH not set - cannot copy arch_test_target for {dep_name}. "
                        "Please set SPIKE_PATH in flows/config/setenv.sh and source it."
                    )
                else:
                    # SPIKE_SRC_DIR = SPIKE_PATH/riscv-isa-sim
                    spike_target_src = (
                        Path(spike_path) / "riscv-isa-sim" / "arch_test_target"
                    )
                    spike_target_dst = dest_path / "riscv-target"

                    if spike_target_src.exists():
                        report.info(
                            f"Copying Spike arch_test_target from {spike_target_src} to {spike_target_dst}"
                        )

                        try:
                            # Remove existing destination if it exists
                            if spike_target_dst.exists():
                                shutil.rmtree(spike_target_dst)

                            # Copy the directory
                            shutil.copytree(spike_target_src, spike_target_dst)

                            report.success("Successfully copied Spike arch_test_target")
                        except Exception as e:
                            report.error(f"Failed to copy Spike target: {e}", env=True)
                            all_success = False
                            dep_ok = False
                    else:
                        report.warning(
                            f"Spike arch_test_target not found at {spike_target_src}. "
                            f"Expected: $SPIKE_PATH/riscv-isa-sim/arch_test_target. "
                            "Please ensure Spike is installed correctly."
                        )

        if dep_ok:
            report.success(f"Completed installation of {dep_name}")
            results.add_row(status="pass", dependency=dep_name)
        else:
            report.error(f"Completed installation of {dep_name} with errors")
            results.add_row(status="fail", dependency=dep_name)

    # ==========================================================
    # Patch the Git submodules
    # ==========================================================
    if not _patch_submodules(report, repo_dir):
        all_success = False

    # ==========================================================
    # Final summary
    # ==========================================================
    report.end("Completed successfully" if all_success else "Completed with errors")
