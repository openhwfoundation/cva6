#!/bin/bash
# Copyright 2021-2023 Thales DIS design services SAS
#
# Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
# You may obtain a copy of the License at https://solderpad.org/licenses/
#
# Original Author: Jean-Roch COULON - Thales

if [ -z ${NUM_JOBS} ]; then
  NUM_JOBS=1
fi

ROOT_PROJECT=$(readlink -f $(dirname "${BASH_SOURCE[0]}")/../..)

# Set the location of Spike source code.
# Use the in-tree vendorized Spike if SPIKE_SRC_DIR is not set
# or when a fully local installation was requested.
if [ -z "$SPIKE_SRC_DIR" -o "$SPIKE_INSTALL_DIR" = "__local__" ]; then
  export SPIKE_SRC_DIR=$ROOT_PROJECT/verif/core-v-verif/vendor/riscv/riscv-isa-sim
fi

# Expect/perform Spike installation in directory $SPIKE_INSTALL_DIR.
# which defaults to $ROOT_PROJECT/tools/spike.
if [ -z "$SPIKE_INSTALL_DIR" -o "$SPIKE_INSTALL_DIR" = "__local__" ]; then
  export SPIKE_INSTALL_DIR="$ROOT_PROJECT/tools/spike"
fi

# Do not clean up the destination directory: leave that to the user (real or CI job).

# Key of the Spike this checkout needs (core-v-verif commit + Spike patches,
# see spike-key.sh). Recorded in $SPIKE_INSTALL_DIR/spike_key after a build
# and compared with the key of an existing install.
SPIKE_KEY=$("$ROOT_PROJECT/verif/regress/spike-key.sh")
if [ -z "$SPIKE_KEY" ]; then
  echo "WARNING: cannot compute the Spike key, the installed Spike will not record it."
fi

# Rebuild Spike or reuse an existing Spike build.
if ! [ -f "$SPIKE_INSTALL_DIR/bin/spike" ]; then
  echo "Building Spike in $SPIKE_SRC_DIR"
  echo "Installing Spike in $SPIKE_INSTALL_DIR"
  # Keep track of current working dir.
  CALLER_DIR="$(pwd)"
  # Enter the vendorized tree.  It already captures the desired Spike config.
  cd $SPIKE_SRC_DIR
  echo "Building Spike sources in $SPIKE_SRC_DIR..."
  # Build and install Spike (including extensions).
  mkdir -p build
  cd build
  WITH_BOOST=""
  if [[ ! -z "$BOOST_INSTALL_DIR" ]]; then
      WITH_BOOST="${WITH_BOOST} --with-boost=${BOOST_INSTALL_DIR}"
  fi
  if [[ ! -z "$BOOST_LIBDIR" ]]; then
      WITH_BOOST="${WITH_BOOST} --with-boost-libdir=${BOOST_LIBDIR}"
  fi
  if [ ! -f config.log ]; then
      ../configure --prefix="$SPIKE_INSTALL_DIR" ${WITH_BOOST}
  else
      echo "Spike build dir contains 'config.log', skipping 'configure' step ..."
  fi
  # Build both shared and static versions of the yaml-cpp library in sequence
  # prior to building Spike.
  make -j${NUM_JOBS} yaml-cpp-static
  make -j${NUM_JOBS} yaml-cpp
  make -j${NUM_JOBS}
  echo "Installing Spike in '$SPIKE_INSTALL_DIR'..."
  make -j${NUM_JOBS} install
  if [ -n "$SPIKE_KEY" ]; then
    echo "$SPIKE_KEY" > "$SPIKE_INSTALL_DIR/spike_key"
  fi
  cd $CALLER_DIR
else
  echo "Spike already installed in '$SPIKE_INSTALL_DIR'."
  # Never overwrite the key of an existing install: it records what was built.
  INSTALLED_SPIKE_KEY=$(cat "$SPIKE_INSTALL_DIR/spike_key" 2>/dev/null)
  INSTALLED_SPIKE_KEY=${INSTALLED_SPIKE_KEY:-unknown}
  if [ -n "$SPIKE_KEY" -a "$INSTALLED_SPIKE_KEY" != "$SPIKE_KEY" ]; then
    echo "WARNING: Spike in '$SPIKE_INSTALL_DIR' was built for '$INSTALLED_SPIKE_KEY'," \
      "this checkout needs '$SPIKE_KEY' (core-v-verif commit and Spike patches)."
    echo "WARNING: remove '$SPIKE_INSTALL_DIR' to rebuild it, or use the shared build" \
      "\$SPIKE_PATH/$SPIKE_KEY/spike (ln -sfn \$SPIKE_PATH/$SPIKE_KEY/spike tools/spike)."
  fi
fi
