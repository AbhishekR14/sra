import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../import.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'profile.dart';

class MembersTab extends StatefulWidget {
  const MembersTab({super.key});

  @override
  State<MembersTab> createState() => _MembersTabState();
}

class _MembersTabState extends State<MembersTab> {
  final _search = TextEditingController();
  bool _movedOut = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final tagRequests = store.members.where((m) => m.requestedTag != null).toList();
    final pool = store.members.where((m) => m.isActive != _movedOut);
    final found = searchMembers(pool, _search.text);
    final searching = _search.text.isNotEmpty;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => push(context, const MemberEditor()), icon: const Icon(Icons.person_add_alt), label: const Text('Add member')),
      body: PageWidth(
        child: RefreshIndicator(
          onRefresh: store.refresh,
          child: CustomScrollView(slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              sliver: SliverList.list(children: [
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Type a name or phone number',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: searching
                        ? IconButton(tooltip: 'Clear', onPressed: () => setState(_search.clear), icon: const Icon(Icons.close))
                        : null,
                  ),
                ),
                if (!searching && store.registrations.isNotEmpty) ...[
                  SectionTitle('Waiting for approval (${store.registrations.length})'),
                  for (final r in store.registrations) _RegistrationCard(r, key: ValueKey(r.id)),
                ],
                if (!searching && tagRequests.isNotEmpty) ...[
                  SectionTitle('Tag requests (${tagRequests.length})'),
                  for (final m in tagRequests) _TagRequestCard(m, key: ValueKey(m.id)),
                ],
                Row(children: [
                  Expanded(child: SectionTitle('${_movedOut ? 'Moved out' : 'Members'} (${found.length})')),
                  PopupMenuButton<VoidCallback>(
                    tooltip: 'More',
                    onSelected: (f) => f(),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: () => push(context, const ImportScreen()), child: const Text('Import from Excel or CSV')),
                      PopupMenuItem(
                          value: () => setState(() => _movedOut = !_movedOut),
                          child: Text(_movedOut ? 'Show current members' : 'Show moved out')),
                    ],
                  ),
                ]),
              ]),
            ),
            if (found.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                    icon: Icons.person_search,
                    text: searching ? 'No member matches "${_search.text}".' : 'Nobody here yet. Add members one by one, or import a list.'),
              ),
            SliverList.builder(
              itemCount: found.length,
              itemBuilder: (context, i) {
                final m = found[i];
                return ListTile(
                  leading: Avatar.member(m),
                  title: Text(m.name, style: const TextStyle(fontSize: 17)),
                  subtitle: Text(formatPhone(m.phone)),
                  trailing: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (m.tag != null) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 130), child: TagChip(m.tag!)),
                    if (m.isAdmin) Icon(Icons.shield_outlined, size: 18, color: navy, semanticLabel: roleLabel(m.role)),
                  ]),
                  onTap: () => push(context, MemberScreen(m.id)),
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ]),
        ),
      ),
    );
  }
}

class _RegistrationCard extends StatefulWidget {
  const _RegistrationCard(this.registration, {super.key});
  final Registration registration;

  @override
  State<_RegistrationCard> createState() => _RegistrationCardState();
}

class _RegistrationCardState extends State<_RegistrationCard> {
  bool _approveTag = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.registration;
    final store = context.read<Store>();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Avatar(name: r.name, path: '/registrations/${r.id}/photo', version: r.photoVersion, radius: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  Text(formatPhone(r.phone)),
                  Text('Asked ${formatWhen(r.createdAt)}', style: const TextStyle(fontSize: 13, color: Colors.black54)),
                ]),
              ),
              IconButton(tooltip: 'Call', onPressed: () => launchUrl(Uri(scheme: 'tel', path: '+91${r.phone}')), icon: const Icon(Icons.call_outlined)),
            ]),
            const SizedBox(height: 10),
            Text(r.matches == null
                ? 'This number is not in your list. Please confirm they belong to the association.'
                : r.matchHasLeft
                    ? 'This number belongs to "${r.matches}", who was marked as moved out.'
                    : 'This number is in your list as "${r.matches}".'),
            if (r.family.any((f) => !f.removed))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Family: ${[for (final f in r.family) if (!f.removed) f.name].join(', ')}'),
              ),
            if (r.tag != null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text('Also approve the tag "${r.tag}"'),
                value: _approveTag,
                onChanged: (v) => setState(() => _approveTag = v ?? false),
              ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: ActionButton(
                  label: 'Reject',
                  outlined: true,
                  color: signalRed,
                  onPressed: () async {
                    if (!await confirm(context, 'Reject ${r.name}?', 'They will not be able to log in. They can register again.', 'Reject')) {
                      return;
                    }
                    await store.api.post('/registrations/${r.id}/reject');
                    await store.refresh();
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ActionButton(
                  label: 'Approve',
                  onPressed: () async {
                    await store.api.post('/registrations/${r.id}/approve', {'approveTag': _approveTag});
                    await store.refresh();
                  },
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _TagRequestCard extends StatelessWidget {
  const _TagRequestCard(this.member, {super.key});
  final Member member;

  @override
  Widget build(BuildContext context) {
    final store = context.read<Store>();
    Future<void> answer(bool approve) async =>
        store.putMember(await store.api.post('/members/${member.id}/tag', {'approve': approve}));
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Avatar.member(member),
              const SizedBox(width: 12),
              Expanded(child: Text('${member.name} asks for the tag "${member.requestedTag}"', style: const TextStyle(fontSize: 16))),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: ActionButton(label: 'Reject', outlined: true, color: signalRed, onPressed: () => answer(false))),
              const SizedBox(width: 10),
              Expanded(child: ActionButton(label: 'Approve', onPressed: () => answer(true))),
            ]),
          ]),
        ),
      ),
    );
  }
}

class MemberScreen extends StatelessWidget {
  const MemberScreen(this.memberId, {super.key});
  final String memberId;

  Future<void> _run(BuildContext context, Future<void> Function(Store store) work) async {
    try {
      await work(context.read<Store>());
    } on ApiError catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final me = store.me;
    final m = store.members.where((x) => x.id == memberId).firstOrNull;
    if (m == null || me == null) return Scaffold(appBar: AppBar());
    final mayEdit = !m.isAdmin || me.isMainAdmin || m.id == me.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Member'), actions: [
        if (mayEdit)
          IconButton(tooltip: 'Edit', onPressed: () => push(context, MemberEditor(member: m)), icon: const Icon(Icons.edit_outlined)),
      ]),
      body: PageWidth(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Center(child: Avatar.member(m, radius: 56)),
          const SizedBox(height: 14),
          Text(m.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700)),
          Text(formatPhone(m.phone), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 10),
          Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
            if (m.tag != null) TagChip(m.tag!),
            if (m.isAdmin) TagChip(roleLabel(m.role), icon: Icons.shield_outlined),
            if (!m.isActive) const TagChip('Moved out', color: signalRed),
            if (!m.hasLogin) const TagChip('Has not registered yet', color: Colors.black54),
          ]),
          const SizedBox(height: 20),
          Card(
            child: Column(children: [
              if (m.phone != null)
                ListTile(
                    leading: const Icon(Icons.call_outlined),
                    title: const Text('Call'),
                    onTap: () => launchUrl(Uri(scheme: 'tel', path: '+91${m.phone}'))),
              if (me.isMainAdmin && m.isActive)
                ListTile(
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Admin rights'),
                  subtitle: Text(roleLabel(m.role)),
                  onTap: () async {
                    final role = await showDialog<String>(
                      context: context,
                      builder: (context) => SimpleDialog(title: Text('Rights for ${m.name}'), children: [
                        for (final (value, text) in const [
                          ('member', 'Member. No admin access.'),
                          ('admin', 'Admin. Manages members, events, attendance and notices.'),
                          ('main_admin', 'Main admin. Can also choose who is an admin.'),
                        ])
                          SimpleDialogOption(
                            onPressed: () => Navigator.pop(context, value),
                            child: Row(children: [
                              Icon(value == m.role ? Icons.radio_button_checked : Icons.radio_button_off, color: navy),
                              const SizedBox(width: 12),
                              Expanded(child: Text(text)),
                            ]),
                          ),
                      ]),
                    );
                    if (role == null || role == m.role || !context.mounted) return;
                    await _run(context, (store) async {
                      store.putMember(await store.api.call('PUT', '/members/${m.id}/role', {'role': role}));
                      if (m.id == me.id) await store.refresh();
                    });
                  },
                ),
              if (mayEdit && m.isActive && m.phone != null)
                ListTile(
                  leading: const Icon(Icons.lock_reset),
                  title: Text(m.hasLogin ? 'Reset PIN' : 'Create a login for them'),
                  subtitle: Text(m.hasLogin ? 'If they forgot it' : 'If they cannot register on their own'),
                  onTap: () async {
                    if (!await confirm(context, 'Give ${m.name} a new PIN?', 'Their old PIN stops working. They choose their own after logging in.', 'New PIN') ||
                        !context.mounted) {
                      return;
                    }
                    await _run(context, (store) async {
                      final pin = (await store.api.post('/members/${m.id}/reset-pin'))['pin'] as String;
                      if (!context.mounted) return;
                      await showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('New PIN'),
                          content: Column(mainAxisSize: MainAxisSize.min, children: [
                            SelectableText(pin, style: const TextStyle(fontSize: 34, letterSpacing: 6, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 10),
                            Text('Tell this to ${m.name} only. It is not shown again.'),
                          ]),
                          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
                        ),
                      );
                      await store.refresh();
                    });
                  },
                ),
              if (mayEdit && !m.isAdmin)
                ListTile(
                  leading: Icon(m.isActive ? Icons.exit_to_app : Icons.undo, color: m.isActive ? signalRed : null),
                  title: Text(m.isActive ? 'Mark as moved out' : 'Bring back as a member'),
                  subtitle: m.isActive ? const Text('They lose access. Their past attendance is kept.') : null,
                  onTap: () async {
                    if (m.isActive && !await confirm(context, 'Mark ${m.name} as moved out?', 'They will be logged out.', 'Moved out')) return;
                    if (!context.mounted) return;
                    await _run(context, (store) async =>
                        store.putMember(await store.api.call('PATCH', '/members/${m.id}', {'status': m.isActive ? 'left' : 'active'})));
                  },
                ),
            ]),
          ),
          SectionTitle('Family members (${m.currentFamily.length})'),
          FamilyCard(family: m.currentFamily, owner: m.id == me.id ? null : m.id),
        ]),
      ),
    );
  }
}

class MemberEditor extends StatefulWidget {
  const MemberEditor({super.key, this.member});
  final Member? member;

  @override
  State<MemberEditor> createState() => _MemberEditorState();
}

class _MemberEditorState extends State<MemberEditor> {
  late final Member? _old = widget.member;
  late final _name = TextEditingController(text: _old?.name);
  late final _phone = TextEditingController(text: _old?.phone);
  late String _tag = _old?.tag ?? '';
  late DateTime? _joined = DateTime.tryParse(_old?.joinedOn ?? '');

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save({bool another = false}) async {
    final store = context.read<Store>();
    final body = {
      'name': _name.text,
      'phone': _phone.text.trim(),
      'tag': _tag,
      'joinedOn': _joined?.toIso8601String().substring(0, 10),
    };
    store.putMember(_old == null
        ? await store.api.post('/members', body)
        : await store.api.call('PATCH', '/members/${_old.id}', body));
    if (!mounted) return;
    showMessage(context, '${_name.text.trim()} is saved');
    if (!another) return Navigator.pop(context);
    setState(() {
      _name.clear();
      _phone.clear();
      _tag = '';
      _joined = null;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_old == null ? 'Add member' : 'Edit member')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: PageWidth(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                  controller: _name,
                  autofocus: _old == null,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Full name', counterText: '')),
              const SizedBox(height: 14),
              TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Mobile number (optional)', prefixText: '+91 ')),
              const SizedBox(height: 14),
              Card(
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.badge_outlined),
                    title: const Text('Tag'),
                    subtitle: Text(_tag.isEmpty ? 'None' : _tag),
                    onTap: () async {
                      final tag = await askTag(context, title: 'Tag', current: _tag);
                      if (tag != null && mounted) setState(() => _tag = tag);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.event_available_outlined),
                    title: const Text('Member since'),
                    subtitle: Text(_joined == null
                        ? 'Long-time member. Set a date only for someone who moved in recently.'
                        : '${dayFormat.format(_joined!)}. Earlier events do not count as missed.'),
                    trailing: _joined == null
                        ? null
                        : IconButton(
                            tooltip: 'Clear date', onPressed: () => setState(() => _joined = null), icon: const Icon(Icons.close)),
                    onTap: () async {
                      final d = await showDatePicker(
                          context: context, initialDate: _joined ?? DateTime.now(), firstDate: DateTime(1980), lastDate: DateTime.now().add(const Duration(days: 1)));
                      if (d != null && mounted) setState(() => _joined = d);
                    },
                  ),
                ]),
              ),
              const SizedBox(height: 20),
              ActionButton(label: 'Save', onPressed: _save),
              if (_old == null) ...[
                const SizedBox(height: 12),
                ActionButton(label: 'Save and add another', outlined: true, onPressed: () => _save(another: true)),
              ],
            ]),
          ),
        ),
      );
}

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  List<ImportRow>? _rows;
  dynamic _result;

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['xlsx', 'csv']);
    if (file == null) return;
    final List<ImportRow> rows;
    try {
      rows = readMemberFile(file.name, await file.readAsBytes());
    } catch (_) {
      throw ApiError('This file could not be read. Save it as .xlsx or .csv and try again.');
    }
    if (rows.isEmpty) throw ApiError('No names were found in this file');
    if (mounted) setState(() => _rows = rows);
  }

  Future<void> _import() async {
    final store = context.read<Store>();
    final result = await store.api.post('/members/import', {
      'rows': [for (final r in _rows!) {'name': r.name, 'phone': r.phone}],
    });
    if (mounted) setState(() => _result = result);
    await store.refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Import members')),
        body: PageWidth(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            if (_result != null) ...[
              Card(child: ListTile(leading: const Icon(Icons.check_circle, color: present), title: Text('${_result['added']} members added'))),
              if ((_result['skipped'] as List).isNotEmpty) SectionTitle('Skipped (${(_result['skipped'] as List).length})'),
              for (final s in _result['skipped'] as List)
                ListTile(title: Text('${s['name']}'.isEmpty ? 'Row ${s['row']}' : '${s['name']}'), subtitle: Text(s['reason'])),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
            ] else if (_rows != null) ...[
              Text('${_rows!.length} people found. Check that the names and numbers look right.', style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 12),
              ActionButton(label: 'Add ${_rows!.length} members', onPressed: _import),
              TextButton(onPressed: () => setState(() => _rows = null), child: const Text('Choose another file')),
              for (final r in _rows!)
                ListTile(dense: true, title: Text(r.name), trailing: Text(r.phone.isEmpty ? 'No number' : r.phone, style: const TextStyle(fontSize: 15))),
            ] else ...[
              const Text('Choose an Excel (.xlsx) or CSV file with one person per row, and columns named "Name" and "Phone".',
                  style: TextStyle(fontSize: 16)),
              const SizedBox(height: 16),
              ActionButton(label: 'Choose file', icon: Icons.upload_file, onPressed: _pick),
            ],
          ]),
        ),
      );
}
