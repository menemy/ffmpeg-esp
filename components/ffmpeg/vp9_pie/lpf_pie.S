/*
 * ESP32-P4 PIE kernels for FFmpeg's 8-bit VP9 loop filter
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
    .global ff_pie_vp9_lf_transpose
    .type ff_pie_vp9_lf_transpose,@function
/* In-place transpose of eight packed rows in a 16-byte-aligned tile. */
ff_pie_vp9_lf_transpose:
    mv t3, a0
    .irp v,q0,q1,q2,q3,q4,q5,q6,q7
    esp.vld.l.64.ip \v, t3, 8
    .endr
    esp.vzip.8 q0, q1
    esp.vzip.8 q2, q3
    esp.vzip.8 q4, q5
    esp.vzip.8 q6, q7
    esp.vzip.16 q0, q2
    esp.vzip.16 q4, q6
    esp.vzip.32 q0, q4
    esp.vzip.32 q2, q6
    .irp v,q0,q4,q2,q6
    esp.vst.128.ip \v, a0, 16
    .endr
    ret
    .size ff_pie_vp9_lf_transpose,.-ff_pie_vp9_lf_transpose

/* Input and output pointers address q0 in separate aligned byte tiles.
 * Stack slots 0..255 hold eight halfwords for each of p7..q7.
 * Slot 256 holds the filter mask. Offset 272 is broadcast scratch. */
    .macro read_sample v, pos
    addi t3, sp, (8+(\pos))*16
    esp.vld.128.ip \v, t3, 0
    .endm
    .macro widen pos, count
    addi t3, a0, (\pos)*8
    addi t4, sp, (8+(\pos))*16
    .rept \count
    esp.vld.l.64.ip q0, t3, 8
    esp.zero.q q7
    esp.vzip.8 q0, q7
    esp.vst.128.ip q0, t4, 16
    .endr
    .endm
    .macro broadcast v, reg
    sh \reg, 272(sp)
    addi t3, sp, 272
    esp.vldbc.16.ip \v, t3, 0
    .endm
    .macro literal v, value
    li t4, \value
    broadcast \v, t4
    .endm
    .macro shift v, amount
    li t4, \amount
    esp.movx.w.sar t4
    esp.zero.q q0
    esp.vcmp.lt.s16 q0, \v, q0
    esp.vzip.16 \v, q0
    esp.vsr.s32 \v, \v
    esp.vsr.s32 q0, q0
    esp.vunzip.16 \v, q0
    .endm
/* q5 tracks the maximum absolute difference across the selected pairs. */
    .macro diff a, b
    read_sample q0, \a
    read_sample q1, \b
    esp.vsub.s16 q2, q0, q1
    esp.vsub.s16 q3, q1, q0
    esp.vmax.s16 q2, q2, q3
    .endm
    .macro maxdiff a, b
    diff \a, \b
    esp.vmax.s16 q5, q5, q2
    .endm
    .macro clip_signed v
    esp.vmax.s16 \v, \v, q6
    esp.vmin.s16 \v, \v, q7
    .endm
    .macro weak_pixel pos, delta, op
    read_sample q0, \pos
    esp.v\op\().s16 q0, q0, \delta
    esp.vmax.s16 q0, q0, q6
    esp.vmin.s16 q0, q0, q7
    esp.vunzip.8 q0, q1
    addi t3, a1, (\pos)*8
    esp.vst.l.64.ip q0, t3, 0
    .endm

/* The box has 2*r-1 taps with endpoint replication. Add the center
 * a second time and a rounding bias. q1 is the packed flat-lane mask.
 * q0 carries the box sum from one output position to the next. */
    .macro smooth radius, bits
    read_sample q2, -\radius
    esp.zero.q q0
    .rept (\radius)-1
    esp.vadd.s16 q0, q0, q2
    .endr
    .set j, 1-(\radius)
    .rept \radius
    read_sample q2, j
    esp.vadd.s16 q0, q0, q2
    .set j, j+1
    .endr
    literal q6, \radius
    esp.vadd.s16 q0, q0, q6
    li t4, \bits
    esp.movx.w.sar t4
    .set j, 1-(\radius)
    .rept 2*(\radius)-2
    read_sample q2, j
    esp.vadd.s16 q3, q0, q2
    esp.zero.q q7
    esp.vzip.16 q3, q7
    esp.vsr.s32 q3, q3
    esp.vsr.s32 q7, q7
    esp.vunzip.16 q3, q7
    esp.vunzip.8 q3, q7
    addi t3, a1, j*8
    esp.vld.l.64.ip q4, t3, 0
    esp.xorq q3, q3, q4
    esp.andq q3, q3, q1
    esp.xorq q3, q3, q4
    esp.vst.l.64.ip q3, t3, 0
    .if j < (\radius)-2
    .if j < 0
    read_sample q2, -(\radius)
    read_sample q3, j+(\radius)
    .else
    read_sample q2, j-(\radius)+1
    read_sample q3, (\radius)-1
    .endif
    esp.vsub.s16 q0, q0, q2
    esp.vadd.s16 q0, q0, q3
    .endif
    .set j, j+1
    .endr
    .endm

    .balign 4
    .global ff_pie_vp9_lf8
    .type ff_pie_vp9_lf8,@function
ff_pie_vp9_lf8:
    addi sp, sp, -288
    widen -4, 8
    esp.zero.q q5
    maxdiff -2,-1
    maxdiff 0,1
    broadcast q0, a4
    esp.vcmp.lt.s16 q4, q0, q5      /* high variance */
    maxdiff -4,-3
    maxdiff -3,-2
    maxdiff 1,2
    maxdiff 2,3
    broadcast q0, a3
    esp.vcmp.lt.s16 q5, q0, q5      /* I failure */
    diff -2,1
    shift q2, 1
    esp.orq q6, q2, q2
    diff -1,0
    esp.vadd.s16 q2, q2, q2
    esp.vadd.s16 q2, q2, q6
    broadcast q0, a2
    esp.vcmp.lt.s16 q2, q0, q2
    esp.orq q5, q5, q2
    esp.notq q5, q5
    esp.max.u8.a q5, a2
    beqz a2, .Lreturn
    li a6, -2
    esp.min.u8.a q5, t4
    beqz t4, .Lweak_radius
    esp.max.u8.a q4, t4
    li a6, 2
    beqz t4, .Lweak_radius
    esp.min.u8.a q4, t4
    li a6, -2
    beqz t4, .Lweak_radius
    li a6, 1
.Lweak_radius:
    addi t3, sp, 256
    esp.vst.128.ip q5, t3, 0

    literal q6, -128
    literal q7, 127
    read_sample q0, -2
    read_sample q1, 1
    esp.vsub.s16 q2, q0, q1
    clip_signed q2
    esp.andq q2, q2, q4
    read_sample q0, 0
    read_sample q1, -1
    esp.vsub.s16 q0, q0, q1
    esp.vadd.s16 q2, q2, q0
    esp.vadd.s16 q0, q0, q0
    esp.vadd.s16 q2, q2, q0
    clip_signed q2
    esp.andq q2, q2, q5
    literal q0, 4
    esp.vadd.s16 q3, q2, q0
    esp.vmin.s16 q3, q3, q7
    shift q3, 3                       /* f1 */
    literal q0, 3
    esp.vadd.s16 q2, q2, q0
    esp.vmin.s16 q2, q2, q7
    shift q2, 3                       /* f2 */
    literal q7, 255
    esp.zero.q q6
    weak_pixel -1,q2,add
    weak_pixel  0,q3,sub
    literal q0, 1
    esp.vadd.s16 q2, q3, q0
    shift q2, 1
    esp.notq q4, q4
    esp.andq q2, q2, q4
    weak_pixel -2,q2,add
    weak_pixel  1,q2,sub
    li t3, 4
    beq a5, t3, .Lweak

    esp.zero.q q5
    maxdiff -4,-1
    maxdiff -3,-1
    maxdiff -2,-1
    maxdiff 1,0
    maxdiff 2,0
    maxdiff 3,0
    literal q0, 2
    esp.vcmp.lt.s16 q1, q5, q0
    addi t3, sp, 256
    esp.vld.128.ip q0, t3, 0
    esp.andq q1, q1, q0
    esp.max.u8.a q1, a2
    beqz a2, .Lweak
    li a6, -3
    esp.min.u8.a q1, t4
    beqz t4, .Lmixed8
    li a6, 3
.Lmixed8:
    esp.vst.128.ip q1, t3, 0
    esp.vunzip.8 q1, q7
    smooth 4,3
    li t3, 8
    beq a5, t3, .Lweak
    widen -8,4
    widen 4,4
    esp.zero.q q5
    .irp pos,-8,-7,-6,-5
    maxdiff \pos,-1
    .endr
    .irp pos,4,5,6,7
    maxdiff \pos,0
    .endr
    literal q0, 2
    esp.vcmp.lt.s16 q1, q5, q0
    addi t3, sp, 256
    esp.vld.128.ip q0, t3, 0
    esp.andq q1, q1, q0
    esp.max.u8.a q1, a2
    beqz a2, .Lweak
    li a6, -7
    esp.min.u8.a q1, t4
    beqz t4, .Lmixed16
    li a6, 7
.Lmixed16:
    esp.vunzip.8 q1, q7
    smooth 8,4
.Lweak:
    mv a2, a6
.Lreturn:
    mv a0, a2
    addi sp, sp, 288
    ret
    .size ff_pie_vp9_lf8,.-ff_pie_vp9_lf8
