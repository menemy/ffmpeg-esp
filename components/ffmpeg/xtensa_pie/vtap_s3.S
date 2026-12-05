// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (c) 2026 Maksim Nagaev
// Eight adjacent columns. Keep the last five widened rows in q0..q5.
// a2 dst, a3 first tap row, a4 dst stride, a5 src stride, a6 height, a7 phase.
    .section .rodata
    .p2align 2
    .local s3_vtap_weights
    .type s3_vtap_weights,@object
s3_vtap_weights:
.Lweights:
    .short 16, 1, -5, 20, 255
    .size s3_vtap_weights,.-s3_vtap_weights
    .text
    .p2align 2
    .global s3_vtap8
    .type s3_vtap8,@function

    .macro tap_load qr
    ee.vld.l.64.xp \qr,a3,a5
    ee.zero.q q7
    ee.vzip.8 \qr,q7
    .endm

    .macro tap_row r0,r1,r2,r3,r4,r5,half=0,check=1
    tap_load \r5
    mov a10,a8
    ee.vadds.s16 q6,\r0,\r5
    ee.vldbc.16.ip q7,a10,2
    ee.vadds.s16 q6,q6,q7       // outer sum + rounding bias
    ee.vldbc.16.ip q7,a10,2
    ee.zero.qacc
    ee.vmulas.s16.qacc q6,q7
    ee.vadds.s16 q6,\r1,\r4
    ee.vldbc.16.ip q7,a10,2
    ee.vmulas.s16.qacc q6,q7
    ee.vadds.s16 q6,\r2,\r3
    ee.vldbc.16.ip q7,a10,2
    ee.vmulas.s16.qacc q6,q7
    ee.srcmb.s16.qacc q6,a9,0   // (sum + 16) >> 5
    ee.zero.q q7
    ee.vmax.s16 q6,q6,q7
    ee.vldbc.16.ip q7,a10,0
    ee.vmin.s16 q6,q6,q7
    .if !\half
    beqi a7,2,.Lstore\@
    beqi a7,3,.Llower\@
    ee.vadds.s16 q6,q6,\r2
    j .Lround\@
.Llower\@:
    ee.vadds.s16 q6,q6,\r3
.Lround\@:
    ee.vldbc.16.ip q7,a11,0
    ee.vadds.s16 q6,q6,q7
    ssai 1
    ee.vsr.32 q6,q6              // packing keeps only bits 0..7 of each halfword
    .endif
.Lstore\@:
    ee.vunzip.8 q6,q7
    ee.vst.l.64.xp q6,a2,a4
    addi a6,a6,-1
    .if \half
    beqz a6,.Lhalf_done
    .else
    beqz a6,.Ldone
    .endif
    .endm

s3_vtap8:
    entry a1,32
    movi a8,.Lweights
    movi a9,5
    addi a11,a8,2
    tap_load q0
    tap_load q1
    tap_load q2
    tap_load q3
    tap_load q4
.Lsix:
    tap_row q0,q1,q2,q3,q4,q5,0,0
    tap_row q1,q2,q3,q4,q5,q0
    tap_row q2,q3,q4,q5,q0,q1,0,0
    tap_row q3,q4,q5,q0,q1,q2
    tap_row q4,q5,q0,q1,q2,q3,0,0
    tap_row q5,q0,q1,q2,q3,q4
    j .Lsix
.Ldone:
    retw.n
    .size s3_vtap8,.-s3_vtap8
