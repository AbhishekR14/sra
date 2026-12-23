import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../l10n.dart';
import '../models.dart';
import '../push.dart';
import '../push_banner.dart';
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
                    if (me.tag != null) TagChip(tr(me.tag!)),
                    if (me.isAdmin) TagChip(roleLabel(me.role), icon: Icons.shield_outlined),
                    if (me.pending) TagChip(tr('Waiting for approval'), icon: Icons.hourglass_top, color: context.caution),
                    if (me.requestedTag != null) TagChip(tr('{0} (waiting for approval)', [tr(me.requestedTag!)]), color: context.caution),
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
              title: Text(tr('Change photo')),
              onTap: () async {
                final photo = await pickPhoto(context);
                if (photo != null && context.mounted) {
                  await _update(context, {'photo': photoData(photo)}, tr('Photo updated'));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(tr('Change name')),
              onTap: () async {
                final name = await askText(context, title: tr('Your name'), initial: me.name);
                if (name != null && context.mounted) await _update(context, {'name': name}, tr('Name updated'));
              },
            ),
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: Text(tr('Request a tag')),
              subtitle: Text(tr('For example President. An admin must approve it.')),
              onTap: () async {
                final tag = await askTag(context, title: tr('Request a tag'), current: me.requestedTag ?? me.tag);
                if (tag != null && context.mounted) {
                  await _update(context, {'requestedTag': tag}, tag.isEmpty ? tr('Request removed') : tr('Sent to the admins for approval'));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: Text(tr('Change PIN')),
              onTap: () => push(context, const ChangePinScreen()),
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: Text(tr('Invite members on WhatsApp')),
              onTap: () => shareOnWhatsApp(inviteText(store.apkUrl)),
            ),
            if (me.isAdmin)
              ListTile(
                leading: const Icon(Icons.history),
                title: Text(tr('Admin activity')),
                subtitle: Text(tr('Who changed what')),
                onTap: () => push(context, const ActivityScreen()),
              ),
            ListTile(
              leading: Icon(Icons.logout, color: context.danger),
              title: Text(tr('Log out')),
              onTap: () async {
                if (await confirm(context, tr('Log out?'), tr('You will need your PIN to log in again.'), tr('Log out'))) {
                  await store.logout(Push.token);
                }
              },
            ),
          ]),
        ),
        SectionTitle(tr('Settings')),
        const SettingsCard(),
        SectionTitle(tr('Family members ({0})', [me.currentFamily.length])),
        FamilyCard(family: me.currentFamily),
        if (!me.pending) SectionTitle(tr('Events you attended ({0})', [attended.length])),
        if (attended.isEmpty && !me.pending) EmptyState(icon: Icons.event_available_outlined, text: tr('Events you attend will be listed here.')),
        if (attended.isNotEmpty)
          Card(
            child: Column(children: [
              for (final e in attended)
                ListTile(
                  title: Text(e.name),
                  subtitle: Text('${dayFormat.format(e.startsAt)} · ${e.attended!.label(me.family)}'),
                  onTap: () => push(context, EventScreen(e.id)),
                ),
            ]),
          ),
      ]),
    );
  }
}

String inviteText(String? apkUrl) => [
      'Join the $associationName app.',
      'Website: $siteUrl',
      if (apkUrl != null) 'Android app: $apkUrl',
      'Register with your name and mobile number. An admin will approve you.',
    ].join('\n\n');

class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key});

  Future<void> _turnOff(BuildContext context) async {
    try {
      await Push.turnOff(context.read<Store>());
    } on ApiError catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    return Card(
      child: Column(children: [
        ListTile(
          leading: Icon(Icons.translate),
          title: Text(tr('Language')),
          subtitle: Align(
            alignment: Alignment.centerLeft,
            child: Padding(padding: EdgeInsets.only(top: 6), child: LanguagePicker()),
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.dark_mode_outlined),
          title: Text(tr('Dark mode')),
          value: store.dark,
          onChanged: store.setDark,
        ),
        ListenableBuilder(
          listenable: Listenable.merge([Push.state, Push.busy]),
          builder: (context, _) {
            final state = Push.state.value;
            return SwitchListTile(
              secondary: const Icon(Icons.notifications_outlined),
              title: Text(kIsWeb ? tr('Notifications in this browser') : tr('Notifications on this phone')),
              subtitle: Push.busy.value
                  ? Text(tr('Please wait'))
                  : switch (state) {
                      PushState.unavailable => Text(tr('This browser does not support notifications.')),
                      PushState.needsInstall => Text(tr(iphoneHint)),
                      PushState.blocked => Text(kIsWeb ? tr('Notifications are blocked. Tap to see how to allow them.') : tr('Notifications are blocked. Allow them in your phone settings.')),
                      PushState.off || PushState.on => null,
                    },
              value: state == PushState.on,
              onChanged: Push.busy.value || state == PushState.unavailable || state == PushState.needsInstall
                  ? null
                  : (on) => !on
                      ? _turnOff(context)
                      : !kIsWeb && state == PushState.blocked
                          ? openAppSettings()
                          : allowPush(context),
            );
          },
        ),
      ]),
    );
  }
}

/// Shown right after registering.
class CompleteProfileScreen extends StatefulWidget {
  const CompleteProfileScreen({super.key});

  @override
  State<CompleteProfileScreen> createState() => _CompleteProfileScreenState();
}

class _CompleteProfileScreenState extends State<CompleteProfileScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(askForPush(context));
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final me = store.me;
    if (me == null) return const SizedBox();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Complete your profile'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: PageWidth(
          width: 480,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Avatar.member(me, radius: 60)),
            const SizedBox(height: 12),
            Text(me.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
                me.photoVersion == 0
                    ? (me.pending ? tr('Add your photo, so the admins can recognise and approve you.') : tr('Add your photo, so members can recognise you.'))
                    : tr('Looks good!'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 14),
            ActionButton(
              label: me.photoVersion == 0 ? tr('Add photo') : tr('Change photo'),
              icon: Icons.add_a_photo_outlined,
              outlined: me.photoVersion != 0,
              onPressed: () async {
                final photo = await pickPhoto(context);
                if (photo != null) await store.updateMe({'photo': photoData(photo)});
              },
            ),
            SectionTitle(tr('Family members')),
            Text(tr('Add the people who usually come to events with you. You can also do this later in your profile.')),
            const SizedBox(height: 10),
            FamilyCard(family: me.currentFamily),
            const SizedBox(height: 24),
            me.photoVersion == 0
                ? TextButton(onPressed: store.profileCompleted, child: Text(tr('Skip for now')))
                : FilledButton(onPressed: store.profileCompleted, child: Text(tr('Continue'))),
          ]),
        ),
      ),
    );
  }
}

const _relations = ['Wife', 'Husband', 'Son', 'Daughter', 'Mother', 'Father'];

/// A person's family, with ways to add, change and remove. [owner] is set when an admin edits another member.
class FamilyCard extends StatelessWidget {
  const FamilyCard({super.key, required this.family, this.owner, this.readOnly = false});
  final bool readOnly;
  final List<FamilyMember> family;
  final String? owner;

  Future<void> _edit(BuildContext context, [FamilyMember? f]) async {
    final name = TextEditingController(text: f?.name);
    final relation = TextEditingController(text: f?.relation);
    final store = context.read<Store>();
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(f == null ? tr('Add family member') : tr('Family member')),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SizedBox(height: 6),
              TextField(
                  controller: name,
                  autofocus: f == null,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: tr('Name'), counterText: '')),
              const SizedBox(height: 14),
              TextField(
                  controller: relation,
                  maxLength: 40,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: tr('Relation (optional)'), counterText: '')),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final r in _relations) ActionChip(label: Text(tr(r)), onPressed: () => relation.text = r),
              ]),
              const SizedBox(height: 16),
              ActionButton(
                label: tr('Save'),
                onPressed: () async {
                  if (name.text.trim().length < 2) throw ApiError(tr('Enter a name'));
                  await store.saveFamily(owner: owner, id: f?.id, name: name.text, relation: relation.text);
                  if (dialog.mounted) Navigator.pop(dialog);
                },
              ),
              TextButton(onPressed: () => Navigator.pop(dialog), child: Text(tr('Cancel'))),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _remove(BuildContext context, FamilyMember f) async {
    final store = context.read<Store>();
    if (!await confirm(context, tr('Remove {0}?', [f.name]), tr('Past attendance is kept.'), tr('Remove'))) return;
    try {
      await store.removeFamily(f.id);
    } on ApiError catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Column(children: [
          for (final f in family)
            ListTile(
              leading: Avatar(name: f.name, radius: 18),
              title: Text(f.name, style: const TextStyle(fontSize: 17)),
              subtitle: f.relation == null ? null : Text(tr(f.relation!)),
              onTap: readOnly ? null : () => _edit(context, f),
              trailing: readOnly ? null : IconButton(tooltip: tr('Remove {0}', [f.name]), onPressed: () => _remove(context, f), icon: const Icon(Icons.close)),
            ),
          if (!readOnly)
            ListTile(
              leading: Icon(Icons.person_add_alt, color: context.accent),
              title: Text(tr('Add family member')),
              onTap: () => _edit(context),
            ),
        ]),
      );
}

Future<String?> askText(BuildContext context, {required String title, String? initial, TextInputType? keyboard}) {
  final text = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(controller: text, autofocus: true, maxLength: 80, keyboardType: keyboard, textCapitalization: TextCapitalization.words),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        TextButton(onPressed: () => Navigator.pop(context, text.text.trim()), child: Text(tr('Save'))),
      ],
    ),
  );
}

class ActivityScreen extends StatelessWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Admin activity'))),
        body: PageWidth(
          child: Loader<List>(
            load: (api) async => await api.get('/activity') as List,
            builder: (context, items) => ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, i) => ListTile(
                title: Text(items[i]['action']),
                subtitle: Text('${items[i]['actor'] ?? tr('Unknown')} · ${formatWhen(DateTime.parse(items[i]['created_at']).toLocal())}'),
              ),
            ),
          ),
        ),
      );
}
