import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:memoriesiq/src/core/theme.dart';
import 'package:memoriesiq/src/data/ai_conversation.dart';
import 'package:memoriesiq/src/data/api_client.dart';
import 'package:memoriesiq/src/data/models.dart';
import 'package:memoriesiq/src/data/providers.dart';
import 'package:memoriesiq/src/features/menu/app_menu_drawer.dart';
import 'package:memoriesiq/src/features/recall/recall_screen.dart';
import 'package:memoriesiq/src/features/recall/recalls_screen.dart';

/// Recall history: every conversation is kept, the list opens on the last 30
/// days, its search looks at titles, and a row opens the conversation it names.
void main() {
  late List<http.Request> sent;

  /// What the fake server holds. Tests change it and the list follows.
  late List<Map<String, dynamic>> stored;

  Map<String, dynamic> recall(String id, String title, {int messages = 2}) => {
        'id': id,
        'title': title,
        'updated_at': DateTime.now().toUtc().subtract(const Duration(hours: 3)).toIso8601String(),
        'message_count': messages,
      };

  setUp(() {
    sent = [];
    stored = [
      recall('c1', 'What did we plant in the garden?'),
      recall('c2', 'Where did we travel last year?', messages: 4),
    ];
  });

  MockClient server() => MockClient((req) async {
        sent.add(req);
        final path = req.url.path;
        if (path == '/recalls' && req.method == 'GET') {
          final q = (req.url.queryParameters['q'] ?? '').toLowerCase();
          final rows = stored.where((r) => (r['title'] as String).toLowerCase().contains(q));
          return http.Response(jsonEncode(rows.toList()), 200);
        }
        if (path.startsWith('/recalls/') && req.method == 'GET') {
          final id = path.split('/').last;
          final row = stored.where((r) => r['id'] == id);
          if (row.isEmpty) return http.Response('{"detail":"Recall not found"}', 404);
          return http.Response(
            jsonEncode({
              ...row.first,
              'messages': [
                {'role': 'user', 'text': 'What did we plant in the garden?'},
                {
                  'role': 'assistant',
                  'text': 'Tomatoes, last spring.',
                  'citations': [
                    {
                      'recording_id': 'm1',
                      'event_date': '2026-04-02',
                      'snippet': 'planted tomatoes',
                      'source': 'text',
                    },
                  ],
                },
              ],
            }),
            200,
          );
        }
        if (path.startsWith('/recalls/') && req.method == 'DELETE') {
          stored.removeWhere((r) => r['id'] == path.split('/').last);
          return http.Response('', 204);
        }
        if (path == '/chat') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'answer': 'In October.',
              'citations': [],
              'conversation_id': body['conversation_id'],
            }),
            200,
          );
        }
        if (path == '/recordings') return http.Response('[]', 200);
        return http.Response(jsonEncode({}), 200);
      });

  Future<void> pump(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider
              .overrideWithValue(ApiClient(client: server(), baseUrl: 'http://test.invalid')),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: home),
      ),
    );
    await settle(tester);
  }

  Iterable<http.Request> listed() =>
      sent.where((r) => r.url.path == '/recalls' && r.method == 'GET');

  group('the list', () {
    testWidgets('shows each conversation by its title, from the last 30 days', (tester) async {
      await pump(tester, const RecallsScreen());

      expect(find.text('What did we plant in the garden?'), findsOneWidget);
      expect(find.text('Where did we travel last year?'), findsOneWidget);
      expect(find.textContaining('4 messages'), findsOneWidget);
      // Thirty days unless asked for more, and no search.
      expect(listed().single.url.queryParameters, {'days': '30'});
    });

    testWidgets('can be widened to all time', (tester) async {
      await pump(tester, const RecallsScreen());

      await tester.tap(find.text('All time'));
      await settle(tester);

      expect(listed().last.url.queryParameters['days'], '0');
    });

    testWidgets('search is sent as a title filter, once typing pauses', (tester) async {
      await pump(tester, const RecallsScreen());
      final before = listed().length;

      await tester.enterText(find.byType(TextField), 'gar');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'garden');
      await settle(tester);

      // One request for the settled text, not one per keystroke.
      expect(listed().length, before + 1);
      expect(listed().last.url.queryParameters, {'days': '30', 'q': 'garden'});
      expect(find.text('What did we plant in the garden?'), findsOneWidget);
      expect(find.text('Where did we travel last year?'), findsNothing);
    });

    testWidgets('a search that finds nothing offers to look further back', (tester) async {
      await pump(tester, const RecallsScreen());

      await tester.enterText(find.byType(TextField), 'sailing');
      await settle(tester);

      expect(find.textContaining('“sailing”'), findsOneWidget);
      await tester.tap(find.text('Search all time'));
      await settle(tester);

      expect(listed().last.url.queryParameters, {'days': '0', 'q': 'sailing'});
      // Nothing further back either, and now there is nowhere further to look.
      expect(find.text('Search all time'), findsNothing);
    });

    testWidgets('with nothing kept yet, says how a recall gets here', (tester) async {
      stored = [];
      await pump(tester, const RecallsScreen());

      expect(find.text('No recalls in the last 30 days'), findsOneWidget);
      expect(find.text('New recall'), findsOneWidget);
    });
  });

  group('opening', () {
    testWidgets('a row opens the conversation it names, turns and all', (tester) async {
      await pump(tester, const RecallsScreen());

      await tester.tap(find.text('What did we plant in the garden?'));
      await settle(tester);

      expect(find.byType(RecallScreen), findsOneWidget);
      expect(sent.any((r) => r.url.path == '/recalls/c1'), isTrue);
      expect(find.text('Tomatoes, last spring.'), findsOneWidget);
      // The memory the answer drew on is still one tap away.
      expect(find.text('planted tomatoes'), findsOneWidget);
    });

    testWidgets('a past conversation can be carried on, under the same id', (tester) async {
      await pump(tester, const RecallScreen(conversationId: 'c1', title: 'Garden'));

      await tester.enterText(find.byType(TextField), 'And when?');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await settle(tester);

      final asked = jsonDecode(sent.lastWhere((r) => r.url.path == '/chat').body) as Map;
      expect(asked['conversation_id'], 'c1');
      expect(find.text('In October.'), findsOneWidget);
      // The earlier turns are still above it.
      expect(find.text('Tomatoes, last spring.'), findsOneWidget);
    });

    testWidgets('New recall opens an empty conversation, as Home does', (tester) async {
      await pump(tester, const RecallsScreen());

      await tester.tap(find.text('New recall'));
      await settle(tester);

      expect(find.byType(RecallScreen), findsOneWidget);
      expect(find.text('Ask about your past'), findsOneWidget);
      expect(sent.any((r) => r.url.path.startsWith('/recalls/')), isFalse,
          reason: 'a new conversation has nothing to fetch');
    });

    testWidgets('every question in one conversation is sent under one id', (tester) async {
      await pump(tester, const RecallScreen());

      for (final question in ['First?', 'Second?']) {
        await tester.enterText(find.byType(TextField), question);
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await settle(tester);
      }

      final ids = sent
          .where((r) => r.url.path == '/chat')
          .map((r) => (jsonDecode(r.body) as Map)['conversation_id'] as String)
          .toList();
      expect(ids, hasLength(2));
      expect(ids.first, ids.last);
      expect(RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(ids.first), isTrue,
          reason: 'the server refuses anything else');
    });

    testWidgets('a conversation that will not load says so and can be retried', (tester) async {
      await pump(tester, const RecallScreen(conversationId: 'gone', title: 'Old'));

      expect(find.text('Could not open this conversation.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });

  group('deleting', () {
    testWidgets('a conversation can be deleted from the list, after asking', (tester) async {
      await pump(tester, const RecallsScreen());

      await tester.tap(find.byTooltip('Delete conversation').first);
      await settle(tester);
      expect(find.text('Delete this conversation?'), findsOneWidget);
      expect(find.textContaining('Your memories are not affected'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await settle(tester);

      expect(sent.any((r) => r.method == 'DELETE' && r.url.path == '/recalls/c1'), isTrue);
      expect(find.text('What did we plant in the garden?'), findsNothing);
      expect(find.text('Where did we travel last year?'), findsOneWidget);
    });

    testWidgets('keeping it deletes nothing', (tester) async {
      await pump(tester, const RecallsScreen());

      await tester.tap(find.byTooltip('Delete conversation').first);
      await settle(tester);
      await tester.tap(find.text('Keep it'));
      await settle(tester);

      expect(sent.any((r) => r.method == 'DELETE'), isFalse);
      expect(find.text('What did we plant in the garden?'), findsOneWidget);
    });

    testWidgets('it can be deleted from inside, which closes it', (tester) async {
      await pump(tester, const RecallsScreen());
      await tester.tap(find.text('What did we plant in the garden?'));
      await settle(tester);

      await tester.tap(find.byTooltip('Delete conversation').last);
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);

      expect(find.byType(RecallScreen), findsNothing);
      expect(find.text('What did we plant in the garden?'), findsNothing);
    });

    testWidgets('a conversation nobody has asked anything in has no delete', (tester) async {
      await pump(tester, const RecallScreen());

      expect(find.byTooltip('Delete conversation'), findsNothing);
    });
  });

  testWidgets('the menu has a Recalls entry that opens the history', (tester) async {
    await pump(tester, const Scaffold(drawer: AppMenuDrawer(), body: SizedBox()));

    tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await settle(tester);
    await tester.tap(find.text('Recalls'));
    await settle(tester);

    expect(find.byType(RecallsScreen), findsOneWidget);
  });

  group('the conversation', () {
    ChatAnswer answer(String text, {String id = ''}) =>
        ChatAnswer(answer: text, citations: const [], conversationId: id);

    test('a new one names itself', () {
      final a = AiConversation((q, {journalId}) async => answer('ok'));
      final b = AiConversation((q, {journalId}) async => answer('ok'));

      expect(a.conversationId, isNot(b.conversationId));
      expect(a.conversationId, hasLength(32));
    });

    test('it carries on under the id the server answers with', () async {
      // A full conversation: the server starts another and says which.
      final ai = AiConversation((q, {journalId}) async => answer('ok', id: 'moved-here'),
          conversationId: 'full-one');
      await ai.send('One more');

      expect(ai.conversationId, 'moved-here');
    });

    test('turns read from history replace what was there', () {
      final ai = AiConversation((q, {journalId}) async => answer('ok'));
      ai.load([
        AiMessage.fromJson({'role': 'user', 'text': 'q', 'spoken': true}),
        AiMessage.fromJson({'role': 'assistant', 'text': 'a', 'journal_name': 'Travel'}),
      ]);

      expect(ai.messages.map((m) => m.text), ['q', 'a']);
      expect(ai.messages.first.fromUser, isTrue);
      expect(ai.messages.first.spoken, isTrue);
      expect(ai.messages.last.journalName, 'Travel');
    });
  });
}

/// Let requests land, the search pause pass, and transitions finish.
///
/// Not `pumpAndSettle`: the Recall page's orb breathes for as long as it is on
/// screen, and an animation that never ends is an app that never settles.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 500));
}
