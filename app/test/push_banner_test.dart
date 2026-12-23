import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sra/api.dart';
import 'package:sra/push.dart';
import 'package:sra/push_banner.dart';
import 'package:sra/screens/profile.dart';
import 'package:sra/store.dart';

const _notification = 17, _denied = 0, _granted = 1, _permanentlyDenied = 4;

void main() {
  // Plays Android's part: the current permission, and what the person answers when asked.
  late int status, answer;
  late bool mayAskAgain;
  late List<String> calls;
  late Store store;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'checkPermissionStatus' => status,
        'requestPermissions' => {_notification: status = answer},
        'shouldShowRequestPermissionRationale' => mayAskAgain,
        _ => true,
      };
    });
    SharedPreferences.setMockInitialValues({});
    store = Store(await SharedPreferences.getInstance(), Api());
    (status, answer, mayAskAgain, calls) = (_denied, _granted, false, []);
  });

  Future<void> open(WidgetTester tester, {Widget child = const PushBanner()}) async {
    await Push.check(store);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: store, child: MaterialApp(home: Scaffold(body: child))));
  }

  testWidgets('the banner stays until notifications are allowed', (tester) async {
    await open(tester);
    expect(find.textContaining('Allow notifications to get updates'), findsOne);

    // Refused once: Android can ask again, so the banner still offers it.
    (answer, mayAskAgain) = (_denied, true);
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(find.text('Allow'), findsOne);

    answer = _granted;
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);
    expect(find.text('Notifications are on'), findsOne);
  });

  testWidgets('closing the banner hides it only until the app is opened again', (tester) async {
    await open(tester);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.text('Allow'), findsNothing);
    store = Store(await SharedPreferences.getInstance(), Api());
    await open(tester);
    expect(find.text('Allow'), findsOne);
  });

  testWidgets('once Android no longer asks, the banner opens the settings', (tester) async {
    await open(tester);
    answer = _permanentlyDenied;
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open settings'));
    expect(calls, contains('openAppSettings'));

    // Allowed there, and back in the app.
    status = _granted;
    await Push.check(store);
    await tester.pump();
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('people are asked after registering, unless they already allowed it', (tester) async {
    final button = Builder(builder: (context) => TextButton(onPressed: () => askForPush(context), child: const Text('go')));
    await open(tester, child: button);
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(Push.state.value, PushState.on);

    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Not now'), findsNothing);
  });

  testWidgets('the switch in the settings', (tester) async {
    bool on() => tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Notifications on this phone')).value;
    Future<void> tap() async {
      await tester.tap(find.text('Notifications on this phone'));
      await tester.pumpAndSettle();
    }

    await open(tester, child: const SettingsCard());
    expect(on(), isFalse);
    await tap();
    expect(on(), isTrue);

    // Android still allows it, but this phone was turned off. That is remembered.
    await tap();
    expect(on(), isFalse);
    store = Store(await SharedPreferences.getInstance(), Api());
    await open(tester, child: const SettingsCard());
    expect(on(), isFalse);
    await tap();
    expect(on(), isTrue);

    // Blocked in Android's settings, which is the only place to change it.
    status = _permanentlyDenied;
    await Push.check(store);
    await tester.pumpAndSettle();
    expect(on(), isFalse);
    await tap();
    expect(calls.last, 'openAppSettings');
  });
}
