import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../widgets/formatting.dart';
import '../../widgets/states.dart';
import 'recall_screen.dart';

/// Recalls — every conversation had with the memory AI, to read again or carry
/// on.
///
/// The list opens on the last 30 days, which is where the conversation someone
/// is looking for almost always is, and can be widened to all of them. The
/// search looks at titles and nothing else. A title is the conversation's first
/// question, so that is usually enough to find it — and a search that read the
/// turns would be a second way of recalling memories, with none of the care the
/// first one takes.
class RecallsScreen extends ConsumerStatefulWidget {
  const RecallsScreen({super.key});

  /// How far back the list looks until told otherwise.
  static const int defaultDays = 30;

  @override
  ConsumerState<RecallsScreen> createState() => _RecallsScreenState();
}

class _RecallsScreenState extends ConsumerState<RecallsScreen> {
  final _search = TextEditingController();
  Timer? _debounce;

  /// Zero is all time.
  int _days = RecallsScreen.defaultDays;

  /// What the list is filtered by — the search box, a moment after it settles.
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// Wait for a pause in typing: each change of [_query] is a request.
  void _onSearchChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _query = text.trim());
    });
    // The clear button appears and disappears with the text, not the pause.
    setState(() {});
  }

  void _clearSearch() {
    _debounce?.cancel();
    _search.clear();
    setState(() => _query = '');
  }

  /// A new conversation — the same page the Recall button on Home opens.
  Future<void> _newRecall() => _push(const RecallScreen());

  Future<void> _open(RecallSummary recall) =>
      _push(RecallScreen(conversationId: recall.id, title: recall.title));

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => screen, fullscreenDialog: true),
    );
    // Whatever happened in there — a new conversation, more turns in an old
    // one, a delete — the list is now out of date.
    if (mounted) ref.invalidate(recallsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final recalls = ref.watch(recallsProvider((days: _days, query: _query)));
    return Scaffold(
      appBar: AppBar(title: const Text('Recalls')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newRecall,
        icon: const Icon(Icons.add),
        label: const Text('New recall'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Insets.lg, Insets.md, Insets.lg, Insets.sm),
            child: TextField(
              controller: _search,
              onChanged: _onSearchChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search by title',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close),
                        onPressed: _clearSearch,
                      ),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.pill)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Insets.lg),
            child: Wrap(
              spacing: Insets.sm,
              children: [
                ChoiceChip(
                  label: const Text('Last 30 days'),
                  selected: _days == RecallsScreen.defaultDays,
                  onSelected: (_) => setState(() => _days = RecallsScreen.defaultDays),
                ),
                ChoiceChip(
                  label: const Text('All time'),
                  selected: _days == 0,
                  onSelected: (_) => setState(() => _days = 0),
                ),
              ],
            ),
          ),
          const SizedBox(height: Insets.sm),
          Expanded(
            child: recalls.when(
              loading: () => const AppLoadingCard(height: 200),
              error: (e, _) => AppErrorCard('Could not load your recalls: $e'),
              data: (items) => items.isEmpty
                  ? SingleChildScrollView(child: _empty())
                  : ListView.separated(
                      // Room at the bottom so the last row clears the button.
                      padding: const EdgeInsets.fromLTRB(Insets.lg, Insets.sm, Insets.lg, 96),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: Insets.sm),
                      itemBuilder: (context, i) {
                        final recall = items[i];
                        return _RecallTile(
                          key: ValueKey(recall.id),
                          recall: recall,
                          onTap: () => _open(recall),
                          onDelete: () => deleteRecallConversation(
                            context,
                            ref,
                            recall.id,
                            title: recall.title,
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// Why the list is empty, which is one of three different things.
  Widget _empty() {
    final recent = _days != 0;
    if (_query.isNotEmpty) {
      return AppEmptyState(
        icon: Icons.search_off_rounded,
        title: 'No recall has “$_query” in its title',
        message: recent
            ? 'Only the last 30 days were searched.'
            : 'The search looks at titles only — a title is the first question you asked.',
        // The likeliest reason a search misses is that the conversation is
        // older than the list is looking.
        actionLabel: recent ? 'Search all time' : null,
        onAction: recent ? () => setState(() => _days = 0) : null,
      );
    }
    if (recent) {
      return AppEmptyState(
        icon: Icons.forum_outlined,
        title: 'No recalls in the last 30 days',
        message: 'Ask your memories something and the conversation is kept here.',
        actionLabel: 'Show all time',
        onAction: () => setState(() => _days = 0),
      );
    }
    return const AppEmptyState(
      icon: Icons.forum_outlined,
      title: 'No recalls yet',
      message: 'Ask your memories something and the conversation is kept here.',
    );
  }
}

class _RecallTile extends StatelessWidget {
  const _RecallTile({
    super.key,
    required this.recall,
    required this.onTap,
    required this.onDelete,
  });

  final RecallSummary recall;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = recall.messageCount;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(Radii.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Insets.md, Insets.md, Insets.xs, Insets.md),
          child: Row(
            children: [
              Icon(Icons.forum_outlined, size: 20, color: scheme.primary),
              const SizedBox(width: Insets.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recall.title.isEmpty ? 'Untitled recall' : recall.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${relativeTime(recall.updatedAt)}  ·  '
                      '$count message${count == 1 ? '' : 's'}',
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Delete conversation',
                icon: Icon(Icons.delete_outline, size: 20, color: scheme.onSurfaceVariant),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
