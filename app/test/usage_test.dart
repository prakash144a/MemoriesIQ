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
import 'package:memoriesiq/src/features/usage/usage_screen.dart';

/// The usage screen and the monthly allowances it reports: each meter shows this
/// month against the limit and a lifetime total, and running out of text
/// questions reads as the plan working rather than as a failure.
void main() {
  const usageJson = {
    'tier': 'free',
    'cycle_start': '2026-12-12',
    'resets_on': '2027-01-12',
    'meters': [
      {'key': 'voice_memories', 'label': 'Voice memories recorded', 'used': 4, 'limit': 25, 'lifetime': 40},
      {'key': 'written_memories', 'label': 'Written memories', 'used': 50, 'limit': 50, 'lifetime': 312},
      {'key': 'text_recalls', 'label': 'Text recall turns', 'used': 12, 'limit': 50, 'lifetime': 90},
      {
        'key': 'voice_recall',
        'label': 'Voice recall time',
        'unit': 'seconds',
        'used': 330,
        'limit': 900,
        'lifetime': 4000,
      },
      {'key': 'journals', 'label': 'Journals', 'used': 2, 'limit': 3, 'lifetime': 2, 'per_month': false},
    ],
  };

  test('usage parses every meter', () {
    final u = Usage.fromJson(usageJson);
    expect(u.meters, hasLength(5));
    expect(u.resetsOn, DateTime(2027, 1, 12));
    expect(u.cycleStart, DateTime(2026, 12, 12));
    expect(u.cycleProgress!.length, 31);
    final voice = u.meters.firstWhere((m) => m.key == 'voice_recall');
    expect(voice.isTime, isTrue);
    expect(u.meters.last.perMonth, isFalse);
    expect(u.meters[1].fraction, 1.0);
  });

  test('the profile carries every monthly allowance, with free fallbacks', () {
    final blank = UserProfile.fromJson({});
    expect(blank.writtenPerMonth, 50);
    expect(blank.textRecallsPerMonth, 50);
    expect(blank.voiceRecallSecPerMonth, 900);
    final spent = UserProfile.fromJson(
        {'written_memories_per_month': 50, 'written_memories_used_this_month': 50});
    expect(spent.canWrite, isFalse);
  });

  test('running out of text questions is explained, with the reset day', () {
    final e = ApiException(
      429,
      jsonEncode({
        'detail': {'error': 'text_recall_quota', 'limit': 50, 'used': 50, 'resets_on': '2027-01-12'}
      }),
    );
    expect(AiConversation.failureText(e),
        'You have asked all 50 of this month’s text questions. They come back on 12 January.');
    expect(AiConversation.failureText(Exception('offline')), contains('could not reach'));
  });

  testWidgets('the usage screen shows this month, the limit and lifetime', (tester) async {
    final client = MockClient((req) async {
      if (req.url.path == '/usage') return http.Response(jsonEncode(usageJson), 200);
      return http.Response(jsonEncode({}), 200);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider
              .overrideWithValue(ApiClient(client: client, baseUrl: 'http://test.invalid')),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const UsageScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Basic plan'), findsOneWidget);
    expect(find.text('Resets 12 Jan'), findsOneWidget);
    expect(find.text('Current cycle: 12 Dec – 11 Jan'), findsOneWidget);
    // Lifetime first, as stat tiles.
    expect(find.text('Lifetime'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    expect(find.text('312'), findsOneWidget);
    expect(find.text('67 min'), findsOneWidget, reason: '4000 s rounds up to 67');
    expect(
      tester.getTopLeft(find.text('Lifetime')).dy,
      lessThan(tester.getTopLeft(find.text('This cycle')).dy),
    );
    // Then the cycle, as meters.
    await tester.scrollUntilVisible(find.text('2 of 3'), 200);
    expect(find.text('4 of 25'), findsOneWidget);
    expect(find.text('Limit reached for this cycle'), findsOneWidget, reason: 'written is spent');
    expect(find.text('6 min of 15 min'), findsOneWidget, reason: '330 s rounds up to 6');
    expect(find.text('2 of 3'), findsOneWidget);
  });
}
