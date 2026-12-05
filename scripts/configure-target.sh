#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
set -eu
source_dir=$1
target=$2
cc=$3
response=$4
threads=$5
pie=$6
component=$7
defines="-DFFMPEG_ESP_ONCE=1 -I$source_dir/esp-idf -I$component"
case "$target" in
    esp32s3)
        arch=generic
        prefix=xtensa-esp32s3-elf-
        export BENCH_FF_IDF_ATOMICS=1
        defines="$defines -DBENCH_FF_COMPACT_ZEROS=1 -DBENCH_FF_COMPACT_422_VLC=1"
        if [ "$pie" = ON ]; then
            defines="$defines -DBENCH_FF_S3_FULLPEL=1 -DS3_CODEC_BENCH -include $component/xtensa_pie/s3_recon.h"
        fi ;;
    esp32s31|esp32p4)
        arch=riscv32
        prefix=riscv32-esp-elf-
        if [ "$pie" = ON ]; then
            defines="$defines -DBENCH_FF_SIMD_HOOKS=1 -DBENCH_FF_MPEG2_CLEAR_PIE=1"
            if [ "$target" = esp32p4 ]; then
                defines="$defines -DBENCH_FF_VP9_PIE=1 -DBENCH_FF_MPEG2_PIE_IDCT=1
                    -DBENCH_FF_PIE_COPY_MB=1 -DBENCH_FF_NOOP_PREFETCH=1
                    -DBENCH_FF_PIE_FLAT_H=1 -DBENCH_FF_LUMA_SKIP_LANES=1
                    -DBENCH_FF_HEVC_SAO=1 -DBENCH_FF_HEVC_FILTERS=1
                    -DBENCH_FF_HEVC_ITX_TABLE=1 -DBENCH_FF_HEVC_ITX_MASK=15"
            else
                defines="$defines -DBENCH_FF_VP9_DIRECT=1 -DBENCH_FF_HEVC_ITX_TABLE=1
                    -DBENCH_FF_HEVC_ITX_MASK=14 -DBENCH_FF_HEVC_ITX_S31=1"
            fi
        fi ;;
    *) echo "Unsupported target: $target" >&2; exit 2 ;;
esac
if [ "${8:-0}" = 1 ]; then
    [ "$target" = esp32s31 ] && [ "$threads" = 2 ] && [ "$pie" = OFF ] || exit 2
    h264_flags=$(cat "$component/../../configs/s31-h264.cflags")
    defines="$defines -DFFMPEG_ESP_S31_PSRAM_TABLES=1 $h264_flags"
    # The preset uses the common CABAC return: BENCH_FF_CABAC_MPS_EXIT stays undefined.
fi
case "${9:-0}" in
    0) ;;
    1)
        [ "$target" = esp32s3 ] && [ "$threads" = 1 ] && [ "$pie" = ON ] || exit 2
        defines="$defines -DFFMPEG_ESP_S3_H264=1" ;;
    *) exit 2 ;;
esac
case "${10:-0}" in
    0) ;;
    1)
        [ "$target" = esp32p4 ] && [ "$pie" = ON ] || exit 2
        defines="$defines -DBENCH_FF_MPEG2_PIE_FULLPEL=1 -DBENCH_FF_MPEG2_VERTICAL_PUT=1 -DBENCH_FF_MPEG2_SLICE_SCAN=1" ;;
    *) exit 2 ;;
esac
optflags=${11:--O2}
case "$optflags" in -O2|-Os|-O3) ;; *) exit 2 ;; esac
defines="$defines -DFFMPEG_ESP_MAX_THREADS=$threads"
if [ "$threads" -gt 1 ]; then
    defines="$defines -DBENCH_FF_PIN_WORKERS=1"
fi
# Normalize the multi-line list before configure writes its make variables.
defines=$(printf '%s' "$defines" | tr '\n' ' ')
"$source_dir/configure" --disable-all --disable-autodetect --disable-programs --disable-doc \
    --disable-asm --disable-gpl --disable-nonfree --disable-version3 --disable-network \
    --disable-shared --enable-static --disable-debug --disable-runtime-cpudetect \
    --enable-avcodec --enable-avutil --enable-decoder=h264,hevc,vp9,vp8,mpeg1video,mpeg2video,mjpeg \
    --enable-cross-compile --target-os=none --arch="$arch" --cross-prefix="$prefix" --cc="$cc" \
    --malloc-prefix=bench_ff_ "--optflags=$optflags" --disable-w32threads --disable-os2threads --enable-pthreads \
    "--extra-cflags=@$response -ffunction-sections -fdata-sections $defines" \
    "--extra-ldflags=@$response -nostartfiles -Wl,-e,main"
for feature in GPL NONFREE VERSION3; do
    grep -qx "#define CONFIG_${feature} 0" config.h
done
for decoder in H264 HEVC VP9 VP8 MPEG1VIDEO MPEG2VIDEO MJPEG; do
    grep -qx "#define CONFIG_${decoder}_DECODER 1" config_components.h
done
grep -qx "#define HAVE_PTHREADS 1" config.h
