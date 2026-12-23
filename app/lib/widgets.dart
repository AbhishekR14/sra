import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'l10n.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';

DateFormat get dayFormat => DateFormat('EEE, d MMM y', language.code);
/// In English for everyone: AM and PM are what people here write.
final timeFormat = DateFormat('h:mm a');
String formatWhen(DateTime t) => '${dayFormat.format(t)}, ${timeFormat.format(t)}';

/// The end of a period: without the day when that is the same as the start's.
String formatEnd(DateTime start, DateTime end) => DateUtils.isSameDay(start, end) ? timeFormat.format(end) : formatWhen(end);

String formatPhone(String? p) => p == null || p.length != 10 ? (p ?? tr('No phone number')) : '${p.substring(0, 5)} ${p.substring(5)}';

void showMessage(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

Future<bool> confirm(BuildContext context, String title, String text, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Go back'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// Asks first, then deletes on the server. True once it is gone.
Future<bool> askAndDelete(BuildContext context, {required String title, required String text, required String path}) async {
  if (!await confirm(context, title, text, tr('Delete')) || !context.mounted) return false;
  try {
    await context.read<Store>().api.call('DELETE', path);
    if (context.mounted) showMessage(context, tr('Deleted'));
    return true;
  } on ApiError catch (e) {
    if (context.mounted) showMessage(context, e.message);
    return false;
  }
}

/// Opens WhatsApp with a ready message; the sender then picks the group or person.
Future<void> shareOnWhatsApp(String text) =>
    launchUrl(Uri.https('wa.me', '/', {'text': text}), mode: LaunchMode.externalApplication);

Future<T?> push<T>(BuildContext context, Widget screen) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => screen));

/// Keeps content readable on wide browser windows.
class PageWidth extends StatelessWidget {
  const PageWidth({super.key, required this.child, this.width = 720});
  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child),
      );
}

const iphoneHint = 'To get notifications on an iPhone, open this website in Safari, tap Share, then Add to Home Screen, and open it from there.';

/// Changes the language of the app on this phone or browser.
class LanguagePicker extends StatelessWidget {
  const LanguagePicker({super.key});

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, children: [
        for (final l in Language.values)
          ChoiceChip(
            label: Text(l.label, style: const TextStyle(fontSize: 16)),
            selected: l == language,
            onSelected: (_) => context.read<Store>().setLanguage(l),
          ),
      ]);
}

/// A button that shows progress while it works and an error message if it fails.
class ActionButton extends StatefulWidget {
  const ActionButton({super.key, required this.label, required this.onPressed, this.icon, this.outlined = false, this.color});
  final String label;
  final IconData? icon;
  final bool outlined;
  final Color? color;
  final Future<void> Function()? onPressed;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } on ApiError catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = _busy || widget.onPressed == null ? null : _run;
    final icon = _busy
        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : widget.icon == null
            ? null
            : Icon(widget.icon);
    final label = Text(widget.label, textAlign: TextAlign.center);
    return widget.outlined
        ? OutlinedButton.icon(
            onPressed: onPressed, icon: icon, label: label, style: OutlinedButton.styleFrom(foregroundColor: widget.color))
        : FilledButton.icon(
            onPressed: onPressed, icon: icon, label: label, style: FilledButton.styleFrom(backgroundColor: widget.color));
  }
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.path, this.version = 0, this.bytes, this.radius = 22});
  Avatar.member(Member m, {super.key, this.radius = 22})
      : name = m.name,
        path = m.pending ? '/me/photo' : '/members/${m.id}/photo',
        version = m.photoVersion,
        bytes = null;

  final String name;
  final String? path;

  /// 0 means there is no photo.
  final int version;
  final Uint8List? bytes;
  final double radius;

  static final _loaded = <String, Future<Uint8List?>>{};

  @override
  Widget build(BuildContext context) {
    if (bytes != null) return CircleAvatar(radius: radius, backgroundImage: MemoryImage(bytes!));
    final initials = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w.characters.first.toUpperCase()).join();
    final fallback = CircleAvatar(
      radius: radius,
      backgroundColor: context.tint,
      foregroundColor: context.accent,
      child: Text(initials, style: TextStyle(fontSize: radius * 0.7, fontWeight: FontWeight.w600)),
    );
    if (version == 0 || path == null) return fallback;
    final key = '$path?$version ${context.read<Store>().me?.id}';
    final photo = _loaded[key] ??= context.read<Store>().api.bytes(path!).then<Uint8List?>((b) => b).catchError((_) {
      _loaded.remove(key);
      return null;
    });
    return FutureBuilder(
      future: photo,
      builder: (context, s) =>
          s.data == null ? fallback : CircleAvatar(radius: radius, backgroundImage: MemoryImage(s.data!)),
    );
  }
}

class TagChip extends StatelessWidget {
  const TagChip(this.text, {super.key, this.color, this.icon});
  final String text;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? context.accent;
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 4)],
          Flexible(child: Text(text, style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w600))),
        ]),
      );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(40),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 44, color: context.faint),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: context.muted)),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Text(text, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.accent)),
      );
}

class InfoBar extends StatelessWidget {
  const InfoBar({super.key, required this.icon, required this.text, this.color, this.action, this.onAction, this.onClose});
  final IconData icon;
  final String text;
  final Color? color;
  final String? action;
  final VoidCallback? onAction, onClose;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? context.accent;
    return Material(
        color: Color.alphaBlend(color.withValues(alpha: 0.12), context.surface),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 12),
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(text))),
            if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
            if (onClose != null) IconButton(tooltip: tr('Close'), onPressed: onClose, icon: const Icon(Icons.close)),
          ]),
        ),
      );
  }
}

/// Asks who came along: family members by name, and a number of others.
class PartyEditor extends StatefulWidget {
  const PartyEditor({super.key, required this.initial, required this.family, required this.onChanged, required this.label});
  final Party initial;
  final List<FamilyMember> family;
  final String label;
  final ValueChanged<Party> onChanged;

  @override
  State<PartyEditor> createState() => _PartyEditorState();
}

class _PartyEditorState extends State<PartyEditor> {
  late final Set<String> _family = {...widget.initial.familyIds};
  late int _others = widget.initial.others;
  late final List<TextEditingController> _names = [
    for (var i = 0; i < _others; i++)
      TextEditingController(text: i < widget.initial.names.length ? widget.initial.names[i] : ''),
  ];

  void _setOthers(int count) {
    setState(() {
      _others = count;
      while (_names.length < count) {
        _names.add(TextEditingController());
      }
    });
    _report();
  }

  void _report() => widget.onChanged(Party(
        _family.length + _others,
        [for (final c in _names.take(_others)) if (c.text.trim().isNotEmpty) c.text.trim()],
        _family.toList(),
      ));

  @override
  void dispose() {
    for (final c in _names) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Someone removed from the family list still shows if they were part of this answer.
    final family = widget.family.where((f) => !f.removed || widget.initial.familyIds.contains(f.id)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(widget.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      if (family.isNotEmpty) ...[
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final f in family)
            FilterChip(
              label: Text(f.name, style: const TextStyle(fontSize: 16)),
              selected: _family.contains(f.id),
              onSelected: (on) {
                setState(() => on ? _family.add(f.id) : _family.remove(f.id));
                _report();
              },
            ),
        ]),
        const SizedBox(height: 8),
      ],
      Row(children: [
        Expanded(child: Text(family.isEmpty ? tr('Number of people') : tr('Others'), style: const TextStyle(fontSize: 16))),
        IconButton.filledTonal(
            tooltip: tr('One less'), onPressed: _others == 0 ? null : () => _setOthers(_others - 1), icon: const Icon(Icons.remove)),
        SizedBox(
          width: 44,
          child: Text('$_others',
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        ),
        IconButton.filledTonal(
            tooltip: tr('One more'),
            onPressed: _others + _family.length >= 50 ? null : () => _setOthers(_others + 1),
            icon: const Icon(Icons.add)),
      ]),
      for (var i = 0; i < _others; i++)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextField(
            controller: _names[i],
            maxLength: 80,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: tr('Name of person {0} (optional)', [i + 1]), counterText: '', isDense: true),
            onChanged: (_) => _report(),
          ),
        ),
    ]);
  }
}

class PinField extends StatelessWidget {
  const PinField({super.key, required this.controller, this.label = '6-digit PIN', this.onSubmitted});
  final TextEditingController controller;
  final String label;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        obscureText: true,
        maxLength: 6,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: tr(label), counterText: '', prefixIcon: const Icon(Icons.lock_outline)),
        onSubmitted: (_) => onSubmitted?.call(),
      );
}

const tagSuggestions = ['President', 'Vice President', 'Secretary', 'Joint Secretary', 'Treasurer', 'Committee Member'];

/// Lets someone pick a usual title or type their own. Returns null if closed, '' for none.
Future<String?> askTag(BuildContext context, {required String title, String? current}) {
  final text = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final t in tagSuggestions) ActionChip(label: Text(tr(t)), onPressed: () => text.text = t),
          ]),
          const SizedBox(height: 12),
          TextField(controller: text, maxLength: 40, decoration: InputDecoration(labelText: tr('Tag'), hintText: tr('Leave empty for none'))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        TextButton(onPressed: () => Navigator.pop(context, text.text.trim()), child: Text(tr('Save'))),
      ],
    ),
  );
}

/// Takes or picks a photo, shrunk so it uploads quickly.
Future<Uint8List?> pickPhoto(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: Text(tr('Take a photo')),
            onTap: () => Navigator.pop(context, ImageSource.camera)),
        ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(tr('Choose from gallery')),
            onTap: () => Navigator.pop(context, ImageSource.gallery)),
      ]),
    ),
  );
  if (source == null) return null;
  try {
    final file = await ImagePicker().pickImage(source: source, maxWidth: 480, maxHeight: 480, imageQuality: 75);
    return await file?.readAsBytes();
  } on PlatformException {
    if (context.mounted) showMessage(context, tr('Could not open photos. Please allow access in your phone settings.'));
    return null;
  }
}

String photoData(Uint8List bytes) => base64Encode(bytes);
