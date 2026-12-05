#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Maksim Nagaev
"""Keep the four S31 H.264 instruction-RAM selectors in the measured order.

ESP-IDF generates sections.ld from components/ffmpeg/s31-h264.lf and chooses
the order of the selectors itself. The measured preset places the residual
reader first, then the other CABAC routines, then the two qpel routines used
most, then the horizontal qpel filter.

    pin-iram-order.py prepare BUILD_DIR   after the first build; then build again
    pin-iram-order.py verify BUILD_DIR    after the second build, checks the map
"""
from pathlib import Path
import re
import sys

SELECTORS = (
    ('h264_cabac', ('decode_cabac_residual_nondc_internal',)),
    ('h264_cabac', ('decode_cabac_mb_mvd', 'ff_h264_decode_mb_cabac', 'get_cabac_noinline',
                    'p4_get_cabac', 'p4_linear_significance')),
    ('h264qpel', ('put_h264_qpel16_mc00_8_c', 'put_h264_qpel8_v_lowpass_8')),
    ('h264qpel', ('put_h264_qpel8_h_lowpass_8',)),
)
PATTERN = re.compile(r'^\s*\*libavcodec\.a:(h264_cabac|h264qpel)\.\*\s*\(([^()]*)\)\s*$')


def selector_indices(lines):
    positions = {}
    for index, line in enumerate(lines):
        match = PATTERN.fullmatch(line)
        if match:
            key = (match[1], tuple(sorted(match[2].split())))
            if key in positions:
                raise ValueError(f'Duplicate decoder selector at line {index + 1}')
            positions[key] = index
    return [positions[(obj, tuple('.text.' + name for name in names))] for obj, names in SELECTORS]


def prepare(build):
    scripts = [p for p in build.rglob('sections.ld') if 'h264_cabac.*' in p.read_text()]
    if len(scripts) != 1:
        raise ValueError(f'Expected one generated decoder linker script, found {scripts}')
    script, = scripts
    lines = script.read_text().splitlines(keepends=True)
    order = selector_indices(lines)
    if any(lines[i].strip() for i in range(min(order), max(order) + 1) if i not in order):
        raise ValueError('Decoder IRAM selectors are separated by another linker directive')
    if order != sorted(order):
        ordered = [lines[i] for i in order]
        for i, line in zip(sorted(order), ordered):
            lines[i] = line
        script.write_text(''.join(lines))


def verify(build):
    maps = list(build.glob('*.map'))
    if len(maps) != 1:
        raise ValueError(f'Expected one link map in {build}, found {maps}')
    link_map = maps[0].read_text().split('Linker script and memory map\n', 1)[1]
    iram = re.search(r'^\.iram0\.text\s.*?(?=^\.|\Z)', link_map, re.M | re.S)
    if iram is None:
        raise ValueError('Missing linked instruction RAM')
    order = selector_indices(iram[0].splitlines())
    if order != sorted(order):
        raise ValueError('The linked order of the decoder IRAM sections differs from the preset')


if __name__ == '__main__':
    mode, directory = sys.argv[1:]
    {'prepare': prepare, 'verify': verify}[mode](Path(directory))
