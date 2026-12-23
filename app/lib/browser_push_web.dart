import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'push.dart';

// A scope of its own keeps the worker away from the pages, which it does not need to control.
const _scope = '/push/';

bool get _supported =>
    web.window.navigator.has('serviceWorker') && globalContext.has('PushManager') && globalContext.has('Notification');

web.ServiceWorkerContainer get _workers => web.window.navigator.serviceWorker;

Future<web.ServiceWorkerRegistration?> _registration() async {
  final r = await _workers.getRegistration(_scope).toDart;
  return r != null && r.scope.endsWith(_scope) ? r : null;
}

Future<web.PushSubscription?> _subscription() async => await (await _registration())?.pushManager.getSubscription().toDart;

Future<PushState> state() async {
  if (!_supported) {
    // iPhones allow notifications only for a website that was added to the home screen.
    return RegExp('iPhone|iPad').hasMatch(web.window.navigator.userAgent) ? PushState.needsInstall : PushState.unavailable;
  }
  if (web.Notification.permission == 'denied') return PushState.blocked;
  return web.Notification.permission == 'granted' && await _subscription() != null ? PushState.on : PushState.off;
}

Map<String, dynamic> _details(web.PushSubscription s) => (s.toJSON().dartify() as Map).cast<String, dynamic>();

Future<Map<String, dynamic>?> current() async {
  if (!allowed) return null;
  final s = await _subscription();
  return s == null ? null : _details(s);
}

bool get allowed => _supported && web.Notification.permission == 'granted';

/// Must run directly from a tap, or browsers refuse to ask.
Future<bool> askPermission() async => (await web.Notification.requestPermission().toDart).toDart == 'granted';

Future<Map<String, dynamic>> subscribe(String key) async {
  await _workers.register('/push-sw.js'.toJS, web.RegistrationOptions(scope: _scope)).toDart;
  for (var i = 0; i < 50 && (await _registration())?.active == null; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  final manager = (await _registration())!.pushManager;
  // One made with an older key would be refused.
  await unsubscribe();
  return _details(await manager
      .subscribe(web.PushSubscriptionOptionsInit(userVisibleOnly: true, applicationServerKey: key.toJS))
      .toDart);
}

Future<void> unsubscribe() async => await (await _subscription())?.unsubscribe().toDart;

void listen({
  required void Function() onPermission,
  required void Function() onReceive,
  required void Function(String? eventId) onOpen,
}) {
  if (!_supported) return;
  unawaited(_watchPermission(onPermission));
  _workers.onmessage = (web.MessageEvent e) {
    final message = e.data.dartify();
    if (message is! Map) return;
    if (message['type'] == 'received') onReceive();
    if (message['type'] == 'open') onOpen(message['eventId'] as String?);
  }.toJS;
}

web.PermissionStatus? _permission;

/// Tells when someone allows or blocks notifications in the browser's own settings.
Future<void> _watchPermission(void Function() onChange) async {
  try {
    _permission = await web.window.navigator.permissions.query({'name': 'notifications'}.jsify()! as JSObject).toDart;
    _permission!.onchange = (web.Event _) {
      onChange();
    }.toJS;
  } catch (_) {
    // Some browsers cannot tell. It is looked up again whenever the page is opened.
  }
}
