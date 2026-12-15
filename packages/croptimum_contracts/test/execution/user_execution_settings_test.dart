import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('user_execution_settings');
    final settings = UserExecutionSettings(
      preference: ModePreference.hybrid,
      fallbackOrder: [ExecutionMode.cloud, ExecutionMode.mobile],
      dataSaver: true,
      sharingPolicy: const SharingPolicy(allowPhotoUpload: true),
    );
    expect(wire(settings.toJson()), json);
    expect(wire(UserExecutionSettings.fromJson(json).toJson()), json);
  });

  test('defaults keep the turn on the phone', () {
    final settings = UserExecutionSettings();
    expect(settings.preference, ModePreference.mobile);
    expect(settings.fallbackOrder, isEmpty);
    expect(settings.automaticFallback, isFalse);
    expect(settings.dataSaver, isFalse);
    expect(settings.sharingPolicy.allowPhotoUpload, isFalse);
    expect(
      wire(UserExecutionSettings.fromJson(wire(settings.toJson())).toJson()),
      wire(settings.toJson()),
    );
  });

  test('the fallback list cannot be changed afterwards', () {
    final order = [ExecutionMode.cloud];
    final settings = UserExecutionSettings(fallbackOrder: order);
    order.add(ExecutionMode.hybrid);
    expect(settings.fallbackOrder, [ExecutionMode.cloud]);
    expect(
      () => settings.fallbackOrder.add(ExecutionMode.mobile),
      throwsUnsupportedError,
    );
  });

  test('rejects a repeated fallback mode', () {
    expect(
      () => UserExecutionSettings(
        fallbackOrder: [ExecutionMode.cloud, ExecutionMode.cloud],
      ),
      throwsArgumentError,
    );
    final json = fixture('user_execution_settings')
      ..['fallbackOrder'] = ['cloud', 'cloud'];
    expect(
      () => UserExecutionSettings.fromJson(json),
      throwsDecodeAt(r'$.fallbackOrder'),
    );
  });

  test('rejects a fallback list longer than the number of modes', () {
    final json = fixture('user_execution_settings')
      ..['fallbackOrder'] = ['cloud', 'mobile', 'hybrid', 'cloud'];
    expect(
      () => UserExecutionSettings.fromJson(json),
      throwsDecodeAt(r'$.fallbackOrder'),
    );
  });

  test('rejects an unknown preference or fallback mode with its path', () {
    expect(
      () => UserExecutionSettings.fromJson(
        fixture('user_execution_settings')..['preference'] = 'edge',
      ),
      throwsDecodeAt(r'$.preference'),
    );
    expect(
      () => UserExecutionSettings.fromJson(
        fixture('user_execution_settings')..['fallbackOrder'] = ['auto'],
      ),
      throwsDecodeAt(r'$.fallbackOrder[0]'),
    );
  });

  test('rejects an unknown field, a missing field and a null', () {
    expect(
      () => UserExecutionSettings.fromJson(
        fixture('user_execution_settings')..['theme'] = 'dark',
      ),
      throwsDecodeAt(r'$.theme'),
    );
    expect(
      () => UserExecutionSettings.fromJson(
        fixture('user_execution_settings')..remove('dataSaver'),
      ),
      throwsDecodeAt(r'$.dataSaver'),
    );
    expect(
      () => UserExecutionSettings.fromJson(
        fixture('user_execution_settings')..['automaticFallback'] = null,
      ),
      throwsDecodeAt(r'$.automaticFallback'),
    );
  });

  test('reports an error inside the sharing policy with its path', () {
    final json = fixture('user_execution_settings');
    (json['sharingPolicy']! as Map<String, Object?>)['allowHistory'] = 'yes';
    expect(
      () => UserExecutionSettings.fromJson(json),
      throwsDecodeAt(r'$.sharingPolicy.allowHistory'),
    );
  });
}
