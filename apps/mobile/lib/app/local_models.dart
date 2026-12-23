/// A file the app downloads, pinned to one commit of its repository. The size
/// and hash decide whether a file is accepted, whatever the server sends.
final class PinnedFile {
  const PinnedFile({
    required this.name,
    required this.url,
    required this.sizeBytes,
    required this.sha256,
  });

  final String name;
  final String url;
  final int sizeBytes;
  final String sha256;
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

/// The Planner's LoRA adapter for [baseModel]. It writes whole plans in the
/// `plan-v1` format. For a new version, change these values together; if its
/// format differs, `WholePlanPrompt` changes with it.
const plannerAdapter = PinnedFile(
  name: 'planner-v1.gguf',
  url:
      'https://huggingface.co/croptimum/mobile-planner-lora/resolve/'
      'be89e73de4b11da5ba9733c22950d6289f1a8a0e/planner-v1.gguf',
  sizeBytes: 20212352,
  sha256: 'd72b7ff522c797f528f736d0919094d147399caae1cba08fb214b833806a5eae',
);
