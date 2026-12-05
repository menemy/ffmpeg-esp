#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
target=${1:?usage: build.sh esp32s3|esp32s31|esp32p4 /external/output [build|flash|monitor]}
out=${2:?supply the directory used for the host checks}
action=${3:-build}
case "$target" in esp32s3|esp32s31|esp32p4) ;; *) exit 2;; esac
case "$action" in build|flash|monitor) ;; *) exit 2;; esac
profile=$target
case "${FFMPEG_ESP_PROFILE:-default}:$target" in
    default:*) ;;
    s3-h264:esp32s3) profile=esp32s3-h264 ;;
    s31-h264:esp32s31) profile=esp32s31-h264 ;;
    *) echo "Unsupported profile for $target" >&2; exit 2 ;;
esac
out=$(cd "$out" && pwd -P)
case "$out/" in "$root/"*) echo "Choose an external output directory" >&2; exit 2;; esac
if [[ ! -s "$out/fixtures/golden.h" || ! -s "$out/fixtures/fixtures.h" ]] || ! grep -qx '#define FFMPEG_ESP_FIXTURE_FORMAT 2' "$out/fixtures/fixtures.h"; then
    echo 'Generate current-format fixture headers with tests/host.sh or scripts/host-docker.sh.' >&2
    exit 1
fi
# Resolve the immutable header pair before creating this build tree.
fixtures=$(cd "$out/fixtures" && pwd -P)
[[ "$(dirname "$fixtures")" == "$out" ]] || exit 2
mounts=(-v "$root:/recipe:ro" -v "$out:/work")
build_dir="/work/$profile/build"
idf=(idf.py --preview -C /recipe/tests/idf -B "$build_dir"
    -D "FFMPEG_ESP_FIXTURES=/work/${fixtures##*/}" -D "IDF_TARGET=$target" -D "SDKCONFIG=/work/$profile/sdkconfig"
    -D "SDKCONFIG_DEFAULTS=/recipe/configs/common.defaults;/recipe/configs/$profile.defaults")
if [[ "$action" != build ]]; then
    port=${PORT:?set PORT to the board serial device}
    mounts+=(--device "$port:/dev/ffmpeg-esp")
    idf+=(-p /dev/ffmpeg-esp)
    if [[ "$action" == monitor ]]; then mounts+=(-it); fi
fi
command=("${idf[@]}" "$action")
if [[ "$profile" == esp32s31-h264 ]]; then
    command=(bash -ec '
        build_dir=$1
        action=$2
        shift 2
        "$@" build
        /recipe/scripts/pin-iram-order.py prepare "$build_dir"
        "$@" build
        /recipe/scripts/pin-iram-order.py verify "$build_dir"
        if [[ "$action" != build ]]; then "$@" "$action"; fi
    ' bash "$build_dir" "$action" "${idf[@]}")
fi
docker run --rm "${mounts[@]}" -e IDF_COMPONENT_MANAGER=0 \
    -e FFMPEG_ESP_CACHE="/work/$profile/cache" \
    espressif/idf:v6.1.1@sha256:2b4f966c37eaedc19542b0637a5f850b2eff9478d8e858192aa0073d92c2dc91 "${command[@]}"
