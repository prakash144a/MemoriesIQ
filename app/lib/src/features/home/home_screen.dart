import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../widgets/audio_play_button.dart';
import '../../widgets/formatting.dart';
import '../../widgets/milestone_star_button.dart';
import '../../widgets/section_header.dart';
import '../../widgets/states.dart';
import '../memory/memory_detail_screen.dart';
import '../shell/app_shell.dart';

/// Home — the most recent moments, nothing else. On This Day, milestones and
/// insights each have their own page in the menu; Home stays quiet.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key, this.header});

  /// Scrolls with the feed, above it. The wide layout puts its title and the
  /// inline composer here, so they move with the memories instead of pinning a
  /// third of the pane.
  final Widget? header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordings = ref.watch(recordingsProvider);

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(recordingsProvider);
        await ref.read(recordingsProvider.future);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Insets.lg, Insets.md, Insets.lg, Insets.xxl),
        children: [
          if (header != null) ...[
            header!,
            const SizedBox(height: Insets.xl),
          ],
          const SectionHeader('Recent moments'),
          const SizedBox(height: Insets.sm),
          recordings.when(
            data: (recs) => recs.isEmpty
                ? AppEmptyState(
                    icon: Icons.mic_none,
                    title: 'No moments yet',
                    message: 'Speak a memory and it\'s kept — in any language, any time.',
                    actionLabel: 'Record your first memory',
                    onAction: () => openRecordScreen(context, ref),
                  )
                : Column(
                    children: [
                      for (final r in recs.take(10)) ...[
                        _RecordingTile(r, key: ValueKey(r.id)),
                        const SizedBox(height: Insets.sm),
                      ],
                    ],
                  ),
            loading: () => const AppLoadingCard(height: 120),
            error: (e, _) => AppErrorCard('Could not load recordings: $e'),
          ),
        ],
      ),
    );
  }
}

class _RecordingTile extends StatelessWidget {
  const _RecordingTile(this.rec, {super.key});
  final Recording rec;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Theme.of(context).cardColor,
      borderRadius: BorderRadius.circular(Radii.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.md),
        onTap: () => openMemoryDetail(context, rec.id),
        child: Container(
          padding: const EdgeInsets.all(Insets.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: [
              rec.hasAudio ? AudioPlayButton(recordingId: rec.id) : const TextMemoryGlyph(),
              const SizedBox(width: Insets.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rec.title.isEmpty
                          ? (rec.hasAudio ? 'New recording' : 'New written memory')
                          : rec.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    // Only shown until the pipeline has produced a real title.
                    if (isProcessing(rec.status)) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.6,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            statusLabel(rec.status, source: rec.source),
                            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                          ),
                        ],
                      ),
                    ] else if (rec.status == 'failed') ...[
                      const SizedBox(height: 3),
                      Text(
                        statusLabel(rec.status),
                        style: TextStyle(color: scheme.error, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: Insets.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MilestoneStarButton(rec),
                  Text(relativeTime(rec.recordedAt),
                      style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
