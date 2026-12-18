# Patches of the submodules: git-dependencies

Purpose: what `./cook.py git-dependencies` does to the submodules, the
situations you can meet after a clone, a pull or a change in a submodule,
and what to type in each one.

**Prerequisites:** [getting_started.md](../getting_started.md). The options
of the recipe are in [`git-dependencies`](../../flows/README.md#git-dependencies).

## Why the submodules are patched

Some fixes of `verif/core-v-verif` and of the HPDcache
(`core/cache_subsystem/hpdcache`) are not merged upstream yet. Rather than
pointing the submodules at a fork, CVA6 keeps each fix as a patch in
`verif/patches/`, listed under `submodule_patches` in
[flows/repo_config/dependencies.yml](../../flows/repo_config/dependencies.yml):

```yaml
submodule_patches:
  verif/core-v-verif:
    patches:
      - "verif/patches/core-v-verif-axi-amo-synchronizer.patch"
      - "verif/patches/core-v-verif-obi-assert-aid-queue-depth.patch"
    reason: >
      Why each patch is needed, and the upstream pull request it waits for.
```

The submodule pointer keeps tracking upstream, and a patch is dropped from
the list once its fix is merged there. Without the patches, the testbench
or the RTL is not the one CVA6 is verified with: a simulation can hang or
report wrong results, and the HPDcache does not compile with the CVA6 RTL.

## How it works

- `git-dependencies` applies the patches of a submodule in their listed
  order, each one on top of the previous ones, so two patches may touch the
  same lines and each upstream pull request keeps its own patch.
- It only applies them on the commit of the submodule recorded by CVA6,
  with no change in the tracked files of the submodule: the result is then
  always the same. In any other state it changes nothing and prints the
  commands to run.
- It records what it applied at the end of the `.gitignore` of the
  submodule:

  ```
  # >>> cook.py git-dependencies: patches applied (do not edit)
  # submodule commit b137fd2518df92b5101c9229a59aee9d7bdf1e92
  # verif/patches/core-v-verif-axi-amo-synchronizer.patch 91d563909243
  # ...
  # <<< cook.py git-dependencies
  ```

  `.gitignore` is a tracked file of the submodule, so whatever drops the
  patches (`git checkout -- .`, `git submodule update --force`) drops this
  record too.
- Every other `cook.py` command first compares this record with the
  submodule commit recorded by CVA6 and the patches listed in
  `dependencies.yml` (with the hash of their contents). If they differ, it
  stops with:

  ```
  Missing prerequisite: patches of the submodules verif/core-v-verif
    Run first: ./cook.py git-dependencies
  ```

  `./cook.py self-check` reports the same state, as a warning.

`git status` in a patched submodule shows the patched files and
`.gitignore` as modified: this is expected. Never commit them in the
submodule, and never `git add` the submodule in CVA6 unless you bump it on
purpose.

## The situations you can meet

Run `./cook.py git-dependencies`: it either applies the patches or prints
the commands for your case. The table tells why.

| Situation | What `cook.py` says | What to do |
|---|---|---|
| Fresh clone, or a submodule just initialised | Missing prerequisite | `./cook.py git-dependencies` |
| `git-dependencies` already run, nothing changed | nothing, the commands run | nothing |
| You ran `git checkout -- .` or `git submodule update --force` in a submodule | Missing prerequisite | `./cook.py git-dependencies`: the submodule is clean again, the patches are applied |
| A pull changed the list of patches (added, removed or regenerated one) | Missing prerequisite | `git-dependencies` asks for a [reset](#resetting-a-submodule): the old patches are in the files, and are not undone automatically |
| A pull bumped a submodule | Missing prerequisite | `git-dependencies` reports that the submodule *is not on the commit recorded by CVA6*: [reset](#resetting-a-submodule) it |
| You have changes of your own in the files of a submodule, before `git-dependencies` | Missing prerequisite | `git-dependencies` refuses to patch over them: commit or save them, then [reset](#resetting-a-submodule) |
| You change or commit in a submodule **after** `git-dependencies` | nothing, the commands run | nothing: your changes are left alone |
| Upgrading from a checkout patched before this mechanism (no record in `.gitignore`) | Missing prerequisite | `git-dependencies` reports *changes in its tracked files (older patches?)*: [reset](#resetting-a-submodule), once |

### Resetting a submodule

When `git-dependencies` cannot apply the patches, it prints, for each
submodule concerned:

```
verif/core-v-verif has changes in its tracked files (older patches?): the
patches are only applied on that commit with no change. Reset it, which drops
its uncommitted changes, then run git-dependencies again:
  git -C verif/core-v-verif checkout -- .
  git submodule update -- verif/core-v-verif
  ./cook.py git-dependencies
```

- `git -C <submodule> checkout -- .` drops the uncommitted changes of the
  tracked files of the submodule: the old patches, the record, and any
  change of your own. Commits and untracked files are kept.
- `git submodule update -- <submodule>` checks out the commit recorded by
  CVA6. Git refuses it while the patched files are modified, hence the
  first command.
- `./cook.py git-dependencies` then applies the patches on that clean
  commit.

Save your own uncommitted changes in the submodule first (a commit on a
branch of the submodule, or `git diff > file`).

## Patches of the vendored Spike

Spike is built from `verif/core-v-verif/vendor/riscv/riscv-isa-sim`, so a
patch touching that directory only takes effect once Spike is rebuilt.
`./verif/regress/spike-key.sh` (after `git-dependencies`) prints the key
of the Spike a checkout needs: the short core-v-verif commit, followed by
a hash of the lines of the patch record whose patch touches the vendored
Spike when there are any (e.g. `b137fd25-263ce4ef`). `install-spike.sh`
records the key it built in `<install dir>/spike_key`.

- **Local Spike**: `tools/spike` is a directory built by
  `./verif/regress/install-spike.sh`. It reuses an existing install, so
  after a change of the Spike patches remove `tools/spike` and run it
  again.
- **Shared Spike**: the CI builds one Spike per key in
  `$SPIKE_PATH/<key>/spike` (`build spike` job) and links it as
  `tools/spike`. Users with access to `$SPIKE_PATH` do the same:

  ```bash
  # Use the shared Spike of this checkout (built by the CI or by a user)
  ln -sfn $SPIKE_PATH/$(verif/regress/spike-key.sh)/spike tools/spike
  # Or build it there when it does not exist yet (~3 GB of build tree)
  SPIKE_INSTALL_DIR=$SPIKE_PATH/$(verif/regress/spike-key.sh)/spike ./verif/regress/install-spike.sh
  ```

When the `spike_key` of the installed Spike is missing or differs from
the key of the checkout, `install-spike.sh`, `./cook.py self-check` and
the `*-uvm-run` recipes with `--tandem-enabled` print a warning
(`tools/spike was built for <X>, this checkout needs <Y>: ...`): tandem
mismatches may then come from a Spike without the expected patches.

## In the CI

The GitLab runner resets the submodules before every job
(`git clean -ffdx` and `git reset --hard` in each of them), and the GitHub
workflows start from a fresh checkout: every job finds clean submodules,
and `full-regression` runs `git-dependencies` first. `build spike` runs
`git-dependencies --submodules-only` before building Spike.

## Adding or updating a patch

See [`git-dependencies`](../../flows/README.md#git-dependencies) for how to
generate a patch on top of the series and what to do when a submodule is
bumped. In short: one patch per upstream pull request, generated on top of
the patches listed before it, never touching `.gitignore`; when you bump a
submodule, drop from the list the patches merged upstream in the same
commit.
