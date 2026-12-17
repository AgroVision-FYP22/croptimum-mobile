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

export 'src/slm/local_slm_host.dart';
export 'src/kv_cache/role_kv_policy.dart';
export 'src/slm/model_residency_policy.dart';
export 'src/slm/slm_backend.dart';

export 'src/vision/pest_vision.dart';
