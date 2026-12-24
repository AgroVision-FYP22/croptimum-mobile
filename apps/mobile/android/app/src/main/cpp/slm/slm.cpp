#include <android/log.h>
#include <cstring>
#include <ggml-backend.h>
#include <jni.h>
#include <llama.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <fstream>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace {
constexpr int batch_size = 128;
using Clock = std::chrono::steady_clock;

// Adapter slots are the roles' fixed sequence ids; slot 0 means no adapter.
constexpr int adapter_slots = 4;

struct Adapter {
    std::unique_ptr<llama_adapter_lora, decltype(&llama_adapter_lora_free)> lora{nullptr, llama_adapter_lora_free};
    float scale = 0;
};

struct Engine {
    // All native state except this flag belongs to the inference thread.
    std::atomic<bool> cancelled{false};
    int seq_max = 1; // sequences allocated by the production context
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model{nullptr, llama_model_free};
    // Destroyed after the context that uses them and before their model, which
    // would otherwise free them itself.
    std::array<Adapter, adapter_slots> adapters;
    std::unique_ptr<llama_context, decltype(&llama_free)> context{nullptr, llama_free};
    std::unique_ptr<llama_batch_ext, decltype(&llama_batch_ext_free)> batch{nullptr, llama_batch_ext_free};

    void check() const {
        if (cancelled.load()) throw std::runtime_error("Inference was cancelled");
    }
    void unload() {
        batch.reset();
        context.reset();
        for (auto &adapter : adapters) adapter = Adapter{};
        model.reset();
    }
};

Engine & engine(jlong handle) { return *reinterpret_cast<Engine *>(handle); }

void check_sequence(const Engine &e, int sequence) {
    if (!e.context || sequence < 0 ||
            sequence >= static_cast<int>(llama_n_seq_max(e.context.get())))
        throw std::runtime_error("Invalid sequence id");
}

// A single-sequence context keeps its original full clear. A multi-sequence
// context removes only the named sequence and never touches resident roles.
bool clear_sequence(Engine &e, llama_seq_id sequence) {
    auto *memory = llama_get_memory(e.context.get());
    if (e.seq_max <= 1) { llama_memory_clear(memory, false); return true; }
    return llama_memory_seq_rm(memory, sequence, -1, -1);
}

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

void decode(Engine &e, const llama_token *ids, int count, int start, bool last,
            llama_seq_id sequence = 0) {
    e.check();
    llama_batch_ext_clear(e.batch.get());
    for (int i = 0; i < count; ++i) {
        const int slot = llama_batch_ext_add_token(e.batch.get(), sequence, ids[i]);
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

// Loads ggml's CPU code for this processor, best first. ggml checks the
// processor before it runs any code from a library and returns null when an
// instruction is missing, so an older phone falls through to armv8.0. The
// levels that need SVE or SME are not used: they have not been tested here.
void load_cpu_backend() {
#ifdef CROPTIMUM_SLM_CPU_VARIANTS
    for (const char *level : {"armv8.6_1", "armv8.2_2", "armv8.2_1", "armv8.0_1"}) {
        const auto library = std::string("libggml-cpu-android_") + level + ".so";
        if (ggml_backend_load(library.c_str())) {
            __android_log_print(ANDROID_LOG_INFO, "CroptimumSlm", "CPU code: %s", level);
            return;
        }
    }
    throw std::runtime_error("No CPU code for this processor");
#endif
}
} // namespace

#define JNI_SLM(name) Java_org_croptimum_croptimum_1mobile_SlmChannel_native##name

extern "C" JNIEXPORT jlong JNICALL JNI_SLM(Create)(JNIEnv *env, jobject) {
    try {
        static std::once_flag initialized;
        std::call_once(initialized, [] {
            load_cpu_backend();
            llama_backend_init();
        });
        return reinterpret_cast<jlong>(new Engine());
    } catch (const std::exception &error) { report(env, error); return 0; }
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(SetCancelled)(JNIEnv *, jobject, jlong handle, jboolean value) {
    engine(handle).cancelled.store(value);
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(Load)(JNIEnv *env, jobject, jlong handle,
                                                 jbyteArray path, jint context_tokens, jint sequences) {
    auto &e = engine(handle);
    try {
        e.check();
        if (sequences < 1 || sequences > 4) throw std::runtime_error("Invalid sequence count");
        e.seq_max = sequences;
        auto model_params = llama_model_default_params();
        model_params.n_gpu_layers = 0;
        model_params.progress_callback = [](float, void *data) {
            return !static_cast<Engine *>(data)->cancelled.load();
        };
        model_params.progress_callback_user_data = &e;
        e.unload();  // a reload never keeps a context or adapter of the old model
        e.model.reset(llama_model_load_from_file(bytes(env, path).c_str(), model_params));
        e.check();
        if (!e.model) throw std::runtime_error("Cannot load the local GGUF model");

        auto params = llama_context_default_params();
        params.n_ctx = context_tokens;
        params.n_batch = batch_size;
        params.n_ubatch = batch_size;
        params.n_seq_max = sequences;
        if (sequences > 1) params.kv_unified = true;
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

// Loads one adapter against the resident model. llama.cpp checks that it is a
// LoRA for this architecture and that every tensor matches a base tensor.
extern "C" JNIEXPORT void JNICALL JNI_SLM(LoadAdapter)(
    JNIEnv *env, jobject, jlong handle, jint slot, jbyteArray path, jfloat scale) {
    try {
        auto &e = engine(handle);
        e.check();
        if (!e.model) throw std::runtime_error("Adapter needs a loaded model");
        // llama.cpp silently drops a zero scale.
        if (slot < 1 || slot >= adapter_slots || !std::isfinite(scale) || scale <= 0)
            throw std::runtime_error("Invalid adapter slot or scale");
        if (e.adapters[slot].lora) throw std::runtime_error("Adapter slot is already in use");
        Adapter adapter;
        adapter.lora.reset(llama_adapter_lora_init(e.model.get(), bytes(env, path).c_str()));
        if (!adapter.lora) throw std::runtime_error("Adapter does not fit the local model");
        // An activated LoRA applies only after trigger tokens, which nothing here handles.
        if (llama_adapter_get_alora_n_invocation_tokens(adapter.lora.get()) > 0)
            throw std::runtime_error("Activated LoRA adapters are not supported");
        adapter.scale = scale;
        e.adapters[slot] = std::move(adapter);
    } catch (const std::exception &error) { report(env, error); }
}

// Replaces the context's whole adapter set with the one in [slot], or with
// none for slot 0. Repeating the current choice costs nothing.
extern "C" JNIEXPORT void JNICALL JNI_SLM(SelectAdapter)(JNIEnv *env, jobject, jlong handle, jint slot) {
    try {
        auto &e = engine(handle);
        if (slot < 0 || slot >= adapter_slots) throw std::runtime_error("Invalid adapter slot");
        if (!e.context) {
            if (slot == 0) return;  // a new context starts without adapters
            throw std::runtime_error("Adapter needs a loaded context");
        }
        auto *lora = e.adapters[slot].lora.get();
        if (slot != 0 && !lora) throw std::runtime_error("Adapter is not loaded");
        float scale = e.adapters[slot].scale;
        if (llama_set_adapters_lora(e.context.get(), &lora, slot == 0 ? 0 : 1, &scale) != 0)
            throw std::runtime_error("Cannot apply the adapter");
    } catch (const std::exception &error) { report(env, error); }
}

extern "C" JNIEXPORT jintArray JNICALL JNI_SLM(Prepare)(
    JNIEnv *env, jobject, jlong handle, jbyteArray instructions, jobjectArray examples,
    jbyteArray input) {
    try {
        auto &e = engine(handle);
        e.check();
        // Alternating user and assistant contents between the system message
        // and the input.
        std::vector<std::string> contents{chat_content(env, instructions)};
        const int example_parts = env->GetArrayLength(examples);
        if (example_parts % 2 != 0) throw std::runtime_error("Incomplete prompt example");
        for (int i = 0; i < example_parts; ++i) {
            auto part = static_cast<jbyteArray>(env->GetObjectArrayElement(examples, i));
            contents.push_back(chat_content(env, part));
            env->DeleteLocalRef(part);
        }
        contents.push_back(chat_content(env, input));
        std::vector<llama_chat_message> chat{{"system", contents[0].c_str()}};
        for (size_t i = 1; i < contents.size(); ++i) {
            chat.push_back({i % 2 == 1 ? "user" : "assistant", contents[i].c_str()});
        }
        const auto *tmpl = llama_model_chat_template(e.model.get(), nullptr);
        if (!tmpl) throw std::runtime_error("Model has no embedded chat template");
        const int length = llama_chat_apply_template(tmpl, chat.data(), chat.size(), true, nullptr, 0);
        if (length <= 0) throw std::runtime_error("Cannot render the model chat template");
        std::string rendered(length + 1, '\0');
        if (llama_chat_apply_template(tmpl, chat.data(), chat.size(), true, rendered.data(), rendered.size()) != length) {
            throw std::runtime_error("Chat template returned an inconsistent size");
        }
        rendered.resize(length);
        // The helper ignores template options. Qwen3 answers directly only
        // after the empty reasoning block its template adds for
        // enable_thinking=false; without it, constrained output is unreliable.
        if (std::strstr(tmpl, "enable_thinking")) rendered += "<think>\n\n</think>\n\n";
        const auto *vocab = llama_model_get_vocab(e.model.get());
        const int needed = llama_tokenize(vocab, rendered.data(), rendered.size(), nullptr, 0, false, true);
        if (needed >= 0) throw std::runtime_error("Cannot tokenize the local prompt");
        std::vector<llama_token> ids(-needed);
        const int count = llama_tokenize(vocab, rendered.data(), rendered.size(), ids.data(), ids.size(), false, true);
        if (count <= 0) throw std::runtime_error("Cannot tokenize the local prompt");
        ids.resize(count);
        // Some templates, such as LFM2's, begin with bos_token. The ChatML
        // helper does not render that Jinja expression, so add the token here.
        // Qwen3 names a BOS token but neither its template nor its
        // add_bos_token setting uses it.
        const auto bos = llama_vocab_bos(vocab);
        const bool wants_bos = llama_vocab_get_add_bos(vocab) || std::strstr(tmpl, "bos_token");
        if (wants_bos && bos >= 0 && ids.front() != bos) ids.insert(ids.begin(), bos);
        auto result = env->NewIntArray(ids.size());
        if (result) env->SetIntArrayRegion(result, 0, ids.size(), ids.data());
        return result;
    } catch (const std::exception &error) { report(env, error); return nullptr; }
}

extern "C" JNIEXPORT jbyteArray JNICALL JNI_SLM(Generate)(
    JNIEnv *env, jobject, jlong handle, jintArray input, jint limit, jboolean json,
    jbyteArray custom_grammar, jlongArray metrics, jint reused, jint sequence, jint copy_from,
    jint split) {
    try {
        auto &e = engine(handle);
        e.check();
        const int count = env->GetArrayLength(input);
        if (count < 1 || limit < 1 || reused < 0 || reused >= count ||
                static_cast<int64_t>(count) + limit > llama_n_ctx(e.context.get())) {
            throw std::runtime_error("Prompt exceeds context capacity");
        }
        check_sequence(e, sequence);
        if (copy_from >= 0) {
            check_sequence(e, copy_from);
            if (copy_from == sequence || reused < 1)
                throw std::runtime_error("Invalid resident source");
        }
        std::vector<llama_token> ids(count);
        env->GetIntArrayRegion(input, 0, count, ids.data());
        if (env->ExceptionCheck()) return nullptr;
        const auto *vocab = llama_model_get_vocab(e.model.get());
        std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> grammar(nullptr, llama_sampler_free);
        if (json || custom_grammar) {
            const auto rules = custom_grammar ? bytes(env, custom_grammar) : json_grammar;
            grammar.reset(llama_sampler_init_grammar(vocab, rules.c_str(), "root"));
            if (!grammar) throw std::runtime_error("Cannot initialize output grammar");
        }
        std::vector<llama_token_data> candidates;
        const int vocabulary_size = llama_vocab_n_tokens(vocab);
        const auto start = Clock::now();
        auto *memory = llama_get_memory(e.context.get());
        if (copy_from >= 0) {
            // Copy a complete resident sequence into the working sequence; the
            // source is never decoded into and is verified unchanged.
            const auto source_min = llama_memory_seq_pos_min(memory, copy_from);
            const auto source_max = llama_memory_seq_pos_max(memory, copy_from);
            if (source_max != reused - 1) throw std::runtime_error("Resident source position mismatch");
            if (!llama_memory_seq_rm(memory, sequence, -1, -1))
                throw std::runtime_error("Cannot clear the working sequence");
            llama_memory_seq_cp(memory, copy_from, sequence, -1, -1);
            if (llama_memory_seq_pos_max(memory, sequence) != reused - 1 ||
                    llama_memory_seq_pos_min(memory, copy_from) != source_min ||
                    llama_memory_seq_pos_max(memory, copy_from) != source_max)
                throw std::runtime_error("Resident copy position mismatch");
        } else if (reused > 0 && llama_memory_seq_pos_max(memory, sequence) != reused - 1) {
            throw std::runtime_error("Checkpoint position mismatch");
        } else if (reused == 0 && e.seq_max > 1 && !clear_sequence(e, sequence)) {
            throw std::runtime_error("Cannot clear the working sequence");
        }
        // A full prefill may be cut at the fixed-prefix boundary so that its
        // batches equal those of the checkpoint and resident paths. Batch
        // boundaries change floating-point results, so equal boundaries are
        // what makes the cache paths comparable to full prefill.
        const auto prefill_range = [&](int from, int to) {
            for (int i = from; i < to; i += batch_size) {
                const int size = std::min(batch_size, to - i);
                decode(e, ids.data() + i, size, i, i + size == count, sequence);
            }
        };
        if (reused == 0 && split > 0 && split < count) {
            prefill_range(0, split);
            prefill_range(split, count);
        } else {
            prefill_range(reused, count);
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
                decode(e, &token, 1, count + i, true, sequence);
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

// Clears the working sequence 0 only; resident role sequences survive.
extern "C" JNIEXPORT void JNICALL JNI_SLM(Reset)(JNIEnv *, jobject, jlong handle) {
    auto &e = engine(handle);
    if (e.context) clear_sequence(e, 0);
}

// Multi-sequence calls are exposed only through the debuggable research probe.
extern "C" JNIEXPORT jintArray JNICALL JNI_SLM(MultiConfigure)(
    JNIEnv *env, jobject, jlong handle, jint capacity, jint sequence_limit) {
    try {
        auto &e = engine(handle);
        if (!e.model || capacity < 512 || capacity > 4096 ||
            sequence_limit < 3 || sequence_limit > 4)
            throw std::runtime_error("Invalid probe context capacity");
        e.batch.reset();
        e.context.reset();
        e.seq_max = sequence_limit;
        auto params = llama_context_default_params();
        params.n_ctx = capacity;
        params.n_batch = batch_size;
        params.n_ubatch = batch_size;
        params.n_seq_max = sequence_limit;
        params.kv_unified = true;
        params.n_threads = 2;
        params.n_threads_batch = 2;
        params.abort_callback = [](void *data) {
            return static_cast<Engine *>(data)->cancelled.load();
        };
        params.abort_callback_data = &e;
        e.context.reset(llama_init_from_model(e.model.get(), params));
        if (!e.context) throw std::runtime_error("Cannot allocate probe context");
        e.batch.reset(llama_batch_ext_init(e.context.get()));
        if (!e.batch) throw std::runtime_error("Cannot allocate probe batch");
        const jint values[] = {
            static_cast<jint>(llama_n_ctx(e.context.get())),
            static_cast<jint>(llama_n_ctx_seq(e.context.get())),
            static_cast<jint>(llama_n_seq_max(e.context.get())),
        };
        auto result = env->NewIntArray(3);
        if (result) env->SetIntArrayRegion(result, 0, 3, values);
        return result;
    } catch (const std::exception &error) { report(env, error); return nullptr; }
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(MultiPrefill)(
    JNIEnv *env, jobject, jlong handle, jint sequence, jintArray tokens) {
    try {
        auto &e = engine(handle);
        const int count = env->GetArrayLength(tokens);
        if (!e.context || sequence < 0 || sequence >= static_cast<int>(llama_n_seq_max(e.context.get())) || count < 1 ||
            count >= static_cast<int>(llama_n_ctx(e.context.get())))
            throw std::runtime_error("Invalid sequence or prefix");
        std::vector<llama_token> ids(count);
        env->GetIntArrayRegion(tokens, 0, count, ids.data());
        if (env->ExceptionCheck()) return;
        for (int i = 0; i < count; i += batch_size)
            decode(e, ids.data() + i, std::min(batch_size, count - i), i, false, sequence);
    } catch (const std::exception &error) { report(env, error); }
}

extern "C" JNIEXPORT jintArray JNICALL JNI_SLM(MultiPositions)(
    JNIEnv *env, jobject, jlong handle, jint sequence) {
    try {
        auto &e = engine(handle);
        if (!e.context || sequence < 0 || sequence >= static_cast<int>(llama_n_seq_max(e.context.get())))
            throw std::runtime_error("Invalid probe sequence");
        auto memory = llama_get_memory(e.context.get());
        const jint values[] = {llama_memory_seq_pos_min(memory, sequence),
                               llama_memory_seq_pos_max(memory, sequence)};
        auto result = env->NewIntArray(2);
        if (result) env->SetIntArrayRegion(result, 0, 2, values);
        return result;
    } catch (const std::exception &error) { report(env, error); return nullptr; }
}

extern "C" JNIEXPORT jboolean JNICALL JNI_SLM(MultiEvict)(
    JNIEnv *env, jobject, jlong handle, jint sequence) {
    try {
        auto &e = engine(handle);
        if (!e.context || sequence < 0 || sequence >= static_cast<int>(llama_n_seq_max(e.context.get())))
            throw std::runtime_error("Invalid probe sequence");
        return llama_memory_seq_rm(llama_get_memory(e.context.get()), sequence, -1, -1);
    } catch (const std::exception &error) { report(env, error); return false; }
}

extern "C" JNIEXPORT jboolean JNICALL JNI_SLM(MultiTrim)(
    JNIEnv *env, jobject, jlong handle, jint sequence, jint prefix) {
    try {
        auto &e = engine(handle);
        if (!e.context || sequence < 0 || sequence >= static_cast<int>(llama_n_seq_max(e.context.get())) || prefix < 1)
            throw std::runtime_error("Invalid probe trim");
        return llama_memory_seq_rm(llama_get_memory(e.context.get()), sequence, prefix, -1);
    } catch (const std::exception &error) { report(env, error); return false; }
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(MultiCopy)(
    JNIEnv *env, jobject, jlong handle, jint source, jint target) {
    try {
        auto &e = engine(handle);
        if (!e.context || source < 0 || target < 0 || source == target ||
            source >= static_cast<int>(llama_n_seq_max(e.context.get())) ||
            target >= static_cast<int>(llama_n_seq_max(e.context.get())))
            throw std::runtime_error("Invalid probe copy");
        llama_memory_seq_cp(llama_get_memory(e.context.get()), source, target, -1, -1);
    } catch (const std::exception &error) { report(env, error); }
}

extern "C" JNIEXPORT jintArray JNICALL JNI_SLM(MultiGenerate)(
    JNIEnv *env, jobject, jlong handle, jint sequence, jintArray tokens,
    jint prefix, jboolean resident, jint limit) {
    try {
        auto &e = engine(handle);
        const int count = env->GetArrayLength(tokens);
        if (!e.context || sequence < 0 || sequence >= static_cast<int>(llama_n_seq_max(e.context.get())) || prefix < 1 ||
            prefix >= count || limit < 1 ||
            static_cast<int64_t>(count) + limit > llama_n_ctx_seq(e.context.get()))
            throw std::runtime_error("Invalid multi-sequence prompt");
        std::vector<llama_token> ids(count), output;
        env->GetIntArrayRegion(tokens, 0, count, ids.data());
        if (env->ExceptionCheck()) return nullptr;
        auto memory = llama_get_memory(e.context.get());
        if (!resident) {
            if (!llama_memory_seq_rm(memory, sequence, -1, -1))
                throw std::runtime_error("Cannot clear reference sequence");
            for (int i = 0; i < prefix; i += batch_size)
                decode(e, ids.data() + i, std::min(batch_size, prefix - i), i, false, sequence);
        } else if (llama_memory_seq_pos_max(memory, sequence) != prefix - 1) {
            throw std::runtime_error("Resident prefix position mismatch");
        }
        for (int i = prefix; i < count; i += batch_size) {
            const int size = std::min(batch_size, count - i);
            decode(e, ids.data() + i, size, i, i + size == count, sequence);
        }
        std::vector<llama_token_data> candidates;
        const auto *vocab = llama_model_get_vocab(e.model.get());
        for (int i = 0; i < limit; ++i) {
            e.check();
            const auto token = sample(e, nullptr, llama_vocab_n_tokens(vocab), candidates);
            output.push_back(token);
            if (llama_vocab_is_eog(vocab, token)) break;
            if (i + 1 < limit) decode(e, &token, 1, count + i, true, sequence);
        }
        auto result = env->NewIntArray(output.size());
        if (result) env->SetIntArrayRegion(result, 0, output.size(), output.data());
        return result;
    } catch (const std::exception &error) { report(env, error); return nullptr; }
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(MultiRelease)(
    JNIEnv *, jobject, jlong handle) {
    auto &e = engine(handle);
    e.batch.reset();
    e.context.reset();
}

// Decodes a fixed prefix alone into [sequence] and returns the size in bytes of
// the complete state llama.cpp would save for it.
extern "C" JNIEXPORT jlong JNICALL JNI_SLM(PrefillFixedPrefix)(
    JNIEnv *env, jobject, jlong handle, jintArray tokens, jint sequence) {
    try {
        auto &e = engine(handle);
        check_sequence(e, sequence);
        const int count = env->GetArrayLength(tokens);
        if (count < 1 || count >= static_cast<int>(llama_n_ctx(e.context.get())))
            throw std::runtime_error("Invalid prefix length");
        std::vector<llama_token> ids(count);
        env->GetIntArrayRegion(tokens, 0, count, ids.data());
        if (env->ExceptionCheck()) return 0;
        if (!clear_sequence(e, sequence)) throw std::runtime_error("Cannot clear the prefix sequence");
        for (int i = 0; i < count; i += batch_size)
            decode(e, ids.data() + i, std::min(batch_size, count - i), i, false, sequence);
        const auto size = llama_state_seq_get_size(e.context.get(), sequence);
        if (!size) throw std::runtime_error("Cannot measure the prefix state");
        return static_cast<jlong>(size);
    } catch (const std::exception &error) { report(env, error); return 0; }
}

// Saves the complete state of the prefix that PrefillFixedPrefix left in
// [sequence].
extern "C" JNIEXPORT jlong JNICALL JNI_SLM(SaveFixedPrefix)(
    JNIEnv *env, jobject, jlong handle, jintArray tokens, jbyteArray path, jint sequence) {
    try {
        auto &e = engine(handle);
        check_sequence(e, sequence);
        const int count = env->GetArrayLength(tokens);
        auto memory = llama_get_memory(e.context.get());
        if (count < 1 || llama_memory_seq_pos_max(memory, sequence) != count - 1)
            throw std::runtime_error("The prefix to save is not in the sequence");
        std::vector<llama_token> ids(count);
        env->GetIntArrayRegion(tokens, 0, count, ids.data());
        if (env->ExceptionCheck()) return 0;
        const auto filename = bytes(env, path);
        const auto saved = llama_state_seq_save_file(
            e.context.get(), filename.c_str(), sequence, ids.data(), ids.size());
        if (!saved) throw std::runtime_error("Native state save failed");
        std::ofstream positions(filename + ".pos", std::ios::trunc);
        positions << llama_memory_seq_pos_min(memory, sequence) << " "
                  << llama_memory_seq_pos_max(memory, sequence);
        positions.close();
        if (!positions) throw std::runtime_error("Cannot save probe positions");
        return static_cast<jlong>(saved);
    } catch (const std::exception &error) { report(env, error); return 0; }
}

// Restores a verified prefix into [sequence]. Only that sequence is cleared.
extern "C" JNIEXPORT jlong JNICALL JNI_SLM(RestoreFixedPrefix)(
    JNIEnv *env, jobject, jlong handle, jintArray tokens, jbyteArray path, jint sequence) {
    auto &e = engine(handle);
    try {
        const int count = env->GetArrayLength(tokens);
        if (count < 1 || count >= static_cast<int>(llama_n_ctx(e.context.get())))
            throw std::runtime_error("Invalid prefix length");
        check_sequence(e, sequence);
        std::vector<llama_token> expected(count), actual(count);
        env->GetIntArrayRegion(tokens, 0, count, expected.data());
        if (env->ExceptionCheck()) return 0;
        auto memory = llama_get_memory(e.context.get());
        if (!clear_sequence(e, sequence)) throw std::runtime_error("Cannot clear the restore sequence");
        size_t actual_count = 0;
        const auto filename = bytes(env, path);
        int saved_min = -1, saved_max = -1;
        std::ifstream positions(filename + ".pos");
        if (!(positions >> saved_min >> saved_max))
            throw std::runtime_error("Missing probe positions");
        const auto read = llama_state_seq_load_file(
            e.context.get(), filename.c_str(), sequence,
            actual.data(), actual.size(), &actual_count);
        if (!read) {
            clear_sequence(e, sequence);
            throw std::runtime_error("Native state load returned zero");
        }
        if (actual_count != expected.size() || actual != expected) {
            clear_sequence(e, sequence);
            return 0;
        }
        const auto min_pos = llama_memory_seq_pos_min(memory, sequence);
        const auto max_pos = llama_memory_seq_pos_max(memory, sequence);
        if (min_pos != saved_min || max_pos != saved_max || max_pos != count - 1) {
            clear_sequence(e, sequence);
            throw std::runtime_error("Restored positions min=" + std::to_string(min_pos) +
                " max=" + std::to_string(max_pos) + " savedMin=" +
                std::to_string(saved_min) + " savedMax=" + std::to_string(saved_max));
        }
        return static_cast<jlong>(read);
    } catch (const std::exception &error) {
        if (e.context) clear_sequence(e, sequence);
        report(env, error);
        return 0;
    }
}

extern "C" JNIEXPORT jintArray JNICALL JNI_SLM(ProbeGenerate)(
    JNIEnv *env, jobject, jlong handle, jintArray tokens, jint prefix,
    jboolean restored, jint limit) {
    try {
        auto &e = engine(handle);
        const int count = env->GetArrayLength(tokens);
        if (prefix < 1 || prefix >= count || limit < 1 ||
                static_cast<int64_t>(count) + limit > llama_n_ctx(e.context.get()))
            throw std::runtime_error("Invalid probe prompt");
        std::vector<llama_token> ids(count), output;
        env->GetIntArrayRegion(tokens, 0, count, ids.data());
        if (env->ExceptionCheck()) return nullptr;
        if (!restored) {
            llama_memory_clear(llama_get_memory(e.context.get()), false);
            for (int i = 0; i < prefix; i += batch_size)
                decode(e, ids.data() + i, std::min(batch_size, prefix - i), i, false);
        } else if (llama_memory_seq_pos_max(llama_get_memory(e.context.get()), 0) != prefix - 1) {
            throw std::runtime_error("Restored prefix position mismatch");
        }
        for (int i = prefix; i < count; i += batch_size) {
            const int size = std::min(batch_size, count - i);
            decode(e, ids.data() + i, size, i, i + size == count);
        }
        std::vector<llama_token_data> candidates;
        const auto *vocab = llama_model_get_vocab(e.model.get());
        for (int i = 0; i < limit; ++i) {
            e.check();
            const auto token = sample(e, nullptr, llama_vocab_n_tokens(vocab), candidates);
            output.push_back(token);
            if (llama_vocab_is_eog(vocab, token)) break;
            if (i + 1 < limit) decode(e, &token, 1, count + i, true);
        }
        auto result = env->NewIntArray(output.size());
        if (result) env->SetIntArrayRegion(result, 0, output.size(), output.data());
        return result;
    } catch (const std::exception &error) { report(env, error); return nullptr; }
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(Unload)(JNIEnv *, jobject, jlong handle) {
    engine(handle).unload();
}

extern "C" JNIEXPORT void JNICALL JNI_SLM(Destroy)(JNIEnv *, jobject, jlong handle) {
    delete &engine(handle);
}
