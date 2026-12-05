/*
 * Eight-lane simple IDCT for ESP32-S3.
 * Copyright (c) 2026 Maksim Nagaev
 * Based on libavcodec/simple_idct_template.c, Copyright (c) 2001 Michael Niedermayer.
 *
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */
    .text
    .align 4
    .global bench_mpeg2_s3_kernel
    .type bench_mpeg2_s3_kernel,@function
/* a2 dst, a3 stride, a4 block, a5 add, a6 temporary, a7 weights */
bench_mpeg2_s3_kernel:
    entry a1, 32
    mov a8, a4
    mov a9, a6
    movi a10, 8
    movi a14, 11
    addmi a15, a7, 256
    .macro term lane
    ee.vld.128.ip q0, a11, 16
    ee.vsmulas.s16.qacc q0, q1, \lane
    .endm
.Lrow:
    l16ui a12, a8, 2
    l32i a13, a8, 4
    or a12, a12, a13
    l32i a13, a8, 8
    or a12, a12, a13
    l32i a13, a8, 12
    or a12, a12, a13
    beqz a12, .Ldc
    ee.vld.128.ip q1, a8, 16
    ee.ldqa.s16.128.ip a15, 0
    mov a11, a7
    .irp k,0,1,2,3,4,5,6,7
    term \k
    .endr
    ee.srcmb.s16.qacc q2, a14, 0
    j .Lsave
.Ldc:
    l16si a12, a8, 0
    addi a8, a8, 16
    movi a13, 2896
    add a11, a12, a13
    slli a13, a13, 1
    bltu a13, a11, .Lreject
    slli a12, a12, 3
    s16i a12, a6, 128
    addi a11, a6, 120
    addi a11, a11, 8
    ee.vldbc.16 q2, a11
.Lsave:
    ee.vst.128.ip q2, a9, 16
    addi a10, a10, -1
    bnez a10, .Lrow

    ee.zero.qacc
    mov a8, a6
    .rept 8
    ee.vld.128.ip q0, a8, 16
    ee.vmulas.s16.qacc q0, q0
    .endr
    movi a11, 29
    ee.srcmb.s16.qacc q2, a11, 0
    ee.vst.128.ip q2, a8, 0
    l32i a12, a8, 0
    l32i a13, a8, 4
    or a12, a12, a13
    l32i a13, a8, 8
    or a12, a12, a13
    l32i a13, a8, 12
    or a12, a12, a13
    bnez a12, .Lreject

    mov a8, a6
    mov a9, a4
    .rept 8
    ee.vld.128.ip q0, a8, 16
    ee.vst.128.ip q0, a9, 16
    .endr
    movi a12, 32
    s16i a12, a8, 0
    ee.vldbc.16 q3, a8
    ee.vld.128.ip q0, a6, 0
    ee.vadds.s16 q0, q0, q3
    ee.vst.128.ip q0, a6, 0
    addi a9, a15, -128
    movi a14, 20
    ee.zero.q q4
    addi a11, a15, 16
    ee.vld.128.ip q5, a11, 0
.Lcolumn:
    ee.zero.qacc
    ee.vld.128.ip q1, a9, 16
    mov a11, a6
    .irp k,0,1,2,3,4,5,6,7
    term \k
    .endr
    ee.srcmb.s16.qacc q2, a14, 0
    beqz a5, .Lclip
    ee.vld.l.64.ip q0, a2, 0
    ee.vzip.8 q0, q4
    ee.vadds.s16 q2, q2, q0
    ee.zero.q q4
.Lclip:
    ee.vmax.s16 q2, q2, q4
    ee.vmin.s16 q2, q2, q5
    ee.vunzip.8 q2, q0
    ee.vst.l.64.xp q2, a2, a3
    bne a9, a15, .Lcolumn
    movi a2, 1
    retw.n
.Lreject:
    movi a2, 0
    retw.n
    .size bench_mpeg2_s3_kernel, .-bench_mpeg2_s3_kernel

    .section .dram1.simple_idct,"a",@progbits
    .balign 16
    .global bench_mpeg2_s3_weights
    .type bench_mpeg2_s3_weights,@object
bench_mpeg2_s3_weights:
    .short 16383, 16383, 16383, 16383, 16383, 16383, 16383, 16383
    .short 22725, 19266, 12873, 4520, -4520, -12873, -19266, -22725
    .short 21407, 8867, -8867, -21407, -21407, -8867, 8867, 21407
    .short 19266, -4520, -22725, -12873, 12873, 22725, 4520, -19266
    .short 16383, -16383, -16383, 16383, 16383, -16383, -16383, 16383
    .short 12873, -22725, 4520, 19266, -19266, -4520, 22725, -12873
    .short 8867, -21407, 21407, -8867, -8867, 21407, -21407, 8867
    .short 4520, -12873, 19266, -22725, 22725, -19266, 12873, -4520
    .short 16383, 22725, 21407, 19266, 16383, 12873, 8867, 4520
    .short 16383, 19266, 8867, -4520, -16383, -22725, -21407, -12873
    .short 16383, 12873, -8867, -22725, -16383, 4520, 21407, 19266
    .short 16383, 4520, -21407, -12873, 16383, 19266, -8867, -22725
    .short 16383, -4520, -21407, 12873, 16383, -19266, -8867, 22725
    .short 16383, -12873, -8867, 22725, -16383, -4520, 21407, -19266
    .short 16383, -19266, 8867, 4520, -16383, 22725, -21407, 12873
    .short 16383, -22725, 21407, -19266, 16383, -12873, 8867, -4520
    .fill 8, 2, 1024
    .fill 8, 2, 255
    .size bench_mpeg2_s3_weights, .-bench_mpeg2_s3_weights
