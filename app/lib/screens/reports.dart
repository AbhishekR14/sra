import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../export.dart';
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

  void _setRange(DateTime from, DateTime to) => setState(() {
        _from = from;
        _to = to;
        _report = null;
      });

  Future<void> _load() async {
    if (_to.isBefore(_from)) throw ApiError('The "To" month is before the "From" month');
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
          items: [for (var m = 1; m <= 12; m++) DropdownMenuItem(value: m, child: Text(DateFormat.MMMM().format(DateTime(2000, m))))],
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
              _monthPicker('From', _from, (d) => _setRange(d, _to)),
              const SizedBox(height: 10),
              _monthPicker('To', _to, (d) => _setRange(_from, d)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, children: [
                ActionChip(label: const Text('This year'), onPressed: () => _setRange(DateTime(now.year), DateTime(now.year, now.month))),
                ActionChip(label: Text('${now.year - 1}'), onPressed: () => _setRange(DateTime(now.year - 1), DateTime(now.year - 1, 12))),
              ]),
              const SizedBox(height: 10),
              ActionButton(label: 'Show report', onPressed: _load),
            ]),
          ),
        ),
        if (r != null && r.events.isEmpty)
          EmptyState(icon: Icons.event_busy, text: 'No events took place in ${r.period}.')
        else if (r != null)
          ..._results(r),
      ]),
    );
  }

  List<Widget> _results(Report r) {
    final visits = r.events.fold(0, (n, e) => n + e.total);
    final members = r.members.where((m) => m.name.toLowerCase().contains(_search) || m.phone.startsWith(_search)).toList()
      ..sort((a, b) => b.count != a.count ? b.count - a.count : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    Widget number(String value, String label) => Expanded(
          child: Column(children: [
            Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: navy)),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54)),
          ]),
        );
    return [
      SectionTitle(r.period),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            number('${r.events.length}', 'events'),
            number('${(visits / r.events.length).round()}', 'people per event'),
            number('${r.members.where((m) => m.count > 0).length}', 'members came at least once'),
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
                    label: 'Save $name', icon: Icons.download, outlined: true, onPressed: () async {
                      final file = await make();
                      if (mounted) await saveFile(context, file);
                    })),
            if (!kIsWeb) ...[
              const SizedBox(width: 8),
              Expanded(
                  child: ActionButton(
                      label: 'Share $name', icon: Icons.share_outlined, outlined: true, onPressed: () async => shareFile(await make()))),
            ],
          ]),
        ),
      const SectionTitle('Events'),
      Card(
        child: Column(children: [
          for (final e in r.events)
            ListTile(
              title: Text(e.name),
              subtitle: Text('${dayFormat.format(e.startsAt)} · ${e.members} members + ${e.guests} others'),
              trailing: Text('${e.total}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: navy)),
            ),
        ]),
      ),
      const SectionTitle('Members'),
      TextField(
        onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
        decoration: const InputDecoration(hintText: 'Type a name or phone number', prefixIcon: Icon(Icons.search)),
      ),
      const SizedBox(height: 10),
      Card(
        child: Column(children: [
          for (final m in members)
            ListTile(
              title: Text(m.movedOut ? '${m.name} (moved out)' : m.name),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${m.count} of ${m.held} events${m.guests > 0 ? ' · brought ${m.guests} people' : ''}'),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                    value: m.percent / 100, minHeight: 6, borderRadius: BorderRadius.circular(3), backgroundColor: const Color(0xFFE3E8F6)),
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
