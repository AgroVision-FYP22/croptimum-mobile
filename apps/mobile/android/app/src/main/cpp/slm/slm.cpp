#include <jni.h>
#include <llama.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr int batch_size = 128;
using Clock = std::chrono::steady_clock;

struct Engine {
    // All native state except this flag belongs to the inference thread.
    std::atomic<bool> cancelled{false};
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model{nullptr, llama_model_free};
    std::unique_ptr<llama_context, decltype(&llama_free)> context{nullptr, llama_free};
    std::unique_ptr<llama_batch_ext, decltype(&llama_batch_ext_free)> batch{nullptr, llama_batch_ext_free};

    void check() const {
        if (cancelled.load()) throw std::runtime_error("Inference was cancelled");
    }
    void unload() {
        batch.reset();
        context.reset();
        model.reset();
    }
};

Engine & engine(jlong handle) { return *reinterpret_cast<Engine *>(handle); }

std::string bytes(JNIEnv *env, jbyteArray input) {
    std::string text(env->GetArrayLength(input), '\0');
    env->GetByteArrayRegion(input, 0, text.size(), reinterpret_cast<jbyte *>(text.data()));
    if (env->ExceptionCheck()) throw std::runtime_error("Cannot read input bytes");
    std::replace(text.begin(), text.end(), '\0', ' ');
    return text;
}

std::string chat_content(JNIEnv *env, jbyteArray input) {
    auto text = bytes(env, input);
    // Template markers are supplied by the renderer, never by message content.
    for (size_t i = 0; (i = text.find("<|", i)) != std::string::npos; i += 3) {
        text.insert(i + 1, " ");
    }
    return text;
}

void report(JNIEnv *env, const std::exception &error) {
    if (!env->ExceptionCheck()) {
        env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), error.what());
    }
}

void decode(Engine &e, const llama_token *ids, int count, int start, bool last) {
    e.check();
    llama_batch_ext_clear(e.batch.get());
    for (int i = 0; i < count; ++i) {
        const int slot = llama_batch_ext_add_token(e.batch.get(), 0, ids[i]);
        const llama_pos position = start + i;
        if (slot < 0 || !llama_batch_ext_set_pos(e.batch.get(), slot, &position) ||
                !llama_batch_ext_set_output_logits(e.batch.get(), slot, last && i == count - 1)) {
            throw std::runtime_error("Could not prepare inference batch");
        }
    }
    if (llama_process(e.context.get(), LLAMA_PROCESS_TYPE_DECODE, e.batch.get()) != 0) {
        e.check();
        throw std::runtime_error("Model decode failed");
    }
}

constexpr char json_grammar[] = R"GBNF(
root ::= object
value ::= object | array | string | number | ("true" | "false" | "null") ws
object ::= "{" ws (string ":" ws value ("," ws string ":" ws value)*)? "}" ws
array ::= "[" ws (value ("," ws value)*)? "]" ws
string ::= "\"" ([^"\\\x00-\x1F] | "\\" (["\\/bfnrt] | "u" [0-9a-fA-F]{4}))* "\"" ws
number ::= "-"? ("0" | [1-9] [0-9]*) ("." [0-9]+)? ([eE] [+-]? [0-9]+)? ws
ws ::= [ \t\n\r]{0,20}
)GBNF";

long long elapsed(Clock::time_point from) {
    return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - from).count();
}

llama_token sample(Engine &e, llama_sampler *grammar, int vocabulary_size,
                   std::vector<llama_token_data> &candidates) {
    const float *logits = llama_get_logits_ith(e.context.get(), -1);
    if (!logits) throw std::runtime_error("Model did not produce logits");
    auto token = static_cast<llama_token>(std::max_element(logits, logits + vocabulary_size) - logits);
    if (!grammar) return token;

    // Greedy decoding needs a full grammar mask only when the highest-scoring
    // token is invalid. This preserves the choice of grammar-first greedy.
    llama_token_data top{token, logits[token], 0};
    llama_token_data_array single{&top, 1, -1, false};
    llama_sampler_apply(grammar, &single);
    if (!std::isfinite(top.logit)) {
        candidates.resize(vocabulary_size);
        for (int i = 0; i < vocabulary_size; ++i) candidates[i] = {i, logits[i], 0};
        llama_token_data_array all{candidates.data(), candidates.size(), -1, false};
        llama_sampler_apply(grammar, &all);
        const auto *best = std::max_element(all.data, all.data + all.size,
            [](const auto &left, const auto &right) { return left.logit < right.logit; });
        if (best == all.data + all.size || !std::isfinite(best->logit)) {
            throw std::runtime_error("No token satisfies the output grammar");
        }
        token = best->id;
    }
    llama_sampler_accept(grammar, token);
    return token;
}
} // namespace

#define JNI_SLM(name) Java_org_croptimum_croptimum_1mobile_SlmChannel_native##name

extern "C" JNIEXPORT jlong JNICALL JNI_SLM(Create)(JNIEnv *env, jobject) {
    try {
        static std::once_flag initialized;
        std::call_once(initialized, llama_backend_init);
        return reinterpret_cast<jlong>(new Engine());
    } catch (const std::exception &error) { report(env, error); return 0; }
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(SetCancelled)(JNIEnv *, jobject, jlong handle, jboolean value) {
    engine(handle).cancelled.store(value);
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(Load)(JNIEnv *env, jobject, jlong handle,
                                                 jbyteArray path, jint context_tokens) {
    auto &e = engine(handle);
    try {
        e.check();
        auto model_params = llama_model_default_params();
        model_params.n_gpu_layers = 0;
        model_params.progress_callback = [](float, void *data) {
            return !static_cast<Engine *>(data)->cancelled.load();
        };
        model_params.progress_callback_user_data = &e;
        e.model.reset(llama_model_load_from_file(bytes(env, path).c_str(), model_params));
        e.check();
        if (!e.model) throw std::runtime_error("Cannot load the local GGUF model");

        auto params = llama_context_default_params();
        params.n_ctx = context_tokens;
        params.n_batch = batch_size;
        params.n_ubatch = batch_size;
        params.n_seq_max = 1;
        params.n_threads = 2;
        params.n_threads_batch = 2;
        params.abort_callback = [](void *data) {
            return static_cast<Engine *>(data)->cancelled.load();
        };
        params.abort_callback_data = &e;
        e.context.reset(llama_init_from_model(e.model.get(), params));
        e.check();
        if (!e.context) throw std::runtime_error("Cannot allocate the local model context");
        e.batch.reset(llama_batch_ext_init(e.context.get()));
        if (!e.batch) throw std::runtime_error("Cannot allocate the inference batch");
    } catch (const std::exception &error) { e.unload(); report(env, error); }
}

extern "C" JNIEXPORT jintArray JNICALL JNI_SLM(Prepare)(
    JNIEnv *env, jobject, jlong handle, jbyteArray instructions, jbyteArray input) {
    try {
        auto &e = engine(handle);
        e.check();
        const auto system = chat_content(env, instructions);
        const auto user = chat_content(env, input);
        const auto *tmpl = llama_model_chat_template(e.model.get(), nullptr);
        if (!tmpl) throw std::runtime_error("Model has no embedded chat template");
        const llama_chat_message chat[]{{"system", system.c_str()}, {"user", user.c_str()}};
        const int length = llama_chat_apply_template(tmpl, chat, 2, true, nullptr, 0);
        if (length <= 0) throw std::runtime_error("Cannot render the model chat template");
        std::string rendered(length + 1, '\0');
        if (llama_chat_apply_template(tmpl, chat, 2, true, rendered.data(), rendered.size()) != length) {
            throw std::runtime_error("Chat template returned an inconsistent size");
        }
        const auto *vocab = llama_model_get_vocab(e.model.get());
        const int needed = llama_tokenize(vocab, rendered.data(), length, nullptr, 0, false, true);
        if (needed >= 0) throw std::runtime_error("Cannot tokenize the local prompt");
        std::vector<llama_token> ids(-needed);
        const int count = llama_tokenize(vocab, rendered.data(), length, ids.data(), ids.size(), false, true);
        if (count <= 0) throw std::runtime_error("Cannot tokenize the local prompt");
        ids.resize(count);
        // The GGUF template begins with bos_token. The ChatML helper emits
        // the role delimiters but does not render that Jinja expression.
        const auto bos = llama_vocab_bos(vocab);
        if (bos >= 0 && ids.front() != bos) ids.insert(ids.begin(), bos);
        auto result = env->NewIntArray(ids.size());
        if (result) env->SetIntArrayRegion(result, 0, ids.size(), ids.data());
        return result;
    } catch (const std::exception &error) { report(env, error); return nullptr; }
}

extern "C" JNIEXPORT jbyteArray JNICALL JNI_SLM(Generate)(
    JNIEnv *env, jobject, jlong handle, jintArray input, jint limit, jboolean json,
    jbyteArray custom_grammar, jlongArray metrics) {
    try {
        auto &e = engine(handle);
        e.check();
        const int count = env->GetArrayLength(input);
        if (count < 1 || limit < 1 ||
                static_cast<int64_t>(count) + limit > llama_n_ctx(e.context.get())) {
            throw std::runtime_error("Prompt exceeds context capacity");
        }
        std::vector<llama_token> ids(count);
        env->GetIntArrayRegion(input, 0, count, ids.data());
        if (env->ExceptionCheck()) return nullptr;
        const auto *vocab = llama_model_get_vocab(e.model.get());
        std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> grammar(nullptr, llama_sampler_free);
        if (json) {
            const auto rules = custom_grammar ? bytes(env, custom_grammar) : json_grammar;
            grammar.reset(llama_sampler_init_grammar(vocab, rules.c_str(), "root"));
            if (!grammar) throw std::runtime_error("Cannot initialize JSON grammar");
        }
        std::vector<llama_token_data> candidates;
        const int vocabulary_size = llama_vocab_n_tokens(vocab);
        const auto start = Clock::now();
        for (int i = 0; i < count; i += batch_size) {
            const int size = std::min(batch_size, count - i);
            decode(e, ids.data() + i, size, i, i + size == count);
        }
        const auto decode_start = Clock::now();
        jlong first = -1;
        jlong generated = 0;
        jlong sampling_us = 0;
        jlong token_decode_us = 0;
        std::string output;
        for (int i = 0; i < limit; ++i) {
            e.check();
            const auto sample_start = Clock::now();
            const auto token = sample(e, grammar.get(), vocabulary_size, candidates);
            sampling_us += elapsed(sample_start);
            if (llama_vocab_is_eog(vocab, token)) break;
            char piece[128];
            const int size = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, false);
            if (size < 0) {
                std::string large_piece(-size, '\0');
                if (llama_token_to_piece(vocab, token, large_piece.data(), large_piece.size(), 0, false) < 0) {
                    throw std::runtime_error("Cannot decode a generated token");
                }
                output += large_piece;
            } else {
                output.append(piece, size);
            }
            ++generated;
            if (first < 0 && !output.empty()) first = elapsed(start);
            if (i + 1 < limit) {
                const auto token_start = Clock::now();
                decode(e, &token, 1, count + i, true);
                token_decode_us += elapsed(token_start);
            }
        }
        const jlong values[]{generated,
            std::chrono::duration_cast<std::chrono::microseconds>(decode_start - start).count(),
            elapsed(decode_start), first, sampling_us, token_decode_us};
        env->SetLongArrayRegion(metrics, 0, 6, values);
        auto result = env->NewByteArray(output.size());
        if (result) {
            env->SetByteArrayRegion(result, 0, output.size(), reinterpret_cast<const jbyte *>(output.data()));
        }
        return result;
    } catch (const std::exception &error) { report(env, error); return nullptr; }
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(Reset)(JNIEnv *, jobject, jlong handle) {
    llama_memory_clear(llama_get_memory(engine(handle).context.get()), false);
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(Unload)(JNIEnv *, jobject, jlong handle) {
    engine(handle).unload();
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(Destroy)(JNIEnv *, jobject, jlong handle) {
    delete &engine(handle);
}
