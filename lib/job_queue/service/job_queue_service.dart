/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/data/dto/job_queue/job_queue_event.dart';
import 'package:common/data/dto/job_queue/job_queue_status.dart';
import 'package:common/exceptions/mobileraker_exception.dart';
import 'package:common/network/jrpc_client_provider.dart';
import 'package:common/network/json_rpc_client.dart';
import 'package:common/service/moonraker/klippy_service.dart';
import 'package:common/service/selected_machine_service.dart';
import 'package:common/util/extensions/ref_extension.dart';
import 'package:common/util/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'job_queue_service.g.dart';

@riverpod
JobQueueService jobQueueService(Ref ref, String machineUUID) =>
    JobQueueService(ref.watch(jrpcClientProvider(machineUUID)));

/// The job queue of the machine, kept up to date by the notifications of Moonraker.
///
/// An empty queue while the machine is not connected, or if its Moonraker has no job queue.
@riverpod
Stream<JobQueueStatus> jobQueue(Ref ref, String machineUUID) async* {
  ref.keepAliveFor();
  final empty = JobQueueStatus(queueState: QueueState.ready);

  final clientState = await ref.watch(jrpcClientStateProvider(machineUUID).future);
  if (!ref.mounted) return;
  if (clientState != ClientState.connected) {
    yield empty;
    return;
  }

  final hasJobQueue = await ref.watch(
    klipperProvider(machineUUID).selectAsync((klipper) => klipper.components.contains('job_queue')),
  );
  if (!ref.mounted) return;
  if (!hasJobQueue) {
    yield empty;
    return;
  }

  final controller = StreamController<JobQueueStatus>();
  ref.onDispose(controller.close);

  JobQueueStatus? latest;
  void emit(JobQueueStatus status) {
    latest = status;
    if (!controller.isClosed) controller.add(status);
  }

  // Listen before the queue is fetched, so no change in between is missed
  ref.listen(jrpcMethodEventProvider(machineUUID, 'notify_job_queue_changed'), (_, next) {
    final raw = next.value;
    if (raw == null) return;
    try {
      final event = JobQueueEvent.fromJson((raw['params'] as List).first as Map<String, dynamic>);
      // Moonraker only sends the jobs if they changed, not if just the state of the queue did
      emit(
        JobQueueStatus(
          queuedJobs: event.updatedQueue ?? latest?.queuedJobs ?? const [],
          queueState: event.queueState,
        ),
      );
    } catch (e, s) {
      talker.error('[JobQueue $machineUUID] Could not read the job queue notification', e, s);
    }
  });

  final service = ref.read(jobQueueServiceProvider(machineUUID));
  emit(await service.queueStatus());

  yield* controller.stream;
}

@riverpod
JobQueueService jobQueueServiceSelected(Ref ref) =>
    ref.watch(jobQueueServiceProvider(ref.watch(selectedMachineProvider).requireValue!.uuid));

/// The [jobQueue] of the selected machine.
@riverpod
FutureOr<JobQueueStatus> jobQueueSelected(Ref ref) async {
  final machine = await ref.watch(selectedMachineProvider.future);
  if (machine == null || !ref.mounted) return JobQueueStatus(queueState: QueueState.ready);

  return ref.watch(jobQueueProvider(machine.uuid).future);
}

/// Moonraker's job queue: https://moonraker.readthedocs.io/en/latest/external_api/job_queue/
///
/// Every request answers with the queue as it is after the request.
class JobQueueService {
  const JobQueueService(this._client);

  final JsonRpcClient _client;

  Future<JobQueueStatus> queueStatus() => _request('server.job_queue.status');

  /// Adds the [files] (paths relative to the gcodes root) to the end of the queue. [reset] clears the queue first.
  Future<JobQueueStatus> enqueueJobs(List<String> files, [bool reset = false]) =>
      _request('server.job_queue.post_job', {'filenames': files, 'reset': reset});

  Future<JobQueueStatus> enqueueJob(String file, [bool reset = false]) => enqueueJobs([file], reset);

  Future<JobQueueStatus> dequeueJobs(List<String> jobIds) =>
      _request('server.job_queue.delete_job', {'job_ids': jobIds});

  Future<JobQueueStatus> dequeueJob(String jobId) => dequeueJobs([jobId]);

  /// Removes all jobs from the queue.
  Future<JobQueueStatus> clearQueue() => _request('server.job_queue.delete_job', {'all': true});

  /// Stops the queue from starting its next job.
  Future<JobQueueStatus> pauseQueue() => _request('server.job_queue.pause');

  /// Lets the queue start its jobs again. It starts the next one right away if the printer is ready.
  Future<JobQueueStatus> startQueue() => _request('server.job_queue.start');

  Future<JobQueueStatus> _request(String method, [Map<String, dynamic>? params]) async {
    try {
      final response = await _client.sendJRpcMethod(method, params: params);
      return JobQueueStatus.fromJson(response.result);
    } on JRpcError catch (e, s) {
      throw MobilerakerException('Job queue request $method failed: ${e.message}', parentException: e, parentStack: s);
    }
  }
}
