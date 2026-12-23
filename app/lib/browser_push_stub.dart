import 'push.dart';

// Used in the Android app, where Firebase delivers notifications instead.
Future<BrowserPush> state() async => BrowserPush.unavailable;
Future<Map<String, dynamic>?> current() async => null;
Future<bool> askPermission() async => false;
Future<Map<String, dynamic>> subscribe(String key) => throw UnsupportedError('Only for the website');
Future<void> unsubscribe() async {}
void listen({required void Function() onReceive, required void Function(String? eventId) onOpen}) {}
