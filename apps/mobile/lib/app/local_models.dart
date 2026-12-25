/// A file the app downloads, pinned to one commit of its repository. The size
/// and hash decide whether a file is accepted, whatever the server sends.
final class PinnedFile {
  const PinnedFile({
    required this.name,
    this.url,
    required this.sizeBytes,
    required this.sha256,
  });

  final String name;

  /// Null while the file is not published. It must then be copied to the phone
  /// by hand, and the download stops with an [UnpublishedFile].
  final String? url;
  final int sizeBytes;
  final String sha256;
}

/// The app needs [name], which cannot be downloaded yet.
final class UnpublishedFile implements Exception {
  const UnpublishedFile(this.name);

  final String name;

  @override
  String toString() => 'UnpublishedFile: $name must be copied by hand.';
}

/// The model all roles share. `SlmChannel.kt` holds the same file name and
/// size. Every adapter is trained for exactly this file, so changing it means
/// new adapters.
const baseModel = PinnedFile(
  name: 'Qwen_Qwen3-0.6B-Q4_K_M.gguf',
  url:
      'https://huggingface.co/bartowski/Qwen_Qwen3-0.6B-GGUF/resolve/'
      '7bcae0bc7b0606f1e948f8cdb31b98a2c10635db/Qwen_Qwen3-0.6B-Q4_K_M.gguf',
  sizeBytes: 484220320,
  sha256: '9acfc1e001311f34b4252001b626f2e466d592a42065f66571bff3790d4e1b14',
);

/// The Planner's LoRA adapter for [baseModel]: planner v5, published as version
/// 2, trained with the long instructions. It writes whole plans in the `plan-v1` format. For a new
/// version, change these values together; if its format or its instructions
/// differ, `WholePlanPrompt` or `resolvePlannerPromptStyle` changes with it.
const plannerAdapter = PinnedFile(
  name: 'planner-v2.gguf',
  url:
      'https://huggingface.co/croptimum/mobile-planner-lora/resolve/'
      'b389cd8be7176bdb5d333cd7b588710c6f3a96de/planner-v2.gguf',
  sizeBytes: 20212352,
  sha256: 'bc7cceea3e5940f8f3f2aa3f9e667bb1f1760011a3d54797e4f92a7cc6bdaa57',
);

/// The Synthesizer's adapter for rewording, trained with its short prompt. Not
/// published: used only with `CROPTIMUM_ANSWERING=false`.
const synthesizerAdapter = PinnedFile(
  name: 'synthesizer-v2-short.gguf',
  sizeBytes: 20212352,
  sha256: '8d7f974d5ee34910dc91f2f56a9bec7b88262e511d0caef0c0bfbf86c17a18c0',
);

/// The Synthesizer's adapter for answering the question (ADR 0020), trained with
/// `AnsweringPrompts.trainedSynthesizer`. It cannot do the rewording one's job.
const answeringSynthesizerAdapter = PinnedFile(
  name: 'synthesizer-v1.gguf',
  url:
      'https://huggingface.co/croptimum/mobile-synthesizer-lora/resolve/'
      '0751665bc46d8d58c27565cbb39767cf97a4e19b/synthesizer-v1.gguf',
  sizeBytes: 20212352,
  sha256: '7bcb64985af5290ffad4719169e106dd7716645460bbb34cb2eff1844d254ea7',
);

/// The Judge's adapter for rewording, the same.
const judgeAdapter = PinnedFile(
  name: 'judge-v3-short.gguf',
  sizeBytes: 20212352,
  sha256: '534952806255af6a9241e40c51b4a1806a3f9bf8d5c001dbd14d379021e2b9f9',
);

/// The Judge's adapter for answering the question (ADR 0020), trained with
/// `AnsweringPrompts.trainedJudge`.
const answeringJudgeAdapter = PinnedFile(
  name: 'judge-v1.gguf',
  url:
      'https://huggingface.co/croptimum/mobile-judge-lora/resolve/'
      '02ce32ca0dd8d1f5b2093d301d4d0d3a16a56096/judge-v1.gguf',
  sizeBytes: 20212352,
  sha256: '34a6ee76035803d9c68de458a435e35d7b7139e5546451eff7a7d0efcf4992a0',
);
