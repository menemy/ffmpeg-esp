/*
 * Eight-lane simple IDCT for ESP32-P4.
 * Copyright (c) 2026 Maksim Nagaev
 * Based on libavcodec/simple_idct_template.c, Copyright (c) 2001 Michael Niedermayer.
 *
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */
    .text
    .balign 4
    .global bench_mpeg2_simple_kernel
    .type bench_mpeg2_simple_kernel,@function
/* a0 dst, a1 stride, a2 block, a3 add, a4 aligned temporary, a5 tables */
bench_mpeg2_simple_kernel:
    mv t4, a2
    mv t5, a4
    addi t2, a2, 128
    li t6, 11
    addi a7, a5, 256
    .macro term input, lane
    esp.vld.128.ip q0, t3, 16
    esp.vsmulas.s16.qacc q0, \input, \lane
    .endm
.Lrow:
    lw t0, 0(t4)
    srli t0, t0, 16
    lw t1, 4(t4)
    or t0, t0, t1
    lw t1, 8(t4)
    or t0, t0, t1
    lw t1, 12(t4)
    or t0, t0, t1
    beqz t0, .Ldc
    esp.vld.128.ip q1, t4, 16
    mv t3, a7
    esp.ldqa.s16.128.ip t3, 0
    mv t3, a5
    .irp k,0,1,2,3,4,5,6,7
    term q1, \k
    .endr
    esp.srcmb.s16.qacc q2, t6, 1
    j .Lsave
.Ldc:
    lh t0, 0(t4)
    addi t4, t4, 16
    li t1, 2896
    add a6, t0, t1
    slli t1, t1, 1
    bgtu a6, t1, .Lreject
    slli t0, t0, 3
    sh t0, 128(a4)
    addi t3, a4, 128
    esp.vldbc.16.ip q2, t3, 0
.Lsave:
    esp.vst.128.ip q2, t5, 16
    bne t4, t2, .Lrow

    /* Saturation of any row result necessarily exceeds this energy bound. */
    esp.zero.qacc
    mv t4, a4
    .rept 8
    esp.vld.128.ip q0, t4, 16
    esp.vmulas.s16.qacc q0, q0
    .endr
    li t3, 29
    esp.srcmb.s16.qacc q2, t3, 1
    esp.vst.128.ip q2, t4, 0
    lw t3, 0(t4)
    lw t0, 4(t4)
    or t3, t3, t0
    lw t0, 8(t4)
    or t3, t3, t0
    lw t0, 12(t4)
    or t3, t3, t0
    bnez t3, .Lreject

    /* Commit the row pass, then add the column bias to its private copy. */
    mv t4, a4
    mv t5, a2
    .rept 8
    esp.vld.128.ip q0, t4, 16
    esp.vst.128.ip q0, t5, 16
    .endr
    esp.vld.128.ip q0, a4, 0
    li t3, 32
    esp.vsadds.s16 q0, q0, t3
    esp.vst.128.ip q0, a4, 0
    addi t5, a5, 128
    li t6, 20
    esp.zero.q q4
    addi t3, a7, 16
    esp.vld.128.ip q5, t3, 0
.Lcolumn:
    esp.zero.qacc
    esp.vld.128.ip q1, t5, 16
    mv t3, a4
    .irp k,0,1,2,3,4,5,6,7
    term q1, \k
    .endr
    esp.srcmb.s16.qacc q2, t6, 1
    beqz a3, .Lclip
    esp.vld.l.64.ip q0, a0, 0
    esp.vzip.8 q0, q4
    esp.vadd.s16 q2, q2, q0
    esp.zero.q q4
.Lclip:
    esp.vmax.s16 q2, q2, q4
    esp.vmin.s16 q2, q2, q5
    esp.vunzip.8 q2, q0
    esp.vst.l.64.xp q2, a0, a1
    bne t5, a7, .Lcolumn
    li a0, 1
    ret
.Lreject:
    li a0, 0
    ret
    .size bench_mpeg2_simple_kernel, .-bench_mpeg2_simple_kernel

    .section .dram1.simple_idct,"a",@progbits
    .balign 16
    .global bench_mpeg2_simple_weights
    .type bench_mpeg2_simple_weights,@object
bench_mpeg2_simple_weights:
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
    .size bench_mpeg2_simple_weights, .-bench_mpeg2_simple_weights
