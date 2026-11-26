// Copyright 2026 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Yannick Casamatta, Thales - Original Author
//
// Call benchmark: code dominated by calls and returns, where the prediction
// of the return addresses decides the speed. CoreMark and Dhrystone return
// from few, shallow calls; these kernels stress what they leave out:
//   - recurse: recursions deeper than a small return address stack, a tree
//     walk and a binary recursion;
//   - callers: one small function called from many call sites, its return
//     address changing at every call, which a BTB cannot predict;
//   - shadow: calls and returns behind branches on pseudo-random data, half
//     of them mispredicted, whose wrong path pushes and pops the stack;
//   - dispatch: calls through a table of function pointers, chained into
//     nested calls, as an interpreter or a callback layer does.
//
// Each kernel reads mcycle before and after it: the cycle counts appear in
// the RVFI trace as the results of the csrr. The benchmark checks its own
// results and exits non-zero on a mismatch.

#include <stdint.h>
#include "util.h"

#define GLOBAL_PATTERN(name) asm volatile("GLOBAL_PATTERN_" name ": .global GLOBAL_PATTERN_" name :)
#define NOINLINE __attribute__((noinline))

#ifndef ITERATIONS
#define ITERATIONS 4
#endif

// Per-kernel cycle counts, kept for a debugger or a memory dump
volatile unsigned long kernel_cycles[4];

static inline unsigned long cycles(void)
{
  unsigned long c;
  asm volatile("csrr %0, mcycle" : "=r"(c));
  return c;
}

// --------------------------------------------------------------------------
// recurse
// --------------------------------------------------------------------------
#define TREE_NODES 255

typedef struct node {
  struct node *left, *right;
  int value;
} node_t;

static node_t tree[TREE_NODES];

// Complete binary tree in an array: depth 8
static void build_tree(void)
{
  for (int i = 0; i < TREE_NODES; i++) {
    tree[i].value = (i * 37) & 0xff;
    tree[i].left = (2 * i + 1 < TREE_NODES) ? &tree[2 * i + 1] : 0;
    tree[i].right = (2 * i + 2 < TREE_NODES) ? &tree[2 * i + 2] : 0;
  }
}

NOINLINE static int tree_sum(const node_t *n)
{
  if (!n) return 0;
  return n->value + tree_sum(n->left) + tree_sum(n->right);
}

NOINLINE static int fib(int n)
{
  if (n < 2) return n;
  return fib(n - 1) + fib(n - 2);
}

// A linear recursion 32 deep, unwound in one go
NOINLINE static int depth(int n, int acc)
{
  if (n == 0) return acc;
  return depth(n - 1, acc + n) + 1;
}

NOINLINE static int kernel_recurse(void)
{
  int r = 0;
  r += tree_sum(&tree[0]);
  r += fib(15);
  for (int i = 0; i < 8; i++) r += depth(32, i);
  return r;
}

// --------------------------------------------------------------------------
// callers
// --------------------------------------------------------------------------
NOINLINE static uint32_t mix(uint32_t a, uint32_t b) { return (a ^ (b << 1)) + 3; }

NOINLINE static int kernel_callers(uint32_t seed)
{
  uint32_t a = seed, b = 2, c = 3, d = 4;
  for (uint32_t i = 0; i < 64; i++) {
    a = mix(a, b);
    b = mix(b, c);
    c = mix(c, d);
    d = mix(d, a);
    a = mix(a, i);
    b = mix(i, b);
    c = mix(c, a);
    d = mix(b, d);
  }
  return (int)(a + b + c + d);
}

// --------------------------------------------------------------------------
// shadow
// --------------------------------------------------------------------------
static uint32_t shadow_lfsr = 0xace1u;

static inline uint32_t next_bit(void)
{
  uint32_t bit = ((shadow_lfsr >> 0) ^ (shadow_lfsr >> 2) ^ (shadow_lfsr >> 3) ^ (shadow_lfsr >> 5)) & 1u;
  shadow_lfsr = (shadow_lfsr >> 1) | (bit << 15);
  return bit;
}

NOINLINE static int leaf_a(int x) { return x + 1; }
NOINLINE static int leaf_b(int x) { return x ^ 5; }

NOINLINE static int middle(int x, uint32_t bit)
{
  // The branch follows random data: the call on its wrong path pushes the
  // stack before the misprediction is known
  if (bit) x = leaf_a(x);
  else x = leaf_b(x);
  return leaf_a(x);
}

NOINLINE static int kernel_shadow(void)
{
  int x = 0;
  for (int i = 0; i < 256; i++) x = middle(x, next_bit());
  return x;
}

// --------------------------------------------------------------------------
// dispatch
// --------------------------------------------------------------------------
typedef int (*op_t)(int);

NOINLINE static int op_inc(int x) { return leaf_a(x); }
NOINLINE static int op_xor(int x) { return leaf_b(x) + leaf_a(x); }
NOINLINE static int op_dbl(int x) { return (int)(mix(x, x) & 0xffff); }
NOINLINE static int op_neg(int x) { return 0xffff - leaf_a(x); }

static const op_t ops[4] = {op_inc, op_xor, op_dbl, op_neg};
static const uint8_t program[16] = {0, 1, 2, 3, 1, 1, 0, 2, 3, 0, 2, 1, 3, 3, 0, 1};

NOINLINE static int kernel_dispatch(void)
{
  int x = 7;
  for (int i = 0; i < 16; i++)
    for (int j = 0; j < 16; j++) x = ops[program[j]](x) & 0xffff;
  return x;
}

// --------------------------------------------------------------------------

static volatile uint32_t seed = 1;

int main(int argc, char **argv)
{
  uint32_t r[4] = {0, 0, 0, 0};
  unsigned long t;

  build_tree();
  for (int k = 0; k < 4; k++) kernel_cycles[k] = 0;

  GLOBAL_PATTERN("start");
  for (int it = 0; it < ITERATIONS; it++) {
    // Read through a volatile and summed: the compiler cannot hoist a pure
    // kernel out of the loop
    uint32_t it_seed = seed;
    shadow_lfsr = 0xace1u;
    t = cycles();
    r[0] += kernel_recurse();
    kernel_cycles[0] += cycles() - t;
    t = cycles();
    r[1] += kernel_callers(it_seed);
    kernel_cycles[1] += cycles() - t;
    t = cycles();
    r[2] += kernel_shadow();
    kernel_cycles[2] += cycles() - t;
    t = cycles();
    r[3] += kernel_dispatch();
    kernel_cycles[3] += cycles() - t;
  }
  GLOBAL_PATTERN("end");

  // Results of a host run of the same code, summed over ITERATIONS = 4
  // passes: another ITERATIONS needs other values
  static const uint32_t expected[4] = {150156, 3346457500u, 2304, 206888};
  for (int k = 0; k < 4; k++)
    if (r[k] != expected[k]) return k + 1;
  return 0;
}
