#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
out=${1:?provide an external build directory}
mkdir -p "$out"
out=$(CDPATH= cd -P -- "$out" && pwd -P)
case "$out/" in "$root/"*) echo "Choose an external output directory" >&2; exit 2;; esac
exec 9>"$out/.host.lock"
flock 9
export PYTHONDONTWRITEBYTECODE=1
# Publish matching input data and expected values as a pair.
tmp=$(mktemp -d "$out/fixtures.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
python3 "$root/tests/fixtures.py" "$tmp"
component="$root/components/ffmpeg"
include_key=$(printf '%s' "$component${CPATH:+:$CPATH}" | sha256sum | cut -d' ' -f1)
for mode in reference patched s3-h264 s31-h264; do
    if [ "$mode" = reference ]; then pristine=--pristine; else pristine=; fi
    src=$(python3 "$root/scripts/prepare.py" "$out/cache" $pristine)
    build="$out/host-$mode-${src##*/}"

    pthread=--disable-pthreads
    once_source=
    cflags=
    check=
    if [ "$mode" != reference ]; then check=-DCHECK_GOLDEN; fi
    if [ "$mode" = s3-h264 ]; then
        cflags="-DFFMPEG_ESP_S3_H264=1 -DBENCH_FF_COMPACT_ZEROS=1 -DBENCH_FF_COMPACT_422_VLC=1"
    fi
    if [ "$mode" = s31-h264 ]; then
        pthread=--enable-pthreads
        flags_key=$(sha256sum "$root/configs/s31-h264.cflags" | cut -d' ' -f1)
        build="$build-$flags_key"
        cflags=$(tr '\n' ' ' < "$root/configs/s31-h264.cflags")
        check="$check -DCHECK_S31_H264"
    fi
    if [ "$mode" != reference ]; then
        pthread=--enable-pthreads
        max_threads=1
        if [ "$mode" = s31-h264 ]; then max_threads=2; else check="$check -DCHECK_ONE_WORKER"; fi
        cflags="$cflags -DFFMPEG_ESP_ONCE=1 -DFFMPEG_ESP_MAX_THREADS=$max_threads"
        once_source="$root/components/ffmpeg/esp_once.c"
    fi
    if [ "$mode" != reference ]; then build="$build-$include_key"; fi
    if [ "$mode" = patched ]; then
        cflags="$cflags -DBENCH_FF_SIMD_HOOKS -DBENCH_FF_HEVC_ITX_TABLE -DBENCH_FF_HEVC_ITX_MASK=15 -DBENCH_FF_HEVC_FILTERS -DBENCH_FF_HEVC_SAO"
        cflags="$cflags -DBENCH_FF_PIE_COPY_MB=1 -DBENCH_FF_NOOP_PREFETCH=1 -DBENCH_FF_PIE_FLAT_H=1 -DBENCH_FF_LUMA_SKIP_LANES=1 -DBENCH_FF_MPEG2_SLICE_SCAN=1"
        check="$check -DCHECK_PIE_FALLBACK"
        cc -O2 -pthread -I"$root/components/ffmpeg" "$root/tests/check-once.c" "$once_source" -o "$tmp/check-once"
        "$tmp/check-once"
    fi
    mkdir -p "$build"
    (
        cd "$build"
        if [ "$mode" != reference ]; then export CPATH="$component:$src/esp-idf${CPATH:+:$CPATH}"; fi
        "$src/configure" --disable-all --disable-autodetect --disable-programs --disable-doc \
            --disable-gpl --disable-nonfree --disable-version3 --disable-network --disable-asm \
            "$pthread" "--extra-cflags=$cflags" --disable-w32threads --disable-os2threads --enable-avcodec --enable-avutil \
            --enable-decoder=h264,hevc,vp9,vp8,mpeg1video,mpeg2video,mjpeg
        make -j"${JOBS:-4}" libavcodec/libavcodec.a libavutil/libavutil.a
        set --
        if [ "$mode" = patched ]; then
            # Host stacks lie outside these synthetic P4 memory regions.
            rv="$src/esp-idf/riscv_pie"
            for file in init fullpel qpel chroma idct deblock weight hevc_sao hevc_filters hevc_itx; do
                cc -O2 -I"$src" -I"$build" -DCONFIG_IDF_TARGET_ESP32P4=1 \
                    -DSOC_DRAM_LOW=0x1000 -DSOC_DRAM_HIGH=0x2000 -DSOC_EXTRAM_LOW=0x4000 -DSOC_EXTRAM_HIGH=0x5000 \
                    -DBENCH_FF_PIE_P4_FAST -DBENCH_FF_PIE_QPEL -DBENCH_FF_PIE_CHROMA \
                    -DBENCH_FF_PIE_IDCT -DBENCH_FF_PIE_DEBLOCK -DBENCH_FF_PIE_WEIGHT \
                    -DBENCH_FF_PIE_FULLPEL=1 -DBENCH_FF_PIE_COPY_MB=1 \
                    -c "$rv/$file.c" -o "$tmp/$file.o"
                set -- "$@" "$tmp/$file.o"
            done
            set -- "$@" "$root/tests/rejected-stack.ld"
            cc -O2 -pthread -ffunction-sections -fdata-sections -I"$src/esp-idf" -I"$src" -I"$build" \
                "$root/tests/check-wide-ram.c" -Wl,--gc-sections -o "$tmp/check-wide-ram"
            "$tmp/check-wide-ram"
        fi
        if [ "$mode" != reference ]; then
            sh "$root/scripts/check-once-symbols.sh" nm libavcodec/libavcodec.a libavutil/libavutil.a
            cc -c "$once_source" -o esp_once.o
            once_source=esp_once.o
        fi
        cc $check -I"$src" -I"$build" -I"$tmp" "$root/tests/check.c" \
            "$@" libavcodec/libavcodec.a libavutil/libavutil.a $once_source -lm -pthread -o check
        ./check > "$tmp/$mode.log" || { cat "$tmp/$mode.log"; exit 1; }
    )
    if [ "$mode" = reference ]; then
        python3 "$root/tests/golden.py" "$tmp/reference.log" "$tmp/golden.h"
    fi
done
cat "$tmp/patched.log" "$tmp/s3-h264.log" "$tmp/s31-h264.log"
# Name by both inputs so concurrent runs cannot mix headers.
key=$(cat "$tmp/fixtures.h" "$tmp/golden.h" | sha256sum | cut -d' ' -f1)
name="fixtures-$key"
chmod 755 "$tmp"
if [ ! -d "$out/$name" ]; then mv -T "$tmp" "$out/$name"; fi
ln -s "$name" "$tmp-link"
mv -Tf "$tmp-link" "$out/fixtures"
