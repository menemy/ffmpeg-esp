// SPDX-License-Identifier: LGPL-2.1-or-later
#include <inttypes.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include "libavcodec/avcodec.h"
#include "libavutil/crc.h"
#ifdef CHECK_ONE_WORKER
#include "libavutil/cpu.h"
#endif
#ifdef ESP_PLATFORM
#include "sdkconfig.h"
#endif

#ifdef CHECK_PIE_FALLBACK
#include <stdlib.h>
void unexpected_pie_kernel(void)
{
    fputs("PIE kernel reached on an unsupported stack\n", stderr);
    abort();
}
#endif

struct Fixture {
    const char *name;
    const char *decoder;
    const uint8_t *bytes;
    const int *sizes;
    int packets;
};
#include "fixtures.h"
#ifdef CHECK_GOLDEN
#include "golden.h"
#endif

static int receive_frames(AVCodecContext *ctx, AVFrame *frame, unsigned index,
                          int *count, int draining)
{
    for (;;) {
        int ret = avcodec_receive_frame(ctx, frame);
        if (ret == AVERROR_EOF)
            return draining ? 0 : -1;
        if (ret == AVERROR(EAGAIN))
            return draining ? -1 : 0;
        if (ret < 0 || frame->width != 96 || frame->height != 64 ||
            (frame->format != AV_PIX_FMT_YUV420P && frame->format != AV_PIX_FMT_YUVJ420P) ||
            *count >= FIXTURE_FRAMES)
            return -1;
        uint32_t crc = UINT32_MAX;
        for (int plane = 0; plane < 3; plane++) {
            int shift = plane != 0;
            const uint8_t *row = frame->data[plane];
            for (int y = 0; y < (frame->height >> shift); y++) {
                crc = av_crc(av_crc_get_table(AV_CRC_32_IEEE_LE), crc, row, frame->width >> shift);
                row += frame->linesize[plane];
            }
        }
        crc ^= UINT32_MAX;
        printf("CRC %s %d %08" PRIx32 "\n", fixtures[index].name, *count, crc);
#ifdef CHECK_GOLDEN
        if (crc != golden[index][*count]) {
            printf("Expected %08" PRIx32 "\n", golden[index][*count]);
            return -1;
        }
#endif
        ++*count;
        av_frame_unref(frame);
    }
}

static int check_fixture(unsigned index)
{
    const struct Fixture *fixture = &fixtures[index];
    const AVCodec *decoder = avcodec_find_decoder_by_name(fixture->decoder);
    AVCodecContext *ctx = avcodec_alloc_context3(decoder);
    AVFrame *frame = av_frame_alloc();
    AVPacket *packet = av_packet_alloc();
    int success = 0, count = 0;
    if (!ctx || !decoder || !packet || !frame)
        goto done;
    ctx->thread_count = 1;
#ifdef CHECK_ONE_WORKER
    if (decoder->id == AV_CODEC_ID_H264)
        ctx->thread_count = 0;  // Exercise the configured automatic worker cap.
#endif
#ifdef CHECK_S31_H264
    if (decoder->id == AV_CODEC_ID_H264) {
        ctx->thread_count = 2;
        ctx->thread_type = FF_THREAD_FRAME;
    }
#endif
#if defined(ESP_PLATFORM) && CONFIG_FFMPEG_ESP_THREADS > 1
    ctx->thread_count = CONFIG_FFMPEG_ESP_THREADS;
#if CONFIG_FFMPEG_ESP_S31_H264
    if (decoder->id == AV_CODEC_ID_H264)
        ctx->thread_type = FF_THREAD_FRAME;
#endif
#endif
    ctx->idct_algo = FF_IDCT_SIMPLE;
    if (avcodec_open2(ctx, decoder, NULL) < 0)
        goto done;
#ifdef CHECK_ONE_WORKER
    if (decoder->id == AV_CODEC_ID_H264 && ctx->thread_count != 1)
        goto done;
#endif
#if defined(CHECK_S31_H264) || (defined(ESP_PLATFORM) && CONFIG_FFMPEG_ESP_S31_H264)
    if (decoder->id == AV_CODEC_ID_H264 &&
        (ctx->thread_count != 2 || !(ctx->active_thread_type & FF_THREAD_FRAME))) {
        puts("H.264 requires two active frame workers in the S31 profile");
        goto done;
    }
#endif
    const uint8_t *src = fixture->bytes;
    for (int i = 0; i < fixture->packets; i++) {
        if (av_new_packet(packet, fixture->sizes[i]) < 0)
            goto done;
        memcpy(packet->data, src, packet->size);
        src += packet->size;
        if (avcodec_send_packet(ctx, packet) < 0)
            goto done;
        av_packet_unref(packet);
        if (receive_frames(ctx, frame, index, &count, 0) < 0)
            goto done;
    }
    success = avcodec_send_packet(ctx, NULL) == 0 &&
              receive_frames(ctx, frame, index, &count, 1) == 0 && count == FIXTURE_FRAMES;
done:
    av_packet_free(&packet);
    av_frame_free(&frame);
    avcodec_free_context(&ctx);
    if (!success)
        printf("Fixture failed: %s after %d frames\n", fixture->name, count);
    return success;
}

static int run_checks(void)
{
    _Static_assert(sizeof(fixtures) / sizeof(fixtures[0]) > 0, "missing decoder fixtures");
#ifdef CHECK_ONE_WORKER
    av_cpu_force_count(2);
    bool checked_h264 = false;
#endif
    for (unsigned i = 0; i < sizeof(fixtures) / sizeof(fixtures[0]); i++) {
#ifdef CHECK_ONE_WORKER
        if (!strcmp(fixtures[i].decoder, "h264")) checked_h264 = true;
#endif
        if (!check_fixture(i)) {
            puts("FFMPEG-ESP CRC FAIL");
            return 1;
        }
    }
#ifdef CHECK_ONE_WORKER
    if (!checked_h264) {
        puts("Missing H.264 worker-count fixture");
        return 1;
    }
#endif
    puts("FFMPEG-ESP CRC PASS");
    return 0;
}

#ifdef ESP_PLATFORM
void app_main(void) { run_checks(); }
#else
int main(void) { return run_checks(); }
#endif
