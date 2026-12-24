// Use whisper.cpp's cross-attention timing on the supplied words, in order.
#include <whisper.h>
#include <ggml-backend.h>
#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

using Tokens = std::vector<whisper_token>;
static void force(whisper_context *ctx, whisper_state *, const whisper_token_data *,
                  int n, float *logits, void *data) {
    const auto &tokens = *static_cast<Tokens *>(data);
    const auto next = n < int(tokens.size()) ? tokens[n] : whisper_token_eot(ctx);
    std::fill_n(logits, whisper_n_vocab(ctx), -INFINITY);
    logits[next] = 0;
}

int main(int argc, char **argv) {
    if (argc != 6) return 1;
    ggml_backend_load_all_from_path("/opt/homebrew/opt/ggml/libexec");
    if (!ggml_backend_dev_count()) return 2;
    auto config = whisper_context_default_params();
    config.dtw_token_timestamps = true;
    config.dtw_aheads_preset = WHISPER_AHEADS_LARGE_V3_TURBO;
    config.flash_attn = false;
    config.use_gpu = std::string(argv[5]) != "cpu";
    auto *ctx = whisper_init_from_file_with_params(argv[1], config);
    if (!ctx) return 2;
    Tokens tokens;
    std::vector<size_t> first;
    std::ifstream text(argv[3]);
    std::string word;
    while (std::getline(text, word)) {
        whisper_token buf[512];
        int count = whisper_tokenize(ctx, (" " + word).c_str(), buf, 512);
        if (count <= 0 || tokens.size()+count > 215) return 3;
        first.push_back(tokens.size());
        for (int i=0; i<count; ++i) {
            if (buf[i] < 0 || buf[i] >= whisper_token_eot(ctx)) return 3;
            tokens.push_back(buf[i]);
        }
    }
    std::ifstream audio(argv[2],std::ios::binary);
    std::vector<float> samples;
    int16_t v;
    while(audio.read(reinterpret_cast<char*>(&v), sizeof(v))) samples.push_back(v / 32768.f);
    if (first.empty() || samples.empty() || samples.size()>480000) return 3;
    auto p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.language = argv[4];
    p.no_timestamps = true;
    p.no_context = true;
    p.single_segment = true;
    p.print_progress = p.print_realtime = p.print_timestamps = false;
    p.temperature_inc = 0;
    p.greedy.best_of = 1;
    p.n_threads = 6;
    p.no_speech_thold = 1.0f;
    p.logits_filter_callback = force;
    p.logits_filter_callback_user_data = &tokens;
    if (whisper_full(ctx,p,samples.data(),int(samples.size())) != 0) return 4;
    size_t k = 0;
    for (int s=0; s<whisper_full_n_segments(ctx); ++s) {
        for (int j=0; j<whisper_full_n_tokens(ctx,s); ++j) {
            auto t = whisper_full_get_token_data(ctx,s,j);
            if (t.id >= whisper_token_eot(ctx)) continue;
            if (k >= tokens.size() || tokens[k] != t.id) return 5;
            if (std::binary_search(first.begin(),first.end(),k)) std::cout << t.t_dtw << '\n';
            ++k;
        }
    }
    whisper_free(ctx);
    return k==tokens.size()?0:6;
}
