import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'config.dart';
import 'l10n.dart';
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
  await initializeDateFormatting();
  final store = Store(await SharedPreferences.getInstance(), Api());
  runApp(ChangeNotifierProvider.value(value: store, child: const SraApp()));
}

class SraApp extends StatefulWidget {
  const SraApp({super.key});

  @override
  State<SraApp> createState() => _SraAppState();
}

class _SraAppState extends State<SraApp> {
  late final Store _store = context.read<Store>();
  Language _shown = language;

  @override
  void initState() {
    super.initState();
    _store.addListener(_languageChanged);
  }

  /// Redraws every open page in the new language, without closing any of them.
  void _languageChanged() {
    if (_shown == language) return;
    _shown = language;
    void redraw(Element e) {
      e.markNeedsBuild();
      e.visitChildren(redraw);
    }

    redraw(context as Element);
  }

  @override
  void dispose() {
    _store.removeListener(_languageChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: shortName,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: context.select((Store s) => s.dark) ? ThemeMode.dark : ThemeMode.light,
        locale: Locale(language.code),
        supportedLocales: [for (final l in Language.values) Locale(l.code)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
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
  bool _wasHidden = false;

  /// Set when the website was opened by scanning an event's QR code with the camera.
  ({String eventId, String code})? _checkin = kIsWeb ? parseCheckin(Uri.base.fragment) : null;

  /// Set when the website was opened from a notification.
  String? _eventLink = kIsWeb ? parseEventLink(Uri.base.fragment) : null;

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
      _store,
      onReceive: () => _store.refresh(),
      onOpen: _openEvent,
    );
    _sessionChanged();
  }

  Future<void> _openEvent(String? id) async {
    await _store.refresh();
    if (mounted && id != null && _store.event(id) != null) unawaited(push(context, EventScreen(id)));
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
    unawaited(Push.register(_store));
    if (_store.me!.pending) return; // Runs again, as a member, once approved.
    if (_eventLink case final id?) {
      _eventLink = null;
      unawaited(_openEvent(id));
    }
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
    if (state == AppLifecycleState.hidden) _wasHidden = true;
    if (state != AppLifecycleState.resumed) return;
    unawaited(_store.refresh());
    unawaited(Push.recheck(_store));
    if (_wasHidden) _store.closePushBanner(false);
    _wasHidden = false;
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
