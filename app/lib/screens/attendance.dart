import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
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
    showMessage(context, tr('{0} is marked present', [m.name]));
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
          PartyEditor(initial: party, family: m.family, label: tr('Who came along?'), onChanged: (p) => party = p),
          const SizedBox(height: 20),
          FilledButton(
              onPressed: () => Navigator.pop(context, party), child: Text(marked == null ? tr('Mark present') : tr('Save'))),
          if (marked != null)
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('Remove attendance'), style: TextStyle(color: context.danger))),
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
          Text(store.event(widget.eventId)?.name ?? tr('Attendance')),
          Text(tr('{0} present: {1} members + {2} others', [marked.length + guests, marked.length, guests]),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        ]),
      ),
      body: PageWidth(
        child: Column(children: [
          if (store.waitingToSend > 0 && store.offline)
            InfoBar(
                icon: Icons.cloud_off,
                color: context.caution,
                text: tr('No internet. {0} saved on this phone, will be sent later.', [store.waitingToSend]))
          else if (store.warning != null)
            InfoBar(icon: Icons.warning_amber, color: context.danger, text: store.warning!, action: tr('OK'), onAction: store.clearWarning),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: TextField(
              controller: _search,
              focusNode: _focus,
              autofocus: true,
              style: const TextStyle(fontSize: 18),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: tr('Type a name or phone number'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('Clear'),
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
                  ButtonSegment(value: _Show.all, label: Text(tr('All'))),
                  ButtonSegment(value: _Show.present, label: Text(tr('Present {0}', [marked.length]))),
                  ButtonSegment(value: _Show.coming, label: Text(tr('Coming {0}', [rsvps.length]))),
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
                        text: _search.text.isEmpty ? tr('Nobody here yet.') : tr('No member matches "{0}".', [_search.text])))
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
                          if (mark != null) mark.label(m.family) else if (rsvp != null) rsvp.guests > 0 ? tr('Said coming +{0}', [rsvp.guests]) : tr('Said coming'),
                        ].join(' · ')),
                        trailing: mark != null
                            ? Icon(Icons.check_circle, color: context.good, size: 32, semanticLabel: tr('Present'))
                            : FilledButton.tonal(
                                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                                onPressed: () => _mark(m, rsvp ?? const Party()),
                                child: Text(tr('Mark'))),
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
