/*
 * ESP32-S3 PIE check for lane-constant VP9 edges
 * Copyright (c) 2026 Maksim Nagaev
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */
    .text
    .balign 4
    .global s3_vp9_lf_flat_vector
    .type s3_vp9_lf_flat_vector,@function
/* a2 is the rectangle origin, a3 the row stride, a4 the number of rows,
 * a5 the bytes per row and a6 the direction. All row bases are 8-aligned. */
s3_vp9_lf_flat_vector:
    entry a1, 32
    beqz a6, .Lcolumn
    ee.vld.l.64.ip q0, a2, 0
    beqi a5, 8, .Lrow8
    addi a7, a2, 8
    ee.vld.l.64.ip q4, a7, 0
.Lrow8:
    add a2, a2, a3
    addi a4, a4, -1
    .macro scan label, width, column
\label:
    .if \column
    ee.vldbc.8 q0, a2
    .endif
    ee.vld.l.64.ip q1, a2, 0
    ee.xorq q1, q1, q0
    .if \width == 16
    addi a7, a2, 8
    ee.vld.l.64.ip q2, a7, 0
    .if \column
    ee.xorq q2, q2, q0
    .else
    ee.xorq q2, q2, q4
    .endif
    ee.orq q1, q1, q2
    .endif
    ee.movi.32.a q1, a8, 0
    ee.movi.32.a q1, a9, 1
    or a8, a8, a9
    bnez a8, .Ldifferent
    addi a4, a4, -1
    add a2, a2, a3
    bnez a4, \label
    movi a2, 1
    retw.n
    .endm
    beqi a5, 16, .Lrows16
    scan .Lrows8,8,0
    scan .Lrows16,16,0
.Lcolumn:
    beqi a5,16,.Lcols16
    scan .Lcols8,8,1
    scan .Lcols16,16,1
.Ldifferent:
    movi a2, 0
    retw.n
    .size s3_vp9_lf_flat_vector,.-s3_vp9_lf_flat_vector
