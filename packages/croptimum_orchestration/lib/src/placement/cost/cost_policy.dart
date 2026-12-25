import 'dart:math';

import 'cost_policy_config.dart';
import 'link_history.dart';

/// A way to run a question. The names match the Python copy.
enum StartChoice {
  /// The whole question in the cloud.
  cloudTurn('cloud/C', StepPlace.cloud, hybrid: false),

  /// The phone keeps the question and plans it.
  phonePlan('hybrid/L', StepPlace.phone, hybrid: true),

  /// Nothing goes to the cloud.
  phoneOnly('mobile/L', StepPlace.phone, hybrid: false),

  /// The phone keeps the question and the cloud plans it.
  cloudPlan('hybrid/C', StepPlace.cloud, hybrid: true);

  const StartChoice(this.key, this.planner, {required this.hybrid});

  final String key;
  final StepPlace planner;
  final bool hybrid;
}

/// What the phone knows at one moment of a turn.
final class TurnSituation {
  const TurnSituation({
    required this.kind,
    required this.looksHard,
    required this.phoneModelAllowed,
    required this.linkUp,
    required this.roundTripSeconds,
    required this.uploadMbps,
    this.photoBytes = 0,
    this.heatFactor = 1,
    this.coldRoles = const {},
    this.elapsedSeconds = 0,
    this.drops = 0,
    this.startedOffline = false,
    this.plannedBy,
    this.reported = const {},
    this.planFailed = false,
    this.hybrid = true,
  });

  final TopicKind kind;

  /// Whether a fixed rule found a sign of a hard question.
  final bool looksHard;

  /// Whether memory, battery and heat let the phone's language model run.
  final bool phoneModelAllowed;
  final bool linkUp;
  final double roundTripSeconds;
  final double uploadMbps;

  /// The size of a photo that a cloud task would send, or 0.
  final double photoBytes;

  /// How much slower the phone model is because of heat. 1 is normal.
  final double heatFactor;

  /// The phone roles whose prompt is not loaded.
  final Set<TurnStep> coldRoles;

  /// Seconds since the farmer sent the question.
  final double elapsedSeconds;

  /// Lost links in this question, one for starting offline included.
  final int drops;
  final bool startedOffline;

  /// Where the plan was made. Null before that.
  final StepPlace? plannedBy;

  /// The phone specialists that said they could not do the job.
  final Set<TurnStep> reported;

  /// Whether the phone's Planner visibly failed.
  final bool planFailed;

  /// Whether steps of this turn may run in the cloud.
  final bool hybrid;
}

/// What one step costs at one place.
typedef _Option = ({double seconds, double tokens, double loss});

/// Chooses where each step of a turn runs, by the lowest expected cost:
///
/// `seconds + tokenWeight × tokens / 1000 + stepLossWeight × loss of a plan or
/// specialist + answerLossWeight × loss of the text + lateWeight × seconds over
/// 30`.
///
/// It is a pure calculation on [TurnSituation] and [LinkHistory]: it calls no
/// model, reads no clock and changes nothing. It knows nothing of consent or
/// privacy; the caller removes what is not allowed and never adds it back.
///
/// The Synthesizer and the Judge are one step at one place (ADR 0027). The
/// Python copy is `evaluation/placement_policy/policy_reference.py`; the two
/// must give the same answers.
final class CostPolicy {
  const CostPolicy(this.config, this.history);

  final CostPolicyConfig config;
  final LinkHistory history;

  static const _planLoss = 0.65;
  static const _specialistLoss = 0.7;
  static const _targetSeconds = 30.0;

  /// The chance that the question is hard, from its signs and from how the
  /// phone's Planner did.
  double chanceHard(TurnSituation x) {
    final share = config.hardShare;
    final ifHard = x.looksHard ? config.signRecall : 1 - config.signRecall;
    final ifEasy = x.looksHard ? config.signFalse : 1 - config.signFalse;
    final p = share * ifHard / (share * ifHard + (1 - share) * ifEasy);
    var odds = p / (1 - p);
    final table = config.kinds[x.kind]!;
    final plan = table.success[TurnStep.planner]![StepPlace.phone]!;
    final says = table.reports[TurnStep.planner]!;
    final easyFails = (1 - plan.easy) * says.easy;
    final hardFails = (1 - plan.hard) * says.hard;
    if (x.planFailed) {
      odds *= hardFails / max(easyFails, 1e-6);
    } else if (x.plannedBy == StepPlace.phone) {
      odds *= (1 - hardFails) / (1 - easyFails);
    }
    return odds / (1 + odds);
  }

  /// How long a lost link is expected to stay lost.
  double expectedOutage(TurnSituation x) => _link(x).outage;

  /// The cost of every way to run the question, before it is planned. A way
  /// that needs the phone model is left out when the model may not run.
  Map<StartChoice, double> startCosts(TurnSituation x) {
    final table = config.kinds[x.kind]!;
    final seconds = table.cloudSeconds;
    final link = _link(x);
    final hard = chanceHard(x);
    final offline = x.linkUp ? 0.0 : link.outage;

    final upload =
        (x.photoBytes + 2000) * 8 / (x.uploadMbps * 1e6) + x.roundTripSeconds;
    final odds = _expm1(min(link.dropRate * upload, 3));
    final lostShare =
        link.outage * link.dropRate / (1 + link.outage * link.dropRate);
    final cloudTime =
        upload +
        min(1.0, odds) * (upload / 2 + link.outage) +
        seconds[TurnStep.planner]! +
        table.specialists.map((step) => seconds[step]!).reduce(max) +
        seconds[TurnStep.synthesizer]! +
        seconds[TurnStep.judge]! +
        min(1.0, lostShare) * link.outage +
        offline;
    final cloudLoss = [
      TurnStep.planner,
      ...table.specialists,
    ].fold(0.0, (sum, step) => sum + _stepLoss(x, step, StepPlace.cloud, hard));
    final cloudTokens = table.cloudTokens.values.reduce((a, b) => a + b);
    final wholeCloud =
        cloudTime +
        config.tokenWeight * cloudTokens / 1000 +
        config.stepLossWeight * cloudLoss +
        config.answerLossWeight * _textLoss(x, StepPlace.cloud, hard) +
        config.lateWeight * max(0.0, cloudTime - _targetSeconds);

    final plan = table.success[TurnStep.planner]!;
    final says = table.reports[TurnStep.planner]!;
    final easyFails = (1 - plan[StepPlace.phone]!.easy) * says.easy;
    final hardFails = (1 - plan[StepPlace.phone]!.hard) * says.hard;
    final phonePlanFails = (1 - hard) * easyFails + hard * hardFails;

    double phoneOwned(StartChoice choice) {
      final place = choice.planner;
      final onPhone = place == StepPlace.phone;
      final planning = _options(
        x,
        TurnStep.planner,
        hard,
        waits: !x.linkUp && !onPhone,
        rerun: false,
      )[place]!;
      final fails = onPhone ? phonePlanFails : 0.0;
      // A phone plan that does not fail makes a hard question less likely.
      final after = onPhone
          ? hard * (1 - hardFails) / (1 - phonePlanFails)
          : hard;
      final planned = config.phoneOverheadSeconds + planning.seconds;
      final y = _at(x, planned);
      var slowest = 0.0;
      var other = 0.0;
      for (final step in table.specialists) {
        final options = _options(
          y,
          step,
          after,
          waits: !x.linkUp,
          rerun: choice.hybrid,
        );
        double cost(_Option o) =>
            o.seconds +
            config.tokenWeight * o.tokens / 1000 +
            config.stepLossWeight * o.loss;
        final best = choice.hybrid
            ? options.values.reduce((a, b) => cost(b) < cost(a) ? b : a)
            : options[StepPlace.phone]!;
        slowest = max(slowest, best.seconds);
        other +=
            config.tokenWeight * best.tokens / 1000 +
            config.stepLossWeight * best.loss;
      }
      final ending = _ending(
        x,
        after,
        elapsed: planned + slowest,
        hybrid: choice.hybrid,
      );
      final silent =
          _planLoss *
          ((1 - hard) * (1 - plan[place]!.easy) +
              hard * (1 - plan[place]!.hard) -
              fails);
      return planned +
          config.tokenWeight * planning.tokens / 1000 +
          config.stepLossWeight * max(0.0, silent) +
          fails * wholeCloud +
          (1 - fails) *
              (slowest +
                  other +
                  min(ending.pair ?? ending.facts, ending.facts));
    }

    return {
      StartChoice.cloudTurn: wholeCloud,
      if (x.phoneModelAllowed)
        for (final choice in const [
          StartChoice.phonePlan,
          StartChoice.phoneOnly,
        ])
          choice: phoneOwned(choice),
      StartChoice.cloudPlan: phoneOwned(StartChoice.cloudPlan),
    };
  }

  /// The cheapest of [allowed], or null when none can run.
  StartChoice? start(
    TurnSituation x, {
    Set<StartChoice> allowed = const {...StartChoice.values},
  }) => cheapestStart(startCosts(x), allowed);

  /// The cheapest entry of [costs] that is [allowed]. Staying on the phone wins
  /// a tie with sharing the work, because it needs no cloud.
  static StartChoice? cheapestStart(
    Map<StartChoice, double> costs,
    Set<StartChoice> allowed,
  ) {
    StartChoice? best;
    for (final choice in costs.keys) {
      if (!allowed.contains(choice)) continue;
      if (best == null || costs[choice]! < costs[best]!) best = choice;
    }
    final alone = allowed.contains(StartChoice.phoneOnly)
        ? costs[StartChoice.phoneOnly]
        : null;
    return best == StartChoice.phonePlan &&
            alone != null &&
            alone <= costs[best]! + 1e-9
        ? StartChoice.phoneOnly
        : best;
  }

  /// Where the specialists run. Two are placed together, because they run side
  /// by side and only the slower one adds time. A step in [phoneOnly] may not
  /// go to the cloud, so it has no cloud option and no second run there.
  Map<TurnStep, StepPlace> specialists(
    TurnSituation x, {
    Set<TurnStep> phoneOnly = const {},
  }) {
    final steps = config.kinds[x.kind]!.specialists.toList();
    if (!x.hybrid) return {for (final step in steps) step: StepPlace.phone};
    if (steps.length == 1) {
      final step = steps.single;
      return {
        step: phoneOnly.contains(step)
            ? StepPlace.phone
            : _best(x, step, rerun: true),
      };
    }
    final hard = chanceHard(x);
    Map<StepPlace, _Option> options(TurnStep step) {
      final barred = phoneOnly.contains(step);
      final all = _options(x, step, hard, waits: !x.linkUp, rerun: !barred);
      return barred ? {StepPlace.phone: all[StepPlace.phone]!} : all;
    }

    final [first, second] = [for (final step in steps) options(step)];
    var lowest = double.infinity;
    late Map<TurnStep, StepPlace> chosen;
    for (final MapEntry(key: i, value: a) in first.entries) {
      for (final MapEntry(key: j, value: b) in second.entries) {
        final cost = _cost(x, steps.first, (
          seconds: max(a.seconds, b.seconds),
          tokens: a.tokens + b.tokens,
          loss: a.loss + b.loss,
        ));
        if (cost < lowest) {
          lowest = cost;
          chosen = {steps.first: i, steps.last: j};
        }
      }
    }
    return chosen;
  }

  /// Whether a phone specialist that ended is run once more in the cloud.
  bool runsAgainInCloud(TurnSituation x, TurnStep step) =>
      x.hybrid && x.linkUp && x.reported.contains(step);

  /// Where the Synthesizer and the Judge both run, or [StepPlace.facts] for the
  /// checked facts alone. Outside a hybrid turn the cloud is not considered.
  StepPlace answer(TurnSituation x) {
    final ending = _ending(
      x,
      chanceHard(x),
      elapsed: x.elapsedSeconds,
      hybrid: x.hybrid,
    );
    final pair = ending.pair;
    return pair == null || ending.facts < pair
        ? StepPlace.facts
        : ending.place!;
  }

  /// After the link was lost during a cloud call: whether to wait for it and
  /// send again, rather than use the phone. [step] is the Synthesizer for the
  /// whole answer.
  bool waitsForLink(TurnSituation x, TurnStep step) {
    if (step == TurnStep.synthesizer || step == TurnStep.judge) {
      return _ending(
            x,
            chanceHard(x),
            elapsed: x.elapsedSeconds,
            hybrid: x.hybrid,
          ).place ==
          StepPlace.cloud;
    }
    if (x.reported.contains(step)) return x.linkUp;
    if (step == TurnStep.planner && !x.phoneModelAllowed) return true;
    return _best(x, step, rerun: x.hybrid) == StepPlace.cloud;
  }

  /// Drops for each second, and how long an outage is expected to last.
  ({double dropRate, double outage}) _link(TurnSituation x) {
    final band = history.at(x.uploadMbps);
    final rate = (band.drops + 0.5) / (band.seconds + 100);
    final offline = (band.startedOffline + 0.5) / (band.questions + 10);
    final outage = min(30.0, max(2.0, offline / (1 - offline) / rate));
    final here = max(0, x.drops - (x.startedOffline ? 1 : 0));
    return (
      dropRate: (rate * 40 + here) / (40 + x.elapsedSeconds),
      outage: outage,
    );
  }

  double _success(TurnSituation x, TurnStep step, StepPlace at, double hard) {
    final rate = config.kinds[x.kind]!.success[step]![at]!;
    return (1 - hard) * rate.easy + hard * rate.hard;
  }

  double _share(TurnSituation x) =>
      _specialistLoss / (x.kind == TopicKind.both ? 2 : 1);

  double _stepLoss(TurnSituation x, TurnStep step, StepPlace at, double hard) =>
      switch (step) {
        TurnStep.planner => (1 - _success(x, step, at, hard)) * _planLoss,
        // Priced once for both, by _textLoss.
        TurnStep.synthesizer || TurnStep.judge => 0,
        _ => (1 - _success(x, step, at, hard)) * _share(x),
      };

  /// The loss from a bad text written at [at], after the Judge there had its
  /// chance. Checked facts have no Judge.
  double _textLoss(TurnSituation x, StepPlace at, double hard) {
    final rate = config.kinds[x.kind]!.success[TurnStep.synthesizer]![at]!;
    final left = at == StepPlace.facts
        ? 1.0
        : 1 - config.judgeCatch[at]! * config.repair;
    return 0.5 *
        ((1 - hard) * (1 - rate.easy) * left + hard * (1 - rate.hard) * left);
  }

  /// Seconds and tokens of one cloud call, with the resends a weak link needs.
  ({double seconds, double tokens}) _cloud(
    TurnSituation x,
    TurnStep step, {
    required bool waits,
  }) {
    final table = config.kinds[x.kind]!;
    final work = table.cloudSeconds[step]!;
    final bytes = (step == TurnStep.disease ? x.photoBytes : 0) + 4000;
    final once = x.roundTripSeconds + bytes * 8 / (x.uploadMbps * 1e6) + work;
    final link = _link(x);
    final lost = 1 - exp(-link.dropRate * once);
    final odds = lost / max(1 - lost, 0.05);
    final again =
        once / 2 + 2 + link.outage * (1 + max(0.0, log(max(odds, 1e-9))));
    return (
      seconds: once + min(1.0, odds) * again + (waits ? link.outage : 0),
      tokens: table.cloudTokens[step]! * (1 + odds * work / once),
    );
  }

  /// The seconds of a step on the phone, or null when it cannot run there.
  double? _phone(TurnSituation x, TurnStep step) {
    final seconds = config.kinds[x.kind]!.phoneSeconds[step]!;
    return switch (step) {
      TurnStep.disease => seconds,
      // The forecast itself comes over the network.
      TurnStep.weather => seconds + x.roundTripSeconds,
      _ when !x.phoneModelAllowed => null,
      _ =>
        seconds * x.heatFactor +
            (x.coldRoles.contains(step) ? config.coldSeconds : 0),
    };
  }

  /// The places a step can run at. [waits] adds the wait for a lost link to the
  /// cloud. With [rerun], a phone specialist that reports a failure is run
  /// again in the cloud, which its cost then includes.
  Map<StepPlace, _Option> _options(
    TurnSituation x,
    TurnStep step,
    double hard, {
    required bool waits,
    required bool rerun,
  }) {
    final cloud = _cloud(x, step, waits: waits);
    final options = <StepPlace, _Option>{
      StepPlace.cloud: (
        seconds: cloud.seconds,
        tokens: cloud.tokens,
        loss: _stepLoss(x, step, StepPlace.cloud, hard),
      ),
    };
    final seconds = _phone(x, step);
    if (seconds == null) return options;
    var loss = _stepLoss(x, step, StepPlace.phone, hard);
    if (step == TurnStep.weather) {
      // Without the link the phone only has an old forecast.
      final offline = waits || !x.linkUp
          ? 1.0
          : 1 - exp(-_link(x).dropRate * seconds);
      loss += offline * (1 - 0.6 * config.cachedForecastShare) * _share(x);
    }
    final specialist = step == TurnStep.disease || step == TurnStep.weather;
    if (!specialist || !rerun || !x.linkUp || waits) {
      options[StepPlace.phone] = (seconds: seconds, tokens: 0, loss: loss);
      return options;
    }
    final table = config.kinds[x.kind]!;
    final onPhone = table.success[step]![StepPlace.phone]!;
    final inCloud = table.success[step]![StepPlace.cloud]!;
    final says = table.reports[step]!;
    final wrongly = table.falseReports[step]!;
    final again =
        (1 - hard) *
            ((1 - onPhone.easy) * says.easy + onPhone.easy * wrongly.easy) +
        hard * ((1 - onPhone.hard) * says.hard + onPhone.hard * wrongly.hard);
    final fixed =
        (1 - hard) * says.easy * max(0.0, inCloud.easy - onPhone.easy) +
        hard * says.hard * max(0.0, inCloud.hard - onPhone.hard);
    options[StepPlace.phone] = (
      seconds: seconds + again * cloud.seconds,
      tokens: again * cloud.tokens,
      loss: loss - fixed * _share(x),
    );
    return options;
  }

  /// The cloud time that is still to come after [step].
  double _rest(TurnSituation x, TurnStep step) {
    final table = config.kinds[x.kind]!;
    final seconds = table.cloudSeconds;
    final answer = seconds[TurnStep.synthesizer]! + seconds[TurnStep.judge]!;
    return switch (step) {
      TurnStep.planner =>
        table.specialists.map((s) => seconds[s]!).reduce(max) + answer,
      TurnStep.disease || TurnStep.weather => answer,
      TurnStep.synthesizer => seconds[TurnStep.judge]!,
      TurnStep.judge => 0,
    };
  }

  double _cost(TurnSituation x, TurnStep step, _Option option) =>
      option.seconds +
      config.tokenWeight * option.tokens / 1000 +
      config.stepLossWeight * option.loss +
      config.lateWeight *
          max(
            0.0,
            x.elapsedSeconds + option.seconds + _rest(x, step) - _targetSeconds,
          );

  StepPlace _best(TurnSituation x, TurnStep step, {required bool rerun}) {
    final options = _options(
      x,
      step,
      chanceHard(x),
      waits: !x.linkUp,
      rerun: rerun,
    );
    return options.keys.reduce(
      (a, b) =>
          _cost(x, step, options[b]!) < _cost(x, step, options[a]!) ? b : a,
    );
  }

  /// The best place for the Synthesizer and the Judge together with its cost,
  /// and the cost of the checked facts. The pair is null when it cannot run.
  ({StepPlace? place, double? pair, double facts}) _ending(
    TurnSituation x,
    double hard, {
    required double elapsed,
    required bool hybrid,
  }) {
    final y = _at(x, elapsed);
    final writer = _options(
      y,
      TurnStep.synthesizer,
      hard,
      waits: !y.linkUp,
      rerun: false,
    );
    final judge = _options(y, TurnStep.judge, hard, waits: false, rerun: false);
    double total(double seconds, double tokens, StepPlace at) =>
        seconds +
        config.tokenWeight * tokens / 1000 +
        config.answerLossWeight * _textLoss(y, at, hard) +
        config.lateWeight * max(0.0, elapsed + seconds - _targetSeconds);

    StepPlace? place;
    double? pair;
    for (final MapEntry(key: at, value: writes) in writer.entries) {
      if (!hybrid && at == StepPlace.cloud) continue;
      final rules = judge[at]!;
      final cost = total(
        writes.seconds + rules.seconds,
        writes.tokens + rules.tokens,
        at,
      );
      if (pair == null || cost < pair) {
        pair = cost;
        place = at;
      }
    }
    return (
      place: place,
      pair: pair,
      facts: total(config.factsSeconds, 0, StepPlace.facts),
    );
  }

  static TurnSituation _at(TurnSituation x, double elapsed) => TurnSituation(
    kind: x.kind,
    looksHard: x.looksHard,
    phoneModelAllowed: x.phoneModelAllowed,
    linkUp: x.linkUp,
    roundTripSeconds: x.roundTripSeconds,
    uploadMbps: x.uploadMbps,
    photoBytes: x.photoBytes,
    heatFactor: x.heatFactor,
    coldRoles: x.coldRoles,
    elapsedSeconds: elapsed,
    drops: x.drops,
    startedOffline: x.startedOffline,
    plannedBy: x.plannedBy,
    reported: x.reported,
    planFailed: x.planFailed,
    hybrid: x.hybrid,
  );

  /// exp(v) - 1, exact enough for a small [v].
  static double _expm1(double v) =>
      v.abs() < 1e-5 ? v + v * v / 2 + v * v * v / 6 : exp(v) - 1;
}
