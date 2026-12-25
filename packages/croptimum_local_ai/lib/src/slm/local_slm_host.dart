import 'dart:async';
import 'dart:collection';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../kv_cache/role_kv_controller.dart';
import '../kv_cache/role_kv_policy.dart';
import '../kv_cache/role_residency_backend.dart';
import 'model_residency_policy.dart';
import 'slm_backend.dart';

/// Serializes ownership of one configured model and its active sequence.
final class LocalSlmHost implements SlmInference {
  LocalSlmHost(
    this._backend, {
    this._residency = const ChatSlmResidency(
      gracePeriod: Duration(seconds: 30),
    ),
    this._onBackendError,
    this._kv,
  }) {
    final backend = _backend;
    if (_kv case final kv? when backend is RoleResidencyBackend) {
      kv.isBusy = () => _active != null;
      kv.requestReevaluation = _startKvBoundary;
    }
  }

  final SlmBackend _backend;
  final SlmResidencyPolicy _residency;
  final void Function(Object, StackTrace)? _onBackendError;

  /// Optional resource-aware role-prefix controller. Requires a backend that
  /// also implements [RoleResidencyBackend]; otherwise the known-good path runs.
  final RoleKvController? _kv;
  final _queue = Queue<_InferenceJob>();
  _InferenceJob? _active;
  Future<void>? _worker;
  Future<void>? _closing;
  Timer? _idleTimer;
  bool _loaded = false;
  bool _faulted = false;
  SlmActivity _activity = (chatOpen: false, turnActive: false);

  bool get modelLoaded => _loaded;

  /// The roles whose prompt is kept ready. Empty without a KV controller.
  Set<SlmRole> get loadedRoles => _kv?.residentRoles ?? const {};

  /// Call when the chat visibility or authoritative turn state changes.
  void updateActivity(SlmActivity activity) {
    if (_activity == activity || _closing != null) return;
    _activity = activity;
    _scheduleIdleUnload();
  }

  @override
  Future<SlmResult> infer(SlmRequest request) {
    final job = _InferenceJob(request);
    if (_closing != null || _faulted) {
      job.complete(SlmFailure(SlmFailureReason.unavailable, job.metrics));
    } else if (request.cancellation?.isCancelled ?? false) {
      job.complete(SlmFailure(SlmFailureReason.cancelled, job.metrics));
    } else if (request.maxOutputTokens <= 0) {
      job.complete(SlmFailure(SlmFailureReason.invalidRequest, job.metrics));
    } else if (request.timeout case final timeout?
        when timeout <= Duration.zero) {
      job.complete(SlmFailure(SlmFailureReason.timedOut, job.metrics));
    } else {
      _idleTimer?.cancel();
      _queue.addLast(job);
      job.listen(() => _stop(job, SlmFailureReason.cancelled));
      if (request.timeout case final timeout?) {
        job.timer = Timer(timeout, () => _stop(job, SlmFailureReason.timedOut));
      }
      _startWorker();
    }
    return job.result.future;
  }

  void _startWorker() {
    // Defer execution so _worker is set even if an adapter calls back during load.
    _worker ??= Future<void>.microtask(_drain).whenComplete(() {
      _worker = null;
      if (_queue.isNotEmpty && _closing == null) {
        _startWorker();
      } else {
        _scheduleIdleUnload();
      }
    });
  }

  Future<void> _drain() async {
    while (_queue.isNotEmpty) {
      final job = _queue.removeFirst();
      _active = job;
      job.queueTime = job.clock.elapsed;
      final result = await _run(job);
      _active = null;
      job.complete(result);
      await _kvBoundary();
    }
  }

  Future<SlmResult> _run(_InferenceJob job) async {
    if (_faulted) return SlmFailure(SlmFailureReason.unavailable, job.metrics);
    var needsReset = false;
    SlmFailureReason? reason;
    KvDispatchPlan? plan;
    KvRoleCheckpoint? retainedCheckpoint;
    var retained = false;
    try {
      job.checkStopped();
      if (!_loaded) {
        final started = job.clock.elapsed;
        try {
          await _backend.load(job.stopSignal);
          _loaded = true;
          _kv?.modelLoaded();
        } finally {
          job.loadTime = job.clock.elapsed - started;
        }
      }
      job.checkStopped();
      final prompt = await _backend.prepare(job.request, job.stopSignal);
      job.promptTokens = prompt.tokenIds.length;
      job.checkStopped();
      if (prompt.tokenIds.length + job.request.maxOutputTokens >
          _backend.contextTokens) {
        reason = SlmFailureReason.contextOverflow;
      } else {
        final kv = _kv;
        final residency = _backend is RoleResidencyBackend
            ? _backend as RoleResidencyBackend
            : null;
        if (kv != null && residency != null) {
          plan = await kv.planDispatch(
            role: job.request.role,
            prompt: prompt,
            maxOutputTokens: job.request.maxOutputTokens,
            compatibilityIdentity: residency.compatibilityIdentityFor(
              job.request.role,
            ),
          );
          job.checkStopped();
          if (plan.isFailure) {
            reason = SlmFailureReason.unavailable;
          } else {
            for (final victim in plan.evict) {
              await residency.releaseRole(victim);
            }
            kv.forget(plan.evict);
          }
        }
        if (reason == null) {
          needsReset = true;
          final generated = plan == null
              ? await _backend.generate(job.request, prompt, job.stopSignal)
              : await residency!.generateWithPath(
                  job.request,
                  prompt,
                  job.stopSignal,
                  plan.path,
                );
          job.generation = generated;
          if (plan != null) kv!.reconcile(residency!.residentRoles);
          if (plan != null && plan.retainAfter && !job.isStopped) {
            final candidate = KvRoleCheckpoint(
              role: job.request.role,
              compatibilityIdentity: residency!.compatibilityIdentityFor(
                job.request.role,
              ),
              tokenIds: prompt.fixedPrefixTokens,
            );
            retained = await residency.retainRole(job.request.role, candidate);
            if (retained) retainedCheckpoint = candidate;
          }
        }
        job.checkStopped();
        final generated = job.generation;
        if (generated != null &&
            (generated.outputTokens < 0 ||
                generated.outputTokens > job.request.maxOutputTokens)) {
          reason = SlmFailureReason.runtimeFailure;
        }
      }
    } on _Stopped {
      reason = job.stopReason;
    } catch (error, stack) {
      if (job.stopReason == null) _onBackendError?.call(error, stack);
      reason = SlmFailureReason.runtimeFailure;
    } finally {
      if (needsReset) {
        try {
          await _backend.resetSequence();
        } catch (error, stack) {
          _faulted = true;
          _onBackendError?.call(error, stack);
          reason = SlmFailureReason.runtimeFailure;
        }
      }
    }
    final failure = job.stopReason ?? reason;
    final SlmResult outcome = failure == null
        ? SlmSuccess(job.generation!.output, job.metrics)
        : SlmFailure(failure, job.metrics);
    if (plan != null) {
      _kv?.observe(
        plan: plan,
        role: job.request.role,
        result: outcome,
        checkpoint: retainedCheckpoint,
        retained: retained && failure == null,
      );
    }
    return outcome;
  }

  /// Safe-boundary work: release inactive states the controller selected.
  Future<void> _kvBoundary() async {
    final kv = _kv;
    if (kv == null || _backend is! RoleResidencyBackend || !_loaded) return;
    final backend = _backend as RoleResidencyBackend;
    try {
      for (final role in await kv.reevaluate()) {
        await backend.releaseRole(role);
      }
    } catch (error, stack) {
      _faulted = true;
      _onBackendError?.call(error, stack);
    }
  }

  void _startKvBoundary() {
    if (_worker != null || _closing != null || _queue.isNotEmpty) return;
    _worker = Future<void>.microtask(_kvBoundary).whenComplete(() {
      _worker = null;
      if (_queue.isNotEmpty && _closing == null) _startWorker();
    });
  }

  void _stop(_InferenceJob job, SlmFailureReason reason) {
    if (job.stopReason != null || job.result.isCompleted) return;
    job.stopReason = reason;
    job.stopSignal.cancel();
    if (_queue.remove(job)) job.complete(SlmFailure(reason, job.metrics));
  }

  void _scheduleIdleUnload() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (!_loaded || _worker != null || _closing != null) return;
    final delay = _residency.idleDelay(_activity);
    if (delay == null) return;
    _idleTimer = Timer(delay, () {
      if (_residency.idleDelay(_activity) == null ||
          _worker != null ||
          _closing != null) {
        return;
      }
      // Keep unloading in the same serialized lane as generation.
      _worker =
          Future<void>.microtask(() async {
            if (_queue.isEmpty &&
                _closing == null &&
                _residency.idleDelay(_activity) != null) {
              await _unload();
            }
          }).whenComplete(() {
            _worker = null;
            if (_queue.isNotEmpty && _closing == null) _startWorker();
          });
    });
  }

  Future<void> _unload() async {
    if (!_loaded) return;
    try {
      await _backend.unload();
      _loaded = false;
      _kv?.forget(SlmRole.values);
    } catch (error, stack) {
      _faulted = true;
      _onBackendError?.call(error, stack);
    }
  }

  Future<void> close() {
    if (_closing case final closing?) return closing;
    final completion = Completer<void>();
    _closing = completion.future;
    _idleTimer?.cancel();
    for (final job in _queue.toList()) {
      _stop(job, SlmFailureReason.cancelled);
    }
    if (_active case final active?) _stop(active, SlmFailureReason.cancelled);
    completion.complete(_finishClose());
    return completion.future;
  }

  Future<void> _finishClose() async {
    try {
      await _worker;
    } finally {
      await _unload();
    }
  }
}

final class _Stopped implements Exception {}

final class _InferenceJob {
  _InferenceJob(this.request);

  final SlmRequest request;
  final stopSignal = SlmCancellation();
  final result = Completer<SlmResult>();
  final clock = Stopwatch()..start();
  Duration? queueTime;
  Duration? loadTime;
  int? promptTokens;
  SlmGeneration? generation;
  SlmFailureReason? stopReason;
  Timer? timer;
  StreamSubscription<void>? subscription;

  SlmMetrics get metrics => SlmMetrics(
    elapsed: clock.elapsed,
    queue: queueTime ?? clock.elapsed,
    modelLoad: loadTime,
    promptTokens: promptTokens,
    outputTokens: generation?.outputTokens,
    prefill: generation?.prefill,
    decode: generation?.decode,
    timeToFirstToken: generation?.timeToFirstToken,
    peakAppMemoryBytes: generation?.peakAppMemoryBytes,
    checkpointPath: generation?.checkpointPath,
    checkpointTime: generation?.checkpointTime,
    reusedPromptTokens: generation?.reusedPromptTokens,
  );

  void listen(void Function() onCancel) {
    subscription = request.cancellation?.onCancel.listen((_) => onCancel());
  }

  bool get isStopped => stopReason != null;

  void checkStopped() {
    if (stopReason != null) throw _Stopped();
  }

  void complete(SlmResult value) {
    timer?.cancel();
    unawaited(subscription?.cancel());
    clock.stop();
    result.complete(value);
  }
}
