#!/bin/bash
# Copyright 2026 Thales DIS France SAS
#
# SPDX-License-Identifier: SHL-0.51
#
# Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
# (the "License"); you may not use this file except in compliance with the License.
# You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
# Unless required by applicable law or agreed to in writing, software, hardware and materials
# distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
# CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.
#
# Contributors:
#   Yannick Casamatta, Thales - Original Author
#
# Description: Print the key of the Spike that this checkout needs: the CI builds it in
# $SPIKE_PATH/<key>/spike and users can link or build the same directory.
#
# The key is the short (8) hash of the core-v-verif commit, followed by
# "-<8 first chars of a sha1>" of the lines of the git-dependencies patch
# record (end of verif/core-v-verif/.gitignore) whose patch touches the
# vendored Spike, when there are any. Changing such a patch changes the
# key; a commit without Spike patch keeps the bare commit hash.
#
# Run after `./cook.py git-dependencies`. SPIKE_KEY_RECORD_FILE overrides
# the file holding the record (for testing).

ROOT_PROJECT=$(readlink -f $(dirname "${BASH_SOURCE[0]}")/../..)
cd "$ROOT_PROJECT" || exit 1

RECORD_FILE=${SPIKE_KEY_RECORD_FILE:-verif/core-v-verif/.gitignore}

if ! grep -qs '^# >>> cook.py git-dependencies' "$RECORD_FILE"; then
  echo "no git-dependencies patch record in $RECORD_FILE: run ./cook.py git-dependencies first" >&2
  exit 1
fi

SPIKE_KEY=$(git -C verif/core-v-verif log -1 --pretty=tformat:%h --abbrev=8) || exit 1
SPIKE_RECORD=$(sed -n '/^# >>> cook.py git-dependencies/,/^# <<< cook.py git-dependencies/p' "$RECORD_FILE" |
  while read -r _ patch digest; do
    if grep -qs '^diff --git a/vendor/riscv/riscv-isa-sim/' "$patch"; then echo "# $patch $digest"; fi
  done)
if [ -n "$SPIKE_RECORD" ]; then
  SPIKE_KEY=$SPIKE_KEY-$(echo "$SPIKE_RECORD" | sha1sum | cut -c1-8)
fi
echo "$SPIKE_KEY"
