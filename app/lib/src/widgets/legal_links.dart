import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/open_link.dart';

/// Open a legal document in the browser, or show its address where that is not
/// possible, so the link is never a dead end.
Future<void> openLegalDocument(BuildContext context, String title, String url) async {
  if (await openLink(url) || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: SelectableText('Read it at:\n\n$url'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// The privacy policy and terms as two list rows, for Settings.
///
/// Both stores expect the privacy policy to be reachable from inside the app
/// at any time, not only on the sign-in screen someone has already passed.
class LegalLinkTiles extends StatelessWidget {
  const LegalLinkTiles({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.privacy_tip_outlined),
          title: const Text('Privacy Policy'),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => openLegalDocument(context, 'Privacy Policy', AppConfig.privacyUrl),
        ),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: const Text('Terms of Service'),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => openLegalDocument(context, 'Terms of Service', AppConfig.termsUrl),
        ),
      ],
    );
  }
}
