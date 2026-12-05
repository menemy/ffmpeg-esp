/* SPDX-License-Identifier: MIT
 * Copyright (c) 2026 Maksim Nagaev
 */
/*
 * ESP32-P4 PIE kernels for FFmpeg's 8-bit VP9 motion compensation.
 *
 * Pixels are processed as signed bytes (p ^ 0x80 = p - 128). Every subpixel
 * kernel sums to 128, so sum(tap * (p - 128)) = sum(tap * p) - 16384 and
 * ((sum(tap * (p - 128)) + 64) >> 7), saturated to int8 and xor 0x80, equals
 * clip_pixel(ROUND_POWER_OF_TWO(sum(tap * p), 7)). The VP9 adapter supplies taps
 * in [-128, 127] that sum to 128 and a 16-byte aligned kernel.
 *
 * PIE address operands live in a0-a5 and t3-t6. Loads read whole aligned
 * 16-byte chunks: up to 15 bytes before and up to 31 bytes after the bytes
 * the C code reads. Stores touch exactly the output pixels.
 *
 * Filter arguments:
 *   a0 src  a1 src_stride  a2 dst  a3 dst_stride  a4 kernel  a5 w  a6 h  a7 avg
 * dst and dst_stride are multiples of min(w, 16) (4 when w == 4), h > 0, and
 * ff_pie_hfilter takes w in {4, 8, 16, 32, 64}, ff_pie_vfilter16 w in {16, 32, 64}.
 */
#define HTAPS \
    esp.vsmulas.s8.qacc q0, q7, 0 ; esp.srci.2q q1, q0, 0 ; \
    esp.vsmulas.s8.qacc q0, q7, 1 ; esp.srci.2q q1, q0, 0 ; \
    esp.vsmulas.s8.qacc q0, q7, 2 ; esp.srci.2q q1, q0, 0 ; \
    esp.vsmulas.s8.qacc q0, q7, 3 ; esp.srci.2q q1, q0, 0 ; \
    esp.vsmulas.s8.qacc q0, q7, 4 ; esp.srci.2q q1, q0, 0 ; \
    esp.vsmulas.s8.qacc q0, q7, 5 ; esp.srci.2q q1, q0, 0 ; \
    esp.vsmulas.s8.qacc q0, q7, 6 ; esp.srci.2q q1, q0, 0 ; \
    esp.vsmulas.s8.qacc q0, q7, 7

/* t4 = first source byte (pixel - 3); q2 = 16 filtered pixels, t4 advances 16. */
#define HCORE \
    esp.ld.128.usar.ip q0, t4, 16 ; \
    esp.ld.128.usar.ip q1, t4, 16 ; \
    esp.ld.128.usar.ip q2, t4, 0 ; \
    esp.src.q q0, q0, q1 ; \
    esp.src.q q1, q1, q2 ; \
    addi t4, t4, -16 ; \
    esp.xorq q0, q0, q6 ; \
    esp.xorq q1, q1, q6 ; \
    esp.ldqa.s8.128.ip a4, 0 ; \
    HTAPS ; \
    esp.srcmb.s8.qacc q2, t6, 1 ; \
    esp.xorq q2, q2, q6

/* R in q2, D in q3: q2 = (R + D + 1) >> 1 per byte. A and B are scratch. */
#define AVGT(A, B) \
    esp.orq A, q2, q3 ; \
    esp.xorq B, q2, q3 ; \
    esp.vsr.u32 B, B ; \
    esp.andq B, B, q4 ; \
    esp.vsub.u8 q2, A, B
#define AVG AVGT(q0, q1)

/* q7: taps as int8 (bytes 0-7), q6: 0x80 bytes, q4: 0x7f bytes, a4: bias vector, t6: 7, SAR: 1. */
#define SETUP \
    esp.vld.128.ip q7, a4, 0 ; \
    esp.vunzip.8 q7, q5 ; \
    la t5, pie_c80 ; \
    esp.vldbc.8.ip q6, t5, 0 ; \
    la t5, pie_c7f ; \
    esp.vldbc.8.ip q4, t5, 0 ; \
    la a4, pie_c40 ; \
    li t6, 7 ; \
    li t5, 1 ; \
    esp.movx.w.sar t5

    .text
    .align 2
    .global ff_pie_hfilter
    .type ff_pie_hfilter, @function
ff_pie_hfilter:
    SETUP
    li t1, 4
    beq a5, t1, .Lh4
.Lh_row:
    addi t4, a0, -3
    mv t3, a2
    mv t0, a5
.Lh_strip:
    HCORE
    li t1, 16
    blt t0, t1, .Lh_tail8
    beqz a7, .Lh_store16
    esp.vld.128.ip q3, t3, 0
    AVG
.Lh_store16:
    esp.vst.128.ip q2, t3, 16
    addi t0, t0, -16
    bgtz t0, .Lh_strip
    j .Lh_next
.Lh_tail8:
    beqz a7, .Lh_store8
    esp.vld.l.64.ip q3, t3, 0
    AVG
.Lh_store8:
    esp.vst.l.64.ip q2, t3, 8
.Lh_next:
    add a0, a0, a1
    add a2, a2, a3
    addi a6, a6, -1
    bnez a6, .Lh_row
    ret

.Lh4:
    addi t4, a0, -3
    HCORE
    beqz a7, .Lh4_store
    lw t5, 0(a2)
    esp.movi.32.q q3, t5, 0
    AVG
.Lh4_store:
    esp.movi.32.a q2, t5, 0
    sw t5, 0(a2)
    add a0, a0, a1
    add a2, a2, a3
    addi a6, a6, -1
    bnez a6, .Lh4
    ret
    .size ff_pie_hfilter, .-ff_pie_hfilter

/* t4 = first tap row; ends 8 rows further down. t5 = stride - 16, t0 = 7 * stride. */
#define VTAP_UN(k) \
    esp.ld.128.usar.ip q0, t4, 16 ; \
    esp.ld.128.usar.xp q1, t4, t5 ; \
    esp.src.q q0, q0, q1 ; \
    esp.xorq q0, q0, q6 ; \
    esp.vsmulas.s8.qacc q0, q7, k

#define VTAP_AL(k) \
    esp.vld.128.xp q0, t4, a1 ; \
    esp.xorq q0, q0, q6 ; \
    esp.vsmulas.s8.qacc q0, q7, k

#define VROW(TAP) \
    esp.ldqa.s8.128.ip a4, 0 ; \
    TAP(0) ; TAP(1) ; TAP(2) ; TAP(3) ; TAP(4) ; TAP(5) ; TAP(6) ; TAP(7) ; \
    sub t4, t4, t0 ; \
    esp.srcmb.s8.qacc q2, t6, 1 ; \
    esp.xorq q2, q2, q6

/* a0 -= 3 * stride, t0 = 7 * stride, t5 = stride - 16. */
#define VPREP \
    slli t0, a1, 1 ; \
    add t0, t0, a1 ; \
    sub a0, a0, t0 ; \
    slli t0, a1, 3 ; \
    sub t0, t0, a1 ; \
    addi t5, a1, -16

/* Adjacent put rows share seven input rows. Keep rows 1..3 in q3..q5
 * across the first output store. a7 saves the address of row 4. After
 * the second output, t4 is at row 9; subtracting seven strides advances
 * the input origin by two. q4 is available only on the put path. */
#define VKEEP_AL(k, Q) \
    esp.vld.128.xp Q, t4, a1 ; \
    esp.xorq Q, Q, q6 ; \
    esp.vsmulas.s8.qacc Q, q7, k
#define VKEEP_UN(k, Q) \
    esp.ld.128.usar.ip q0, t4, 16 ; \
    esp.ld.128.usar.xp q1, t4, t5 ; \
    esp.src.q Q, q0, q1 ; \
    esp.xorq Q, Q, q6 ; \
    esp.vsmulas.s8.qacc Q, q7, k
#define VOUT(STORE) \
    esp.srcmb.s8.qacc q2, t6, 1 ; \
    esp.xorq q2, q2, q6 ; \
    STORE()
#define VPAIR(TAP, KEEP, STORE) \
    esp.ldqa.s8.128.ip a4, 0 ; \
    TAP(0) ; \
    KEEP(1, q3) ; \
    KEEP(2, q4) ; \
    KEEP(3, q5) ; \
    mv a7, t4 ; \
    TAP(4) ; \
    TAP(5) ; \
    TAP(6) ; \
    TAP(7) ; \
    VOUT(STORE) ; \
    esp.ldqa.s8.128.ip a4, 0 ; \
    esp.vsmulas.s8.qacc q3, q7, 0 ; \
    esp.vsmulas.s8.qacc q4, q7, 1 ; \
    esp.vsmulas.s8.qacc q5, q7, 2 ; \
    mv t4, a7 ; \
    TAP(3) ; \
    TAP(4) ; \
    TAP(5) ; \
    TAP(6) ; \
    TAP(7) ; \
    VOUT(STORE) ; \
    sub t4, t4, t0
#define VSTORE4() \
    esp.movi.32.a q2, a5, 0 ; \
    sw a5, 0(t3) ; \
    add t3, t3, a3
#define VSTORE8() esp.vst.l.64.xp q2, t3, a3
#define VSTORE16() esp.vst.128.xp q2, t3, a3
#define VPAIR_STRIP(TAP, KEEP, STORE) \
    mv t4, a0 ; \
    mv t3, a2 ; \
    mv t1, a6 ; \
    6: VPAIR(TAP, KEEP, STORE) ; \
    addi t1, t1, -2 ; \
    bnez t1, 6b

/* Narrow blocks have one strip. Wider blocks repeat at 16-byte offsets. */
#define VPAIR_NEXT_NARROW()
#define VPAIR_NEXT_WIDE() \
    addi a0, a0, 16 ; \
    addi a2, a2, 16 ; \
    addi a5, a5, -16 ; \
    bgtz a5, 7b

#ifdef BENCH_FF_VP9_VPAIR_ALIGNED
#define VPAIR_ALIGNED(STORE, NEXT) \
    bnez t1, 8f ; \
    7: VPAIR_STRIP(VTAP_AL, VKEEP_AL, STORE) ; \
    NEXT() ; \
    ret ; \
    8:
#else
#define VPAIR_ALIGNED(STORE, NEXT)
#endif
#ifdef BENCH_FF_VP9_VPAIR_UNALIGNED
#define VPAIR_UNALIGNED(STORE, NEXT) \
    beqz t1, 9f ; \
    7: VPAIR_STRIP(VTAP_UN, VKEEP_UN, STORE) ; \
    NEXT() ; \
    ret
#else
#define VPAIR_UNALIGNED(STORE, NEXT)
#endif
#if defined(BENCH_FF_VP9_VPAIR_ALIGNED) || defined(BENCH_FF_VP9_VPAIR_UNALIGNED)
#define VPAIR_TRY(STORE, NEXT) \
    andi t1, a6, 1 ; \
    or t1, t1, a7 ; \
    bnez t1, 9f ; \
    or t1, a0, a1 ; \
    andi t1, t1, 15 ; \
    VPAIR_ALIGNED(STORE, NEXT) ; \
    VPAIR_UNALIGNED(STORE, NEXT) ; \
    9:
#else
#define VPAIR_TRY(STORE, NEXT)
#endif

    .align 2
    .global ff_pie_vfilter16
    .type ff_pie_vfilter16, @function
ff_pie_vfilter16:
    SETUP
    VPREP
    VPAIR_TRY(VSTORE16, VPAIR_NEXT_WIDE)
    or t1, a0, a1
    andi t1, t1, 15
    mv t2, a5                  /* columns left */
    mv a5, t1                  /* nonzero: tap rows are not 16-byte aligned */
1:
    mv t4, a0
    mv t3, a2
    mv t1, a6
2:
    bnez a5, 3f
    VROW(VTAP_AL)
    j 4f
3:
    VROW(VTAP_UN)
4:
    beqz a7, 5f
    esp.vld.128.ip q3, t3, 0
    AVG
5:
    esp.vst.128.xp q2, t3, a3
    addi t1, t1, -1
    bnez t1, 2b
    addi a0, a0, 16
    addi a2, a2, 16
    addi t2, t2, -16
    bgtz t2, 1b
    ret
    .size ff_pie_vfilter16, .-ff_pie_vfilter16

    .align 2
    .global ff_pie_vfilter8
    .type ff_pie_vfilter8, @function
ff_pie_vfilter8:
    SETUP
    VPREP
    VPAIR_TRY(VSTORE8, VPAIR_NEXT_NARROW)
    or t2, a0, a1
    andi t2, t2, 15
    mv t4, a0
    mv t3, a2
1:
    bnez t2, 3f
    VROW(VTAP_AL)
    j 4f
3:
    VROW(VTAP_UN)
4:
    beqz a7, 5f
    esp.vld.l.64.ip q3, t3, 0
    AVG
5:
    esp.vst.l.64.xp q2, t3, a3
    addi a6, a6, -1
    bnez a6, 1b
    ret
    .size ff_pie_vfilter8, .-ff_pie_vfilter8

    .align 2
    .global ff_pie_vfilter4
    .type ff_pie_vfilter4, @function
ff_pie_vfilter4:
    SETUP
    VPREP
    VPAIR_TRY(VSTORE4, VPAIR_NEXT_NARROW)
    or t2, a0, a1
    andi t2, t2, 15
    mv t4, a0
1:
    bnez t2, 3f
    VROW(VTAP_AL)
    j 4f
3:
    VROW(VTAP_UN)
4:
    beqz a7, 5f
    lw a5, 0(a2)
    esp.movi.32.q q3, a5, 0
    AVG
5:
    esp.movi.32.a q2, a5, 0
    sw a5, 0(a2)
    add a2, a2, a3
    addi a6, a6, -1
    bnez a6, 1b
    ret
    .size ff_pie_vfilter4, .-ff_pie_vfilter4

/*
 * Plain copy and average of u8 rows: a0 src, a1 src_stride, a2 dst,
 * a3 dst_stride, a4 w (4, 8, 16, 32 or 64), a5 h (> 0). dst and dst_stride are
 * multiples of min(w, 16).
 */
    .align 2
    .global ff_pie_copy
    .type ff_pie_copy, @function
ff_pie_copy:
    li t1, 4
    beq a4, t1, 7f
    li t1, 8
    beq a4, t1, 6f
#ifdef BENCH_FF_VP9_ALIGNED_COPY
    li t1, 16
    bne a4, t1, 1f
    or t1, a0, a1
    andi t1, t1, 15
    beqz t1, .Lcopy16_aligned
#endif
1:
    mv t4, a0
    mv t3, a2
    mv t0, a4
    esp.ld.128.usar.ip q0, t4, 16
2:
    esp.ld.128.usar.ip q1, t4, 16
    esp.src.q.qup q2, q0, q1
    esp.vst.128.ip q2, t3, 16
    addi t0, t0, -16
    bgtz t0, 2b
    add a0, a0, a1
    add a2, a2, a3
    addi a5, a5, -1
    bnez a5, 1b
    ret
6:
#ifdef BENCH_FF_VP9_ALIGNED_COPY
    or t1, a0, a1
    andi t1, t1, 7
    beqz t1, .Lcopy8_aligned
#endif
.Lcopy8_unaligned:
    mv t4, a0
    esp.ld.128.usar.ip q0, t4, 16
    esp.ld.128.usar.ip q1, t4, 0
    esp.src.q q2, q0, q1
    mv t3, a2
    esp.vst.l.64.ip q2, t3, 0
    add a0, a0, a1
    add a2, a2, a3
    addi a5, a5, -1
    bnez a5, .Lcopy8_unaligned
    ret
7:
    mv t4, a0
    esp.ld.128.usar.ip q0, t4, 16
    esp.ld.128.usar.ip q1, t4, 0
    esp.src.q q2, q0, q1
    esp.movi.32.a q2, t5, 0
    sw t5, 0(a2)
    add a0, a0, a1
    add a2, a2, a3
    addi a5, a5, -1
    bnez a5, 7b
    ret
#ifdef BENCH_FF_VP9_ALIGNED_COPY
    /* Both source and destination meet the row alignment. */
.Lcopy8_aligned:
    esp.vld.l.64.xp q2, a0, a1
    esp.vst.l.64.xp q2, a2, a3
    addi a5, a5, -1
    bnez a5, .Lcopy8_aligned
    ret
.Lcopy16_aligned:
    esp.vld.128.xp q2, a0, a1
    esp.vst.128.xp q2, a2, a3
    addi a5, a5, -1
    bnez a5, .Lcopy16_aligned
    ret
#endif
    .size ff_pie_copy, .-ff_pie_copy

    .align 2
    .global ff_pie_avg
    .type ff_pie_avg, @function
ff_pie_avg:
    la t5, pie_c7f
    esp.vldbc.8.ip q4, t5, 0
    li t5, 1
    esp.movx.w.sar t5
    li t1, 4
    beq a4, t1, 7f
    li t1, 8
    beq a4, t1, 6f
#ifdef BENCH_FF_VP9_ALIGNED_AVG
    li t1, 16
    bne a4, t1, 1f
    or t1, a0, a1
    andi t1, t1, 15
    beqz t1, .Lavg16_aligned
#endif
1:
    mv t4, a0
    mv t3, a2
    mv t0, a4
    esp.ld.128.usar.ip q0, t4, 16
2:
    esp.ld.128.usar.ip q1, t4, 16
    esp.src.q.qup q2, q0, q1
    esp.vld.128.ip q3, t3, 0
    AVGT(q5, q6)
    esp.vst.128.ip q2, t3, 16
    addi t0, t0, -16
    bgtz t0, 2b
    add a0, a0, a1
    add a2, a2, a3
    addi a5, a5, -1
    bnez a5, 1b
    ret
6:
#ifdef BENCH_FF_VP9_ALIGNED_AVG
    or t1, a0, a1
    andi t1, t1, 7
    beqz t1, .Lavg8_aligned
#endif
.Lavg8_unaligned:
    mv t4, a0
    esp.ld.128.usar.ip q0, t4, 16
    esp.ld.128.usar.ip q1, t4, 0
    esp.src.q q2, q0, q1
    mv t3, a2
    esp.vld.l.64.ip q3, t3, 0
    AVGT(q5, q6)
    mv t3, a2
    esp.vst.l.64.ip q2, t3, 0
    add a0, a0, a1
    add a2, a2, a3
    addi a5, a5, -1
    bnez a5, .Lavg8_unaligned
    ret
7:
    mv t4, a0
    esp.ld.128.usar.ip q0, t4, 16
    esp.ld.128.usar.ip q1, t4, 0
    esp.src.q q2, q0, q1
    lw t5, 0(a2)
    esp.movi.32.q q3, t5, 0
    AVG
    esp.movi.32.a q2, t5, 0
    sw t5, 0(a2)
    add a0, a0, a1
    add a2, a2, a3
    addi a5, a5, -1
    bnez a5, 7b
    ret
#ifdef BENCH_FF_VP9_ALIGNED_AVG
    /* Both source and destination meet the row alignment. */
.Lavg8_aligned:
    esp.vld.l.64.xp q2, a0, a1
    esp.vld.l.64.ip q3, a2, 0
    AVGT(q5, q6)
    esp.vst.l.64.xp q2, a2, a3
    addi a5, a5, -1
    bnez a5, .Lavg8_aligned
    ret
.Lavg16_aligned:
    esp.vld.128.xp q2, a0, a1
    esp.vld.128.ip q3, a2, 0
    AVGT(q5, q6)
    esp.vst.128.xp q2, a2, a3
    addi a5, a5, -1
    bnez a5, .Lavg16_aligned
    ret
#endif
    .size ff_pie_avg, .-ff_pie_avg

    .data
    .balign 16
pie_c80:
    .fill 16, 1, 0x80
pie_c7f:
    .fill 16, 1, 0x7f
pie_c40:
    .fill 16, 1, 0x40
