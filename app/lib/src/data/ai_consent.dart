import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/ai_consent_store.dart';

/// Whether this device has the signed-in person's agreement to AI processing.
///
/// Read once from [AiConsentStore]; [AiConsent.accept] records it and lets the
/// app through. Reset at sign-out along with the rest of the account's state.
class AiConsent extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => AiConsentStore.hasConsented();

  Future<void> accept() async {
    await AiConsentStore.record();
    state = const AsyncData(true);
  }
}

final aiConsentProvider = AsyncNotifierProvider<AiConsent, bool>(AiConsent.new);
