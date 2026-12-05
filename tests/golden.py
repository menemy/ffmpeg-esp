#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
import re
import sys
from pathlib import Path
from fixtures import FORMATS, FRAMES

lines = Path(sys.argv[1]).read_text().splitlines()
if not lines or lines[-1] != "FFMPEG-ESP CRC PASS":
    raise SystemExit("reference decoder did not finish")
records = [line for line in lines if line.startswith("CRC ")]
if len(records) != len(FORMATS) * FRAMES:
    raise SystemExit("incorrect reference frame count")
rows = []
for index, (codec, *_) in enumerate(FORMATS):
    row = []
    for frame in range(FRAMES):
        match = re.fullmatch(rf"CRC {codec} {frame} ([0-9a-f]{{8}})", records[index * FRAMES + frame])
        if not match:
            raise SystemExit(f"missing or invalid reference CRC for {codec} frame {frame}")
        row.append("0x" + match[1] + "u")
    rows.append("    {" + ", ".join(row) + "},")
Path(sys.argv[2]).write_text("static const uint32_t golden[][FIXTURE_FRAMES] = {\n" +
                             "\n".join(rows) + "\n};\n")
