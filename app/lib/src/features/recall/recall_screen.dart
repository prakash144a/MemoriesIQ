import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/tokens.dart';
import '../../data/ai_conversation.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../widgets/immersive_chrome.dart';
import '../../widgets/journal_picker.dart';
import '../../widgets/ai_orb.dart';
import '../../widgets/audio_play_button.dart';
import '../memory/memory_detail_screen.dart';
import 'voice_mode_screen.dart';

/// Recall — talk to your memories. A back-and-forth thread you can type into,
/// plus a mic button that opens hands-free **voice mode** (an immersive,
/// streaming-style listening splash).
///
/// A page of its own everywhere: a full-screen route on a phone, and on a wide
/// screen the same route filling the area beside the rail. Its contents keep to
/// a readable column either way, so a conversation on a monitor is not a line
/// of text running the width of the window.
///
/// Every conversation is kept in recall history. Opened with no arguments this
/// starts a new one; given a [conversationId] it opens that past conversation,
/// which can be read and carried on exactly as if it had never been closed.
class RecallScreen extends ConsumerStatefulWidget {
  const RecallScreen({super.key, this.conversationId, this.title});

  /// A past conversation to open, from recall history. Null starts a new one.
  final String? conversationId;

  /// That conversation's title, shown while its turns load.
  final String? title;

  /// The widest the conversation grows.
  static const double maxWidth = 760;

  @override
  ConsumerState<RecallScreen> createState() => _RecallScreenState();
}

class _RecallScreenState extends ConsumerState<RecallScreen> {
  late final AiConversation _ai;
  final _controller = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();

  /// A past conversation's turns are on their way, or could not be fetched.
  bool _loading = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    // Read at ask time, not captured now: the client is rebuilt when the
    // account changes, and a conversation must not go on using the old one.
    _ai = AiConversation(
      (question, {journalId}) async {
        final answer = await ref.read(apiClientProvider).chat(
              question,
              journalId: journalId,
              conversationId: _ai.conversationId,
            );
        // The history list behind this screen now has a new or newer row. An
        // answer can outlive the screen, and `ref` does not.
        if (mounted) ref.invalidate(recallsProvider);
        return answer;
      },
      conversationId: widget.conversationId,
    );
    _ai.addListener(_onUpdate);
    if (widget.conversationId != null) _load();
  }

  /// Fetch a past conversation's turns.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final past = await ref.read(apiClientProvider).getRecall(_ai.conversationId);
      if (!mounted) return;
      _loading = false;
      _ai.load(past.messages);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  /// Pick up what a voice call added. Spoken turns are written to history by
  /// the server, so after a call the thread here is behind it.
  Future<void> _catchUp() async {
    if (_ai.thinking) return;
    try {
      final kept = await ref.read(apiClientProvider).getRecall(_ai.conversationId);
      if (!mounted || _ai.thinking) return;
      if (kept.messages.length > _ai.messages.length) _ai.load(kept.messages);
      ref.invalidate(recallsProvider);
    } catch (_) {
      // Nothing was said, so there is nothing to catch up on — or the server
      // could not be reached, and the thread is simply left as it was.
    }
  }

  /// Something has been kept on the server that deleting would remove.
  bool get _kept => widget.conversationId != null || _ai.messages.any((m) => !m.fromUser);

  Future<void> _delete() async {
    final gone = await deleteRecallConversation(
      context,
      ref,
      _ai.conversationId,
      title: widget.title ?? '',
    );
    if (gone && mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _ai.removeListener(_onUpdate);
    _ai.dispose();
    _controller.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: Motion.fast, curve: Curves.easeOut);
      }
    });
  }

  void _send() {
    final t = _controller.text.trim();
    if (t.isEmpty) return;
    _ai.send(t, journalId: ref.read(recallScopeProvider));
    _controller.clear();
  }

  Future<void> _pickScope() async {
    final choice = await pickJournal(
      context,
      selectedId: ref.read(recallScopeProvider),
      title: 'Ask about',
      unfiledLabel: 'Memories with no journal',
    );
    if (choice != null) ref.read(recallScopeProvider.notifier).state = choice.journalId;
  }

  /// Re-ask the last question across everything.
  ///
  /// Sends an explicit empty scope rather than clearing it: the question named a
  /// journal, so leaving the scope unset would let detection narrow it straight
  /// back and the action would look broken.
  void _askEverything() {
    final lastQuestion = _ai.messages.lastWhere(
      (m) => m.fromUser,
      orElse: () => AiMessage('', true),
    );
    if (lastQuestion.text.isEmpty) return;
    ref.read(recallScopeProvider.notifier).state = '';
    _ai.send(lastQuestion.text, journalId: '');
  }

  Future<void> _openVoiceMode() async {
    FocusScope.of(context).unfocus();
    // Over the whole window, rail and all: a spoken conversation is the one
    // thing here that wants the room to itself.
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => VoiceModeScreen(conversationId: _ai.conversationId),
        fullscreenDialog: true,
      ),
    );
    if (mounted) await _catchUp();
  }

  /// What the scope chip says.
  ///
  /// "All memories" is the honest label for the unset state too: nothing is
  /// filtered until a question happens to name a journal, and the answer says so
  /// when that happens.
  String get _scopeLabel {
    final scope = ref.watch(recallScopeProvider);
    if (scope == null || scope.isEmpty) return 'All memories';
    return journalNameFor(ref, scope) ?? 'One journal';
  }

  @override
  Widget build(BuildContext context) {
    final messages = _ai.messages;
    return ImmersiveChrome(
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: Container(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.7),
              radius: 1.2,
              colors: [AppColors.immersiveTop, AppColors.immersiveBottom],
            ),
          ),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: RecallScreen.maxWidth),
                child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: Text(
                        (widget.title ?? '').isEmpty ? 'Recall' : widget.title!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                    ),
                    // Only once there is something kept to delete: a new
                    // conversation nobody has asked anything in is not in
                    // history yet.
                    if (_kept)
                      IconButton(
                        tooltip: 'Delete conversation',
                        icon: const Icon(Icons.delete_outline, color: Colors.white70),
                        onPressed: _delete,
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: Insets.sm, bottom: Insets.md),
                  child: Column(
                    children: [
                      AiOrb(size: 76, active: _ai.thinking || messages.isEmpty),
                      const SizedBox(height: Insets.sm),
                      Text(
                        _ai.thinking
                            ? 'Recalling…'
                            : _loading
                                ? 'Opening…'
                                : (messages.isEmpty
                                    ? 'Ask about your past'
                                    : 'Tap the mic to talk'),
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                        )
                      : _loadFailed
                          ? _LoadFailed(onRetry: _load)
                          : messages.isEmpty
                      ? const _RecallHint()
                      : ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(Insets.lg, 0, Insets.lg, Insets.sm),
                          itemCount: messages.length + (_ai.thinking ? 1 : 0),
                          itemBuilder: (_, i) {
                            if (i == messages.length) return const _ThinkingRow();
                            return _Bubble(messages[i], onAskEverything: _askEverything);
                          },
                        ),
                ),
                _ScopeChip(
                  label: _scopeLabel,
                  onTap: _pickScope,
                ),
                _InputBar(
                  controller: _controller,
                  focusNode: _inputFocus,
                  onMicTap: _openVoiceMode,
                  onSend: _send,
                ),
              ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ask, then erase one conversation from recall history. True once it is gone.
///
/// Lighter than deleting a memory, because it is a lesser thing: the memories
/// the conversation drew on are all still there, and the same question can be
/// asked again. Shared by the history list and the conversation itself.
Future<bool> deleteRecallConversation(
  BuildContext context,
  WidgetRef ref,
  String conversationId, {
  String title = '',
}) async {
  final scheme = Theme.of(context).colorScheme;
  final what = title.isEmpty ? 'This conversation' : '“$title”';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete this conversation?'),
      content: Text(
        '$what will be removed from your recall history. Your memories are not '
        'affected. This cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Keep it'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    await ref.read(apiClientProvider).deleteRecall(conversationId);
    ref.invalidate(recallsProvider);
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not delete that conversation: $e')));
    }
    return false;
  }
}

/// A past conversation that could not be fetched.
class _LoadFailed extends StatelessWidget {
  const _LoadFailed({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Could not open this conversation.',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.msg, {required this.onAskEverything});
  final AiMessage msg;

  /// Offered under a scoped answer so a narrowing the user did not ask for is
  /// always one tap from being undone.
  final VoidCallback onAskEverything;

  @override
  Widget build(BuildContext context) {
    final isUser = msg.fromUser;
    // Sized against the space the conversation actually has, not the window:
    // on a wide screen those are very different numbers.
    return LayoutBuilder(
      builder: (context, box) => _bubble(isUser, box.maxWidth * 0.82),
    );
  }

  Widget _bubble(bool isUser, double maxWidth) {
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: Insets.xs),
        padding: const EdgeInsets.all(Insets.md),
        constraints: BoxConstraints(maxWidth: maxWidth),
        decoration: BoxDecoration(
          color: isUser ? AppColors.sage : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(Radii.md),
            topRight: const Radius.circular(Radii.md),
            bottomLeft: Radius.circular(isUser ? Radii.md : 4.0),
            bottomRight: Radius.circular(isUser ? 4.0 : Radii.md),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(msg.text, style: const TextStyle(color: Colors.white, height: 1.35, fontSize: 14)),
            if (msg.isScoped) _ScopeFooter(msg.journalName, onAskEverything: onAskEverything),
            if (!isUser)
              for (final c in msg.citations) ...[
                const SizedBox(height: Insets.sm),
                _CitationCard(c),
              ],
          ],
        ),
      ),
    );
  }
}

/// Names the journal an answer came from, and offers to widen.
class _ScopeFooter extends StatelessWidget {
  const _ScopeFooter(this.journalName, {required this.onAskEverything});
  final String journalName;
  final VoidCallback onAskEverything;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Insets.sm),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Insets.sm,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.book_outlined, size: 13, color: Colors.white54),
              const SizedBox(width: 5),
              Text('From your $journalName journal',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
            ],
          ),
          InkWell(
            onTap: onAskEverything,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 2),
              child: Text('Ask all memories',
                  style: TextStyle(
                      color: AppColors.sageLight, fontSize: 11.5, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}

/// The Recall scope control: which journal the next question goes to.
class _ScopeChip extends StatelessWidget {
  const _ScopeChip({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Insets.lg, 0, Insets.lg, Insets.xs),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Material(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(Radii.pill),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.pill),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Insets.md, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.book_outlined, size: 14, color: Colors.white70),
                  const SizedBox(width: 6),
                  Text('Asking: $label',
                      style: const TextStyle(
                          color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                  const Icon(Icons.arrow_drop_down, size: 18, color: Colors.white70),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThinkingRow extends StatelessWidget {
  const _ThinkingRow();
  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: Insets.xs),
        padding: const EdgeInsets.symmetric(horizontal: Insets.lg, vertical: Insets.md),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
        ),
      ),
    );
  }
}

class _RecallHint extends StatelessWidget {
  const _RecallHint();
  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: Insets.xxl),
        child: Text(
          'Tap the mic to talk out loud, or type below.\n“What did I say about the garden last spring?”',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white54, fontSize: 13, height: 1.5),
        ),
      ),
    );
  }
}

class _CitationCard extends StatelessWidget {
  const _CitationCard(this.citation);
  final Citation citation;

  @override
  Widget build(BuildContext context) {
    final id = citation.recordingId.isEmpty ? null : citation.recordingId;
    final date = citation.eventDate;
    final snippet = citation.snippet;
    final hasAudio = citation.hasAudio;
    return Material(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(Radii.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.sm),
        // The citation says "this memory answered you" — opening it is the
        // obvious next question, and the snippet is only two lines.
        onTap: id == null ? null : () => openMemoryDetail(context, id),
        child: Container(
          padding: const EdgeInsets.all(Insets.sm),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.sm),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Row(
            children: [
              if (id != null && hasAudio)
                AudioPlayButton(
                  key: ValueKey(id),
                  recordingId: id,
                  onColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.12),
                )
              else if (id != null)
                TextMemoryGlyph(
                  onColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.12),
                ),
              if (id != null) const SizedBox(width: Insets.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(date,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12)),
                    if (snippet.isNotEmpty)
                      Text(snippet,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white60, fontSize: 11)),
                  ],
                ),
              ),
              if (id != null)
                Icon(Icons.chevron_right, size: 18, color: Colors.white.withValues(alpha: 0.45)),
            ],
          ),
        ),
      ),
    );
  }
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.focusNode,
    required this.onMicTap,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onMicTap;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Insets.lg, Insets.sm, Insets.lg, Insets.md),
      child: Row(
        children: [
          Tooltip(
            message: 'Voice mode',
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onMicTap,
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: AppColors.heroWash,
                  ),
                  child: const Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 22),
                ),
              ),
            ),
          ),
          const SizedBox(width: Insets.sm),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              style: const TextStyle(color: Colors.white),
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: InputDecoration(
                hintText: 'Ask anything about your memories…',
                hintStyle: const TextStyle(color: Colors.white38),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.08),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: Insets.lg, vertical: Insets.md),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Radii.pill),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: Insets.sm),
          IconButton.filled(onPressed: onSend, icon: const Icon(Icons.send)),
        ],
      ),
    );
  }
}
