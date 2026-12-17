import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:flutter/services.dart';

const _methods = MethodChannel('org.croptimum.mobile/resources');
const _events = EventChannel('org.croptimum.mobile/resource_events');

/// Flutter's Android transport for the device runtime's platform boundary.
final class AndroidResourceSource implements DeviceResourceSource {
  const AndroidResourceSource();

  @override
  Stream<ResourceSample> get events =>
      _events.receiveBroadcastStream().map(_decodeEvent);

  @override
  Future<List<ResourceSample>> sample(Set<ResourceSignal> signals) async {
    final payload = await _methods.invokeMapMethod<String, Object?>('sample', [
      for (final signal in signals) signal.name,
    ]);
    if (payload == null) throw const FormatException('Missing resource sample');
    return [
      for (final signal in signals) _decode(signal, payload[signal.name]),
    ];
  }

  ResourceSample _decodeEvent(Object? message) {
    final event = message as Map<Object?, Object?>;
    final signal = ResourceSignal.values.byName(event['signal'] as String);
    return _decode(signal, event['value']);
  }

  ResourceSample _decode(ResourceSignal signal, Object? payload) {
    if (payload == null) return ResourceSample.unknown(signal);
    if (signal == ResourceSignal.storage) {
      return ResourceSample.storage(payload as int);
    }
    if (signal == ResourceSignal.thermal) {
      final index = payload as int;
      final states = ThermalStatus.values;
      return ResourceSample.thermal(
        index >= 0 && index < states.length ? states[index] : null,
      );
    }

    final value = payload as Map<Object?, Object?>;
    return switch (signal) {
      ResourceSignal.memory => ResourceSample.memory((
        availableBytes: value['availableBytes'] as int?,
        thresholdBytes: value['thresholdBytes'] as int?,
        lowMemory: value['lowMemory'] as bool?,
        processRssBytes: value['processRssBytes'] as int?,
      )),
      ResourceSignal.power => ResourceSample.power((
        batteryPercent: value['batteryPercent'] as int?,
        charging: value['charging'] as bool?,
        batterySaver: value['batterySaver'] as bool?,
      )),
      ResourceSignal.connectivity => ResourceSample.connectivity((
        connected: value['connected'] as bool,
        networkId: value['networkId'] as int?,
        validated: value['validated'] as bool?,
        metered: value['metered'] as bool?,
      )),
      _ => throw FormatException('Unexpected Android resource signal: $signal'),
    };
  }
}
