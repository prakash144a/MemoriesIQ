import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../widgets/states.dart';

/// What this account has used: lifetime totals first, then the current billing
/// cycle against the plan's limits.
///
/// Every number comes from the server (`GET /usage`), the same counters the API
/// enforces, so what this screen says is exactly what will be allowed. The cycle
/// runs monthly from the day the account signed up, not from the 1st.
///
/// Forms follow what each number is: a lifetime total is a single value, so it
/// is a stat tile (the number is the chart); a cycle allowance is one ratio
/// against a limit, so it is a meter whose fill carries the severity.
class UsageScreen extends ConsumerWidget {
  const UsageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(usageProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Usage')),
      body: usage.when(
        loading: () => const AppLoadingCard(height: 240),
        error: (e, _) => AppErrorCard('Could not load your usage: $e'),
        data: (u) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(usageProvider);
            await ref.read(usageProvider.future);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Insets.lg, Insets.sm, Insets.lg, Insets.xxl),
            children: [
              _PlanHeader(usage: u),
              const SizedBox(height: Insets.xl),
              const _SectionTitle('Lifetime'),
              const SizedBox(height: Insets.sm),
              _LifetimeTiles(meters: u.meters.where((m) => m.perMonth).toList()),
              const SizedBox(height: Insets.xl),
              const _SectionTitle('This cycle'),
              const SizedBox(height: Insets.sm),
              _CycleMeters(meters: u.meters),
              const SizedBox(height: Insets.lg),
              Text(
                'Lifetime counts everything you have created or asked since you joined, '
                'including memories you later deleted. Allowances reset on the same day '
                'each month — the day you signed up.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _date(DateTime d) => DateFormat('d MMM').format(d);

/// A count as itself (compacted past 9,999); seconds as whole minutes.
String _amount(UsageMeter m, int value, {bool roundUp = false}) {
  if (m.isTime) {
    final minutes = roundUp ? (value / 60).ceil() : value ~/ 60;
    return '${NumberFormat.compact().format(minutes)} min';
  }
  return value >= 10000 ? NumberFormat.compact().format(value) : NumberFormat('#,##0').format(value);
}

IconData _icon(String key) => switch (key) {
      'voice_memories' => Icons.mic_none_rounded,
      'written_memories' => Icons.edit_note_rounded,
      'text_recalls' => Icons.chat_bubble_outline_rounded,
      'voice_recall' => Icons.graphic_eq_rounded,
      'journals' => Icons.book_outlined,
      _ => Icons.data_usage_rounded,
    };

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      );
}

/// The plan, the cycle's dates, and how far through it today is.
class _PlanHeader extends StatelessWidget {
  const _PlanHeader({required this.usage});
  final Usage usage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final start = usage.cycleStart, resets = usage.resetsOn;
    final progress = usage.cycleProgress;
    return Container(
      padding: const EdgeInsets.all(Insets.lg),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.data_usage_rounded, color: scheme.onPrimaryContainer),
              const SizedBox(width: Insets.sm),
              Expanded(
                child: Text(
                  usage.isPremium ? 'Premium plan' : 'Basic plan',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (resets != null)
                Text(
                  'Resets ${_date(resets)}',
                  style: TextStyle(
                    color: scheme.onPrimaryContainer,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
            ],
          ),
          if (start != null && resets != null) ...[
            const SizedBox(height: Insets.xs),
            Text(
              'Current cycle: ${_date(start)} – '
              '${_date(resets.subtract(const Duration(days: 1)))}',
              style: TextStyle(color: scheme.onPrimaryContainer, fontSize: 12.5),
            ),
          ],
          if (progress != null) ...[
            const SizedBox(height: Insets.md),
            _Meter(
              fraction: progress.day / progress.length,
              color: scheme.primary,
              track: scheme.surface.withValues(alpha: 0.7),
              semantics: 'Day ${progress.day} of ${progress.length} in this cycle',
            ),
            const SizedBox(height: Insets.xs),
            Text(
              'Day ${progress.day} of ${progress.length}',
              style: TextStyle(color: scheme.onPrimaryContainer, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

/// The lifetime totals as a KPI row: two across on a phone, four when wide.
class _LifetimeTiles extends StatelessWidget {
  const _LifetimeTiles({required this.meters});
  final List<UsageMeter> meters;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 640 ? 4 : 2;
        const gap = Insets.md;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final m in meters) SizedBox(width: width, child: _StatTile(meter: m)),
          ],
        );
      },
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.meter});
  final UsageMeter meter;

  String get _label => switch (meter.key) {
        'voice_memories' => 'Voice memories',
        'written_memories' => 'Written memories',
        'text_recalls' => 'Text recall turns',
        'voice_recall' => 'Voice recall time',
        _ => meter.label,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final value = _amount(meter, meter.lifetime, roundUp: true);
    return Semantics(
      label: '$_label, lifetime: $value',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(Insets.lg),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_icon(meter.key), size: 16, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Insets.sm),
            Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(color: scheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}

/// Every allowance for this cycle in one card: a meter each, used against limit.
class _CycleMeters extends StatelessWidget {
  const _CycleMeters({required this.meters});
  final List<UsageMeter> meters;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = [
      ...meters.where((m) => m.perMonth),
      ...meters.where((m) => !m.perMonth),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Insets.lg, vertical: Insets.md),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: Insets.xl, color: scheme.outlineVariant),
            _MeterRow(meter: rows[i]),
          ],
        ],
      ),
    );
  }
}

class _MeterRow extends StatelessWidget {
  const _MeterRow({required this.meter});
  final UsageMeter meter;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final full = meter.limit > 0 && meter.used >= meter.limit;
    final near = !full && meter.fraction >= 0.8;
    // Severity rides on the fill, and never on colour alone: the two states
    // that matter also say so in words, with an icon.
    final fill = full
        ? scheme.error
        : near
            ? scheme.tertiary
            : scheme.primary;
    final left = (meter.limit - meter.used).clamp(0, meter.limit);
    final percent = (meter.fraction * 100).round();
    final usedText = _amount(meter, meter.used, roundUp: true);
    final limitText = _amount(meter, meter.limit);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(_icon(meter.key), size: 18, color: scheme.primary),
            const SizedBox(width: Insets.sm),
            Expanded(
              child: Text(meter.label, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Text('$usedText of $limitText', style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: Insets.sm),
        _Meter(
          fraction: meter.fraction,
          color: fill,
          track: fill.withValues(alpha: 0.16),
          semantics: '${meter.label}: $usedText of $limitText used',
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            if (full || near) ...[
              Icon(
                full ? Icons.block_rounded : Icons.error_outline_rounded,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                full
                    ? (meter.perMonth ? 'Limit reached for this cycle' : 'At your plan’s limit')
                    : meter.perMonth
                        ? '${_amount(meter, left)} left${near ? ' · almost used' : ''}'
                        : '${_amount(meter, left)} more allowed',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
              ),
            ),
            Text(
              '$percent%',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
            ),
          ],
        ),
      ],
    );
  }
}

/// A thin meter: the fill on a lighter step of the same colour, rounded ends.
class _Meter extends StatelessWidget {
  const _Meter({
    required this.fraction,
    required this.color,
    required this.track,
    required this.semantics,
  });

  final double fraction;
  final Color color;
  final Color track;
  final String semantics;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semantics,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.pill),
        child: LinearProgressIndicator(
          value: fraction.clamp(0.0, 1.0),
          minHeight: 8,
          color: color,
          backgroundColor: track,
        ),
      ),
    );
  }
}
