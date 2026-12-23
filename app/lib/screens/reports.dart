import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../export.dart';
import '../l10n.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key});

  @override
  State<ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<ReportsTab> {
  DateTime _from = DateTime(DateTime.now().year);
  DateTime _to = DateTime(DateTime.now().year, DateTime.now().month);
  Report? _report;
  String _search = '';
  bool _everyone = false;
  bool _fullList = false;

  void _setRange(DateTime from, DateTime to) => setState(() {
        _from = from;
        _to = to;
        _report = null;
      });

  Future<void> _load() async {
    if (_to.isBefore(_from)) throw ApiError(tr('The "To" month is before the "From" month'));
    final format = DateFormat('yyyy-MM');
    final from = _from, to = _to;
    final json = await context.read<Store>().api.get('/report?from=${format.format(from)}&to=${format.format(to)}');
    if (mounted && from == _from && to == _to) setState(() => _report = Report(from, to, json as Json));
  }

  Widget _monthPicker(String label, DateTime value, ValueChanged<DateTime> onChanged) {
    final thisYear = DateTime.now().year;
    return Row(children: [
      SizedBox(width: 48, child: Text(label, style: const TextStyle(fontSize: 16))),
      Expanded(
        flex: 3,
        child: DropdownButtonFormField<int>(
          key: ValueKey('$label month ${value.month}'),
          initialValue: value.month,
          isExpanded: true,
          decoration: const InputDecoration(isDense: true),
          items: [for (var m = 1; m <= 12; m++) DropdownMenuItem(value: m, child: Text(DateFormat.MMMM(language.code).format(DateTime(2000, m))))],
          onChanged: (m) => onChanged(DateTime(value.year, m!)),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        flex: 2,
        child: DropdownButtonFormField<int>(
          key: ValueKey('$label year ${value.year}'),
          initialValue: value.year,
          isExpanded: true,
          decoration: const InputDecoration(isDense: true),
          items: [for (var y = thisYear; y >= 2015; y--) DropdownMenuItem(value: y, child: Text('$y'))],
          onChanged: (y) => onChanged(DateTime(y!, value.month)),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final r = _report;
    return PageWidth(
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _monthPicker(tr('From'), _from, (d) => _setRange(d, _to)),
              const SizedBox(height: 10),
              _monthPicker(tr('To'), _to, (d) => _setRange(_from, d)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, children: [
                ActionChip(label: Text(tr('This year')), onPressed: () => _setRange(DateTime(now.year), DateTime(now.year, now.month))),
                ActionChip(label: Text('${now.year - 1}'), onPressed: () => _setRange(DateTime(now.year - 1), DateTime(now.year - 1, 12))),
              ]),
              const SizedBox(height: 10),
              ActionButton(label: tr('Show report'), onPressed: _load),
            ]),
          ),
        ),
        if (r != null && r.events.isEmpty)
          EmptyState(icon: Icons.event_busy, text: tr('No events took place in {0}.', [_period(r)]))
        else if (r != null)
          ..._results(r),
      ]),
    );
  }

  String _period(Report r) {
    final month = DateFormat('MMM y', language.code);
    return r.from == r.to ? month.format(r.from) : tr('{0} to {1}', [month.format(r.from), month.format(r.to)]);
  }

  Widget _choice(bool value, String off, String on, ValueChanged<bool> onChanged) => SizedBox(
        width: double.infinity,
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [ButtonSegment(value: false, label: Text(off)), ButtonSegment(value: true, label: Text(on))],
          selected: {value},
          onSelectionChanged: (s) => setState(() => onChanged(s.first)),
        ),
      );

  List<Widget> _results(Report r) {
    r
      ..everyone = _everyone
      ..fullList = _fullList;
    final visits = r.events.fold(0, (n, e) => n + r.totalFor(e));
    final members = r.members.where((m) => m.name.toLowerCase().contains(_search) || m.phone.startsWith(_search)).toList()
      ..sort((a, b) => b.count != a.count ? b.count - a.count : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    Widget number(String value, String label) => Expanded(
          child: Column(children: [
            Text(value, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: context.accent)),
            Text(label, textAlign: TextAlign.center, style: TextStyle(color: context.muted)),
          ]),
        );
    return [
      SectionTitle(_period(r)),
      _choice(_everyone, tr('Members only'), tr('With family and guests'), (v) => _everyone = v),
      const SizedBox(height: 8),
      _choice(_fullList, tr('Only who came'), tr('Full list'), (v) => _fullList = v),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            number('${r.events.length}', tr('events')),
            number('${(visits / r.events.length).round()}', _everyone ? tr('people per event') : tr('members per event')),
            number('${r.allMembers.where((m) => m.count > 0).length}', tr('members came at least once')),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      for (final (name, make) in [('Excel', () async => r.toExcel()), ('PDF', r.toPdf)])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            Expanded(
                child: ActionButton(
                    label: tr('Save {0}', [name]), icon: Icons.download, outlined: true, onPressed: () async {
                      final file = await make();
                      if (mounted) await saveFile(context, file);
                    })),
            if (!kIsWeb) ...[
              const SizedBox(width: 8),
              Expanded(
                  child: ActionButton(
                      label: tr('Share {0}', [name]), icon: Icons.share_outlined, outlined: true, onPressed: () async => shareFile(await make()))),
            ],
          ]),
        ),
      SectionTitle(tr('Events')),
      Card(
        child: Column(children: [
          for (final e in r.events)
            ExpansionTile(
              title: Text(e.name),
              subtitle: Text(
                  [dayFormat.format(e.startsAt), if (_everyone) tr('{0} members + {1} others', [e.members, e.guests])].join(' · ')),
              trailing: Text('${r.totalFor(e)}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: context.accent)),
              shape: const Border(),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (e.members == 0) Text(tr('Nobody was marked present.')),
                for (final a in r.attendees(e))
                  Padding(
                    padding: EdgeInsets.only(left: a.cameWith.isEmpty ? 0 : 20, top: 3, bottom: 3),
                    child: Text(a.cameWith.isEmpty
                        ? a.name
                        : '${a.more > 0 ? tr('{0} more (no name given)', [a.more]) : a.name} · ${tr(a.type)}', style: const TextStyle(fontSize: 15)),
                  ),
              ],
            ),
        ]),
      ),
      SectionTitle(tr('Members')),
      TextField(
        onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
        decoration: InputDecoration(hintText: tr('Type a name or phone number'), prefixIcon: Icon(Icons.search)),
      ),
      const SizedBox(height: 10),
      Card(
        child: Column(children: [
          for (final m in members)
            ListTile(
              title: Text(m.movedOut ? tr('{0} (moved out)', [m.name]) : m.name),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([tr('{0} of {1} events', [m.count, m.held]), if (_everyone && m.guests > 0) tr('brought {0} people', [m.guests])].join(' · ')),
                if (_everyone && r.familyOf(m).isNotEmpty)
                  Text(tr('Family: {0}', [[for (final f in r.familyOf(m)) '${f.name} ${r.familyCount(m, f)}'].join(', ')])),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                    value: m.percent / 100, minHeight: 6, borderRadius: BorderRadius.circular(3), backgroundColor: context.tint),
              ]),
              trailing: SizedBox(
                  width: 54,
                  child: Text(m.held == 0 ? '-' : '${m.percent}%',
                      textAlign: TextAlign.right, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
            ),
        ]),
      ),
    ];
  }
}
