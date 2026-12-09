import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/tokens.dart';
import '../../data/ai_consent.dart';
import '../../data/auth.dart';
import '../../widgets/legal_links.dart';

/// Shows [child] once the person has agreed to AI processing, and asks first
/// when they have not.
class AiConsentGate extends ConsumerWidget {
  const AiConsentGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(aiConsentProvider).when(
          data: (agreed) => agreed ? child : const AiConsentScreen(),
          // Storage that cannot be read answers "not agreed" (see LocalStore),
          // so this only shows for the moment the read takes.
          loading: () => const Scaffold(body: SizedBox.shrink()),
          error: (_, __) => const AiConsentScreen(),
        );
  }
}

/// The one-time explanation of where memories go, and the permission to send
/// them there. Plain words, the processor named, and a real choice: declining
/// signs out, because without the AI there is no transcript, no search and no
/// recall — nothing in the app would work.
class AiConsentScreen extends ConsumerStatefulWidget {
  const AiConsentScreen({super.key});

  @override
  ConsumerState<AiConsentScreen> createState() => _AiConsentScreenState();
}

class _AiConsentScreenState extends ConsumerState<AiConsentScreen> {
  bool _busy = false;

  Future<void> _accept() async {
    setState(() => _busy = true);
    await ref.read(aiConsentProvider.notifier).accept();
  }

  Future<void> _decline() async {
    setState(() => _busy = true);
    await ref.read(authControllerProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = TextStyle(color: scheme.onSurfaceVariant, height: 1.45);

    Widget point(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(bottom: Insets.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 22, color: scheme.primary),
              const SizedBox(width: Insets.md),
              Expanded(child: Text(text, style: body)),
            ],
          ),
        );

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(Insets.xl),
              children: [
                const SizedBox(height: Insets.xl),
                Icon(Icons.auto_awesome_outlined, size: 40, color: scheme.primary),
                const SizedBox(height: Insets.lg),
                Text('How ${AppConfig.appName} uses AI',
                    style: theme.textTheme.headlineSmall),
                const SizedBox(height: Insets.lg),
                point(
                  Icons.cloud_outlined,
                  'To work, ${AppConfig.appName} sends what you record or write, and the questions '
                  'you ask, to Google\'s Gemini AI (through Google Cloud). It turns your voice '
                  'into text, writes a title and summary, and answers your questions from your '
                  'memories.',
                ),
                point(
                  Icons.block_outlined,
                  'Your memories are not used to train AI models — not Google\'s and not ours — '
                  'and they are never sold or used for advertising.',
                ),
                point(
                  Icons.delete_outline,
                  'You can delete any memory, or your whole account, at any time.',
                ),
                const SizedBox(height: Insets.sm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () =>
                        openLegalDocument(context, 'Privacy Policy', AppConfig.privacyUrl),
                    child: const Text('Read the privacy policy'),
                  ),
                ),
                const SizedBox(height: Insets.xl),
                FilledButton(
                  onPressed: _busy ? null : _accept,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: Insets.sm),
                    child: Text('I agree, continue'),
                  ),
                ),
                const SizedBox(height: Insets.sm),
                TextButton(
                  onPressed: _busy ? null : _decline,
                  child: const Text('Don\'t agree and sign out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
