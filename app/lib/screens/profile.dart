import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../push.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'auth.dart';
import 'events.dart';
import 'feedback.dart';

class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  Future<void> _update(BuildContext context, Json changes, String done) async {
    try {
      await context.read<Store>().updateMe(changes);
      if (context.mounted) showMessage(context, done);
    } on ApiError catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final me = store.me!;
    final attended = store.events.where((e) => e.attended != null).toList();
    return PageWidth(
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Avatar.member(me, radius: 40),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(me.name, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
                  Text(formatPhone(me.phone), style: const TextStyle(fontSize: 16)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    if (me.tag != null) TagChip(me.tag!),
                    if (me.isAdmin) TagChip(roleLabel(me.role), icon: Icons.shield_outlined),
                    if (me.requestedTag != null) TagChip('${me.requestedTag} (waiting for approval)', color: const Color(0xFF9A5B00)),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Change photo'),
              onTap: () async {
                final photo = await pickPhoto(context);
                if (photo != null && context.mounted) {
                  await _update(context, {'photo': photoData(photo)}, 'Photo updated');
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Change name'),
              onTap: () async {
                final name = await askText(context, title: 'Your name', initial: me.name);
                if (name != null && context.mounted) await _update(context, {'name': name}, 'Name updated');
              },
            ),
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: const Text('Request a tag'),
              subtitle: const Text('For example President. An admin must approve it.'),
              onTap: () async {
                final tag = await askTag(context, title: 'Request a tag', current: me.requestedTag ?? me.tag);
                if (tag != null && context.mounted) {
                  await _update(context, {'requestedTag': tag}, tag.isEmpty ? 'Request removed' : 'Sent to the admins for approval');
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: const Text('Change PIN'),
              onTap: () => push(context, const ChangePinScreen()),
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Invite members on WhatsApp'),
              onTap: () => shareOnWhatsApp('Join the $associationName app.\n\n'
                  '${store.apkUrl == null ? '' : 'Android app: ${store.apkUrl}\n'}Website: $siteUrl\n\n'
                  'Register with your name and mobile number. An admin will approve you.'),
            ),
            if (me.isAdmin)
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('Admin activity'),
                subtitle: const Text('Who changed what'),
                onTap: () => push(context, const ActivityScreen()),
              ),
            ListTile(
              leading: const Icon(Icons.logout, color: signalRed),
              title: const Text('Log out'),
              onTap: () async {
                if (await confirm(context, 'Log out?', 'You will need your PIN to log in again.', 'Log out')) {
                  await store.logout(Push.token);
                }
              },
            ),
          ]),
        ),
        SectionTitle('Events you attended (${attended.length})'),
        if (attended.isEmpty) const EmptyState(icon: Icons.event_available_outlined, text: 'Events you attend will be listed here.'),
        if (attended.isNotEmpty)
          Card(
            child: Column(children: [
              for (final e in attended)
                ListTile(
                  title: Text(e.name),
                  subtitle: Text('${dayFormat.format(e.startsAt)} · ${e.attended!.label}'),
                  onTap: () => push(context, EventScreen(e.id)),
                ),
            ]),
          ),
      ]),
    );
  }
}

Future<String?> askText(BuildContext context, {required String title, String? initial, TextInputType? keyboard}) {
  final text = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(controller: text, autofocus: true, maxLength: 80, keyboardType: keyboard, textCapitalization: TextCapitalization.words),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, text.text.trim()), child: const Text('Save')),
      ],
    ),
  );
}

class ActivityScreen extends StatelessWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Admin activity')),
        body: PageWidth(
          child: Loader<List>(
            load: (api) async => await api.get('/activity') as List,
            builder: (context, items) => ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, i) => ListTile(
                title: Text(items[i]['action']),
                subtitle: Text('${items[i]['actor'] ?? 'Unknown'} · ${formatWhen(DateTime.parse(items[i]['created_at']).toLocal())}'),
              ),
            ),
          ),
        ),
      );
}
