// 用 llama.cpp（Metal）运行 Qwen3-ASR。
#include "Bridge.h"
#include "llama.h"
#include "mtmd.h"
#include "mtmd-helper.h"
#include <cstdlib>
#include <cstring>
#include <string>

struct QwenASR {
    llama_model *model = nullptr;
    llama_context *ctx = nullptr;
    mtmd_context *audio = nullptr;
    llama_sampler *sampler = nullptr;
};

static void log_errors(ggml_log_level level, const char *text, void *) {
    if (level == GGML_LOG_LEVEL_ERROR) fputs(text, stderr);
}

static const int kContext = 2048, kBatch = 512;

QwenASR *qwen_open(const char *model, const char *mmproj) {
    static bool once = [] {
        llama_log_set(log_errors, nullptr);
        mtmd_helper_log_set(log_errors, nullptr);
        llama_backend_init();
        return true;
    }();
    (void)once;
    auto *q = new QwenASR;

    auto mp = llama_model_default_params();
    mp.n_gpu_layers = 999;
    q->model = llama_model_load_from_file(model, mp);
    if (!q->model) { qwen_close(q); return nullptr; }

    auto cp = llama_context_default_params();
    cp.n_ctx = kContext;
    cp.n_batch = cp.n_ubatch = kBatch;
    cp.n_threads = cp.n_threads_batch = 4;
    q->ctx = llama_init_from_model(q->model, cp);

    auto ap = mtmd_context_params_default();
    ap.use_gpu = true;
    ap.n_threads = 4;
    ap.print_timings = false;
    ap.warmup = true;
    q->audio = mtmd_init_from_file(mmproj, q->model, ap);

    q->sampler = llama_sampler_init_greedy();
    if (!q->ctx || !q->audio || !mtmd_support_audio(q->audio)) { qwen_close(q); return nullptr; }
    return q;
}

void qwen_close(QwenASR *q) {
    if (!q) return;
    if (q->sampler) llama_sampler_free(q->sampler);
    if (q->audio) mtmd_free(q->audio);
    if (q->ctx) llama_free(q->ctx);
    if (q->model) llama_model_free(q->model);
    delete q;
}

void qwen_free(char *text) { free(text); }

char *qwen_transcribe(QwenASR *q, const float *samples, int32_t count, const char *context) {
    // 与官方 chat template 一致；<|audio_start|>/<|audio_end|> 由 mtmd 自动补上。
    std::string prompt = std::string("<|im_start|>system\n") + context +
        "<|im_end|>\n<|im_start|>user\n" + mtmd_default_marker() + "<|im_end|>\n<|im_start|>assistant\n";

    mtmd_bitmap *clip = mtmd_bitmap_init_from_audio((size_t)count, samples);
    mtmd_input_chunks *chunks = mtmd_input_chunks_init();
    mtmd_input_text text = { prompt.c_str(), prompt.size(), false, true };
    const mtmd_bitmap *clips[] = { clip };
    llama_pos past = 0;
    llama_memory_clear(llama_get_memory(q->ctx), true);
    bool ok = mtmd_tokenize(q->audio, chunks, &text, clips, 1) == 0
        && mtmd_helper_eval_chunks(q->audio, q->ctx, chunks, 0, 0, kBatch, true, &past) == 0;
    mtmd_input_chunks_free(chunks);
    mtmd_bitmap_free(clip);
    if (!ok) return nullptr;

    const llama_vocab *vocab = llama_model_get_vocab(q->model);
    std::string out;
    // 正常语速每秒不到 10 个 token；设上限防止模型陷入重复。
    int limit = 32 + count / 16000 * 15;
    if (limit > kContext - (int)past - 1) limit = kContext - (int)past - 1;
    for (int i = 0; i < limit; i++) {
        llama_token t = llama_sampler_sample(q->sampler, q->ctx, -1);
        if (llama_vocab_is_eog(vocab, t)) break;
        char buf[256];
        int n = llama_token_to_piece(vocab, t, buf, sizeof buf, 0, true);
        if (n > 0) out.append(buf, n);
        if (llama_decode(q->ctx, llama_batch_get_one(&t, 1)) != 0) break;
    }
    // 输出格式：language Chinese<asr_text>正文
    const char *tag = "<asr_text>";
    auto at = out.find(tag);
    if (at != std::string::npos) out.erase(0, at + strlen(tag));
    else if (out.rfind("language ", 0) == 0) out.clear();
    return strdup(out.c_str());
}
