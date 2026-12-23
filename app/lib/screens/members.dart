import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../import.dart';
import '../l10n.dart';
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
    final proposed = (store.me?.isMainAdmin ?? false) ? store.members.where((m) => m.proposedBy != null).toList() : const <Member>[];
    final tagRequests = store.members.where((m) => m.requestedTag != null).toList();
    // Someone who is no longer an admin has nobody who moved out in the list.
    final movedOut = _movedOut && (store.me?.isAdmin ?? false);
    final pool = store.members.where((m) => m.isActive != movedOut);
    final found = searchMembers(pool, _search.text);
    final searching = _search.text.isNotEmpty;
    final isAdmin = store.me?.isAdmin ?? false;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: isAdmin
          ? FloatingActionButton.extended(
              onPressed: () => push(context, const MemberEditor()), icon: const Icon(Icons.person_add_alt), label: Text(tr('Add member')))
          : null,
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
                    hintText: tr('Type a name or phone number'),
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: searching
                        ? IconButton(tooltip: tr('Clear'), onPressed: () => setState(_search.clear), icon: const Icon(Icons.close))
                        : null,
                  ),
                ),
                if (!searching && store.registrations.isNotEmpty) ...[
                  SectionTitle(tr('Waiting for approval ({0})', [store.registrations.length])),
                  for (final r in store.registrations) _RegistrationCard(r, key: ValueKey(r.id)),
                ],
                if (!searching && proposed.isNotEmpty) ...[
                  SectionTitle(tr('New main admins ({0})', [proposed.length])),
                  for (final m in proposed) _MainAdminCard(m, key: ValueKey('main ${m.id}')),
                ],
                if (!searching && tagRequests.isNotEmpty) ...[
                  SectionTitle(tr('Tag requests ({0})', [tagRequests.length])),
                  for (final m in tagRequests) _TagRequestCard(m, key: ValueKey(m.id)),
                ],
                Row(children: [
                  Expanded(child: SectionTitle('${movedOut ? tr('Moved out') : tr('Members')} (${found.length})')),
                  if (isAdmin)
                    PopupMenuButton<VoidCallback>(
                      tooltip: tr('More'),
                      onSelected: (f) => f(),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: () => push(context, const ImportScreen()), child: Text(tr('Import from Excel or CSV'))),
                        PopupMenuItem(
                            value: () => setState(() => _movedOut = !_movedOut),
                            child: Text(_movedOut ? tr('Show current members') : tr('Show moved out'))),
                      ],
                    ),
                ]),
              ]),
            ),
            if (found.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                    icon: Icons.person_search,
                    text: searching
                        ? tr('No member matches "{0}".', [_search.text])
                        : isAdmin
                            ? tr('Nobody here yet. Add members one by one, or import a list.')
                            : tr('Nobody here yet.')),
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
                    if (m.tag != null) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 130), child: TagChip(tr(m.tag!))),
                    if (m.isAdmin) Icon(Icons.shield_outlined, size: 18, color: context.accent, semanticLabel: roleLabel(m.role)),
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
                  Text(tr('Asked {0}', [formatWhen(r.createdAt)]), style: TextStyle(fontSize: 13, color: context.muted)),
                ]),
              ),
              IconButton(tooltip: tr('Call'), onPressed: () => launchUrl(Uri(scheme: 'tel', path: '+91${r.phone}')), icon: const Icon(Icons.call_outlined)),
            ]),
            const SizedBox(height: 10),
            Text(r.matches == null
                ? tr('This number is not in your list. Please confirm they belong to the association.')
                : r.matchHasLeft
                    ? tr('This number belongs to "{0}", who was marked as moved out.', [r.matches!])
                    : tr('This number is in your list as "{0}".', [r.matches!])),
            if (r.family.any((f) => !f.removed))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(tr('Family: {0}', [[for (final f in r.family) if (!f.removed) f.name].join(', ')])),
              ),
            if (r.tag != null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(tr('Also approve the tag "{0}"', [tr(r.tag!)])),
                value: _approveTag,
                onChanged: (v) => setState(() => _approveTag = v ?? false),
              ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: ActionButton(
                  label: tr('Reject'),
                  outlined: true,
                  color: context.danger,
                  onPressed: () async {
                    if (!await confirm(context, tr('Reject {0}?', [r.name]), tr('They will not be able to log in. They can register again.'), tr('Reject'))) {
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
                  label: tr('Approve'),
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

/// A proposal to make someone a main admin, which a second main admin approves.
class _MainAdminCard extends StatelessWidget {
  const _MainAdminCard(this.member, {super.key});
  final Member member;

  @override
  Widget build(BuildContext context) {
    final store = context.read<Store>();
    final mine = member.proposedBy == store.me?.id;
    final proposer = store.members.where((m) => m.id == member.proposedBy).firstOrNull;
    Future<void> setRole(String role) async =>
        store.putMember(await store.api.call('PUT', '/members/${member.id}/role', {'role': role}));
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Avatar.member(member),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                    mine
                        ? tr('You proposed {0} as main admin. Another main admin must approve.', [member.name])
                        : tr('{0} wants to make {1} a main admin', [proposer?.name ?? tr('Unknown'), member.name]),
                    style: const TextStyle(fontSize: 16)),
              ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: ActionButton(
                    label: mine ? tr('Withdraw') : tr('Reject'),
                    outlined: true,
                    color: context.danger,
                    onPressed: () => setRole(member.role)),
              ),
              if (!mine) ...[
                const SizedBox(width: 10),
                Expanded(child: ActionButton(label: tr('Approve'), onPressed: () => setRole('main_admin'))),
              ],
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
              Expanded(child: Text(tr('{0} asks for the tag "{1}"', [member.name, tr(member.requestedTag!)]), style: const TextStyle(fontSize: 16))),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: ActionButton(label: tr('Reject'), outlined: true, color: context.danger, onPressed: () => answer(false))),
              const SizedBox(width: 10),
              Expanded(
                child: ActionButton(
                    label: tr('Approve'),
                    // An admin's own request needs someone else's approval.
                    onPressed: member.id == store.me?.id && !store.me!.isMainAdmin ? null : () => answer(true)),
              ),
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
    final mayEdit = me.isAdmin && (!m.isAdmin || me.isMainAdmin || m.id == me.id);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Member')), actions: [
        if (mayEdit)
          IconButton(tooltip: tr('Edit'), onPressed: () => push(context, MemberEditor(member: m)), icon: const Icon(Icons.edit_outlined)),
      ]),
      body: PageWidth(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Center(child: Avatar.member(m, radius: 56)),
          const SizedBox(height: 14),
          Text(m.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700)),
          SelectionArea(child: Text(formatPhone(m.phone), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16))),
          const SizedBox(height: 10),
          Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
            if (m.tag != null) TagChip(tr(m.tag!)),
            if (m.isAdmin) TagChip(roleLabel(m.role), icon: Icons.shield_outlined),
            if (m.proposedBy != null) TagChip(tr('{0} (waiting for approval)', [tr('Main admin')]), color: context.caution),
            if (!m.isActive) TagChip(tr('Moved out'), color: context.danger),
            if (!m.hasLogin) TagChip(tr('Has not registered yet'), color: context.muted),
          ]),
          const SizedBox(height: 20),
          if (m.phone != null || me.isAdmin)
            Card(
              child: Column(children: [
                if (m.phone != null)
                  ListTile(
                      leading: const Icon(Icons.call_outlined),
                      title: Text(tr('Call')),
                      onTap: () => launchUrl(Uri(scheme: 'tel', path: '+91${m.phone}'))),
                if (me.isMainAdmin && m.isActive)
                  ListTile(
                    leading: const Icon(Icons.shield_outlined),
                    title: Text(tr('Admin rights')),
                    subtitle: Text(roleLabel(m.role)),
                    onTap: () async {
                      final role = await showDialog<String>(
                        context: context,
                        builder: (context) => SimpleDialog(title: Text(tr('Rights for {0}', [m.name])), children: [
                          for (final (value, text) in [
                            ('member', tr('Member. No admin access.')),
                            ('admin', tr('Admin. Manages members, events, attendance and notices.')),
                            ('main_admin', tr('Main admin. Can also choose who is an admin, and delete any event or feedback.')),
                          ])
                            SimpleDialogOption(
                              onPressed: () => Navigator.pop(context, value),
                              child: Row(children: [
                                Icon(value == m.role ? Icons.radio_button_checked : Icons.radio_button_off, color: context.accent),
                                const SizedBox(width: 12),
                                Expanded(child: Text(text)),
                              ]),
                            ),
                        ]),
                      );
                      if (role == null || role == m.role || !context.mounted) return;
                      await _run(context, (store) async {
                        store.putMember(await store.api.call('PUT', '/members/${m.id}/role', {'role': role}));
                        if (context.mounted && store.members.any((x) => x.id == m.id && x.proposedBy == me.id)) {
                          showMessage(context, tr('Another main admin must approve this'));
                        }
                        if (m.id == me.id) await store.refresh();
                      });
                    },
                  ),
                if (mayEdit && m.isActive && m.phone != null)
                  ListTile(
                    leading: const Icon(Icons.lock_reset),
                    title: Text(m.hasLogin ? tr('Reset PIN') : tr('Create a login for them')),
                    subtitle: Text(m.hasLogin ? tr('If they forgot it') : tr('If they cannot register on their own')),
                    onTap: () async {
                      if (!await confirm(context, tr('Give {0} a new PIN?', [m.name]), tr('Their old PIN stops working. They choose their own after logging in.'), tr('New PIN')) ||
                          !context.mounted) {
                        return;
                      }
                      await _run(context, (store) async {
                        final pin = (await store.api.post('/members/${m.id}/reset-pin'))['pin'] as String;
                        if (!context.mounted) return;
                        await showDialog<void>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text(tr('New PIN')),
                            content: Column(mainAxisSize: MainAxisSize.min, children: [
                              SelectionArea(child: Text(pin, style: const TextStyle(fontSize: 34, letterSpacing: 6, fontWeight: FontWeight.w700))),
                              const SizedBox(height: 10),
                              Text(tr('Tell this to {0} only. It is not shown again.', [m.name])),
                            ]),
                            actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done')))],
                          ),
                        );
                        await store.refresh();
                      });
                    },
                  ),
                if (mayEdit && !m.isAdmin)
                  ListTile(
                    leading: Icon(m.isActive ? Icons.exit_to_app : Icons.undo, color: m.isActive ? context.danger : null),
                    title: Text(m.isActive ? tr('Mark as moved out') : tr('Bring back as a member')),
                    subtitle: m.isActive ? Text(tr('They lose access. Their past attendance is kept.')) : null,
                    onTap: () async {
                      if (m.isActive && !await confirm(context, tr('Mark {0} as moved out?', [m.name]), tr('They will be logged out.'), tr('Moved out'))) return;
                      if (!context.mounted) return;
                      await _run(context, (store) async =>
                          store.putMember(await store.api.call('PATCH', '/members/${m.id}', {'status': m.isActive ? 'left' : 'active'})));
                    },
                  ),
              ]),
            ),
          if (me.isAdmin || m.currentFamily.isNotEmpty) ...[
            SectionTitle(tr('Family members ({0})', [m.currentFamily.length])),
            FamilyCard(family: m.currentFamily, owner: m.id == me.id ? null : m.id, readOnly: !me.isAdmin),
          ],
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
    showMessage(context, tr('{0} is saved', [_name.text.trim()]));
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
        appBar: AppBar(title: Text(_old == null ? tr('Add member') : tr('Edit member'))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: PageWidth(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                  controller: _name,
                  autofocus: _old == null,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: tr('Full name'), counterText: '')),
              const SizedBox(height: 14),
              TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: tr('Mobile number (optional)'), prefixText: '+91 ')),
              const SizedBox(height: 14),
              Card(
                child: Column(children: [
                  if (context.watch<Store>().me?.isMainAdmin ?? false)
                    ListTile(
                    leading: const Icon(Icons.badge_outlined),
                    title: Text(tr('Tag')),
                    subtitle: Text(_tag.isEmpty ? tr('None') : tr(_tag)),
                    onTap: () async {
                      final tag = await askTag(context, title: tr('Tag'), current: _tag);
                      if (tag != null && mounted) setState(() => _tag = tag);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.event_available_outlined),
                    title: Text(tr('Member since')),
                    subtitle: Text(_joined == null
                        ? tr('Long-time member. Set a date only for someone who moved in recently.')
                        : tr('{0}. Earlier events do not count as missed.', [dayFormat.format(_joined!)])),
                    trailing: _joined == null
                        ? null
                        : IconButton(
                            tooltip: tr('Clear date'), onPressed: () => setState(() => _joined = null), icon: const Icon(Icons.close)),
                    onTap: () async {
                      final d = await showDatePicker(
                          context: context, initialDate: _joined ?? DateTime.now(), firstDate: DateTime(1980), lastDate: DateTime.now().add(const Duration(days: 1)));
                      if (d != null && mounted) setState(() => _joined = d);
                    },
                  ),
                ]),
              ),
              const SizedBox(height: 20),
              ActionButton(label: tr('Save'), onPressed: _save),
              if (_old == null) ...[
                const SizedBox(height: 12),
                ActionButton(label: tr('Save and add another'), outlined: true, onPressed: () => _save(another: true)),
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
      throw ApiError(tr('This file could not be read. Save it as .xlsx or .csv and try again.'));
    }
    if (rows.isEmpty) throw ApiError(tr('No names were found in this file'));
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
        appBar: AppBar(title: Text(tr('Import members'))),
        body: PageWidth(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            if (_result != null) ...[
              Card(child: ListTile(leading: Icon(Icons.check_circle, color: context.good), title: Text(tr('{0} members added', [_result['added']])))),
              if ((_result['skipped'] as List).isNotEmpty) SectionTitle(tr('Skipped ({0})', [(_result['skipped'] as List).length])),
              for (final s in _result['skipped'] as List)
                ListTile(title: Text('${s['name']}'.isEmpty ? tr('Row {0}', [s['row']]) : '${s['name']}'), subtitle: Text(trServer(s['reason'] as String))),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
            ] else if (_rows != null) ...[
              Text(tr('{0} people found. Check that the names and numbers look right.', [_rows!.length]), style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 12),
              ActionButton(label: tr('Add {0} members', [_rows!.length]), onPressed: _import),
              TextButton(onPressed: () => setState(() => _rows = null), child: Text(tr('Choose another file'))),
              for (final r in _rows!)
                ListTile(dense: true, title: Text(r.name), trailing: Text(r.phone.isEmpty ? tr('No number') : r.phone, style: const TextStyle(fontSize: 15))),
            ] else ...[
              Text(tr('Choose an Excel (.xlsx) or CSV file with one person per row, and columns named "Name" and "Phone".'),
                  style: TextStyle(fontSize: 16)),
              const SizedBox(height: 16),
              ActionButton(label: tr('Choose file'), icon: Icons.upload_file, onPressed: _pick),
            ],
          ]),
        ),
      );
}
