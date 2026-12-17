import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter_test/flutter_test.dart';

KvRoleCheckpoint checkpoint(SlmRole role) => KvRoleCheckpoint(
  role: role,
  compatibilityIdentity: 'fake-model-template-and-runtime',
  tokenIds: [11, 22],
);

KvInactivePrefix inactive(SlmRole role, {required double probability}) =>
    KvInactivePrefix(
      checkpoint: checkpoint(role),
      bytes: 32,
      slots: 1,
      reuseProbability: probability,
      avoidedLatency: const Duration(milliseconds: 25),
      lastUseSequence: role.index,
    );

void main() {
  const policy = RoleKvPolicy();

  test('adapts from several retained roles to one or none', () {
    final planner = inactive(SlmRole.planner, probability: 0.2);
    final synthesis = inactive(SlmRole.synthesizer, probability: 0.9);
    final judge = inactive(SlmRole.judge, probability: 0);
    final candidates = [planner, synthesis, judge];
    expect(
      policy.selectResident(
        inactive: candidates,
        byteAllowance: 64,
        slotAllowance: 2,
      ),
      [synthesis, planner],
    );
    expect(
      policy.selectResident(
        inactive: candidates,
        byteAllowance: 64,
        slotAllowance: 1,
      ),
      [synthesis],
    );
    expect(
      policy.selectResident(
        inactive: candidates,
        byteAllowance: 31,
        slotAllowance: 2,
      ),
      isEmpty,
    );
    expect(
      policy.selectResident(
        inactive: candidates,
        byteAllowance: 64,
        slotAllowance: 2,
        allowRetention: false,
      ),
      isEmpty,
    );
  });

  test('selects the verified cache path only when it fits', () {
    final planner = checkpoint(SlmRole.planner);
    const warm = (
      latency: Duration(milliseconds: 2),
      additionalPeakBytes: 8,
      additionalSlots: 0,
    );
    const restore = (
      latency: Duration(milliseconds: 10),
      additionalPeakBytes: 100,
      additionalSlots: 1,
    );
    const prefill = (
      latency: Duration(milliseconds: 30),
      additionalPeakBytes: 32,
      additionalSlots: 1,
    );

    KvExecutionPath decide({
      SlmRole role = SlmRole.planner,
      bool isResident = false,
      int bytes = 120,
      int slots = 2,
      List<int> tokens = const [11, 22, 33],
      String? identity,
    }) => policy.chooseAtDispatch(
      role: role,
      compatibilityIdentity: identity ?? planner.compatibilityIdentity,
      promptTokens: tokens,
      availableBytes: bytes,
      availableSlots: slots,
      prefill: prefill,
      residentCheckpoint: isResident ? planner : null,
      resident: isResident ? warm : null,
      diskCheckpoint: planner,
      restore: restore,
    );

    expect(decide(isResident: true), KvExecutionPath.resident);
    expect(decide(), KvExecutionPath.restore);
    expect(decide(bytes: 80), KvExecutionPath.prefill);
    expect(decide(role: SlmRole.judge), KvExecutionPath.prefill);
    expect(decide(tokens: [11, 23, 33]), KvExecutionPath.prefill);
    expect(decide(identity: 'different-template'), KvExecutionPath.prefill);
    expect(decide(slots: 0), KvExecutionPath.unavailable);
    expect(decide(bytes: 5), KvExecutionPath.unavailable);
  });

  test('skips a compatible restore when fresh prefill is faster', () {
    final planner = checkpoint(SlmRole.planner);
    expect(
      policy.chooseAtDispatch(
        role: SlmRole.planner,
        compatibilityIdentity: planner.compatibilityIdentity,
        promptTokens: [11, 22, 34],
        availableBytes: 100,
        availableSlots: 1,
        prefill: (
          latency: const Duration(milliseconds: 5),
          additionalPeakBytes: 20,
          additionalSlots: 1,
        ),
        diskCheckpoint: planner,
        restore: (
          latency: const Duration(milliseconds: 8),
          additionalPeakBytes: 20,
          additionalSlots: 1,
        ),
      ),
      KvExecutionPath.prefill,
    );
  });
}
