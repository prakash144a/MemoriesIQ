import 'local_store.dart';

/// Whether the person using this device has agreed to their memories being
/// processed by Google's Gemini AI.
///
/// Every memory is sent to Gemini to be transcribed, titled and searched, and
/// every recall question is answered by it. Apple's App Review Guidelines
/// (5.1.2(i)) require an app to say plainly when personal data goes to a
/// third-party AI and to get explicit permission first, so the app asks once,
/// after sign-in and before anything can be recorded.
///
/// Kept on the device and cleared at sign-out, so a shared phone asks the next
/// person rather than carrying the last person's answer. Versioned: if what is
/// sent, or to whom, changes materially, raising [version] asks everyone again.
class AiConsentStore {
  AiConsentStore._();

  static const version = 1;
  static const _key = 'ai_consent';

  static Future<bool> hasConsented() async =>
      await LocalStore.read(_key) == '$version';

  static Future<void> record() => LocalStore.write(_key, '$version');

  static Future<void> clear() => LocalStore.delete(_key);
}
