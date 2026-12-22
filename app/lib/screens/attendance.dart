import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

enum _Show { all, present, coming }

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen(this.eventId, {super.key});
  final String eventId;

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  var _show = _Show.all;
  late final Store _store = context.read<Store>();
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    // Several admins mark at the same time, so keep picking up each other's marks.
    WidgetsBinding.instance.addPostFrameCallback((_) => _store.loadAttendance(widget.eventId));
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _store.loadAttendance(widget.eventId));
  }

  @override
  void dispose() {
    _timer.cancel();
    _search.dispose();
    _focus.dispose();
    unawaited(_store.refresh()); // Bring the totals on the event page up to date.
    super.dispose();
  }

  void _mark(Member m, Party party) {
    _store.mark(widget.eventId, m.id, party);
    showMessage(context, '${m.name} is marked present');
    // Ready for the next person.
    _search.clear();
    setState(() {});
    _focus.requestFocus();
  }

  Future<void> _details(Member m, Party? marked, Party? rsvp) async {
    var party = marked ?? rsvp ?? const Party();
    final result = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Avatar.member(m, radius: 28),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                Text(formatPhone(m.phone)),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          PartyEditor(initial: party, family: m.family, label: 'Who came along?', onChanged: (p) => party = p),
          const SizedBox(height: 20),
          FilledButton(
              onPressed: () => Navigator.pop(context, party), child: Text(marked == null ? 'Mark present' : 'Save')),
          if (marked != null)
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Remove attendance', style: TextStyle(color: signalRed))),
        ]),
      ),
    );
    if (!mounted) return;
    if (result is Party) _mark(m, result);
    if (result == false) _store.mark(widget.eventId, m.id, null);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final marked = store.attendance(widget.eventId);
    final rsvps = store.rsvps(widget.eventId);
    final guests = marked.values.fold(0, (n, p) => n + p.guests);
    final members = store.members.where((m) => switch (_show) {
          _Show.all => m.isActive || marked.containsKey(m.id),
          _Show.present => marked.containsKey(m.id),
          _Show.coming => rsvps.containsKey(m.id),
        });
    final found = searchMembers(members, _search.text);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(store.event(widget.eventId)?.name ?? 'Attendance'),
          Text('${marked.length + guests} present: ${marked.length} members + $guests others',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        ]),
      ),
      body: PageWidth(
        child: Column(children: [
          if (store.waitingToSend > 0 && store.offline)
            InfoBar(
                icon: Icons.cloud_off,
                color: const Color(0xFF9A5B00),
                text: 'No internet. ${store.waitingToSend} saved on this phone, will be sent later.')
          else if (store.warning != null)
            InfoBar(icon: Icons.warning_amber, color: signalRed, text: store.warning!, action: 'OK', onAction: store.clearWarning),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: TextField(
              controller: _search,
              focusNode: _focus,
              autofocus: true,
              style: const TextStyle(fontSize: 18),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Type a name or phone number',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        onPressed: () => setState(_search.clear),
                        icon: const Icon(Icons.close)),
              ),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<_Show>(
                showSelectedIcon: false,
                segments: [
                  const ButtonSegment(value: _Show.all, label: Text('All')),
                  ButtonSegment(value: _Show.present, label: Text('Present ${marked.length}')),
                  ButtonSegment(value: _Show.coming, label: Text('Coming ${rsvps.length}')),
                ],
                selected: {_show},
                onSelectionChanged: (s) => setState(() => _show = s.first),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: found.isEmpty
                ? SingleChildScrollView(
                    child: EmptyState(
                        icon: Icons.person_search,
                        text: _search.text.isEmpty ? 'Nobody here yet.' : 'No member matches "${_search.text}".'))
                : ListView.builder(
                    itemCount: found.length,
                    itemBuilder: (context, i) {
                      final m = found[i];
                      final mark = marked[m.id];
                      final rsvp = rsvps[m.id];
                      return ListTile(
                        leading: Avatar.member(m),
                        title: Text(m.name, style: const TextStyle(fontSize: 17)),
                        subtitle: Text([
                          formatPhone(m.phone),
                          if (mark != null) mark.label(m.family) else if (rsvp != null) 'Said coming ${rsvp.guests > 0 ? '+${rsvp.guests}' : ''}',
                        ].join(' · ')),
                        trailing: mark != null
                            ? const Icon(Icons.check_circle, color: present, size: 32, semanticLabel: 'Present')
                            : FilledButton.tonal(
                                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                                onPressed: () => _mark(m, rsvp ?? const Party()),
                                child: const Text('Mark')),
                        onTap: () => _details(m, mark, rsvp),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
