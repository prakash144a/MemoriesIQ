// Firebase configuration for MemoriesIQ (Android, iOS + web).
//
// Values pulled from the apps registered on project `memoriesiq-prod`:
//   Android  com.memoriesiq.app
//   iOS      com.memoriesiq.app
//   Web      used by the admin console
//
// Written by hand rather than by `flutterfire configure`, which crashes on this
// project: the web app has no `measurementId` (no Google Analytics), and the
// CLI version resolvable here casts that field to a non-nullable String. The
// values are identical to what it would have produced.
//
// Firebase API keys are client identifiers, restricted by API-key restrictions
// and security rules — not secrets. They are meant to ship in the client.
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not configured for $defaultTargetPlatform - '
          'only Android, iOS and web are set up.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyD0CgeilU7XivuZ4wwO9K67e30Uq9rnGvg',
    appId: '1:1009761884809:android:6972ef149019925f240458',
    messagingSenderId: '1009761884809',
    projectId: 'memoriesiq-prod',
    storageBucket: 'memoriesiq-prod.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyAE6i6t3w9aLRvemygxApEx_42vYHAPxFc',
    appId: '1:1009761884809:ios:847b71c3b90d3228240458',
    messagingSenderId: '1009761884809',
    projectId: 'memoriesiq-prod',
    storageBucket: 'memoriesiq-prod.firebasestorage.app',
    iosBundleId: 'com.memoriesiq.app',
  );

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyCJ3ISTRljsvfsMsksqXMV0uXkLnlnzHdY',
    appId: '1:1009761884809:web:c9cec924c3d671a6240458',
    messagingSenderId: '1009761884809',
    projectId: 'memoriesiq-prod',
    authDomain: 'memoriesiq-prod.firebaseapp.com',
    storageBucket: 'memoriesiq-prod.firebasestorage.app',
  );
}
