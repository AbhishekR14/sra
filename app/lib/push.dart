import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'config.dart';
import 'store.dart';

/// Phone notifications. They need the association's Firebase project to be set at
/// build time; without it the app still shows every notice on the Notices page.
class Push {
  static bool _ready = false;
  static String? token;

  static Future<void> start({required void Function(String? eventId) onOpen, required void Function() onReceive}) async {
    if (kIsWeb || firebaseAppId.isEmpty) return;
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: firebaseApiKey,
          appId: firebaseAppId,
          projectId: firebaseProjectId,
          messagingSenderId: firebaseSenderId,
        ),
      );
      _ready = true;
      FirebaseMessaging.onMessage.listen((_) => onReceive());
      FirebaseMessaging.onMessageOpenedApp.listen((m) => onOpen(m.data['eventId'] as String?));
      final first = await FirebaseMessaging.instance.getInitialMessage();
      if (first != null) onOpen(first.data['eventId'] as String?);
    } catch (e) {
      debugPrint('Notifications are unavailable: $e');
    }
  }

  /// Links this phone to the logged-in member.
  static Future<void> register(Store store) async {
    if (!_ready || store.me == null) return;
    try {
      await FirebaseMessaging.instance.requestPermission();
      // The replacement is still off by default on Android.
      // ignore: deprecated_member_use
      final t = await FirebaseMessaging.instance.getToken();
      if (t == null || store.me == null) return;
      await store.api.post('/devices', {'token': t});
      token = t;
    } catch (e) {
      debugPrint('Could not register for notifications: $e');
    }
  }
}
