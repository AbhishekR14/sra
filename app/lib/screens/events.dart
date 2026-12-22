import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'attendance.dart';
import 'checkin.dart';
import 'feedback.dart';
import 'notices.dart';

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
              onPressed: () => push(context, const EventEditor()), icon: const Icon(Icons.add), label: const Text('New event'))
          : null,
      body: RefreshIndicator(
        onRefresh: store.refresh,
        child: PageWidth(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              if (!(store.me?.pending ?? false))
                FilledButton.icon(
                  onPressed: () => push(context, const ScanScreen()),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan QR to mark my attendance'),
                ),
              if (store.events.isEmpty)
                const EmptyState(icon: Icons.event_outlined, text: 'No events yet. New events will appear here.'),
              if (upcoming.isNotEmpty) const SectionTitle('Now and upcoming'),
              for (final e in upcoming) _EventCard(e),
              if (past.isNotEmpty) const SectionTitle('Past events'),
              for (final e in past) _EventCard(e),
            ],
          ),
        ),
      ),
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
                      style: const TextStyle(color: Colors.black54)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    if (e.cancelled) const TagChip('Cancelled', color: signalRed),
                    if (e.attended != null)
                      const TagChip('You attended', color: present, icon: Icons.check)
                    else if (!e.isOver && e.coming != null)
                      TagChip(e.coming! ? 'You are coming' : 'Not coming', color: e.coming! ? present : Colors.black54),
                    if (isAdmin && e.presentMembers > 0) TagChip('${e.presentMembers + e.presentGuests} present'),
                    if (isAdmin && !e.isOver && e.comingMembers > 0) TagChip('${e.comingMembers + e.comingGuests} coming'),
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
    final color = faded ? Colors.black45 : navy;
    return SizedBox(
      width: 48,
      child: Column(children: [
        Text(const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][date.month - 1],
            style: TextStyle(color: faded ? color : signalRed, fontWeight: FontWeight.w700)),
        Text('${date.day}', style: TextStyle(fontSize: 26, height: 1.1, fontWeight: FontWeight.w700, color: color)),
        Text('${date.year}', style: const TextStyle(fontSize: 12, color: Colors.black45)),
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
      return Scaffold(appBar: AppBar(), body: const EmptyState(icon: Icons.event_busy, text: 'This event is no longer available.'));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Event'), actions: [
        if (isAdmin)
          IconButton(tooltip: 'Edit event', onPressed: () => push(context, EventEditor(event: e)), icon: const Icon(Icons.edit_outlined)),
      ]),
      body: PageWidth(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 32), children: [
          Text(e.name, style: const TextStyle(fontSize: 25, height: 1.2, fontWeight: FontWeight.w700, color: navy)),
          const SizedBox(height: 12),
          if (e.cancelled) const Align(alignment: Alignment.centerLeft, child: TagChip('Cancelled', color: signalRed)),
          _info(Icons.schedule, '${formatWhen(e.startsAt)} to ${_end(e)}'),
          if (e.venue.isNotEmpty) _info(Icons.place_outlined, e.venue),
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
                label: const Text('Open in Google Maps'),
              ),
            ),
          if (e.description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(e.description, style: const TextStyle(fontSize: 16, height: 1.45)),
          ],
          if (isAdmin) _AdminPanel(e),
          if (store.me?.pending ?? false) ...[
            const SizedBox(height: 20),
            const Card(
              child: ListTile(
                leading: Icon(Icons.hourglass_top, color: navy),
                title: Text('Waiting for approval'),
                subtitle: Text('Once an admin approves you, you can say if you are coming, mark your attendance and send feedback.'),
              ),
            ),
          ] else ...[
            const SectionTitle('Your attendance'),
            _MyAttendance(e),
            if (!e.cancelled && !e.isOver) ...[const SectionTitle('Are you coming?'), _Rsvp(e)],
            const SectionTitle('Feedback'),
            FeedbackForm(e.id),
          ],
        ]),
      ),
    );
  }

  String _end(Event e) =>
      DateUtils.isSameDay(e.startsAt, e.endsAt) ? timeFormat.format(e.endsAt) : formatWhen(e.endsAt);

  Widget _info(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: navy),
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
          leading: const Icon(Icons.check_circle, color: present, size: 32),
          title: const Text('You are marked present'),
          subtitle: Text(attended.label(context.read<Store>().me?.family ?? const [])),
        ),
      );
    }
    if (event.checkinOpen) {
      return FilledButton.icon(
          onPressed: () => push(context, const ScanScreen()),
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Scan QR at the venue'));
    }
    return Card(
      child: ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(event.cancelled || event.isOver
            ? 'You were not marked present'
            : 'Scan the QR code at the venue. It opens 2 hours before the event.'),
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
              segments: const [
                ButtonSegment(value: true, label: Text('Yes, coming')),
                ButtonSegment(value: false, label: Text('Not coming')),
              ],
              selected: {?_coming},
              onSelectionChanged: (s) => setState(() => _coming = s.firstOrNull),
            ),
            if (_coming == true) ...[
              const SizedBox(height: 14),
              PartyEditor(
                  initial: _party,
                  family: context.watch<Store>().me?.family ?? const [],
                  label: 'Who will come with you?',
                  onChanged: (p) => _party = p),
            ],
            const SizedBox(height: 14),
            ActionButton(
              label: 'Save my answer',
              onPressed: _coming == null
                  ? null
                  : () async {
                      final store = context.read<Store>();
                      store.putEvent(await store.api
                          .call('PUT', '/events/${widget.event.id}/rsvp', {'coming': _coming, ..._party.toRequest()}));
                      if (context.mounted) showMessage(context, 'Thank you, your answer is saved');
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
          leading: Icon(icon, color: navy),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => push(context, screen),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('For admins'),
      Card(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(children: [
              _count('Present', e.presentMembers, e.presentGuests),
              _count('Said they are coming', e.comingMembers, e.comingGuests),
            ]),
          ),
          const Divider(height: 1),
          row(Icons.how_to_reg_outlined, 'Mark attendance', 'Search members by name or number', AttendanceScreen(e.id)),
          row(Icons.qr_code_2, 'Show event QR', e.lat == null ? 'Set the location first' : 'Members scan this at the venue',
              QrScreen(e.id)),
          row(Icons.campaign_outlined, 'Notify members', 'Send a message about this event', NoticeEditor(event: e)),
          row(Icons.rate_review_outlined, 'Read feedback', 'Only admins can see this', FeedbackList(e.id)),
          ListTile(
            leading: const Icon(Icons.share_outlined, color: navy),
            title: const Text('Share on WhatsApp'),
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

  Widget _count(String label, int members, int guests) => Expanded(
        child: Column(children: [
          Text('${members + guests}', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: navy)),
          Text(label, textAlign: TextAlign.center),
          Text('$members members + $guests others', style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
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

  Future<void> _pick({required bool start}) async {
    final current = start ? _start : _end;
    final date = await showDatePicker(
        context: context, initialDate: current, firstDate: DateTime(2015), lastDate: DateTime(DateTime.now().year + 5));
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
    if (time == null || !mounted) return;
    final chosen = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    setState(() {
      if (start) {
        // Keep the same length when the start moves.
        _end = chosen.add(_end.difference(_start));
        _start = chosen;
      } else {
        _end = chosen;
      }
    });
  }

  Future<void> _useMyLocation() async {
    final p = await findLocation();
    _location.text = '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';
    if (mounted) showMessage(context, 'Location set, accurate to about ${p.accuracy.round()} metres');
  }

  (double, double)? _parseLocation() {
    final text = _location.text.trim();
    if (text.isEmpty) return null;
    final m = RegExp(r'^\(?\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*\)?$').firstMatch(text);
    final lat = double.tryParse(m?[1] ?? ''), lng = double.tryParse(m?[2] ?? '');
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
      throw ApiError('Location should be two numbers, like 13.0705, 77.5562');
    }
    return (lat, lng);
  }

  Future<void> _save({bool? cancelled}) async {
    final usual = _place;
    final place = usual == null ? _parseLocation() : (usual.lat, usual.lng);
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
    if (!await confirm(context, 'Delete this event?', 'This cannot be undone.', 'Delete') || !mounted) return;
    final store = context.read<Store>();
    await store.api.call('DELETE', '/events/${_old!.id}');
    if (!mounted) return;
    Navigator.popUntil(context, (r) => r.isFirst);
    await store.refresh();
  }

  @override
  Widget build(BuildContext context) {
    Widget when(String label, DateTime value, {required bool start}) => Card(
          child: ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(label),
            subtitle: Text(formatWhen(value), style: const TextStyle(fontSize: 16)),
            trailing: const Icon(Icons.edit_calendar_outlined),
            onTap: () => _pick(start: start),
          ),
        );
    const gap = SizedBox(height: 14);
    return Scaffold(
      appBar: AppBar(title: Text(_old == null ? 'New event' : 'Edit event')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: PageWidth(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
                controller: _name,
                maxLength: 120,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Event name', hintText: 'Ganesha Habba', counterText: '')),
            gap,
            when('Starts', _start, start: true),
            gap,
            when('Ends', _end, start: false),
            gap,
            DropdownButtonFormField<Place?>(
              initialValue: _place,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Venue'),
              items: [
                for (final p in places) DropdownMenuItem(value: p, child: Text(p.name, overflow: TextOverflow.ellipsis)),
                const DropdownMenuItem(value: null, child: Text('Another place')),
              ],
              onChanged: (p) => setState(() => _place = p),
            ),
            gap,
            if (_place == null) ...[
              TextField(
                  controller: _venue,
                  maxLength: 200,
                  decoration: const InputDecoration(labelText: 'Name of the place', counterText: '')),
              gap,
            ],
            TextField(
                controller: _description,
                maxLines: null,
                minLines: 3,
                maxLength: 2000,
                decoration: const InputDecoration(labelText: 'Details (optional)', alignLabelWithHint: true, counterText: '')),
            const SectionTitle('QR check-in location'),
            if (_place != null)
              const Text('Members can check in by QR only near the hall. Its location is already set.')
            else ...[
              const Text('Members can check in by QR only near this place. Stand at the venue and use your location, or copy '
                  'the two numbers from Google Maps.'),
              gap,
              TextField(
                  controller: _location,
                  decoration: const InputDecoration(labelText: 'Latitude, longitude', hintText: '13.0705, 77.5562')),
              const SizedBox(height: 10),
              ActionButton(label: 'Use my location now', icon: Icons.my_location, outlined: true, onPressed: _useMyLocation),
            ],
            gap,
            DropdownButtonFormField<int>(
              initialValue: _radius,
              decoration: const InputDecoration(labelText: 'Allowed distance from this place'),
              items: [
                for (final m in {50, 100, 150, 200, _radius}.toList()..sort())
                  DropdownMenuItem(value: m, child: Text('$m metres')),
              ],
              onChanged: (v) => _radius = v ?? _radius,
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Remind members automatically'),
              subtitle: const Text('One day before, and on the morning of the event'),
              value: _remind,
              onChanged: (v) => setState(() => _remind = v),
            ),
            gap,
            ActionButton(label: _old == null ? 'Create event' : 'Save changes', onPressed: _save),
            if (_old != null) ...[
              gap,
              ActionButton(
                label: _old.cancelled ? 'Event is happening again' : 'Cancel this event',
                outlined: true,
                color: _old.cancelled ? null : signalRed,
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
                child: const Text('Delete event', style: TextStyle(color: signalRed)),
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
    if (!await Geolocator.isLocationServiceEnabled()) throw ApiError('Turn on location on your phone and try again');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw ApiError('Location is not allowed. Allow it for this app in your phone settings, then try again.');
    }
    return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 25)));
  } on ApiError {
    rethrow;
  } catch (_) {
    throw ApiError('Could not find your location. Step outside or near a window and try again.');
  }
}
