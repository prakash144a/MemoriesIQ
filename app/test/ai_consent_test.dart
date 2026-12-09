import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:memoriesiq/src/data/ai_consent.dart';
import 'package:memoriesiq/src/features/account/ai_consent_screen.dart';
import 'package:memoriesiq/src/widgets/legal_links.dart';

/// The real notifier reads and writes a file, which never completes inside a
/// widget test's fake clock; the gate and the screen are what is under test.
class _NotYetAgreed extends AiConsent {
  @override
  Future<bool> build() async => false;

  @override
  Future<void> accept() async => state = const AsyncData(true);
}

Widget _app(Widget home) => ProviderScope(
      overrides: [aiConsentProvider.overrideWith(_NotYetAgreed.new)],
      child: MaterialApp(home: home),
    );

void main() {
  setUp(() {
    // Tall enough that the whole consent screen is laid out at once.
    TestWidgetsFlutterBinding.instance.platformDispatcher.views.first
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 1;
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher.views.first
      ..resetPhysicalSize()
      ..resetDevicePixelRatio();
  });

  testWidgets('asks for AI consent before showing the app, then lets it through',
      (tester) async {
    await tester.pumpWidget(_app(const AiConsentGate(child: Text('the app'))));
    await tester.pumpAndSettle();

    expect(find.text('the app'), findsNothing);
    expect(find.textContaining("Google's Gemini AI"), findsOneWidget);
    expect(find.textContaining('not used to train AI models'), findsOneWidget);

    await tester.tap(find.text('I agree, continue'));
    await tester.pumpAndSettle();

    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('the consent screen offers a way to decline and links the privacy policy',
      (tester) async {
    await tester.pumpWidget(_app(const AiConsentScreen()));
    await tester.pump();

    expect(find.text("Don't agree and sign out"), findsOneWidget);
    expect(find.text('Read the privacy policy'), findsOneWidget);
  });

  testWidgets('settings rows for the privacy policy and terms', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LegalLinkTiles())));

    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Terms of Service'), findsOneWidget);
  });
}
