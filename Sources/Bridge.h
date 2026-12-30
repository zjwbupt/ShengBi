#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct QwenASR QwenASR;
/// 加载 GGUF 模型到 GPU；失败返回 NULL。
QwenASR *qwen_open(const char *model, const char *mmproj);
void qwen_close(QwenASR *q);
/// 识别 16 kHz 单声道音频。context 是热词等提示，可为空串。返回值用 qwen_free 释放；失败返回 NULL。
char *qwen_transcribe(QwenASR *q, const float *samples, int32_t count, const char *context);
void qwen_free(char *text);
#ifdef __cplusplus
}
#endif
