// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (c) 2026 Maksim Nagaev
// Copy two adjacent eight-byte lanes when a 16-byte transfer is unaligned.
    .text
    .p2align 2
    .global s3_put16_pair8
    .type s3_put16_pair8,@function
s3_put16_pair8:
    entry a1, 32
    movi a5, 16
    addi a6, a3, 8
    addi a7, a2, 8
    loopnez a5, .Lend_put16_pair8
        ee.vld.l.64.ip q0, a3, 0
        ee.vld.l.64.ip q1, a6, 0
        ee.vst.l.64.ip q0, a2, 0
        ee.vst.l.64.ip q1, a7, 0
        add a3, a3, a4
        add a6, a6, a4
        add a2, a2, a4
        add a7, a7, a4
.Lend_put16_pair8:
    retw.n
    .size s3_put16_pair8, .-s3_put16_pair8
