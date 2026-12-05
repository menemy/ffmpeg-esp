#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Encode short test patterns, then emit complete compressed access units as C data."""
import argparse
import json
import struct
import subprocess
import tempfile
from pathlib import Path

FRAMES = 8
# Each raw stream carries its own sequence headers. IVF has a separate packet header.
FORMATS = [
    ("h264", "h264", "libx264", ["-x264-params", "threads=1:bframes=2:keyint=8"]),
    ("h264_cavlc", "h264", "libx264", ["-profile:v", "baseline", "-x264-params", "threads=1:cabac=0:bframes=0:keyint=8"]),
    ("hevc", "hevc", "libx265", ["-x265-params", "pools=none:frame-threads=1:keyint=8:bframes=2:log-level=error"]),
    ("vp9", "ivf", "libvpx-vp9", ["-lag-in-frames", "0"]),
    ("vp8", "ivf", "libvpx", []),
    ("mpeg1video", "mpeg1video", "mpeg1video", ["-bf", "2"]),
    ("mpeg2video", "mpeg2video", "mpeg2video", ["-bf", "2"]),
    ("mjpeg", "mjpeg", "mjpeg", ["-pix_fmt", "yuvj420p"]),
]


def packets(path, fmt):
    data = path.read_bytes()
    if fmt == "ivf":
        if data[:4] != b"DKIF":
            raise ValueError("missing IVF signature")
        pos = struct.unpack_from("<H", data, 6)[0]
        while pos < len(data):
            size = struct.unpack_from("<I", data, pos)[0]
            pos += 12
            if not size or pos + size > len(data):
                raise ValueError("incomplete IVF packet")
            yield data[pos:pos + size]
            pos += size
        return
    demux = "mpegvideo" if fmt in ("mpeg1video", "mpeg2video") else fmt
    info = subprocess.check_output(["ffprobe", "-v", "error", "-f", demux, "-show_packets",
                                    "-show_entries", "packet=pos,size", "-of", "json", path])
    end = 0
    for packet in json.loads(info)["packets"]:
        pos, size = int(packet["pos"]), int(packet["size"])
        if pos != end or size <= 0 or pos + size > len(data):
            raise ValueError(f"invalid {fmt} packet boundaries")
        end = pos + size
        yield data[pos:end]
    if end != len(data):
        raise ValueError(f"trailing {fmt} packet bytes")


def generate(directory):
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory) as temp:
        scratch = Path(temp)
        header = scratch / "fixtures.h"
        with header.open("w") as out:
            print("#define FFMPEG_ESP_FIXTURE_FORMAT 2", file=out)
            print(f"#define FIXTURE_FRAMES {FRAMES}", file=out)
            for codec, fmt, encoder, options in FORMATS:
                path = scratch / codec
                subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
                                "testsrc2=size=96x64:rate=25", "-frames:v", str(FRAMES),
                                "-an", "-c:v", encoder, "-threads", "1", *options, "-f", fmt, path],
                               check=True)
                units = list(packets(path, fmt))
                sizes = ", ".join(str(len(p)) for p in units)
                print(f"static const int {codec}_sizes[] = {{ {sizes} }};", file=out)
                print(f"static const unsigned char {codec}_bytes[] = {{", file=out)
                data = b"".join(units)
                for i in range(0, len(data), 16):
                    print("    " + ", ".join(f"0x{x:02x}" for x in data[i:i + 16]) + ",", file=out)
                print("};", file=out)
            print("static const struct Fixture fixtures[] = {", file=out)
            for codec, *_ in FORMATS:
                decoder = "h264" if codec == "h264_cavlc" else codec
                print(f'    {{"{codec}", "{decoder}", {codec}_bytes, {codec}_sizes, '
                      f'sizeof({codec}_sizes)/sizeof(int)}},', file=out)
            print("};", file=out)
        header.replace(directory / header.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    generate(parser.parse_args().directory)
