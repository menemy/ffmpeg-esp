/* SPDX-License-Identifier: MIT
 * Copyright (c) 2026 Maksim Nagaev
 */
/*
 * ESP32-P4 PIE kernel for the DC-only inverse transforms: every pixel of a
 * size x size block gets the same signed amount added, saturated to 0..255.
 *
 * ff_pie_dcadd(dest a0, stride a1, amount a2 (0..255), size a3 (8, 16 or 32), negative a4)
 * Rows are accessed as aligned 8-byte (size 8) or 16-byte units. A subtraction runs as
 * ~(~x + amount) so only the saturating unsigned add is needed.
 */
    .text
    .align 2
    .global ff_pie_dcadd
    .type ff_pie_dcadd, @function
ff_pie_dcadd:
    li t5, 8
    beq a3, t5, 6f
    srli t6, a3, 4
    mv t5, a3
1:
    mv t4, a0
    mv t3, t6
2:
    esp.vld.128.ip q0, t4, 0
    bnez a4, 3f
    esp.vsadds.u8 q0, q0, a2
    j 4f
3:
    esp.notq q0, q0
    esp.vsadds.u8 q0, q0, a2
    esp.notq q0, q0
4:
    esp.vst.128.ip q0, t4, 16
    addi t3, t3, -1
    bnez t3, 2b
    add a0, a0, a1
    addi t5, t5, -1
    bnez t5, 1b
    ret
6:
    mv t5, a3
7:
    mv t4, a0
    esp.vld.l.64.ip q0, t4, 0
    bnez a4, 8f
    esp.vsadds.u8 q0, q0, a2
    j 9f
8:
    esp.notq q0, q0
    esp.vsadds.u8 q0, q0, a2
    esp.notq q0, q0
9:
    esp.vst.l.64.ip q0, a0, 0
    add a0, a0, a1
    addi t5, t5, -1
    bnez t5, 7b
    ret
    .size ff_pie_dcadd, .-ff_pie_dcadd
