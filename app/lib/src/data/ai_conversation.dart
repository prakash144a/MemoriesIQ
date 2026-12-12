import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api_client.dart' show ApiException;
import 'models.dart';

/// A single turn in a conversation with the memory AI.
class AiMessage {
  AiMessage(
    this.text,
    this.fromUser, [
    this.citations = const [],
    this.journalId = '',
    this.journalName = '',
    this.spoken = false,
  ]);

  /// A turn read back out of recall history.
  factory AiMessage.fromJson(Map<String, dynamic> j) => AiMessage(
        asText(j['text']),
        asText(j['role']) == 'user',
        (j['citations'] as List? ?? const [])
            .map((c) => Citation.fromJson((c as Map).cast<String, dynamic>()))
            .toList(),
        asText(j['journal_id']),
        asText(j['journal_name']),
        j['spoken'] == true,
      );

  final String text;
  final bool fromUser;
  final List<Citation> citations;

  /// Said aloud in voice mode rather than typed, so the text is a transcript.
  final bool spoken;

  /// Set when the answer was drawn from a single journal — which may have been
  /// inferred from the question rather than chosen with the picker. An answer
  /// narrowed without saying so reads as an answer that missed things.
  final String journalId;
  final String journalName;

  bool get isScoped => !fromUser && journalId.isNotEmpty;
}

/// A past conversation opened from recall history: its row, and its turns.
class RecallConversation {
  const RecallConversation({required this.summary, required this.messages});

  final RecallSummary summary;
  final List<AiMessage> messages;

  factory RecallConversation.fromJson(Map<String, dynamic> j) => RecallConversation(
        summary: RecallSummary.fromJson(j),
        messages: (j['messages'] as List? ?? const [])
            .map((m) => AiMessage.fromJson((m as Map).cast<String, dynamic>()))
            .toList(),
      );
}

/// A name for a new conversation.
///
/// Made up here rather than asked of the server, so the first typed question
/// and a voice call opened before any question has been asked can both be filed
/// under the same conversation without a round trip to agree on what to call
/// it. Random enough that two of one person's conversations never collide; it
/// is only ever unique within their own account.
String newConversationId() {
  final random = Random.secure();
  return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// Asks one question and returns its answer. In the app this is
/// `ApiClient.chat`; a test hands in whatever it likes.
typedef Ask = Future<ChatAnswer> Function(String question, {String? journalId});

/// The typed conversation on the Recall screen: the turns so far, and whether
/// an answer is on its way.
///
/// Each question is one ordinary request to `/chat`. It used to ride the
/// `/live` WebSocket instead, and that had stopped working without anyone
/// noticing: the socket was opened without the session id every other call
/// carries, so the server refused the handshake, and a question typed into a
/// socket that never opened simply sat at "Recalling…" forever. A typed
/// question has no use for a socket anyway — the server answers each one on its
/// own, with nothing kept between them — and as a request it gets the session,
/// the sign-out handling and the error reporting that every other call already
/// has. It also means Recall can stay open beside the memories on a wide screen
/// without holding a connection open for as long as the tab is.
///
/// Spoken conversations are a different thing and keep their socket; see
/// `LiveVoiceSession`.
class AiConversation extends ChangeNotifier {
  AiConversation(this._ask, {String? conversationId})
      : conversationId = conversationId ?? newConversationId();

  final Ask _ask;

  /// Which conversation in recall history these turns are kept under. The
  /// caller's [Ask] sends it with each question. Not final: the server answers
  /// with the id it actually used, and that is the one to carry on under.
  String conversationId;

  final List<AiMessage> messages = [];

  int _pending = 0;
  bool _disposed = false;

  /// An answer is on its way.
  bool get thinking => _pending > 0;

  /// Asks a question, optionally scoped to one journal.
  ///
  /// [journalId] is three-state, as on the server: null lets the question name
  /// its own journal, an empty string forces every memory, an id scopes to that
  /// journal. Empty text is ignored.
  ///
  /// A failure becomes a turn in the conversation rather than an exception:
  /// the question is on screen, and something has to answer it.
  Future<void> send(String text, {String? journalId}) async {
    final question = text.trim();
    if (question.isEmpty) return;
    messages.add(AiMessage(question, true));
    _pending++;
    _changed();
    try {
      final answer = await _ask(question, journalId: journalId);
      if (answer.conversationId.isNotEmpty) conversationId = answer.conversationId;
      messages.add(AiMessage(
        answer.answer,
        false,
        answer.citations,
        answer.journalId,
        answer.journalName,
      ));
    } catch (e) {
      messages.add(AiMessage(failureText(e), false));
    } finally {
      _pending--;
      _changed();
    }
  }

  /// What the assistant says when a question could not be answered.
  ///
  /// Running out of the month's questions is the plan working, not a fault,
  /// so it gets its own words — with the number and the day it comes back.
  static String failureText(Object e) {
    if (e is ApiException && e.errorCode == 'text_recall_quota') {
      final limit = e.detail['limit'];
      final resets = DateTime.tryParse('${e.detail['resets_on'] ?? ''}');
      final when = resets == null ? '' : ' They come back on ${_dayMonth(resets)}.';
      return 'You have asked all ${limit ?? 'your'} of this month’s text questions.$when';
    }
    return 'I could not reach your memories just now. Check your connection and ask again.';
  }

  static String _dayMonth(DateTime d) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June', 'July',
      'August', 'September', 'October', 'November', 'December',
    ];
    return '${d.day} ${months[d.month - 1]}';
  }

  /// Replace the turns with ones read from history — a past conversation being
  /// opened, or this one being caught up after a voice call added to it.
  void load(List<AiMessage> turns) {
    messages
      ..clear()
      ..addAll(turns);
    _changed();
  }

  void _changed() {
    // An answer can land after the screen that asked has gone.
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
