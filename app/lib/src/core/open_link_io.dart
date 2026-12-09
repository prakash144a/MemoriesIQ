import 'package:url_launcher/url_launcher.dart';

/// Open [url] in the phone's browser. False when that could not be done, so
/// the caller can show the address instead.
Future<bool> openLink(String url) async {
  try {
    return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
