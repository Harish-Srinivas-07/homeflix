import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';

class AdminUploadsScreen extends ConsumerStatefulWidget {
  const AdminUploadsScreen({super.key, this.refreshListenable});

  final ValueListenable<int>? refreshListenable;

  @override
  ConsumerState<AdminUploadsScreen> createState() => _AdminUploadsScreenState();
}

class _AdminUploadsScreenState extends ConsumerState<AdminUploadsScreen> {
  List<UploadJob> _jobs = const [];
  bool _loading = true;
  String? _error;
  Timer? _pollTimer;
  String? _steppingJobId;
  bool _stepping = false;
  final Set<String> _stoppingJobIds = <String>{};

  @override
  void initState() {
    super.initState();
    widget.refreshListenable?.addListener(_onRefreshSignal);
    _loadJobs();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) {
        final hasActive = _jobs.any(
          (j) =>
              j.status == JobStatus.pending || j.status == JobStatus.running,
        );
        if (hasActive && !_stepping) {
          _loadJobs(silent: true);
        }
      },
    );
  }

  void _onRefreshSignal() {
    _loadJobs(silent: _jobs.isNotEmpty);
  }

  @override
  void dispose() {
    widget.refreshListenable?.removeListener(_onRefreshSignal);
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadJobs({bool silent = false}) async {
    final client = ref.read(adminApiClientProvider);
    if (client == null) {
      setState(() {
        _loading = false;
        _error = 'Configure Worker URL and token in Setup first.';
      });
      return;
    }

    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final jobs = await client.getJobs();
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _loading = false;
      });
      _maybeDriveActiveJob();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _maybeDriveActiveJob() {
    if (_stepping) return;
    final hasActive = _jobs.any(
      (j) => j.status == JobStatus.pending || j.status == JobStatus.running,
    );
    if (hasActive) {
      unawaited(_driveActiveJobs());
    }
  }

  Future<void> _driveActiveJobs() async {
    if (_stepping) return;
    final client = ref.read(adminApiClientProvider);
    if (client == null) return;

    _stepping = true;
    try {
      while (mounted) {
        final activeIndex = _jobs.indexWhere(
          (j) =>
              (j.status == JobStatus.pending || j.status == JobStatus.running) &&
              !_stoppingJobIds.contains(j.id),
        );
        if (activeIndex == -1) break;

        final activeJob = _jobs[activeIndex];
        if (mounted) {
          setState(() => _steppingJobId = activeJob.id);
        }

        final updated = await client.stepJob(activeJob.id);
        if (!mounted) break;
        if (_stoppingJobIds.contains(activeJob.id)) break;

        setState(() {
          final next = List<UploadJob>.from(_jobs);
          final idx = next.indexWhere((j) => j.id == updated.id);
          if (idx != -1 && !_stoppingJobIds.contains(updated.id)) {
            next[idx] = updated;
          }
          _jobs = next;
        });

        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    } catch (_) {
      // Fall back to the 3s poll timer on transient network hiccups.
    } finally {
      if (mounted) {
        setState(() {
          _stepping = false;
          _steppingJobId = null;
        });
      } else {
        _stepping = false;
        _steppingJobId = null;
      }
    }
  }

  Future<void> _retry(UploadJob job) async {
    final client = ref.read(adminApiClientProvider);
    if (client == null) return;
    try {
      await client.retryJob(job.id);
      await _loadJobs(silent: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Retry failed: $e')),
      );
    }
  }

  Future<void> _stopJob(UploadJob job) async {
    final client = ref.read(adminApiClientProvider);
    if (client == null) return;
    setState(() {
      _stoppingJobIds.add(job.id);
    });
    try {
      final updated = await client.cancelJob(job.id);
      if (!mounted) return;
      setState(() {
        _stoppingJobIds.remove(job.id);
        if (_steppingJobId == job.id) {
          _steppingJobId = null;
        }
        final next = List<UploadJob>.from(_jobs);
        final idx = next.indexWhere((j) => j.id == updated.id);
        if (idx != -1) next[idx] = updated;
        _jobs = next;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Upload process stopped.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _stoppingJobIds.remove(job.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not stop upload: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: HomeflixColors.accent),
      );
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              style: const TextStyle(color: HomeflixColors.accent),
            ),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _loadJobs, child: const Text('Retry')),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadJobs,
      child: _jobs.isEmpty
          ? ListView(
              children: const [
                SizedBox(height: 160),
                Center(
                  child: Text(
                    'No upload jobs yet.',
                    style: TextStyle(color: HomeflixColors.textSecondary),
                  ),
                ),
              ],
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _jobs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (_, index) {
                final job = _jobs[index];
                final progress = job.progress;
                final pctLabel = progress != null
                    ? ' (${(progress * 100).toStringAsFixed(1)}%)'
                    : '';
                final isActive = job.status == JobStatus.pending ||
                    job.status == JobStatus.running;
                final isSteppingThis = _steppingJobId == job.id;
                final isStoppingThis = _stoppingJobIds.contains(job.id);

                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                job.itemTitle ?? job.itemId,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              job.status.name.toUpperCase(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: job.status == JobStatus.completed
                                    ? HomeflixColors.matchGreen
                                    : job.status == JobStatus.failed
                                        ? HomeflixColors.accent
                                        : HomeflixColors.warning,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: progress,
                          minHeight: 6,
                          backgroundColor: HomeflixColors.emptyTrack,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            HomeflixColors.accent,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${formatBytes(job.bytesDone)}'
                          '${job.bytesTotal != null ? ' / ${formatBytes(job.bytesTotal)}' : ''}'
                          '$pctLabel',
                          style: const TextStyle(
                            fontSize: 12,
                            color: HomeflixColors.textSecondary,
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(height: 4),
                          Text(
                            isSteppingThis
                                ? 'Uploading chunk batch to R2...'
                                : 'Resumable chunked upload queued',
                            style: const TextStyle(
                              fontSize: 11,
                              color: HomeflixColors.textSecondary,
                            ),
                          ),
                        ],
                        if (job.error != null && job.error!.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            job.error!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: HomeflixColors.accent,
                            ),
                          ),
                        ],
                        if (isActive) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (!isSteppingThis && !isStoppingThis)
                                OutlinedButton.icon(
                                  onPressed: _maybeDriveActiveJob,
                                  icon: const Icon(LucideIcons.play, size: 16),
                                  label: const Text('Resume Now'),
                                ),
                              OutlinedButton.icon(
                                onPressed:
                                    isStoppingThis ? null : () => _stopJob(job),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: HomeflixColors.accent,
                                  side: const BorderSide(
                                    color: HomeflixColors.accent,
                                  ),
                                ),
                                icon: Icon(
                                  LucideIcons.square,
                                  size: 16,
                                  color: HomeflixColors.accent,
                                ),
                                label: Text(
                                  isStoppingThis
                                      ? 'Stopping...'
                                      : 'Stop Process',
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (job.status == JobStatus.failed) ...[
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: () => _retry(job),
                            icon: const Icon(LucideIcons.refreshCw, size: 16),
                            label: const Text('Retry Upload'),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
