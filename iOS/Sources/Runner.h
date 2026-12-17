#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// BF16 weights, FP32 accumulators. Only five logits are needed.
int kt_run(const char *file, const char *adapter, const int32_t *ids, int32_t count, const int32_t *output, float *scores);
#ifdef __cplusplus
}
#endif
#ifdef __cplusplus
extern "C" {
#endif
void *ka_open(const char *path);
int32_t ka_next(void *handle, const int32_t *tokens, int32_t count);
int32_t ka_adapter(void *handle,const char *file);
void ka_close(void *handle);
void ka_reply_mode(void *handle);
#ifdef __cplusplus
}
#endif
#ifdef __cplusplus
extern "C" {
#endif
// One RGB image and/or mono PCM at 16 kHz. These calls precede the first ka_next.
int32_t ka_image(void *handle,const char *path,const uint8_t *rgb,int32_t width,int32_t height,int32_t size);
int32_t ka_audio(void *handle,const char *path,const float *pcm,int32_t samples);
#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
extern "C" {
#endif
// Synchronous on the invoking thread. Zero: nominal, 1: warm, negative: stop.
typedef int32_t (*ka_guard_t)(void);
int kt_run_guarded(const char *file, const char *adapter, const int32_t *ids, int32_t count,
                   const int32_t *output, float *scores, ka_guard_t check);
int ka_pack(const char*,const char*,int,ka_guard_t);
void* ka_open_quant(const char*,int,const void*,int);
void ka_comparison(void*);
int ka_compact(void*,const char*,int);
void ka_set_guard(void *handle,ka_guard_t check);
uint64_t ka_footprint(void);
#ifdef __cplusplus
}
#endif
