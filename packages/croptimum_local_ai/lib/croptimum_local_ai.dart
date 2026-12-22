/// On-device language and vision inference and KV cache lifecycle.
library;

export 'package:croptimum_contracts/croptimum_contracts.dart'
    show
        SlmCancellation,
        SlmFailure,
        SlmFailureReason,
        SlmInference,
        SlmMetrics,
        SlmRequest,
        SlmResult,
        SlmRole,
        SlmSuccess;

export 'src/kv_cache/kv_events.dart';
export 'src/kv_cache/kv_ledger.dart';
export 'src/kv_cache/role_kv_controller.dart';
export 'src/kv_cache/role_kv_policy.dart';
export 'src/kv_cache/role_residency_backend.dart';
export 'src/slm/local_slm_host.dart';
export 'src/slm/model_residency_policy.dart';
export 'src/slm/role_adapter.dart';
export 'src/slm/slm_backend.dart';
export 'src/vision/decoded_image.dart';
export 'src/vision/image_decoder.dart';
export 'src/vision/image_source.dart';
export 'src/vision/inference_engine.dart';
export 'src/vision/pest_vision.dart';
export 'src/vision/tflite_leaf_image_analyzer.dart';
export 'src/vision/vision_config.dart';
export 'src/vision/vision_manifest.dart';
