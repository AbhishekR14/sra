import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../config.dart';
import '../l10n.dart';
import '../models.dart';
import '../push_banner.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'attendance.dart';
import 'checkin.dart';
import 'feedback.dart';
import 'notices.dart';
import 'rsvps.dart';

class EventsTab extends StatelessWidget {
  const EventsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final upcoming = store.events.where((e) => !e.isOver).toList().reversed.toList();
    final past = store.events.where((e) => e.isOver).toList();
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: store.me?.isAdmin ?? false
          ? FloatingActionButton.extended(
              onPressed: () => push(context, const EventEditor()), icon: const Icon(Icons.add), label: Text(tr('New event')))
          : null,
      body: Column(children: [
        const PushBanner(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: store.refresh,
            child: PageWidth(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  if (!(store.me?.pending ?? false)) ...[
                    FilledButton.icon(
                      onPressed: () => push(context, const ScanScreen()),
                      icon: const Icon(Icons.qr_code_scanner),
                      label: Text(tr('Scan QR to mark my attendance')),
                    ),
                    const SizedBox(height: 10),
                    Center(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44), shape: const StadiumBorder()),
                        onPressed: () => push(context, const FeedbackScreen()),
                        icon: const Icon(Icons.rate_review_outlined),
                        label: Text(tr('Feedback or complaint')),
                      ),
                    ),
                  ],
                  if (store.events.isEmpty)
                    EmptyState(icon: Icons.event_outlined, text: tr('No events yet. New events will appear here.')),
                  if (upcoming.isNotEmpty) SectionTitle(tr('Now and upcoming')),
                  for (final e in upcoming) _EventCard(e),
                  if (past.isNotEmpty) SectionTitle(tr('Past events')),
                  for (final e in past) _EventCard(e),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard(this.event);
  final Event event;

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.read<Store>().me?.isAdmin ?? false;
    final e = event;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          onTap: () => push(context, EventScreen(e.id)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _DateBlock(e.startsAt, faded: e.isOver || e.cancelled),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text([timeFormat.format(e.startsAt), if (e.venue.isNotEmpty) e.venue].join(' · '),
                      style: TextStyle(color: context.muted)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    if (e.cancelled) TagChip(tr('Cancelled'), color: context.danger),
                    if (e.attended != null)
                      TagChip(tr('You attended'), color: context.good, icon: Icons.check)
                    else if (!e.isOver && e.coming != null)
                      TagChip(e.coming! ? tr('You are coming') : tr('Not coming'), color: e.coming! ? context.good : context.muted),
                    if (isAdmin && e.presentMembers > 0) TagChip(tr('{0} present', [e.presentMembers + e.presentGuests])),
                    if (isAdmin && !e.isOver && e.comingMembers > 0) TagChip(tr('{0} coming', [e.comingMembers + e.comingGuests])),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _DateBlock extends StatelessWidget {
  const _DateBlock(this.date, {required this.faded});
  final DateTime date;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final color = faded ? context.faint : context.accent;
    return SizedBox(
      width: 48,
      child: Column(children: [
        Text(DateFormat('MMM', language.code).format(date),
            style: TextStyle(color: faded ? color : context.danger, fontWeight: FontWeight.w700)),
        Text('${date.day}', style: TextStyle(fontSize: 26, height: 1.1, fontWeight: FontWeight.w700, color: color)),
        Text('${date.year}', style: TextStyle(fontSize: 12, color: context.faint)),
      ]),
    );
  }
}

class EventScreen extends StatelessWidget {
  const EventScreen(this.eventId, {super.key});
  final String eventId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final e = store.event(eventId);
    final isAdmin = store.me?.isAdmin ?? false;
    if (e == null) {
      return Scaffold(appBar: AppBar(), body: EmptyState(icon: Icons.event_busy, text: tr('This event is no longer available.')));
    }
    return Scaffold(
      appBar: AppBar(title: Text(tr('Event')), actions: [
        if (isAdmin)
          IconButton(tooltip: tr('Edit event'), onPressed: () => push(context, EventEditor(event: e)), icon: const Icon(Icons.edit_outlined)),
      ]),
      body: PageWidth(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 32), children: [
          Text(e.name, style: TextStyle(fontSize: 25, height: 1.2, fontWeight: FontWeight.w700, color: context.accent)),
          const SizedBox(height: 12),
          if (e.cancelled) Align(alignment: Alignment.centerLeft, child: TagChip(tr('Cancelled'), color: context.danger)),
          _info(context, Icons.schedule, tr('{0} to {1}', [formatWhen(e.startsAt), formatEnd(e.startsAt, e.endsAt)])),
          if (e.venue.isNotEmpty) _info(context, Icons.place_outlined, e.venue),
          if (e.lat != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => launchUrl(
                    switch (_placeAt(e.lat, e.lng)) {
                      final place? => Uri.parse(place.map),
                      null => Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': '${e.lat},${e.lng}'}),
                    },
                    mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.map_outlined),
                label: Text(tr('Open in Google Maps')),
              ),
            ),
          if (e.description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(e.description, style: const TextStyle(fontSize: 16, height: 1.45)),
          ],
          if (isAdmin) _AdminPanel(e),
          if (store.me?.pending ?? false) ...[
            const SizedBox(height: 20),
            Card(
              child: ListTile(
                leading: Icon(Icons.hourglass_top, color: context.accent),
                title: Text(tr('Waiting for approval')),
                subtitle: Text(tr('Once an admin approves you, you can say if you are coming, mark your attendance and send feedback.')),
              ),
            ),
          ] else ...[
            SectionTitle(tr('Your attendance')),
            _MyAttendance(e),
            if (!e.cancelled && !e.isOver) ...[SectionTitle(tr('Are you coming?')), _Rsvp(e)],
            SectionTitle(tr('Feedback')),
            FeedbackForm(eventId: e.id),
          ],
        ]),
      ),
    );
  }

  Widget _info(BuildContext context, IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: context.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
        ]),
      );
}

class _MyAttendance extends StatelessWidget {
  const _MyAttendance(this.event);
  final Event event;

  @override
  Widget build(BuildContext context) {
    final attended = event.attended;
    if (attended != null) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.check_circle, color: context.good, size: 32),
          title: Text(tr('You are marked present')),
          subtitle: Text(attended.label(context.read<Store>().me?.family ?? const [])),
        ),
      );
    }
    if (event.checkinOpen) {
      return FilledButton.icon(
          onPressed: () => push(context, const ScanScreen()),
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(tr('Scan QR at the venue')));
    }
    return Card(
      child: ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(event.cancelled || event.closesAt.isBefore(DateTime.now())
            ? tr('You were not marked present')
            : tr('Scan the QR code at the venue, from {0} to {1}.', [formatWhen(event.opensAt), formatEnd(event.opensAt, event.closesAt)])),
      ),
    );
  }
}

class _Rsvp extends StatefulWidget {
  const _Rsvp(this.event);
  final Event event;

  @override
  State<_Rsvp> createState() => _RsvpState();
}

class _RsvpState extends State<_Rsvp> {
  late bool? _coming = widget.event.coming;
  late Party _party = widget.event.rsvp ?? const Party();

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SegmentedButton<bool>(
              emptySelectionAllowed: true,
              segments: [
                ButtonSegment(value: true, label: Text(tr('Yes, coming'))),
                ButtonSegment(value: false, label: Text(tr('Not coming'))),
              ],
              selected: {?_coming},
              onSelectionChanged: (s) => setState(() => _coming = s.firstOrNull),
            ),
            if (_coming == true) ...[
              const SizedBox(height: 14),
              PartyEditor(
                  initial: _party,
                  family: context.watch<Store>().me?.family ?? const [],
                  label: tr('Who will come with you?'),
                  onChanged: (p) => _party = p),
            ],
            const SizedBox(height: 14),
            ActionButton(
              label: tr('Save my answer'),
              onPressed: _coming == null
                  ? null
                  : () async {
                      final store = context.read<Store>();
                      store.putEvent(await store.api
                          .call('PUT', '/events/${widget.event.id}/rsvp', {'coming': _coming, ..._party.toRequest()}));
                      if (context.mounted) showMessage(context, tr('Thank you, your answer is saved'));
                    },
            ),
          ]),
        ),
      );
}

class _AdminPanel extends StatelessWidget {
  const _AdminPanel(this.event);
  final Event event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    Widget row(IconData icon, String title, String subtitle, Widget screen) => ListTile(
          leading: Icon(icon, color: context.accent),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => push(context, screen),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(tr('For admins')),
      Card(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _count(context, tr('Present'), e.presentMembers, e.presentGuests),
              _count(context, tr('Said they are coming'), e.comingMembers, e.comingGuests, onTap: () => push(context, RsvpScreen(e.id))),
            ]),
          ),
          const Divider(height: 1),
          row(Icons.how_to_reg_outlined, tr('Mark attendance'), tr('Search members by name or number'), AttendanceScreen(e.id)),
          row(Icons.qr_code_2, tr('Show event QR'), e.lat == null ? tr('Set the location first') : tr('Members scan this at the venue'),
              QrScreen(e.id)),
          row(Icons.campaign_outlined, tr('Notify members'), tr('Send a message about this event'), NoticeEditor(event: e)),
          row(Icons.rate_review_outlined, tr('Read feedback'), tr('Only admins can see this'), FeedbackList(eventId: e.id)),
          ListTile(
            leading: Icon(Icons.share_outlined, color: context.accent),
            title: Text(tr('Share on WhatsApp')),
            onTap: () => shareOnWhatsApp([
              '*${e.name}*',
              formatWhen(e.startsAt),
              if (e.venue.isNotEmpty) e.venue,
              if (e.description.isNotEmpty) '\n${e.description}',
              '\n$associationName\n$siteUrl',
            ].join('\n')),
          ),
        ]),
      ),
    ]);
  }

  Widget _count(BuildContext context, String label, int members, int guests, {VoidCallback? onTap}) => Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            child: Column(children: [
              Text('${members + guests}', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: context.accent)),
              Text(label, textAlign: TextAlign.center),
              Text(tr('{0} members + {1} others', [members, guests]), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: context.muted)),
              if (onTap != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(tr('See who'),
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: context.accent, decoration: TextDecoration.underline)),
                ),
            ]),
          ),
        ),
      );
}

typedef Place = ({String name, double lat, double lng, String map});

Place? _placeAt(double? lat, double? lng) => places.where((p) => p.lat == lat && p.lng == lng).firstOrNull;

class EventEditor extends StatefulWidget {
  const EventEditor({super.key, this.event});
  final Event? event;

  @override
  State<EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<EventEditor> {
  late final Event? _old = widget.event;
  late final _name = TextEditingController(text: _old?.name);
  late final _venue = TextEditingController(text: _placeAt(_old?.lat, _old?.lng) == null ? _old?.venue : '');
  late final _description = TextEditingController(text: _old?.description);
  late final _location = TextEditingController(
      text: _old?.lat == null || _placeAt(_old!.lat, _old.lng) != null ? '' : '${_old.lat}, ${_old.lng}');
  late DateTime _start = _old?.startsAt ?? _defaultStart();
  late DateTime _end = _old?.endsAt ?? _start.add(const Duration(hours: 3));
  late int _radius = _old?.radius ?? 50;

  /// How long before the start and after the end attendance is open, so it moves along with the event.
  late Duration _before = _old == null ? _hour : _old.startsAt.difference(_old.opensAt);
  late Duration _after = _old == null ? _hour : _old.closesAt.difference(_old.endsAt);
  static const _hour = Duration(hours: 1);
  DateTime get _opens => _start.subtract(_before);
  DateTime get _closes => _end.add(_after);

  /// One of the usual places, or null for anywhere else.
  late Place? _place = _old == null ? places.first : _placeAt(_old.lat, _old.lng);
  late bool _remind = _old?.remind ?? true;

  static DateTime _defaultStart() {
    final d = DateTime.now().add(const Duration(days: 7));
    return DateTime(d.year, d.month, d.day, 18);
  }

  @override
  void dispose() {
    for (final c in [_name, _venue, _description, _location]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick(DateTime current, void Function(DateTime chosen) apply) async {
    final date = await showDatePicker(
        context: context, initialDate: current, firstDate: DateTime(2015), lastDate: DateTime(DateTime.now().year + 6));
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
    if (time == null || !mounted) return;
    setState(() => apply(DateTime(date.year, date.month, date.day, time.hour, time.minute)));
  }

  Future<void> _useMyLocation() async {
    final p = await findLocation();
    _location.text = '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';
    if (mounted) showMessage(context, tr('Location set, accurate to about {0} metres', [p.accuracy.round()]));
  }

  (double, double)? _parseLocation() {
    final text = _location.text.trim();
    if (text.isEmpty) return null;
    final m = RegExp(r'^\(?\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*\)?$').firstMatch(text);
    final lat = double.tryParse(m?[1] ?? ''), lng = double.tryParse(m?[2] ?? '');
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
      throw ApiError(tr('Location should be two numbers, like 13.0705, 77.5562'));
    }
    return (lat, lng);
  }

  Future<void> _save({bool? cancelled}) async {
    final usual = _place;
    final place = usual == null ? _parseLocation() : (usual.lat, usual.lng);
    if (!_closes.isAfter(_opens)) throw ApiError(tr('Attendance must close after it opens'));
    final store = context.read<Store>();
    final body = {
      'name': _name.text,
      'venue': usual?.name ?? _venue.text,
      'description': _description.text,
      'startsAt': _start.toUtc().toIso8601String(),
      'endsAt': _end.toUtc().toIso8601String(),
      'lat': place?.$1,
      'lng': place?.$2,
      'radiusM': _radius,
      'checkinBeforeMin': _before.inMinutes,
      'checkinAfterMin': _after.inMinutes,
      'remind': _remind,
      'cancelled': cancelled ?? _old?.cancelled ?? false,
    };
    final saved = store.putEvent(_old == null
        ? await store.api.post('/events', body)
        : await store.api.call('PUT', '/events/${_old.id}', body));
    if (!mounted) return;
    if (_old == null) {
      unawaited(Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => EventScreen(saved.id))));
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _delete() async {
    final store = context.read<Store>();
    final text = store.me?.isMainAdmin ?? false
        ? tr('Its attendance, answers, feedback and notices are deleted too, and it disappears from reports. This cannot be undone.')
        : tr('This cannot be undone.');
    if (!await confirm(context, tr('Delete this event?'), text, tr('Delete')) || !mounted) return;
    await store.api.call('DELETE', '/events/${_old!.id}');
    if (!mounted) return;
    Navigator.popUntil(context, (r) => r.isFirst);
    await store.refresh();
  }

  @override
  Widget build(BuildContext context) {
    Widget when(String label, DateTime value, void Function(DateTime chosen) apply) => Card(
          child: ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(label),
            subtitle: Text(formatWhen(value), style: const TextStyle(fontSize: 16)),
            trailing: const Icon(Icons.edit_calendar_outlined),
            onTap: () => _pick(value, apply),
          ),
        );
    const gap = SizedBox(height: 14);
    return Scaffold(
      appBar: AppBar(title: Text(_old == null ? tr('New event') : tr('Edit event'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: PageWidth(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
                controller: _name,
                maxLength: 120,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: tr('Event name'), hintText: tr('Ganesha Habba'), counterText: '')),
            gap,
            when(tr('Starts'), _start, (t) {
              // Keep the same length when the start moves.
              _end = t.add(_end.difference(_start));
              _start = t;
            }),
            gap,
            when(tr('Ends'), _end, (t) => _end = t),
            gap,
            DropdownButtonFormField<Place?>(
              initialValue: _place,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('Venue')),
              items: [
                for (final p in places) DropdownMenuItem(value: p, child: Text(p.name, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: null, child: Text(tr('Another place'))),
              ],
              onChanged: (p) => setState(() => _place = p),
            ),
            gap,
            if (_place == null) ...[
              TextField(
                  controller: _venue,
                  maxLength: 200,
                  decoration: InputDecoration(labelText: tr('Name of the place'), counterText: '')),
              gap,
            ],
            TextField(
                controller: _description,
                maxLines: null,
                minLines: 3,
                maxLength: 2000,
                decoration: InputDecoration(labelText: tr('Details (optional)'), alignLabelWithHint: true, counterText: '')),
            SectionTitle(tr('QR check-in location')),
            if (_place != null)
              Text(tr('Members can check in by QR only near the hall. Its location is already set.'))
            else ...[
              Text(tr('Members can check in by QR only near this place. Stand at the venue and use your location, or copy the two numbers from Google Maps.')),
              gap,
              TextField(
                  controller: _location,
                  decoration: InputDecoration(labelText: tr('Latitude, longitude'), hintText: '13.0705, 77.5562')),
              const SizedBox(height: 10),
              ActionButton(label: tr('Use my location now'), icon: Icons.my_location, outlined: true, onPressed: _useMyLocation),
            ],
            gap,
            DropdownButtonFormField<int>(
              initialValue: _radius,
              decoration: InputDecoration(labelText: tr('Allowed distance from this place')),
              items: [
                for (final m in {50, 100, 150, 200, _radius}.toList()..sort())
                  DropdownMenuItem(value: m, child: Text(tr('{0} metres', [m]))),
              ],
              onChanged: (v) => _radius = v ?? _radius,
            ),
            SectionTitle(tr('QR attendance time')),
            Text(tr('Members can mark their attendance only between these times. It is 1 hour before and after the event unless you change it.')),
            gap,
            when(tr('Attendance opens'), _opens, (t) => _before = _start.difference(t)),
            gap,
            when(tr('Attendance closes'), _closes, (t) => _after = t.difference(_end)),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Remind members automatically')),
              subtitle: Text(tr('One day before, and on the morning of the event')),
              value: _remind,
              onChanged: (v) => setState(() => _remind = v),
            ),
            gap,
            ActionButton(label: _old == null ? tr('Create event') : tr('Save changes'), onPressed: _save),
            if (_old != null) ...[
              gap,
              ActionButton(
                label: _old.cancelled ? tr('Event is happening again') : tr('Cancel this event'),
                outlined: true,
                color: _old.cancelled ? null : context.danger,
                onPressed: () => _save(cancelled: !_old.cancelled),
              ),
              TextButton(
                onPressed: () async {
                  try {
                    await _delete();
                  } on ApiError catch (e) {
                    if (context.mounted) showMessage(context, e.message);
                  }
                },
                child: Text(tr('Delete event'), style: TextStyle(color: context.danger)),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Finds where this phone is, or throws an [ApiError] that says what to do.
Future<Position> findLocation() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) throw ApiError(tr('Turn on location on your phone and try again'));
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw ApiError(tr('Location is not allowed. Allow it for this app in your phone settings, then try again.'));
    }
    return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 25)));
  } on ApiError {
    rethrow;
  } catch (_) {
    throw ApiError(tr('Could not find your location. Step outside or near a window and try again.'));
  }
}
