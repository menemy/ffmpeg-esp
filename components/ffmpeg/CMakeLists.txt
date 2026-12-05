# SPDX-License-Identifier: LGPL-2.1-or-later
set(ffmpeg_linker_fragments "")
if(CONFIG_FFMPEG_ESP_S31_H264)
    list(APPEND ffmpeg_linker_fragments s31-h264.lf)
endif()
idf_component_register(SRCS alloc.c esp_once.c PRIV_REQUIRES heap pthread soc esp_hw_support esp_psram freertos LDFRAGMENTS ${ffmpeg_linker_fragments} WHOLE_ARCHIVE)
include(ExternalProject)
get_filename_component(recipe "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)
set(series "${recipe}/patches/series")
file(STRINGS "${series}" patches)
set(inputs "${recipe}/scripts/check-once-symbols.sh" "${CMAKE_CURRENT_LIST_DIR}/esp_once.h" "${CMAKE_CURRENT_LIST_DIR}/bench_ff_worker.h"
    "${series}" "${recipe}/release.txt" "${recipe}/scripts/prepare.py"
    "${recipe}/scripts/configure-target.sh" "${IDF_TOOLCHAIN_BUILD_DIR}/cflags")
foreach(patch IN LISTS patches)
    list(APPEND inputs "${recipe}/patches/${patch}")
endforeach()
if(CONFIG_FFMPEG_ESP_S31_H264)
    list(APPEND inputs "${recipe}/configs/s31-h264.cflags")
endif()
if(CONFIG_IDF_TARGET_ESP32S3 AND CONFIG_FFMPEG_ESP_PIE)
    list(APPEND inputs "${CMAKE_CURRENT_LIST_DIR}/xtensa_pie/s3_recon.h")
endif()
set(cache "$ENV{FFMPEG_ESP_CACHE}")
if(NOT cache)
    set(cache "${CMAKE_BINARY_DIR}/ffmpeg-source")
endif()
find_package(Python3 REQUIRED COMPONENTS Interpreter)
execute_process(COMMAND "${Python3_EXECUTABLE}" "${recipe}/scripts/prepare.py" "${cache}"
    OUTPUT_VARIABLE src OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
set(kernels "${src}/esp-idf")
if(CONFIG_IDF_TARGET_ESP32P4 AND CONFIG_FFMPEG_ESP_PIE)
    list(APPEND inputs "${kernels}/riscv_pie/flat_luma.h")
endif()
set(optflags -O2)
if(CONFIG_FFMPEG_ESP_OPT_OS)
    set(optflags -Os)
elseif(CONFIG_FFMPEG_ESP_OPT_O3)
    set(optflags -O3)
endif()
set(fingerprint "${CMAKE_C_COMPILER};${IDF_TARGET};${CONFIG_FFMPEG_ESP_THREADS};${CONFIG_FFMPEG_ESP_PIE};${CONFIG_FFMPEG_ESP_S31_H264};${CONFIG_FFMPEG_ESP_S3_H264};${CONFIG_FFMPEG_ESP_P4_MPEG2_FAST_PATHS};${optflags}")
foreach(input IN LISTS inputs)
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${input}")
    file(SHA256 "${input}" digest)
    string(APPEND fingerprint ";${digest}")
endforeach()
string(SHA256 build_key "${fingerprint}")
string(SUBSTRING "${build_key}" 0 16 build_key)
set(bin "${CMAKE_CURRENT_BINARY_DIR}/ff-${build_key}")
set(s31_h264 0)
if(CONFIG_FFMPEG_ESP_S31_H264)
    set(s31_h264 1)
endif()
set(pie OFF)
set(s3_h264 0)
set(p4_mpeg2 0)
if(CONFIG_FFMPEG_ESP_THREADS GREATER 1)
    target_sources(${COMPONENT_LIB} PRIVATE threads.c)
endif()
if(CONFIG_FFMPEG_ESP_PIE)
    set(pie ON)
    if(CONFIG_IDF_TARGET_ESP32S3)
        target_sources(${COMPONENT_LIB} PRIVATE "${kernels}/xtensa_pie/fullpel.c" "${kernels}/xtensa_pie/fullpel.S"
            xtensa_pie/recon.c xtensa_pie/recon.S xtensa_pie/idct_s3.c xtensa_pie/idct_s3.S
            "${kernels}/xtensa_pie/vp9_lf.c" xtensa_pie/lpf_s3.S xtensa_pie/lpf_skip_s3.S)
        if(CONFIG_FFMPEG_ESP_S3_H264)
            set(s3_h264 1)
            target_sources(${COMPONENT_LIB} PRIVATE xtensa_pie/put16_psram.c xtensa_pie/put16_psram.S
                xtensa_pie/vtap_s3.c xtensa_pie/vtap_s3.S)
            target_compile_definitions(${COMPONENT_LIB} PRIVATE FFMPEG_ESP_S3_H264=1)
        endif()
    else()
        set(rv_sources init.c idct.c transform.S hevc_itx.c hevc_itx_line.S)
        target_compile_definitions(${COMPONENT_LIB} PRIVATE BENCH_FF_PIE_IDCT)
        target_sources(${COMPONENT_LIB} PRIVATE "${kernels}/mpeg2_pie/clear.c" "${kernels}/mpeg2_pie/clear_blocks.S"
            "${kernels}/vp9_pie/init.c" vp9_pie/convolve_pie.S)
        if(CONFIG_IDF_TARGET_ESP32S31)
            target_compile_definitions(${COMPONENT_LIB} PRIVATE BENCH_FF_HEVC_ITX_S31
                BENCH_FF_VP9_DIRECT BENCH_FF_VP9_DIRECT_SUBPEL)
        else()
            list(APPEND rv_sources qpel.c pixels.S six.S chroma.c chroma_filter.S
                deblock.c edge.S weight.c weighted.S fullpel.c fullpel_copy.S)
            target_compile_definitions(${COMPONENT_LIB} PRIVATE BENCH_FF_PIE_QPEL BENCH_FF_PIE_CHROMA
                BENCH_FF_PIE_DEBLOCK BENCH_FF_PIE_WEIGHT BENCH_FF_PIE_FULLPEL=1 BENCH_FF_PIE_COPY_MB=1)
            if(CONFIG_FFMPEG_ESP_P4_MPEG2_FAST_PATHS)
                set(p4_mpeg2 1)
                target_sources(${COMPONENT_LIB} PRIVATE "${kernels}/mpeg2_pie/buffers.c" "${kernels}/mpeg2_pie/vertical.S")
                target_compile_definitions(${COMPONENT_LIB} PRIVATE BENCH_FF_MPEG2_VERTICAL_PUT=1)
            endif()
            set(hevc_sources hevc_sao.c hevc_sao_row.S hevc_filters.c hevc_filter_rows.S
                hevc_weak4.S)
            list(TRANSFORM hevc_sources PREPEND "${kernels}/riscv_pie/")
            target_sources(${COMPONENT_LIB} PRIVATE ${hevc_sources}
                vp9_pie/lpf_pie.S vp9_pie/idct_pie.S
                "${kernels}/mpeg2_pie/idct.c" mpeg2_pie/idct_p4.S)
            target_compile_definitions(${COMPONENT_LIB} PRIVATE BENCH_FF_PIE_P4_FAST
                BENCH_FF_VP9_PIE_LPF BENCH_FF_VP9_PIE_DC)
        endif()
        list(TRANSFORM rv_sources PREPEND "${kernels}/riscv_pie/")
        target_sources(${COMPONENT_LIB} PRIVATE ${rv_sources})
    endif()
endif()
find_program(gnu_make NAMES gmake make REQUIRED)
set(codec "${bin}/libavcodec/libavcodec.a")
set(util "${bin}/libavutil/libavutil.a")
ExternalProject_Add(ffmpeg_archives
    PREFIX "${bin}/external" SOURCE_DIR "${src}" BINARY_DIR "${bin}"
    DOWNLOAD_COMMAND "" UPDATE_COMMAND ""
    CONFIGURE_COMMAND sh "${recipe}/scripts/configure-target.sh" "${src}" "${IDF_TARGET}"
        "${CMAKE_C_COMPILER}" "${IDF_TOOLCHAIN_BUILD_DIR}/cflags" "${CONFIG_FFMPEG_ESP_THREADS}" "${pie}" "${CMAKE_CURRENT_LIST_DIR}" "${s31_h264}" "${s3_h264}"
        "${p4_mpeg2}" "${optflags}"
    BUILD_COMMAND "${gnu_make}" -j4 libavcodec/libavcodec.a libavutil/libavutil.a
    COMMAND sh "${recipe}/scripts/check-once-symbols.sh" "${CMAKE_NM}" "${codec}" "${util}"
    BUILD_BYPRODUCTS "${codec}" "${util}" "${bin}/libavutil/avconfig.h"
    INSTALL_COMMAND "")
add_prebuilt_library(ffmpeg_avcodec "${codec}")
add_prebuilt_library(ffmpeg_avutil "${util}")
add_dependencies(ffmpeg_avcodec ffmpeg_archives)
add_dependencies(ffmpeg_avutil ffmpeg_archives)
add_dependencies(${COMPONENT_LIB} ffmpeg_archives)
target_include_directories(${COMPONENT_LIB} PUBLIC "${src}" "${bin}" PRIVATE "${kernels}" "${CMAKE_CURRENT_LIST_DIR}")
target_link_libraries(${COMPONENT_LIB} PUBLIC ffmpeg_avcodec ffmpeg_avutil)
