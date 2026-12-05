// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (c) 2026 Maksim Nagaev
// Bias unsigned pixels by 128 so signed saturated addition clips to [0,255].
    .text
.macro BIAS_SETUP
    movi a8, 128
    s8i a8, a1, 0
    s8i a4, a1, 1
    mov a8, a1
    addi a9, a1, 1
    ee.vldbc.8 q1, a8
    ee.vldbc.8 q2, a9
.endm
.macro ADD_DC
    ee.xorq q0, q0, q1
    ee.vadds.s8 q0, q0, q2
    ee.xorq q0, q0, q1
.endm
    .p2align 2
    .global s3_dc4
    .type s3_dc4,@function
s3_dc4:
    entry a1,32
    BIAS_SETUP
    ee.zero.q q3
    add a6, a2, a3
    add a7, a6, a3
    add a8, a7, a3
    ee.ldxq.32 q0, q3, a2, 0, 0
    ee.ldxq.32 q0, q3, a6, 1, 0
    ee.ldxq.32 q0, q3, a7, 2, 0
    ee.ldxq.32 q0, q3, a8, 3, 0
    ADD_DC
    ee.stxq.32 q0, q3, a2, 0, 0
    ee.stxq.32 q0, q3, a6, 1, 0
    ee.stxq.32 q0, q3, a7, 2, 0
    ee.stxq.32 q0, q3, a8, 3, 0
    retw.n
    .size s3_dc4,.-s3_dc4

    .p2align 2
    .global s3_dc8
    .type s3_dc8,@function
s3_dc8:
    entry a1,32
    BIAS_SETUP
    mov a6, a2
    .rept 4
    ee.vld.l.64.xp q0, a2, a3
    ee.vld.h.64.xp q0, a2, a3
    ADD_DC
    ee.vst.l.64.xp q0, a6, a3
    ee.vst.h.64.xp q0, a6, a3
    .endr
    retw.n
    .size s3_dc8,.-s3_dc8

    .p2align 2
    .global s3_dc16
    .type s3_dc16,@function
s3_dc16:
    entry a1,32
    BIAS_SETUP
    mov a6, a2
    addi a7,a3,-16
    beqi a5,32,2f
    loopnez a5,1f
    ee.vld.128.xp q0,a2,a3
    ADD_DC
    ee.vst.128.xp q0,a6,a3
1:  retw.n
2:  loopnez a5,3f
    ee.vld.128.ip q0,a2,16
    ADD_DC
    ee.vst.128.ip q0,a6,16
    ee.vld.128.xp q0,a2,a7
    ADD_DC
    ee.vst.128.xp q0,a6,a7
3:  retw.n
    .size s3_dc16,.-s3_dc16
