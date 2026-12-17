import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import '../../support/mode_samples.dart';

ModeConfig phase2() => ModeConfig(gatewayConfigured: true);

ModeDecision resolve({
  RequestProfile? request,
  UserExecutionSettings? settings,
  PlacementSnapshot? snapshot,
  PlanningCapability? plan,
  ModeConfig? config,
  int? allowance,
}) => ExecutionModeResolver(config ?? phase2()).resolve(
  request ?? profile(),
  settings ?? UserExecutionSettings(),
  snapshot ?? snap(),
  planning: plan ?? planning(),
  energyAllowanceMj: allowance,
);

UserExecutionSettings prefer(
  ModePreference preference, {
  List<ExecutionMode> fallback = const [],
  bool automatic = false,
  SharingPolicy sharing = shareAll,
}) => UserExecutionSettings(
  preference: preference,
  fallbackOrder: fallback,
  automaticFallback: automatic,
  sharingPolicy: sharing,
);

void expectDecision(
  ModeDecision decision, {
  required ExecutionMode? mode,
  required List<String> reasons,
  bool consent = false,
  List<String> warnings = const [],
}) {
  expect(decision.mode, mode);
  expect(decision.reasonCodes, reasons);
  expect(decision.needsConsent, consent);
  expect(decision.capabilityWarnings, warnings);
}

void main() {
  group('limits of local planning, probed with a Mobile preference', () {
    final rows = <(String, PlacementSnapshot, bool)>[
      ('battery 0.10 unplugged', snap(battery: 0.10), false),
      ('battery 0.11 unplugged', snap(battery: 0.11), true),
      ('battery 0.10 charging', snap(battery: 0.10, charging: true), true),
      ('battery 0.01 charging', snap(battery: 0.01, charging: true), true),
      ('thermal moderate', snap(thermal: ThermalLevel.moderate), true),
      ('thermal severe', snap(thermal: ThermalLevel.severe), false),
      ('thermal shutdown', snap(thermal: ThermalLevel.shutdown), false),
      ('memory just enough (1200 for a 1000 peak)', snap(memory: 1200), true),
      ('memory just short', snap(memory: 1199), false),
    ];
    for (final (name, snapshot, feasible) in rows) {
      test(name, () {
        final decision = resolve(
          settings: prefer(ModePreference.mobile),
          snapshot: snapshot,
        );
        expect(decision.mode, feasible ? ExecutionMode.mobile : isNull);
        if (!feasible) {
          expect(decision.reasonCodes, contains(ReasonCodes.cannotPlan));
        }
      });
    }

    test('an SLM that is not installed cannot plan', () {
      expectDecision(
        resolve(
          settings: prefer(ModePreference.mobile),
          plan: planning(slmInstalled: false),
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.slm_missing',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test('each failed planning check adds its own detail code', () {
      final rows = <(PlacementSnapshot, PlanningCapability?, String)>[
        (snap(memory: 1199), null, 'cannot_plan.memory'),
        (snap(thermal: ThermalLevel.severe), null, 'cannot_plan.thermal'),
        (snap(battery: 0.10), null, 'cannot_plan.battery'),
        (snap(), planning(slmInstalled: false), 'cannot_plan.slm_missing'),
        (snap(), planning(peak: null), 'cannot_plan.slm_size_unknown'),
      ];
      for (final (snapshot, plan, detail) in rows) {
        expectDecision(
          resolve(
            settings: prefer(ModePreference.mobile),
            snapshot: snapshot,
            plan: plan,
          ),
          mode: null,
          reasons: ['cannot_plan', detail, 'pref_infeasible', 'no_mode'],
        );
      }
    });

    test('several failed planning checks add several detail codes', () {
      expectDecision(
        resolve(
          settings: prefer(ModePreference.mobile),
          snapshot: snap(
            memory: 10,
            thermal: ThermalLevel.critical,
            battery: 0.02,
          ),
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.memory',
          'cannot_plan.thermal',
          'cannot_plan.battery',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test('a missing model has one detail code, whatever the readings', () {
      expectDecision(
        resolve(
          settings: prefer(ModePreference.mobile),
          snapshot: snap(memory: null, thermal: null, battery: null),
          plan: planning(slmInstalled: false),
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.slm_missing',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test('a fast path needs no SLM, memory, heat or battery', () {
      expectDecision(
        resolve(
          request: profile(fastPathEligible: true),
          settings: prefer(ModePreference.mobile),
          snapshot: snap(
            battery: 0.01,
            thermal: ThermalLevel.critical,
            memory: 1,
          ),
          plan: planning(slmInstalled: false),
        ),
        mode: ExecutionMode.mobile,
        reasons: ['pref_feasible'],
      );
    });
  });

  group('local coverage', () {
    for (final (coverage, feasible) in [(0.8, true), (0.79, false)]) {
      test('coverage $coverage', () {
        final decision = resolve(
          request: profile(localCoverage: coverage),
          settings: prefer(ModePreference.mobile),
        );
        expect(decision.mode, feasible ? ExecutionMode.mobile : isNull);
        if (!feasible) {
          expect(decision.reasonCodes, [
            'low_coverage',
            'pref_infeasible',
            'no_mode',
          ]);
        }
      });
    }
  });

  group('limits of the link, probed with a Cloud preference', () {
    final rows = <(String, PlacementSnapshot, String?)>[
      ('rtt 1500', snap(rtt: 1500.0), null),
      ('rtt 1501', snap(rtt: 1501.0), 'link_slow'),
      ('failure rate 0.30', snap(failure: 0.30), null),
      ('failure rate 0.31', snap(failure: 0.31), 'link_unreliable'),
      ('link up', snap(link: LinkState.up), null),
      ('link down', snap(link: LinkState.down), 'link_down'),
      ('link degraded', snap(link: LinkState.degraded), 'link_down'),
      ('link recovering', snap(link: LinkState.recovering), 'link_down'),
    ];
    for (final (name, snapshot, cause) in rows) {
      test(name, () {
        final decision = resolve(
          settings: prefer(ModePreference.cloud),
          snapshot: snapshot,
        );
        if (cause == null) {
          expectDecision(
            decision,
            mode: ExecutionMode.cloud,
            reasons: ['pref_feasible'],
          );
        } else {
          expectDecision(
            decision,
            mode: null,
            reasons: [cause, 'pref_infeasible', 'no_mode'],
          );
        }
      });
    }

    test('reports every link problem at once', () {
      final decision = resolve(
        settings: prefer(ModePreference.cloud),
        snapshot: snap(link: LinkState.down, rtt: 2000.0, failure: 0.5),
      );
      expect(decision.reasonCodes, [
        'link_down',
        'link_slow',
        'link_unreliable',
        'pref_infeasible',
        'no_mode',
      ]);
    });
  });

  group('sharing policy', () {
    final rows = <(String, RequestProfile, SharingPolicy)>[
      (
        'photo',
        profile(hasImage: true),
        const SharingPolicy(allowLocation: true, allowHistory: true),
      ),
      (
        'location',
        profile(hasPoint: true),
        const SharingPolicy(allowPhotoUpload: true, allowHistory: true),
      ),
      (
        'history',
        profile(historyRequested: true),
        const SharingPolicy(allowPhotoUpload: true, allowLocation: true),
      ),
    ];
    for (final (name, request, sharing) in rows) {
      test('$name forbidden makes Cloud and Hybrid infeasible', () {
        for (final preference in [
          ModePreference.cloud,
          ModePreference.hybrid,
        ]) {
          expectDecision(
            resolve(
              request: request,
              settings: prefer(preference, sharing: sharing),
            ),
            mode: null,
            reasons: ['sharing_forbids', 'pref_infeasible', 'no_mode'],
          );
        }
      });
    }

    test(
      'a request with nothing sensitive is allowed under the default policy',
      () {
        expectDecision(
          resolve(
            settings: prefer(
              ModePreference.cloud,
              sharing: const SharingPolicy(),
            ),
          ),
          mode: ExecutionMode.cloud,
          reasons: ['pref_feasible'],
        );
      },
    );

    test('allowing everything lets a full request through', () {
      expectDecision(
        resolve(
          request: profile(
            hasImage: true,
            hasPoint: true,
            historyRequested: true,
          ),
          settings: prefer(ModePreference.cloud),
        ),
        mode: ExecutionMode.cloud,
        reasons: ['pref_feasible'],
      );
    });
  });

  group('a known location', () {
    RequestProfile built(RequestFacts facts) => RequestProfileBuilder(
      registry: registryWith([]),
      config: phase2(),
    ).build(facts, planning());

    RequestFacts forecast() => RequestFacts(
      hasImage: false,
      structuredOp: 'weather.forecast',
      hasPoint: true,
    );

    test('is not shared by an operation that does not use it', () {
      final request = built(
        RequestFacts(
          hasImage: false,
          structuredOp: 'disease.lookup',
          crop: Crop.potato,
          hasPoint: true,
        ),
      );
      expect(request.hasPoint, isFalse);
      expectDecision(
        resolve(
          request: request,
          settings: prefer(
            ModePreference.cloud,
            sharing: const SharingPolicy(),
          ),
        ),
        mode: ExecutionMode.cloud,
        reasons: ['pref_feasible'],
      );
    });

    test('is forbidden for a forecast when sharing location is off', () {
      final request = built(forecast());
      expect(request.hasPoint, isTrue);
      expectDecision(
        resolve(
          request: request,
          settings: prefer(
            ModePreference.cloud,
            sharing: const SharingPolicy(),
          ),
        ),
        mode: null,
        reasons: ['sharing_forbids', 'pref_infeasible', 'no_mode'],
      );
    });

    test('is allowed for a forecast when sharing location is on', () {
      expect(
        resolve(
          request: built(forecast()),
          settings: prefer(
            ModePreference.cloud,
            sharing: const SharingPolicy(allowLocation: true),
          ),
        ).mode,
        ExecutionMode.cloud,
      );
    });
  });

  group('gateway not configured', () {
    final phase1 = ModeConfig();

    test('Cloud and Hybrid are infeasible', () {
      for (final preference in [ModePreference.cloud, ModePreference.hybrid]) {
        expectDecision(
          resolve(settings: prefer(preference), config: phase1),
          mode: null,
          reasons: ['gateway_not_configured', 'pref_infeasible', 'no_mode'],
        );
      }
    });

    test('the default settings give Mobile', () {
      expectDecision(
        resolve(config: phase1),
        mode: ExecutionMode.mobile,
        reasons: ['pref_feasible'],
      );
    });

    test('Auto gives Mobile and says why not Hybrid', () {
      expectDecision(
        resolve(settings: prefer(ModePreference.auto), config: phase1),
        mode: ExecutionMode.mobile,
        reasons: ['gateway_not_configured', 'auto_mobile'],
      );
    });

    test('a Hybrid preference falls back to Mobile with consent', () {
      expectDecision(
        resolve(
          settings: prefer(
            ModePreference.hybrid,
            fallback: [ExecutionMode.mobile],
          ),
          config: phase1,
        ),
        mode: ExecutionMode.mobile,
        consent: true,
        reasons: ['gateway_not_configured', 'pref_infeasible', 'fallback_used'],
      );
    });
  });

  group('Auto', () {
    final auto = prefer(ModePreference.auto);

    test('chooses Hybrid when it is feasible', () {
      expectDecision(
        resolve(settings: auto),
        mode: ExecutionMode.hybrid,
        reasons: ['auto_hybrid'],
      );
    });

    test('chooses Cloud when the phone cannot plan', () {
      expectDecision(
        resolve(
          settings: auto,
          snapshot: snap(thermal: ThermalLevel.severe),
        ),
        mode: ExecutionMode.cloud,
        reasons: ['cannot_plan', 'cannot_plan.thermal', 'auto_cloud'],
      );
    });

    test('chooses Cloud when planning costs more than the allowance', () {
      expectDecision(
        resolve(settings: auto, plan: planning(energyMj: 401), allowance: 400),
        mode: ExecutionMode.cloud,
        reasons: ['planning_too_costly', 'auto_cloud'],
      );
    });

    test('keeps Hybrid when planning costs exactly the allowance', () {
      expectDecision(
        resolve(settings: auto, plan: planning(energyMj: 400), allowance: 400),
        mode: ExecutionMode.hybrid,
        reasons: ['auto_hybrid'],
      );
    });

    test('does not judge energy without an allowance or an estimate', () {
      for (final decision in [
        resolve(settings: auto, plan: planning(energyMj: 5000)),
        resolve(settings: auto, allowance: 1),
      ]) {
        expect(decision.mode, ExecutionMode.hybrid);
      }
    });

    test('chooses Cloud when a fast-path turn runs on a very hot phone', () {
      expectDecision(
        resolve(
          request: profile(fastPathEligible: true),
          settings: auto,
          snapshot: snap(thermal: ThermalLevel.severe),
        ),
        mode: ExecutionMode.cloud,
        reasons: ['planning_too_costly', 'auto_cloud'],
      );
    });

    test(
      'keeps Hybrid on a fast path while the phone is only moderately hot',
      () {
        expectDecision(
          resolve(
            request: profile(fastPathEligible: true),
            settings: auto,
            snapshot: snap(thermal: ThermalLevel.moderate),
          ),
          mode: ExecutionMode.hybrid,
          reasons: ['auto_hybrid'],
        );
      },
    );

    test('chooses Mobile when the cloud is not usable', () {
      expectDecision(
        resolve(
          settings: auto,
          snapshot: snap(link: LinkState.down),
        ),
        mode: ExecutionMode.mobile,
        reasons: ['link_down', 'auto_mobile'],
      );
    });

    test('returns no mode, with every cause, when nothing is feasible', () {
      expectDecision(
        resolve(
          request: profile(localCoverage: 0.5),
          settings: auto,
          snapshot: snap(link: LinkState.down, battery: 0.05),
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.battery',
          'link_down',
          'low_coverage',
          'no_mode',
        ],
      );
    });

    test('never asks for consent', () {
      for (final snapshot in [
        snap(),
        snap(thermal: ThermalLevel.severe),
        snap(link: LinkState.down),
      ]) {
        final decision = resolve(settings: auto, snapshot: snapshot);
        expect(decision.mode, isNotNull);
        expect(decision.needsConsent, isFalse);
      }
    });
  });

  group('a fixed preference', () {
    test('that is feasible is used as it is', () {
      for (final mode in ExecutionMode.values) {
        final preference = ModePreference.values.byName(mode.name);
        expectDecision(
          resolve(settings: prefer(preference)),
          mode: mode,
          reasons: ['pref_feasible'],
        );
      }
    });

    test('ignores the fallback list when it is feasible', () {
      expectDecision(
        resolve(
          settings: prefer(
            ModePreference.mobile,
            fallback: [ExecutionMode.cloud],
          ),
        ),
        mode: ExecutionMode.mobile,
        reasons: ['pref_feasible'],
      );
    });

    test('that is infeasible takes the first feasible fallback', () {
      expectDecision(
        resolve(
          settings: prefer(
            ModePreference.cloud,
            fallback: [ExecutionMode.hybrid, ExecutionMode.mobile],
          ),
          snapshot: snap(link: LinkState.down),
        ),
        mode: ExecutionMode.mobile,
        consent: true,
        reasons: ['link_down', 'pref_infeasible', 'fallback_used'],
      );
    });

    test('skips an infeasible fallback and keeps its causes', () {
      expectDecision(
        resolve(
          request: profile(localCoverage: 0.5),
          settings: prefer(
            ModePreference.mobile,
            fallback: [ExecutionMode.cloud, ExecutionMode.hybrid],
          ),
          snapshot: snap(rtt: 3000.0),
        ),
        mode: null,
        reasons: ['low_coverage', 'link_slow', 'pref_infeasible', 'no_mode'],
      );
    });

    test('that is infeasible with an empty fallback list gives no mode', () {
      expectDecision(
        resolve(
          settings: prefer(ModePreference.cloud),
          snapshot: snap(link: LinkState.down),
        ),
        mode: null,
        reasons: ['link_down', 'pref_infeasible', 'no_mode'],
      );
    });

    test('with every fallback infeasible gives no mode', () {
      expectDecision(
        resolve(
          settings: prefer(
            ModePreference.cloud,
            fallback: [ExecutionMode.hybrid, ExecutionMode.mobile],
          ),
          request: profile(localCoverage: 0),
          snapshot: snap(link: LinkState.down),
        ),
        mode: null,
        reasons: ['link_down', 'low_coverage', 'pref_infeasible', 'no_mode'],
      );
    });
  });

  group('a Hybrid preference the phone cannot plan for', () {
    final cannotPlan = snap(battery: 0.05);

    test('goes to Cloud without consent when Cloud is feasible', () {
      expectDecision(
        resolve(settings: prefer(ModePreference.hybrid), snapshot: cannotPlan),
        mode: ExecutionMode.cloud,
        reasons: [
          'cannot_plan',
          'cannot_plan.battery',
          'pref_infeasible',
          'hybrid_cannot_plan_cloud',
        ],
      );
    });

    test('goes to Cloud before reading the fallback list', () {
      expectDecision(
        resolve(
          settings: prefer(
            ModePreference.hybrid,
            fallback: [ExecutionMode.mobile],
          ),
          snapshot: cannotPlan,
        ),
        mode: ExecutionMode.cloud,
        reasons: [
          'cannot_plan',
          'cannot_plan.battery',
          'pref_infeasible',
          'hybrid_cannot_plan_cloud',
        ],
      );
    });

    test('never reaches Cloud through the fallback list', () {
      // Cloud is feasible whenever Hybrid fails only on planning, so this rule
      // always takes the move first. Hybrid to Cloud by fallback, which would
      // be non-material, cannot happen; Cloud to Hybrid cannot either, since
      // Hybrid is feasible only if Cloud is.
      for (final automatic in [false, true]) {
        final decision = resolve(
          settings: prefer(
            ModePreference.hybrid,
            fallback: [ExecutionMode.cloud, ExecutionMode.mobile],
            automatic: automatic,
          ),
          snapshot: cannotPlan,
        );
        expect(decision.mode, ExecutionMode.cloud);
        expect(decision.reasonCodes, contains('hybrid_cannot_plan_cloud'));
        expect(decision.reasonCodes, isNot(contains('fallback_used')));
        expect(decision.needsConsent, isFalse);
      }
    });

    test('has no fallback path from Cloud to Hybrid', () {
      for (final snapshot in [snap(link: LinkState.down), snap(rtt: 5000.0)]) {
        final decision = resolve(
          settings: prefer(
            ModePreference.cloud,
            fallback: [ExecutionMode.hybrid, ExecutionMode.mobile],
          ),
          snapshot: snapshot,
        );
        expect(decision.mode, ExecutionMode.mobile);
      }
    });

    test(
      'does not ask for consent whatever the automatic fallback setting',
      () {
        for (final automatic in [false, true]) {
          final decision = resolve(
            settings: prefer(ModePreference.hybrid, automatic: automatic),
            snapshot: cannotPlan,
          );
          expect(decision.needsConsent, isFalse);
        }
      },
    );

    test('follows the fallback list when Cloud is infeasible too', () {
      expectDecision(
        resolve(
          settings: prefer(
            ModePreference.hybrid,
            fallback: [ExecutionMode.mobile],
          ),
          snapshot: snap(battery: 0.05, link: LinkState.down),
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.battery',
          'link_down',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test(
      'uses the fallback list when the link, not planning, is the problem',
      () {
        expectDecision(
          resolve(
            settings: prefer(
              ModePreference.hybrid,
              fallback: [ExecutionMode.mobile],
            ),
            snapshot: snap(link: LinkState.down),
          ),
          mode: ExecutionMode.mobile,
          consent: true,
          reasons: ['link_down', 'pref_infeasible', 'fallback_used'],
        );
      },
    );

    test('is not applied when sharing blocks Cloud', () {
      expectDecision(
        resolve(
          request: profile(hasImage: true),
          settings: prefer(
            ModePreference.hybrid,
            fallback: [ExecutionMode.mobile],
            sharing: const SharingPolicy(),
          ),
          snapshot: cannotPlan,
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.battery',
          'sharing_forbids',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test('is not applied to a Mobile or Cloud preference', () {
      expectDecision(
        resolve(settings: prefer(ModePreference.mobile), snapshot: cannotPlan),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.battery',
          'pref_infeasible',
          'no_mode',
        ],
      );
      expectDecision(
        resolve(
          settings: prefer(
            ModePreference.cloud,
            fallback: [ExecutionMode.hybrid],
          ),
        ),
        mode: ExecutionMode.cloud,
        reasons: ['pref_feasible'],
      );
    });
  });

  group('consent', () {
    test('Mobile to Hybrid or Cloud needs it unless fallback is automatic', () {
      for (final target in [ExecutionMode.hybrid, ExecutionMode.cloud]) {
        for (final automatic in [false, true]) {
          final decision = resolve(
            request: profile(localCoverage: 0.5),
            settings: prefer(
              ModePreference.mobile,
              fallback: [target],
              automatic: automatic,
            ),
          );
          expect(decision.mode, target);
          expect(
            decision.needsConsent,
            !automatic,
            reason: '$target $automatic',
          );
        }
      }
    });

    test('Hybrid or Cloud to Mobile needs it unless fallback is automatic', () {
      for (final preference in [ModePreference.hybrid, ModePreference.cloud]) {
        for (final automatic in [false, true]) {
          final decision = resolve(
            settings: prefer(
              preference,
              fallback: [ExecutionMode.mobile],
              automatic: automatic,
            ),
            snapshot: snap(link: LinkState.down),
          );
          expect(decision.mode, ExecutionMode.mobile);
          expect(decision.needsConsent, !automatic, reason: '$preference');
        }
      }
    });

    test('Hybrid to Cloud needs none', () {
      final decision = resolve(
        settings: prefer(ModePreference.hybrid),
        snapshot: snap(thermal: ThermalLevel.severe),
      );
      expect(decision.mode, ExecutionMode.cloud);
      expect(decision.needsConsent, isFalse);
    });

    test('using the preference itself needs none', () {
      for (final preference in [
        ModePreference.mobile,
        ModePreference.hybrid,
        ModePreference.cloud,
      ]) {
        expect(resolve(settings: prefer(preference)).needsConsent, isFalse);
      }
    });

    test('no mode never needs consent', () {
      final decision = resolve(
        settings: prefer(ModePreference.cloud),
        snapshot: snap(link: LinkState.down),
      );
      expect(decision.mode, isNull);
      expect(decision.needsConsent, isFalse);
    });
  });

  group('unknown readings', () {
    final mobile = prefer(ModePreference.mobile);
    final cloud = prefer(ModePreference.cloud);

    final planningRows = <(String, PlacementSnapshot, List<String>)>[
      (
        'battery',
        snap(battery: null),
        ['cannot_plan', 'cannot_plan.battery', 'snapshot_unknown_battery'],
      ),
      (
        'thermal',
        snap(thermal: null),
        ['cannot_plan', 'cannot_plan.thermal', 'snapshot_unknown_thermal'],
      ),
      (
        'memory',
        snap(memory: null),
        ['cannot_plan', 'cannot_plan.memory', 'snapshot_unknown_memory'],
      ),
      (
        'charging when the battery is low',
        snap(battery: 0.05, charging: null),
        ['cannot_plan', 'cannot_plan.battery', 'snapshot_unknown_charging'],
      ),
    ];
    for (final (name, snapshot, causes) in planningRows) {
      test('unknown $name does not satisfy local planning', () {
        expectDecision(
          resolve(settings: mobile, snapshot: snapshot),
          mode: null,
          reasons: [...causes, 'pref_infeasible', 'no_mode'],
        );
      });
    }

    test('an unknown battery and unknown charging are both reported', () {
      expectDecision(
        resolve(
          settings: mobile,
          snapshot: snap(battery: null, charging: null),
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.battery',
          'snapshot_unknown_battery',
          'snapshot_unknown_charging',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test('unknown charging is harmless while the battery is high', () {
      expect(
        resolve(settings: mobile, snapshot: snap(charging: null)).mode,
        ExecutionMode.mobile,
      );
    });

    test('charging makes an unknown battery irrelevant', () {
      expect(
        resolve(
          settings: mobile,
          snapshot: snap(battery: null, charging: true),
        ).mode,
        ExecutionMode.mobile,
      );
    });

    test('reports every unknown planning reading together', () {
      expectDecision(
        resolve(
          settings: mobile,
          snapshot: snap(memory: null, thermal: null, battery: null),
        ),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.memory',
          'snapshot_unknown_memory',
          'cannot_plan.thermal',
          'snapshot_unknown_thermal',
          'cannot_plan.battery',
          'snapshot_unknown_battery',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test('an unknown model size counts as not fitting', () {
      expectDecision(
        resolve(settings: mobile, plan: planning(peak: null)),
        mode: null,
        reasons: [
          'cannot_plan',
          'cannot_plan.slm_size_unknown',
          'pref_infeasible',
          'no_mode',
        ],
      );
    });

    test('a fast path ignores unknown readings', () {
      expect(
        resolve(
          request: profile(fastPathEligible: true),
          settings: mobile,
          snapshot: PlacementSnapshot(takenAt: DateTime.utc(2026, 12, 15)),
        ).mode,
        ExecutionMode.mobile,
      );
    });

    final cloudRows = <(String, PlacementSnapshot)>[
      ('link', snap(link: null)),
      ('rtt', snap(rtt: null)),
      ('failure_rate', snap(failure: null)),
    ];
    for (final (field, snapshot) in cloudRows) {
      test('unknown $field does not satisfy the cloud', () {
        expectDecision(
          resolve(settings: cloud, snapshot: snapshot),
          mode: null,
          reasons: ['snapshot_unknown_$field', 'pref_infeasible', 'no_mode'],
        );
      });
    }

    test('an unknown heat reading does not make planning too costly', () {
      expectDecision(
        resolve(
          request: profile(fastPathEligible: true),
          settings: prefer(ModePreference.auto),
          snapshot: snap(thermal: null),
        ),
        mode: ExecutionMode.hybrid,
        reasons: ['auto_hybrid'],
      );
    });
  });

  group('live data', () {
    final weather = {'weather.forecast'};

    test('cached weather makes Mobile feasible and adds a warning', () {
      expectDecision(
        resolve(
          request: profile(
            likelyOps: weather,
            liveDataNeeds: weather,
            cachedDataOps: weather,
          ),
          settings: prefer(ModePreference.mobile),
        ),
        mode: ExecutionMode.mobile,
        reasons: ['pref_feasible'],
        warnings: ['cached_data.weather.forecast'],
      );
    });

    test(
      'weather without a ready local implementation makes Mobile infeasible',
      () {
        expectDecision(
          resolve(
            request: profile(likelyOps: weather, liveDataNeeds: weather),
            settings: prefer(ModePreference.mobile),
          ),
          mode: null,
          reasons: ['live_data_unavailable', 'pref_infeasible', 'no_mode'],
        );
      },
    );

    test('market prices have no local answer', () {
      expectDecision(
        resolve(
          request: profile(liveDataNeeds: {'market.price'}),
          settings: prefer(ModePreference.mobile),
        ),
        mode: null,
        reasons: ['live_data_unavailable', 'pref_infeasible', 'no_mode'],
      );
    });

    test('cached data covers only the needs it can answer', () {
      expectDecision(
        resolve(
          request: profile(
            liveDataNeeds: {...weather, 'market.price'},
            cachedDataOps: weather,
          ),
          settings: prefer(ModePreference.mobile),
        ),
        mode: null,
        reasons: ['live_data_unavailable', 'pref_infeasible', 'no_mode'],
      );
    });

    test('carries a warning only when Mobile is chosen', () {
      final request = profile(
        likelyOps: weather,
        liveDataNeeds: weather,
        cachedDataOps: weather,
      );
      expect(
        resolve(
          request: request,
          settings: prefer(ModePreference.auto),
        ).capabilityWarnings,
        isEmpty,
      );
      expect(
        resolve(
          request: request,
          settings: prefer(ModePreference.auto),
          config: ModeConfig(),
        ).capabilityWarnings,
        ['cached_data.weather.forecast'],
      );
    });

    test(
      'Auto falls to Cloud, not Mobile, when live data cannot be cached',
      () {
        expectDecision(
          resolve(
            request: profile(liveDataNeeds: {'market.price'}),
            settings: prefer(ModePreference.auto),
            snapshot: snap(thermal: ThermalLevel.severe),
          ),
          mode: ExecutionMode.cloud,
          reasons: ['cannot_plan', 'cannot_plan.thermal', 'auto_cloud'],
        );
      },
    );
  });

  group('every decision', () {
    test('has a reason code and survives JSON, over many situations', () {
      final snapshots = [
        snap(),
        snap(battery: 0.05),
        snap(thermal: ThermalLevel.critical),
        snap(link: LinkState.down),
        snap(rtt: 2000.0, failure: 0.9),
        snap(memory: null, thermal: null, battery: null, link: null),
        PlacementSnapshot(takenAt: DateTime.utc(2026, 12, 15)),
      ];
      final profiles = [
        profile(),
        profile(hasImage: true, hasPoint: true),
        profile(localCoverage: 0.2),
        profile(liveDataNeeds: {'market.price'}),
        profile(fastPathEligible: true),
      ];
      final settingsList = [
        for (final preference in ModePreference.values) ...[
          prefer(preference),
          prefer(
            preference,
            fallback: [ExecutionMode.cloud, ExecutionMode.mobile],
          ),
          prefer(
            preference,
            fallback: [ExecutionMode.hybrid],
            automatic: true,
            sharing: const SharingPolicy(),
          ),
        ],
      ];
      var count = 0;
      for (final config in [ModeConfig(), phase2()]) {
        for (final snapshot in snapshots) {
          for (final request in profiles) {
            for (final settings in settingsList) {
              final decision = resolve(
                request: request,
                settings: settings,
                snapshot: snapshot,
                config: config,
              );
              expect(decision.reasonCodes, isNotEmpty);
              expect(
                decision.reasonCodes.toSet().length,
                decision.reasonCodes.length,
              );
              expect(
                ModeDecision.fromJson(decision.toJson()).toJson(),
                decision.toJson(),
              );
              count++;
            }
          }
        }
      }
      expect(count, 2 * 7 * 5 * 12);
    });

    test('is the same for the same inputs', () {
      final settings = prefer(
        ModePreference.hybrid,
        fallback: [ExecutionMode.cloud, ExecutionMode.mobile],
      );
      final snapshot = snap(battery: 0.05, link: LinkState.degraded);
      final first = resolve(settings: settings, snapshot: snapshot).toJson();
      final second = resolve(settings: settings, snapshot: snapshot).toJson();
      expect(second, first);
    });
  });
}
