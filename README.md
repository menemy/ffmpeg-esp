# ffmpeg-esp

Build FFmpeg 9.1 video decoders as an ESP-IDF v6.1.1 component for ESP32-S3, ESP32-S31 and ESP32-P4. The recipe downloads the upstream release, verifies its SHA-256 and applies the numbered patches in order. It produces static libavcodec and libavutil archives. Applications supply complete compressed packets through the FFmpeg decoder API. [FFmpeg releases](https://ffmpeg.org/releases/) · [Release pin](release.txt) · [Patch order](patches/series)

## Measured results

Decode and display rates for FFmpeg and other decoders on these boards are published in [esp-codec-bench](https://github.com/menemy/esp-codec-bench). That benchmark measures how many frames a board decodes in memory and presents to a physical display, and checks the decoded pixels against a host reference. This repository holds the build recipe and the pixel checks, and leaves the tables to the benchmark.

## Repository layout

| Path | Contents |
| --- | --- |
| [release.txt](release.txt) | URL and SHA-256 of the FFmpeg 9.1 release archive |
| [patches](patches) | 11 numbered patches and `series`, the order in which they apply |
| [scripts/prepare.py](scripts/prepare.py) | Downloads and verifies the release, then applies the series into a cache directory |
| [scripts/configure-target.sh](scripts/configure-target.sh) | FFmpeg configure options and the flags for each chip |
| [scripts/build.sh](scripts/build.sh) | Builds, flashes or monitors the CRC test application in the ESP-IDF container |
| [scripts/host-docker.sh](scripts/host-docker.sh), [tests/host.sh](tests/host.sh) | Host reference build and pixel checks |
| [components/ffmpeg](components/ffmpeg) | ESP-IDF component: allocator, once helper, worker threads, Kconfig menu, VP9 and MPEG-2 PIE assembly |
| [configs](configs) | SDK configuration defaults for each chip and the S3 and S31 H.264 presets |
| [tests](tests) | Fixture generator, CRC harness and the target test application |
| [LICENSES](LICENSES) | License texts and upstream notices |

The patches apply to the pristine release in series order:

| Patch | Purpose |
| --- | --- |
| [0001](patches/0001-esp-idf-port.patch) | ESP-IDF toolchain probes, worker limits, threading and initialization |
| [0002](patches/0002-h264-scalar-and-shared-dispatch.patch) | H.264 scalar CABAC and CAVLC paths, slice and deblocking shortcuts, shared DSP dispatch |
| [0003](patches/0003-h264-riscv-pie.patch) | RISC-V H.264 prediction, interpolation, transforms, weighting and deblocking |
| [0004](patches/0004-hevc-riscv-pie.patch) | RISC-V HEVC sample-adaptive offset, loop filters and inverse transforms |
| [0005](patches/0005-vp9-riscv-pie.patch) | RISC-V VP9 dispatch for subpixel prediction, loop filtering and DC reconstruction |
| [0006](patches/0006-mpeg2-riscv-pie.patch) | MPEG coefficient clearing, simple IDCT, motion prediction and slice dispatch |
| [0007](patches/0007-s31-psram-decoder-tables.patch) | ESP32-S31 decoder tables and scratch storage in PSRAM |
| [0008](patches/0008-h264-s31-preset.patch) | ESP32-S31 H.264 per-object optimization and chroma and qpel tuning |
| [0009](patches/0009-h264-s3.patch) | ESP32-S3 H.264 full-pixel prediction, CABAC, reconstruction and memory placement |
| [0010](patches/0010-vp8-vp9-mpeg-s3-hooks.patch) | ESP32-S3 MPEG simple IDCT, VP8 and VP9 reconstruction, and VP9 loop filter dispatch |
| [0011](patches/0011-h264-p4-fast-paths.patch) | ESP32-P4 H.264 stationary macroblock copies, prefetch and luma deblocking shortcuts |

## Decoder coverage

All three targets enable H.264, HEVC, VP9, VP8, MPEG-1 Video, MPEG-2 Video and MJPEG. PIE is the SIMD instruction extension of these chips. The following table lists the 8-bit PIE routines selected by the component. Other decoder operations use FFmpeg's scalar implementations.

| Target | PIE routines | Conditions |
| --- | --- | --- |
| ESP32-S3 | H.264 full-pixel luma prediction, 16-pixel put and average, DC-only reconstruction, MPEG simple IDCT and selected VP9 loop filters. | The full-pixel startup probe checks internal RAM and PSRAM. The IDCT and loop-filter adapters check alignment and memory regions before using PIE. By default, three VP9 loop-filter entries skip the filter call when its result would leave every pixel unchanged. |
| ESP32-S31 | H.264 inverse transform, HEVC 8/16/32-point inverse transforms, guarded VP9 subpixel motion compensation and MPEG coefficient clearing. | Open and use the decoder on the same task pinned to core 1, with one decoder thread. The sample config pins the main task. |
| ESP32-P4 | H.264 prediction, 4×4 inverse transform, 8×8 DC-only reconstruction, vertical luma deblocking and 8/16-pixel single-reference weighting. HEVC sample-adaptive offset, chroma and loop filters, and inverse transforms. VP9 subpixel filtering, loop filtering and DC reconstruction. MPEG coefficient clearing and simple IDCT. | The component requests SIMD-capable memory and retains scalar fallbacks for unsupported cases. The test requests the simple IDCT. |

The sample firmware expects PSRAM and at least 4 MiB of flash. The P4 preset requires chip revision 3.1 or later. The S3 preset selects an octal PSRAM board. Check the PSRAM settings against your board before flashing. The test app writes results to the serial console.

## Build and check pixels

Use a Linux host with Docker, network access for the release and tool images, and a build directory outside the checkout. Start at the repository root. These commands generate test data, run the host reference and build one test application per chip.

```sh
out=$(mktemp -d)
scripts/host-docker.sh "$out"
for chip in esp32s3 esp32s31 esp32p4; do
    scripts/build.sh "$chip" "$out" || exit 1
done
```

The host encoder generates eight 96 × 64 frames per stream, including separate CABAC and Baseline CAVLC streams for H.264. A clean FFmpeg 9.1 C build decodes each stream and produces a CRC-32 per display-order frame. The patched host builds check 64 reference values using scalar code. The target firmware uses those values to check its configured decoder paths, including eligible PIE routines. The S3 host configuration checks the H.264 preset with one worker and scalar routines. The S31 host configuration enables the H.264 scalar flags and requests two frame workers for H.264. Device memory placement and core affinity require a target link and board run. Each checksum covers the visible Y, U and V rows in sequence, excluding stride padding. The harness flushes delayed frames and checks the frame count. These fixtures exercise 8-bit 4:2:0 output. The generated clips, headers and reference CRCs stay in the external output directory.

Each target build uses the espressif/idf:v6.1.1 container, its own patch-application cache and its own build directory. A build verifies the patch series, enabled decoders and license switches. To run the CRC checks on a connected board, select its chip and Linux serial device. Look for the final line `FFMPEG-ESP CRC PASS` after the 64 frame records. A mismatch prints the codec, frame, actual CRC and expected CRC. The application also prints a failure line for an incomplete decode.

```sh
chip=esp32p4
export PORT=/dev/ttyACM0
scripts/build.sh "$chip" "$out" flash
scripts/build.sh "$chip" "$out" monitor
```

To prepare the patched source on its own, run `python3 scripts/prepare.py "$out/source-cache"` on Linux with GNU patch, tar, xz and curl. The script prints the source directory and reuses it when the release and patch contents match. To run the host checks without Docker, use `tests/host.sh "$out"` with GNU build tools, Python 3, FFmpeg and ffprobe. The encoder executable needs libx264, libx265 and libvpx. The patched host profile checks H.264 and HEVC frame CRCs with their P4 dispatchers enabled and the host stack outside the test memory regions. Reaching an assembly entry point fails the check.

## Use the component in firmware

Keep the recipe together and append its `components/ffmpeg` directory to your project's `EXTRA_COMPONENT_DIRS` before including ESP-IDF's project.cmake. Add `PRIV_REQUIRES ffmpeg` to the component that consumes the API. Use an external IDF build directory or set `FFMPEG_ESP_CACHE` to a writable directory outside the recipe. The component exports the FFmpeg headers and links both static archives. The test application demonstrates packet submission, frame receipt and decoder draining. [Example project](tests/idf/CMakeLists.txt) · [Decoder loop](tests/check.c)

Use menuconfig's **FFmpeg decoder library** menu to enable PIE or select one or two decoder threads. The default is one. With two workers, set `AVCodecContext.thread_count = 2` before opening the decoder. On S31, keep one thread when using PIE. For VP9 with PIE on P4 or S31, budget the entire decoder call chain. The two-pass buffer alone uses 4,544 bytes and a compiled helper frame measured 4,672 bytes before its callees. Measure the stack high-water mark with the application’s largest workload. The CRC app configures a 64 KiB main stack. Keep each decoder on the core where it was opened. [Target flags](scripts/configure-target.sh) · [Chip defaults](configs)

The **FFmpeg compiler optimization** choice sets the optimization level of the FFmpeg archives. The default is `-O2`. Select `-Os` for size or `-O3` for additional compiler optimizations. The S31 H.264 preset compiles `h264_mb.o` at `-O3`. [Component options](components/ffmpeg/Kconfig)

## ESP32-P4 H.264 and MPEG-2

With PIE enabled, H.264 can copy stationary prediction blocks directly. The decoder omits motion prefetch, checks horizontal luma edges for flat pixels and skips unchanged luma lanes during deblocking. MPEG-2 full-pixel prediction, vertical half-pixel put and slice start-code scanning can be enabled together with `CONFIG_FFMPEG_ESP_P4_MPEG2_FAST_PATHS=y`. This option defaults to off. Board measurements of larger builds showed gains and losses on different streams. [Component options](components/ffmpeg/Kconfig) · [Benchmark results](https://github.com/menemy/esp-codec-bench)

## Single-worker H.264 on ESP32-S3

On an ESP32-S3 with octal PSRAM, run `FFMPEG_ESP_PROFILE=s3-h264 scripts/build.sh esp32s3 "$out"`. For a firmware project, load `configs/common.defaults` followed by `configs/esp32s3-h264.defaults` into a fresh SDK configuration. The preset selects a 240 MHz CPU, a 32 KiB instruction cache and a 64 KiB data cache with 64-byte lines. The decoder uses one worker. [S3 preset](configs/esp32s3-h264.defaults)

Hot H.264 reconstruction, CABAC, deblocking and motion compensation routines run from IRAM, and the CABAC tables use internal data RAM. The preset adds PIE kernels for 16-pixel-wide copies and vertical interpolation on PSRAM frames. In the CRC application, the preset increases `.iram0.text` by 40,972 bytes and `.dram0.data` by 1,356 bytes compared with the default S3 build. For hardware decode and display rates, see the [benchmark results](https://github.com/menemy/esp-codec-bench).

## Two-worker H.264 on Mosaico S31

For Mosaico hardware with 250 MHz PSRAM, select the scalar two-frame-worker preset with `FFMPEG_ESP_PROFILE=s31-h264 scripts/build.sh esp32s31 "$out"`. The build uses a separate output directory for this profile. Firmware that consumes the component directly can load `configs/common.defaults` followed by `configs/esp32s31-h264.defaults` into a fresh SDK configuration. Set `AVCodecContext.thread_count = 2` and `thread_type = FF_THREAD_FRAME` before opening H.264. The two pinned worker stacks and twelve decoder tables or scratch buffers use PSRAM. The linker places six CABAC routines and three qpel routines in IRAM. After the first build, `scripts/pin-iram-order.py` orders the four selectors in the generated linker script. The build script links again and verifies their order in the map. The preset shortens eligible progressive list-0 reference waits, enables the horizontal chroma-edge shortcut and uses the common CABAC return with the MPS early-exit option disabled. [Preset](configs/esp32s31-h264.defaults) · [H.264 flags](configs/s31-h264.cflags) · [Linker sections](components/ffmpeg/s31-h264.lf) · [Linker order check](scripts/pin-iram-order.py)

Shown and decode rates of this preset on two Mosaico boards, each paired with a matched control and its UART log, are in the [esp-codec-bench](https://github.com/menemy/esp-codec-bench) results. Applications integrating this component supply their own presenter and can verify their linked footprint from the final ELF and map.

## License

The patches and the MPEG simple IDCT and VP9 loop-filter kernels use LGPL-2.1-or-later. Files marked MIT include the allocator and worker glue, the S31 linker fragment and order script, and the VP9 convolution and DC-transform assembly. Follow each file’s license notice. The build downloads the pinned FFmpeg release, which carries its own notices. [LGPL 2.1](LICENSES/LGPL-2.1.txt) · [MIT](LICENSES/MIT.txt) · [Upstream notices](LICENSES)
