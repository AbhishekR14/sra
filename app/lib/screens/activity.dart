import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../store.dart';
import '../widgets.dart';
import 'feedback.dart';

/// Who changed what, for admins, with a search and filters.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  final _search = TextEditingController();
  Timer? _typing;
  String _words = '';

  /// Empty for all kinds.
  String _kind = '';
  String? _who;
  DateTimeRange? _when;

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 400), () => setState(() => _words = text.trim()));
  }

  Future<void> _pickDates() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
        context: context, initialDateRange: _when, firstDate: DateTime(2025), lastDate: DateTime(now.year, now.month, now.day));
    if (range != null && mounted) setState(() => _when = range);
  }

  String get _path {
    final day = DateFormat('yyyy-MM-dd', 'en');
    return Uri(path: '/activity', queryParameters: {
      if (_words.isNotEmpty) 'q': _words,
      if (_kind.isNotEmpty) 'kind': _kind,
      'actor': ?_who,
      if (_when != null) ...{'from': day.format(_when!.start), 'to': day.format(_when!.end)},
    }).toString();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final path = _path;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Admin activity'))),
      body: PageWidth(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: TextField(
              controller: _search,
              onChanged: _typed,
              maxLength: 100,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(hintText: tr('Search by name or action'), prefixIcon: const Icon(Icons.search), counterText: ''),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(spacing: 8, children: [
              for (final (kind, label) in [
                ('', tr('All')),
                ('members', tr('Members')),
                ('requests', tr('Requests')),
                ('events', tr('Events')),
                ('attendance', tr('Attendance')),
                ('notices', tr('Notices')),
                if (store.me?.isMainAdmin ?? false) ...[('feedback', tr('Feedback')), ('rights', tr('Admin rights'))],
              ])
                ChoiceChip(label: Text(label), selected: _kind == kind, onSelected: (_) => setState(() => _kind = kind)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  initialValue: _who,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('Done by')),
                  items: [
                    DropdownMenuItem(value: null, child: Text(tr('Any admin'))),
                    for (final m in store.members.where((m) => m.isAdmin))
                      DropdownMenuItem(value: m.id, child: Text(m.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => _who = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: _pickDates,
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: tr('Dates'),
                      suffixIcon: _when == null
                          ? const Icon(Icons.date_range)
                          : IconButton(
                              tooltip: tr('Clear dates'),
                              onPressed: () => setState(() => _when = null),
                              icon: const Icon(Icons.close)),
                    ),
                    child: Text(
                        _when == null
                            ? tr('Any time')
                            : '${DateFormat('d MMM').format(_when!.start)} – ${DateFormat('d MMM').format(_when!.end)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                ),
              ),
            ]),
          ),
          Expanded(
            child: Loader<List>(
              key: ValueKey(path),
              load: (api) async => await api.get(path) as List,
              builder: (context, items) => items.isEmpty
                  ? SingleChildScrollView(child: EmptyState(icon: Icons.history, text: tr('Nothing found')))
                  : ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (context, i) => ListTile(
                        title: Text(items[i]['action']),
                        subtitle: Text(
                            '${items[i]['actor'] ?? tr('Unknown')} · ${formatWhen(DateTime.parse(items[i]['created_at']).toLocal())}'),
                      ),
                    ),
            ),
          ),
        ]),
      ),
    );
  }
}
