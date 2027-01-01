/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'package:common/data/dto/job_queue/job_queue_entry.dart';
import 'package:common/data/dto/job_queue/job_queue_status.dart';
import 'package:common/service/selected_machine_service.dart';
import 'package:common/service/ui/dialog_service_interface.dart';
import 'package:common/service/ui/snackbar_service_interface.dart';
import 'package:common/ui/animation/animated_size_and_fade.dart';
import 'package:common/ui/components/sheet_row.dart';
import 'package:common/ui/components/sheet_search_header.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

import '../service/job_queue_service.dart';

/// The job queue of the selected machine: its jobs in the order they are printed, each can be removed. The queue can
/// be paused, started and cleared.
class JobQueueBottomSheet extends ConsumerWidget {
  const JobQueueBottomSheet({super.key});

  static const emptyKey = Key('jobQueueEmpty');
  static const jobsKey = Key('jobQueueJobs');
  static const loadingKey = Key('jobQueueLoading');
  static const errorKey = Key('jobQueueError');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeData = Theme.of(context);
    final machineUUID = ref.watch(selectedMachineProvider.select((machine) => machine.value?.uuid));
    final queue = machineUUID == null
        ? AsyncValue.data(JobQueueStatus(queueState: QueueState.ready))
        : ref.watch(jobQueueProvider(machineUUID));
    // Keeps the service alive as long as the sheet is open
    final service = machineUUID == null ? null : ref.watch(jobQueueServiceProvider(machineUUID));

    final status = queue.value;
    final jobs = status?.queuedJobs ?? const <JobQueueEntry>[];
    final paused = status?.queueState == QueueState.paused;

    /// Runs a request of the [service], a failed one is shown as a snackbar.
    Future<void> run(Future<Object?> Function(JobQueueService service) request) async {
      if (service == null) return;
      final snackBarService = ref.read(snackBarServiceProvider);
      try {
        await request(service);
      } catch (e) {
        snackBarService.show(
          SnackBarConfig(
            type: SnackbarType.error,
            title: tr('pages.paywall.benefits.job_queue_perk.title'),
            message: e.toString(),
          ),
        );
      }
    }

    Future<void> clearQueue() async {
      final result = await ref
          .read(dialogServiceProvider)
          .showDangerConfirm(
            title: tr('bottom_sheets.job_queue_sheet.remove_all'),
            body: tr('bottom_sheets.job_queue_sheet.remove_all_confirm'),
            actionLabel: tr('general.clear'),
          );
      if (result?.confirmed != true) return;
      await run((service) => service.clearQueue());
    }

    final Widget body = switch (queue) {
      AsyncValue(hasValue: true) when jobs.isEmpty => Padding(
        key: emptyKey,
        padding: const EdgeInsets.all(32),
        child: Text(
          tr('bottom_sheets.job_queue_sheet.empty'),
          textAlign: TextAlign.center,
          style: themeData.textTheme.bodyMedium?.copyWith(color: themeData.colorScheme.onSurfaceVariant),
        ),
      ),
      AsyncValue(hasValue: true) => ListView.separated(
        key: jobsKey,
        padding: SheetRow.listPadding(context),
        shrinkWrap: true,
        itemCount: jobs.length,
        separatorBuilder: (context, _) => SheetRow.separator(context),
        itemBuilder: (context, index) {
          final job = jobs[index];
          return _JobRow(
            key: ValueKey(job.jobId),
            job: job,
            isNext: index == 0,
            onRemove: () => run((service) => service.dequeueJob(job.jobId)),
          );
        },
      ),
      AsyncError(:final error) => Padding(
        key: errorKey,
        padding: const EdgeInsets.all(32),
        child: Text(
          error.toString(),
          textAlign: TextAlign.center,
          style: themeData.textTheme.bodyMedium?.copyWith(color: themeData.colorScheme.error),
        ),
      ),
      _ => const Padding(
        key: loadingKey,
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator.adaptive()),
      ),
    };

    final subtitle = status == null
        ? null
        : [
            plural('bottom_sheets.job_queue_sheet.jobs', jobs.length),
            tr(paused ? 'bottom_sheets.job_queue_sheet.state.paused' : 'bottom_sheets.job_queue_sheet.state.running'),
          ].join(' · ');

    const buttonSize = Size.fromHeight(48);

    return SheetContentScaffold(
      topBar: SheetSearchHeader(title: tr('pages.paywall.benefits.job_queue_perk.title'), subtitle: subtitle),
      body: AnimatedSizeAndFade(child: body),
      bottomBarVisibility: BottomBarVisibility.always(),
      bottomBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: buttonSize),
                  onPressed: jobs.isEmpty ? null : clearQueue,
                  child: const Text('bottom_sheets.job_queue_sheet.remove_all').tr(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: buttonSize),
                  onPressed: status == null
                      ? null
                      : () => run((service) => paused ? service.startQueue() : service.pauseQueue()),
                  icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                  label: Text(
                    paused ? 'bottom_sheets.job_queue_sheet.start_queue' : 'bottom_sheets.job_queue_sheet.pause_queue',
                  ).tr(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _JobRow extends StatelessWidget {
  const _JobRow({super.key, required this.job, required this.isNext, required this.onRemove});

  final JobQueueEntry job;

  /// The job the queue prints next
  final bool isNext;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;

    final lastSlash = job.filename.lastIndexOf('/');
    final fileName = job.filename.substring(lastSlash + 1);
    final details = [
      if (lastSlash > 0) job.filename.substring(0, lastSlash),
      DateFormat.MMMd(context.locale.toStringWithSeparator()).add_jm().format(job.timeAdded),
    ];

    return SheetRow(
      highlighted: isNext,
      child: Row(
        children: [
          Icon(
            isNext ? Icons.play_circle_outline : Icons.insert_drive_file_outlined,
            color: isNext ? colorScheme.primary : colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isNext)
                  Text(
                    tr('bottom_sheets.job_queue_sheet.next'),
                    style: themeData.textTheme.labelSmall?.copyWith(color: colorScheme.primary),
                  ),
                Text(fileName, style: themeData.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  details.join(' · '),
                  style: themeData.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(icon: const Icon(Icons.close), tooltip: tr('general.remove'), onPressed: onRemove),
        ],
      ),
    );
  }
}
