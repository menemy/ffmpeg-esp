/*
 * ESP32-S3 PIE kernels for FFmpeg's 8-bit VP9 loop filter
 * Copyright (c) 2026 Maksim Nagaev
 *
 * Based on the loop filter of libavcodec/vp9dsp_template.c,
 * Copyright (C) 2013 Ronald S. Bultje <rsbultje gmail com>
 * Copyright (C) 2013 Clément Bœsch <u pkh me>
 *
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */
    .text
    .balign 4
    .global s3_vp9_lf_transpose
    .type s3_vp9_lf_transpose,@function
/* In-place transpose of eight packed rows in a 16-byte-aligned tile. */
s3_vp9_lf_transpose:
    entry a1, 32
    mov a8, a2
    .irp v,q0,q1,q2,q3,q4,q5,q6,q7
    ee.vld.l.64.ip \v, a8, 8
    .endr
    ee.vzip.8 q0, q1
    ee.vzip.8 q2, q3
    ee.vzip.8 q4, q5
    ee.vzip.8 q6, q7
    ee.vzip.16 q0, q2
    ee.vzip.16 q4, q6
    ee.vzip.32 q0, q4
    ee.vzip.32 q2, q6
    .irp v,q0,q4,q2,q6
    ee.vst.128.ip \v, a2, 16
    .endr
    retw.n
    .size s3_vp9_lf_transpose,.-s3_vp9_lf_transpose

/* Input and output pointers address q0 in separate aligned byte tiles.
 * Stack slots 0..255 hold eight halfwords for each of p7..q7.
 * Slot 256 holds the filter mask. Offset 272 is broadcast scratch. */
    .macro reduce v, dest, op
    ee.movi.32.a \v, \dest, 0
    ee.movi.32.a \v, a14, 1
    \op \dest, \dest, a14
    ee.movi.32.a \v, a14, 2
    \op \dest, \dest, a14
    ee.movi.32.a \v, a14, 3
    \op \dest, \dest, a14
    .endm
    .macro any_lane v, dest
    reduce \v, \dest, or
    .endm
    .macro all_lanes v, dest
    /* Each word contains two independent lane masks. */
    reduce \v, \dest, and
    addi \dest, \dest, 1
    movi a14, 0
    movi a15, 1
    moveqz a14, a15, \dest
    mov \dest, a14
    .endm
    .macro read_sample v, pos
    addi a8, a10, (\pos)*16
    ee.vld.128.ip \v, a8, 0
    .endm
    .macro widen pos, count
    addi a8, a2, (\pos)*8
    addi a9, a10, (\pos)*16
    .rept \count
    ee.vld.l.64.ip q0, a8, 8
    ee.zero.q q7
    ee.vzip.8 q0, q7
    ee.vst.128.ip q0, a9, 16
    .endr
    .endm
    .macro broadcast v, reg
    s16i \reg, a11, 16
    ee.vldbc.16 \v, a12
    .endm
    .macro literal v, value
    movi a9, \value
    broadcast \v, a9
    .endm
    .macro shift v, amount
    ssai \amount
    ee.zero.q q0
    ee.vcmp.lt.s16 q0, \v, q0
    ee.vzip.16 \v, q0
    ee.vsr.32 \v, \v
    ee.vsr.32 q0, q0
    ee.vunzip.16 \v, q0
    .endm
/* q5 tracks the maximum absolute difference across the selected pairs. */
    .macro diff a, b
    read_sample q0, \a
    read_sample q1, \b
    ee.vsubs.s16 q2, q0, q1
    ee.vsubs.s16 q3, q1, q0
    ee.vmax.s16 q2, q2, q3
    .endm
    .macro maxdiff a, b
    diff \a, \b
    ee.vmax.s16 q5, q5, q2
    .endm
    .macro clip_signed v
    ee.vmax.s16 \v, \v, q6
    ee.vmin.s16 \v, \v, q7
    .endm
    .macro weak_pixel pos, delta, op
    read_sample q0, \pos
    ee.v\op\()s.s16 q0, q0, \delta
    ee.vmax.s16 q0, q0, q6
    ee.vmin.s16 q0, q0, q7
    ee.vunzip.8 q0, q1
    addi a8, a3, (\pos)*8
    ee.vst.l.64.ip q0, a8, 0
    .endm

/* The box has 2*r-1 taps with endpoint replication. Add the center
 * a second time and a rounding bias. q1 is the packed flat-lane mask.
 * q0 carries the box sum from one output position to the next. */
    .macro smooth radius, bits
    read_sample q2, -\radius
    ee.zero.q q0
    .rept (\radius)-1
    ee.vadds.s16 q0, q0, q2
    .endr
    .set j, 1-(\radius)
    .rept \radius
    read_sample q2, j
    ee.vadds.s16 q0, q0, q2
    .set j, j+1
    .endr
    literal q6, \radius
    ee.vadds.s16 q0, q0, q6
    ssai \bits
    .set j, 1-(\radius)
    .rept 2*(\radius)-2
    read_sample q2, j
    ee.vadds.s16 q3, q0, q2
    ee.zero.q q7
    ee.vzip.16 q3, q7
    ee.vsr.32 q3, q3
    ee.vsr.32 q7, q7
    ee.vunzip.16 q3, q7
    ee.vunzip.8 q3, q7
    addi a8, a3, j*8
    ee.vld.l.64.ip q4, a8, 0
    ee.xorq q3, q3, q4
    ee.andq q3, q3, q1
    ee.xorq q3, q3, q4
    ee.vst.l.64.ip q3, a8, 0
    .if j < (\radius)-2
    .if j < 0
    read_sample q2, -(\radius)
    read_sample q3, j+(\radius)
    .else
    read_sample q2, j-(\radius)+1
    read_sample q3, (\radius)-1
    .endif
    ee.vsubs.s16 q0, q0, q2
    ee.vadds.s16 q0, q0, q3
    .endif
    .set j, j+1
    .endr
    .endm

    .balign 4
    .global s3_vp9_lf8
    .type s3_vp9_lf8,@function
s3_vp9_lf8:
    entry a1, 320
    addmi a11, a1, 256
    addi a10, a11, -128
    addi a12, a11, 16
    widen -4, 8
    ee.zero.q q5
    maxdiff -2,-1
    maxdiff 0,1
    broadcast q0, a6
    ee.vcmp.lt.s16 q4, q0, q5      /* high variance */
    maxdiff -4,-3
    maxdiff -3,-2
    maxdiff 1,2
    maxdiff 2,3
    broadcast q0, a5
    ee.vcmp.lt.s16 q5, q0, q5      /* I failure */
    diff -2,1
    shift q2, 1
    ee.orq q6, q2, q2
    diff -1,0
    ee.vadds.s16 q2, q2, q2
    ee.vadds.s16 q2, q2, q6
    broadcast q0, a4
    ee.vcmp.lt.s16 q2, q0, q2
    ee.orq q5, q5, q2
    ee.notq q5, q5
    any_lane q5, a4
    beqz a4, .Lreturn
    movi a13, -2
    all_lanes q5, a9
    beqz a9, .Lweak_radius
    any_lane q4, a9
    movi a13, 2
    beqz a9, .Lweak_radius
    all_lanes q4, a9
    movi a13, -2
    beqz a9, .Lweak_radius
    movi a13, 1
.Lweak_radius:
    mov a8, a11
    ee.vst.128.ip q5, a8, 0

    literal q6, -128
    literal q7, 127
    read_sample q0, -2
    read_sample q1, 1
    ee.vsubs.s16 q2, q0, q1
    clip_signed q2
    ee.andq q2, q2, q4
    read_sample q0, 0
    read_sample q1, -1
    ee.vsubs.s16 q0, q0, q1
    ee.vadds.s16 q2, q2, q0
    ee.vadds.s16 q0, q0, q0
    ee.vadds.s16 q2, q2, q0
    clip_signed q2
    ee.andq q2, q2, q5
    literal q0, 4
    ee.vadds.s16 q3, q2, q0
    ee.vmin.s16 q3, q3, q7
    shift q3, 3                       /* f1 */
    literal q0, 3
    ee.vadds.s16 q2, q2, q0
    ee.vmin.s16 q2, q2, q7
    shift q2, 3                       /* f2 */
    literal q7, 255
    ee.zero.q q6
    weak_pixel -1,q2,add
    weak_pixel  0,q3,sub
    literal q0, 1
    ee.vadds.s16 q2, q3, q0
    shift q2, 1
    ee.notq q4, q4
    ee.andq q2, q2, q4
    weak_pixel -2,q2,add
    weak_pixel  1,q2,sub
    movi a8, 4
    beq a7, a8, .Lweak

    ee.zero.q q5
    maxdiff -4,-1
    maxdiff -3,-1
    maxdiff -2,-1
    maxdiff 1,0
    maxdiff 2,0
    maxdiff 3,0
    literal q0, 2
    ee.vcmp.lt.s16 q1, q5, q0
    mov a8, a11
    ee.vld.128.ip q0, a8, 0
    ee.andq q1, q1, q0
    any_lane q1, a4
    beqz a4, .Lweak
    movi a13, -3
    all_lanes q1, a9
    beqz a9, .Lmixed8
    movi a13, 3
.Lmixed8:
    ee.vst.128.ip q1, a8, 0
    ee.vunzip.8 q1, q7
    smooth 4,3
    movi a8, 8
    beq a7, a8, .Lweak
    widen -8,4
    widen 4,4
    ee.zero.q q5
    .irp pos,-8,-7,-6,-5
    maxdiff \pos,-1
    .endr
    .irp pos,4,5,6,7
    maxdiff \pos,0
    .endr
    literal q0, 2
    ee.vcmp.lt.s16 q1, q5, q0
    mov a8, a11
    ee.vld.128.ip q0, a8, 0
    ee.andq q1, q1, q0
    any_lane q1, a4
    beqz a4, .Lweak
    movi a13, -7
    all_lanes q1, a9
    beqz a9, .Lmixed16
    movi a13, 7
.Lmixed16:
    ee.vunzip.8 q1, q7
    smooth 8,4
.Lweak:
    mov a4, a13
.Lreturn:
    mov a2, a4
    retw.n
    .size s3_vp9_lf8,.-s3_vp9_lf8
