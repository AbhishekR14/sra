import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sra/api.dart';
import 'package:sra/models.dart';
import 'package:sra/store.dart';

const me = {'id': 'me', 'name': 'Admin', 'phone': '9000000001', 'photo_version': 0, 'role': 'admin', 'joined_on': '2026-01-01'};

void main() {
  late bool online;
  late int? refuseWith;
  late List<String> received;

  Api fakeApi() => Api(client: MockClient((r) async {
        if (!online) throw const SocketException('offline');
        if (refuseWith != null) return http.Response(jsonEncode({'error': 'No'}), refuseWith!);
        if (r.url.path == '/api/me') return http.Response(jsonEncode(me), 200);
        if (r.method == 'PUT' || r.method == 'DELETE') {
          received.add('${r.method} ${r.url.pathSegments.last}');
          return http.Response('{"ok":true}', 200);
        }
        return http.Response('[]', 200);
      }));

  Future<Store> open() async => Store(await SharedPreferences.getInstance(), fakeApi());

  setUp(() {
    online = true;
    refuseWith = null;
    received = [];
    SharedPreferences.setMockInitialValues({'token': 't', 'cache.me': jsonEncode(me)});
  });

  test('marks made without internet survive a restart and are sent in order', () async {
    online = false;
    var store = await open();
    store.mark('e', 'asha', const Party(2, ['Meena']));
    store.mark('e', 'ravi', const Party());
    store.mark('e', 'ravi', null);
    await store.sync();
    expect(store.offline, isTrue);
    expect(store.attendance('e').keys, ['asha']);
    store.dispose();

    store = await open();
    expect(store.waitingToSend, 3);
    expect(store.attendance('e')['asha']!.names, ['Meena']);
    online = true;
    await store.sync();
    expect(received, ['PUT asha', 'PUT ravi', 'DELETE ravi']);
    expect(store.waitingToSend, 0);
    expect(store.offline, isFalse);
    expect(store.attendance('e').keys, ['asha']);
    store.dispose();
  });

  test('a mark the server refuses is reported, not retried forever', () async {
    refuseWith = 404;
    final store = await open();
    store.mark('e', 'asha', const Party());
    await store.sync();
    expect(store.waitingToSend, 0);
    expect(store.warning, contains('not accepted'));
    expect(store.attendance('e'), isEmpty);
    store.dispose();
  });

  test('server trouble keeps the marks waiting', () async {
    refuseWith = 500;
    final store = await open();
    store.mark('e', 'asha', const Party());
    await store.sync();
    expect(store.waitingToSend, 1);
    store.dispose();
  });

  test('being logged out by the server keeps unsent marks for the next login', () async {
    refuseWith = 401;
    final store = await open();
    store.mark('e', 'asha', const Party());
    await store.sync();
    expect(store.me, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('token'), isNull);
    expect(prefs.getString('cache.me'), isNull);
    expect(jsonDecode(prefs.getString('queue.me')!), hasLength(1));
    store.dispose();
  });
}
