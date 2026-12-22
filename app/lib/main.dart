import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'config.dart';
import 'models.dart';
import 'push.dart';
import 'screens/auth.dart';
import 'screens/checkin.dart';
import 'screens/events.dart';
import 'screens/home.dart';
import 'screens/profile.dart';
import 'store.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = Store(await SharedPreferences.getInstance(), Api());
  runApp(ChangeNotifierProvider.value(value: store, child: const SraApp()));
}

class SraApp extends StatelessWidget {
  const SraApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: shortName,
        theme: buildTheme(),
        debugShowCheckedModeBanner: false,
        // The address is read once in _Root; it is not used for moving around the app.
        onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => const _Root()),
        onGenerateInitialRoutes: (_) => [MaterialPageRoute(builder: (_) => const _Root())],
      );
}

class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> with WidgetsBindingObserver {
  late final Store _store = context.read<Store>();
  String? _signedInAs;

  /// Set when the website was opened by scanning an event's QR code with the camera.
  ({String eventId, String code})? _checkin = kIsWeb ? parseCheckin(Uri.base.fragment) : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _store.addListener(_sessionChanged);
    unawaited(_start());
  }

  Future<void> _start() async {
    unawaited(_store.loadConfig());
    unawaited(_store.refresh());
    await Push.start(
      onReceive: () => _store.refresh(),
      onOpen: (eventId) async {
        await _store.refresh();
        if (mounted && eventId != null && _store.event(eventId) != null) {
          unawaited(push(context, EventScreen(eventId)));
        }
      },
    );
    _sessionChanged();
  }

  Future<void> push(BuildContext context, Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  void _sessionChanged() {
    final id = _store.me?.id;
    if (id == _signedInAs || !mounted) return;
    _signedInAs = id;
    if (id == null) {
      // Close anything still open from the previous session.
      Navigator.of(context).popUntil((r) => r.isFirst);
      return;
    }
    if (_store.me!.pending) return; // Runs again, as a member, once approved.
    unawaited(Push.register(_store));
    final link = _checkin;
    if (link != null) {
      _checkin = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(push(context, CheckinScreen(eventId: link.eventId, code: link.code)));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_store.refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_sessionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = context.select((Store s) => s.me);
    if (me == null) return AuthScreen(forCheckin: _checkin != null);
    if (context.select((Store s) => s.completeProfile)) return const CompleteProfileScreen();
    if (me.mustChangePin) return const ChangePinScreen(forced: true);
    return const HomeScreen();
  }
}
