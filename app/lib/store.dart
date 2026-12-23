import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'l10n.dart';
import 'models.dart';

/// Everything the screens show. The last known data is kept on the phone, so the
/// app opens instantly and attendance can be marked without internet.
class Store extends ChangeNotifier {
  Store(this.prefs, this.api) {
    api.onSignedOut = _clearSession;
    language = Language.values.asNameMap()[prefs.getString('language')] ?? Language.english;
    api.token = prefs.getString('token');
    final saved = _cached('me');
    if (api.token != null && saved != null) {
      me = Member.fromJson(saved);
      _loadCache();
    }
  }

  final SharedPreferences prefs;
  final Api api;

  Member? me;
  List<Event> events = [];
  List<Member> members = [];
  List<Registration> registrations = [];
  List<Notice> notices = [];
  String? latestVersion, apkUrl;
  bool needsSetup = false;
  bool offline = false;

  /// True right after registering, to ask for a photo and family members.
  bool completeProfile = false;

  /// The reminder to allow notifications was closed. Not saved, so it returns when the app is opened again.
  bool pushBannerClosed = false;

  /// Something the admin should know about, such as a change the server refused.
  String? warning;

  final Map<String, Map<String, Party>> _attendance = {};
  final Map<String, Map<String, Party>> _rsvps = {};
  List<Json> _queue = [];
  Timer? _retry;
  Future<void>? _syncing;

  dynamic _cached(String key) {
    final text = prefs.getString('cache.$key');
    return text == null ? null : jsonDecode(text);
  }

  void _save(String key, Object value) => unawaited(prefs.setString('cache.$key', jsonEncode(value)));

  static List<T> _list<T>(dynamic json, T Function(Json) read) =>
      [for (final item in (json as List? ?? const [])) read(item as Json)];

  void _loadCache() {
    events = _list(_cached('events'), Event.fromJson);
    members = _list(_cached('members'), Member.fromJson);
    notices = _list(_cached('notices'), Notice.fromJson);
    _queue = [for (final q in jsonDecode(prefs.getString('queue.${me!.id}') ?? '[]') as List) q as Json];
    if (_queue.isNotEmpty) _scheduleSync();
  }

  // ---- Settings of this phone or browser, kept after logging out ----

  bool get dark => prefs.getBool('dark') ?? false;

  void setDark(bool on) {
    unawaited(prefs.setBool('dark', on));
    notifyListeners();
  }

  void setLanguage(Language choice) {
    language = choice;
    unawaited(prefs.setString('language', choice.name));
    notifyListeners();
  }

  /// Notifications were turned off here on purpose, so an allowed browser is not linked by itself.
  bool get pushTurnedOff => prefs.getBool('pushTurnedOff') ?? false;
  set pushTurnedOff(bool off) => unawaited(prefs.setBool('pushTurnedOff', off));

  // ---- Session ----

  Future<void> loadConfig() async {
    try {
      final c = await api.get('/config');
      needsSetup = c['needsSetup'];
      latestVersion = c['latestVersion'];
      apkUrl = c['apkUrl'];
      notifyListeners();
    } on ApiError {
      // The app works without this; it is asked for again next time.
    }
  }

  Future<void> login(String phone, String pin) async =>
      _startSession(await api.post('/login', {'phone': phone, 'pin': pin}));

  Future<void> register(Json details) async => _startSession(await api.post('/register', details), isNew: true);

  Future<void> _startSession(dynamic result, {bool isNew = false}) async {
    api.token = result['token'];
    await prefs.setString('token', api.token!);
    needsSetup = false;
    _setMe(result['me']);
    completeProfile = isNew || (me!.pending && me!.photoVersion == 0);
    _loadCache();
    notifyListeners();
    unawaited(refresh());
  }

  void profileCompleted() {
    completeProfile = false;
    notifyListeners();
  }

  void _setMe(Json json) {
    me = Member.fromJson(json);
    _save('me', json);
  }

  Future<void> logout(String? device) async {
    try {
      await api.post('/logout', {'device': device});
    } on ApiError {
      // Still log out on this phone.
    }
    _clearSession();
  }

  void _clearSession() {
    if (api.token == null) return;
    api.token = null;
    unawaited(prefs.remove('token'));
    // Attendance waiting to be sent stays saved, and is sent when the same admin logs in again.
    for (final key in prefs.getKeys().where((k) => k.startsWith('cache.')).toList()) {
      unawaited(prefs.remove(key));
    }
    _retry?.cancel();
    me = null;
    events = [];
    members = [];
    registrations = [];
    notices = [];
    _queue = [];
    _attendance.clear();
    _rsvps.clear();
    offline = false;
    completeProfile = false;
    notifyListeners();
  }

  Future<void> updateMe(Json changes) async {
    _setMe(await api.call('PATCH', '/me', changes));
    notifyListeners();
  }

  /// Adds a family member, or changes the one with [id]. [owner] is set when an admin does it for a member.
  Future<void> saveFamily({String? owner, String? id, required String name, required String relation}) async {
    final details = {'name': name, 'relation': relation};
    await (id == null
        ? api.post('/family', {'memberId': ?owner, ...details})
        : api.call('PUT', '/family/$id', details));
    await _reloadPeople();
  }

  Future<void> removeFamily(String id) async {
    await api.call('DELETE', '/family/$id');
    await _reloadPeople();
  }

  Future<void> _reloadPeople() async {
    _setMe(await api.get('/me'));
    if (me!.isAdmin) await _load('members', '/members', (j) => members = _list(j, Member.fromJson));
    notifyListeners();
  }

  Future<void> changePin(String oldPin, String newPin) async {
    await api.post('/me/pin', {'oldPin': oldPin, 'newPin': newPin});
    _setMe(await api.get('/me'));
    notifyListeners();
  }

  // ---- Loading ----

  /// Reloads everything. Without internet it keeps what is already on screen.
  Future<void> refresh() async {
    if (me == null) return;
    try {
      _setMe(await api.get('/me'));
      await Future.wait([
        _load('events', '/events', (j) => events = _list(j, Event.fromJson)),
        _load('notices', '/notices', (j) => notices = _list(j, Notice.fromJson)),
        if (!me!.pending) _load('members', '/members', (j) => members = _list(j, Member.fromJson)),
        if (me!.isAdmin) ...[
          _load('registrations', '/registrations', (j) => registrations = _list(j, Registration.fromJson)),
        ],
      ]);
      offline = false;
      if (_queue.isNotEmpty) unawaited(sync());
    } on ApiError catch (e) {
      if (me == null) return;
      offline = e.temporary;
    }
    notifyListeners();
  }

  Future<void> _load(String key, String path, void Function(dynamic) apply) async {
    final token = api.token;
    final json = await api.get(path);
    if (token == null || token != api.token) return; // Logged out meanwhile.
    apply(json);
    _save(key, json as Object);
  }

  Event? event(String id) => events.where((e) => e.id == id).firstOrNull;

  /// Updates the lists with an event the server just returned.
  Event putEvent(dynamic json) {
    final e = Event.fromJson(json as Json);
    events = [e, ...events.where((x) => x.id != e.id)]..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    notifyListeners();
    return e;
  }

  void putMember(dynamic json) {
    final m = Member.fromJson(json as Json);
    members = [m, ...members.where((x) => x.id != m.id)]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    notifyListeners();
  }

  int get unreadNotices {
    final seen = prefs.getString('noticesSeen');
    if (seen == null) return notices.length;
    return notices.where((n) => n.createdAt.isAfter(DateTime.parse(seen))).length;
  }

  void markNoticesSeen() {
    if (unreadNotices == 0) return;
    unawaited(prefs.setString('noticesSeen', notices.first.createdAt.toIso8601String()));
    notifyListeners();
  }

  void closePushBanner(bool closed) {
    pushBannerClosed = closed;
    notifyListeners();
  }

  void clearWarning() {
    warning = null;
    notifyListeners();
  }

  // ---- Attendance ----

  int get waitingToSend => _queue.length;

  /// Who is present, including marks that have not reached the server yet.
  Map<String, Party> attendance(String eventId) {
    final result = {...(_attendance[eventId] ?? _readParties('attendance', eventId))};
    for (final q in _queue.where((q) => q['event'] == eventId)) {
      if (q['present'] as bool) {
        result[q['member']] = Party.fromJson(q);
      } else {
        result.remove(q['member']);
      }
    }
    return result;
  }

  Map<String, Party> rsvps(String eventId) => _rsvps[eventId] ?? _readParties('rsvps', eventId);

  Map<String, Party> _readParties(String kind, String eventId) => {
        for (final row in (_cached('$kind.$eventId') as List? ?? const []))
          if (row['coming'] != false) row['member_id'] as String: Party.fromJson(row as Json),
      };

  Future<void> loadAttendance(String eventId) async {
    try {
      final json = await api.get('/events/$eventId/attendance');
      if (me == null) return;
      for (final (kind, target) in [('attendance', _attendance), ('rsvps', _rsvps)]) {
        _save('$kind.$eventId', json[kind] as Object);
        target[eventId] = {
          for (final row in json[kind] as List)
            if (row['coming'] != false) row['member_id'] as String: Party.fromJson(row as Json),
        };
      }
      offline = false;
      if (_queue.isNotEmpty) unawaited(sync());
    } on ApiError catch (e) {
      offline = e.temporary;
    }
    notifyListeners();
  }

  /// Marks a member present, or absent when [party] is null. Shows at once and is
  /// sent in the background, however long the internet is away.
  void mark(String eventId, String memberId, Party? party) {
    _queue.add({
      'event': eventId,
      'member': memberId,
      'present': party != null,
      ...(party ?? const Party()).toJson(),
    });
    _saveQueue();
    notifyListeners();
    unawaited(sync());
  }

  void _saveQueue() => unawaited(prefs.setString('queue.${me!.id}', jsonEncode(_queue)));

  void _scheduleSync() {
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 15), sync);
  }

  /// Sends waiting marks in the order they were made.
  Future<void> sync() => _syncing ??= _sync().whenComplete(() => _syncing = null);

  Future<void> _sync() async {
    final owner = me?.id;
    while (_queue.isNotEmpty) {
      final q = _queue.first;
      final path = '/events/${q['event']}/attendance/${q['member']}';
      final party = Party.fromJson(q);
      final present = q['present'] as bool;
      try {
        await (present ? api.call('PUT', path, party.toRequest()) : api.call('DELETE', path));
        if (me?.id != owner) return;
        offline = false;
      } on ApiError catch (e) {
        if (me?.id != owner) return; // Logged out: the marks stay saved for this admin.
        if (e.temporary) {
          offline = true;
          _scheduleSync();
          notifyListeners();
          return;
        }
        warning = tr('One attendance mark was not accepted: {0}', [e.message]);
        _queue.removeAt(0);
        _saveQueue();
        notifyListeners();
        continue;
      }
      final map = _attendance[q['event']] ??= _readParties('attendance', q['event']);
      present ? map[q['member']] = party : map.remove(q['member']);
      _queue.removeAt(0);
      _saveQueue();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }
}
