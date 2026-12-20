import '../../tasks/task_payload.dart';
import 'disease_payload.dart';
import 'guidance_payload.dart';

/// Decoders for the payloads the disease operations return.
final PayloadDecoders diseasePayloadDecoders = PayloadDecoders({
  DiseasePayload.type: DiseasePayload.fromJson,
  GuidancePayload.type: GuidancePayload.fromJson,
});
