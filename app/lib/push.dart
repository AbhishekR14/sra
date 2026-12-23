import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import 'api.dart';
import 'browser_push_stub.dart' if (dart.library.js_interop) 'browser_push_web.dart' as web_push;
import 'config.dart';
import 'l10n.dart';
import 'store.dart';

/// Whether this phone or browser shows the association's notifications.
enum PushState { unavailable, needsInstall, blocked, off, on }

/// Notifications outside the app. The Android app needs the association's Firebase
/// project to be set at build time; the website uses the browser's own service.
/// Without them every notice can still be read on the Notices page.
class Push {
  static bool _ready = false;

  /// What the server knows this phone or browser by.
  static String? token;
  static final state = ValueNotifier(PushState.unavailable);

  /// Android refused without asking, so only its settings can change it.
  static bool _refused = false;

  static Future<void> start({required void Function(String? eventId) onOpen, required void Function() onReceive}) async {
    if (kIsWeb) {
      web_push.listen(onReceive: onReceive, onOpen: onOpen);
      return check();
    }
    await check();
    if (firebaseAppId.isEmpty) return;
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

  /// Links this phone, or a browser that already agreed, to whoever is logged in.
  static Future<void> register(Store store) async {
    try {
      if (kIsWeb) {
        final subscription = await web_push.current();
        if (subscription != null && store.me != null) await _save(store, subscription);
        return;
      }
      if (!_ready || store.me == null) return;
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

  /// Looks again, because people can change this in the settings of their phone or browser.
  static Future<void> check() async {
    try {
      state.value = await (kIsWeb ? web_push.state() : _phone());
    } catch (e) {
      debugPrint('Notifications are unavailable: $e');
    }
  }

  static Future<PushState> _phone() async {
    final status = await Permission.notification.status;
    if (status.isGranted) {
      _refused = false;
      return PushState.on;
    }
    return _refused || status.isPermanentlyDenied ? PushState.blocked : PushState.off;
  }

  static Future<void> _save(Store store, Map<String, dynamic> subscription) async {
    final keys = subscription['keys'] as Map;
    final endpoint = subscription['endpoint'] as String;
    await store.api.post('/browsers', {'endpoint': endpoint, 'p256dh': keys['p256dh'], 'auth': keys['auth']});
    token = endpoint;
  }

  /// Asks for permission and turns notifications on. Call it directly from a tap.
  static Future<void> turnOn(Store store) async {
    if (!kIsWeb) {
      final status = await Permission.notification.request();
      _refused = !status.isGranted && !await Permission.notification.shouldShowRequestRationale;
      return check();
    }
    try {
      if (!await web_push.askPermission()) return;
      final key = (await store.api.get('/browsers/key'))['key'] as String;
      await _save(store, await web_push.subscribe(key));
    } on ApiError {
      await web_push.unsubscribe();
      rethrow;
    } catch (e) {
      debugPrint('Could not turn on notifications: $e');
      throw ApiError(tr('This browser could not turn on notifications. Try Chrome, and not a private window.'));
    } finally {
      await check();
    }
  }

  static Future<void> turnOffBrowser(Store store) async {
    final endpoint = (await web_push.current())?['endpoint'];
    await web_push.unsubscribe();
    token = null;
    await check();
    if (endpoint != null) await store.api.post('/browsers/remove', {'endpoint': endpoint});
  }
}
