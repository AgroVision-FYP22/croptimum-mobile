import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'android_pest_services.dart';

final class PestController {
  PestController(this._device, PestAgent agent) {
    _operations.register(_identify, agent.identify);
    _operations.register(_lookup, agent.lookup);
  }

  static const _identify = LocalOperation<PestIdentifyRequest, PestResult>(
    'pest.identify',
  );
  static const _lookup = LocalOperation<PestLookupRequest, PestResult>(
    'pest.lookup',
  );

  final AndroidPestServices _device;
  final _operations = LocalOperationRegistry();

  Future<bool> available() => _device.available();
  Future<PestPhoto?> selectPhoto() => _device.pickPhoto();

  Future<PestResult> identify(PestPhoto photo, String question) => _operations
      .run(_identify, PestIdentifyRequest(photo: photo, question: question));

  Future<PestResult> lookup(String name, String question) => _operations.run(
    _lookup,
    PestLookupRequest(name: name, question: question),
  );
}
