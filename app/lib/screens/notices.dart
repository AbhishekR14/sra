import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../l10n.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'events.dart';

class NoticesTab extends StatefulWidget {
  const NoticesTab({super.key});

  @override
  State<NoticesTab> createState() => _NoticesTabState();
}

class _NoticesTabState extends State<NoticesTab> {
  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    if (store.unreadNotices > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => store.markNoticesSeen());
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: store.me?.isAdmin ?? false
          ? FloatingActionButton.extended(
              onPressed: () => push(context, const NoticeEditor()),
              icon: const Icon(Icons.campaign_outlined),
              label: Text(tr('Send notification')))
          : null,
      body: RefreshIndicator(
        onRefresh: store.refresh,
        child: PageWidth(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
            if (store.notices.isEmpty)
              EmptyState(icon: Icons.notifications_none, text: tr('No notices yet. Messages from the association appear here.')),
            for (final n in store.notices)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  child: InkWell(
                    onTap: n.eventId != null && store.event(n.eventId!) != null
                        ? () => push(context, EventScreen(n.eventId!))
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(child: Text(n.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                          if (store.me?.isAdmin ?? false)
                            IconButton(
                                tooltip: tr('Edit'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => push(context, NoticeEditor(notice: n)),
                                icon: const Icon(Icons.edit_outlined, size: 20)),
                          if (store.me?.isAdmin ?? false)
                            IconButton(
                                tooltip: tr('Delete'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () async {
                                  if (await askAndDelete(context,
                                      title: tr('Delete this notice?'),
                                      text: tr('"{0}" is removed for everyone. This cannot be undone.', [n.title]),
                                      path: '/notices/${n.id}')) {
                                    await store.refresh();
                                  }
                                },
                                icon: Icon(Icons.delete_outline, size: 20, color: context.danger)),
                        ]),
                        const SizedBox(height: 4),
                        Text(n.body, style: const TextStyle(fontSize: 16, height: 1.4)),
                        const SizedBox(height: 8),
                        Text(formatWhen(n.createdAt), style: TextStyle(fontSize: 13, color: context.muted)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class NoticeEditor extends StatefulWidget {
  const NoticeEditor({super.key, this.event, this.notice});
  final Event? event;

  /// Set to correct a notice that was sent before.
  final Notice? notice;

  @override
  State<NoticeEditor> createState() => _NoticeEditorState();
}

class _NoticeEditorState extends State<NoticeEditor> {
  late final _title = TextEditingController(text: widget.notice?.title ?? widget.event?.name);
  late final _body = TextEditingController(
      text: widget.event == null
          ? widget.notice?.body
          : widget.event!.venue.isEmpty
              ? tr('Join us on {0}.', [formatWhen(widget.event!.startsAt)])
              : tr('Join us on {0} at {1}.', [formatWhen(widget.event!.startsAt), widget.event!.venue]));

  /// What to tell the admin once the notice is out.
  String? _sent;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _saveChanges() async {
    final store = context.read<Store>();
    await store.api.call('PUT', '/notices/${widget.notice!.id}', {'title': _title.text, 'body': _body.text});
    await store.refresh();
    if (!mounted) return;
    showMessage(context, tr('The notice was changed'));
    Navigator.pop(context);
  }

  Future<void> _send() async {
    final store = context.read<Store>();
    if (!await confirm(context, tr('Send to all members?'), tr('Everyone will see "{0}".', [_title.text.trim()]), tr('Send'))) return;
    final r = await store.api
        .post('/notices', {'title': _title.text, 'body': _body.text, 'eventId': widget.event?.id});
    if (!mounted) return;
    final sent = tr('Sent to {0} phones and {1} browsers. It is also on the Notices page for everyone.', [r['phones'], r['browsers']]);
    setState(() => _sent = r['pushReady'] as bool
        ? sent
        : '$sent ${tr('Notifications in the Android app are not set up yet, so share it on WhatsApp too.')}');
    await store.refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.notice == null ? tr('Send notification') : tr('Edit notice'))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: PageWidth(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_sent == null) ...[
                TextField(controller: _title, maxLength: 100, decoration: InputDecoration(labelText: tr('Title'))),
                const SizedBox(height: 6),
                TextField(
                    controller: _body,
                    minLines: 4,
                    maxLines: null,
                    maxLength: 1000,
                    decoration: InputDecoration(labelText: tr('Message'), alignLabelWithHint: true)),
              ] else ...[
                Text(_title.text.trim(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(_body.text.trim(), style: const TextStyle(fontSize: 16, height: 1.4)),
              ],
              const SizedBox(height: 14),
              if (widget.notice != null) ...[
                Text(tr('Everyone sees the change on the Notices page. It is not sent again to phones.'), style: TextStyle(color: context.muted)),
                const SizedBox(height: 14),
                ActionButton(label: tr('Save changes'), onPressed: _saveChanges),
              ] else if (_sent == null)
                ActionButton(label: tr('Send to all members'), icon: Icons.send, onPressed: _send)
              else ...[
                Card(child: ListTile(leading: Icon(Icons.check_circle, color: context.good), title: Text(_sent!))),
                const SizedBox(height: 14),
                FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () =>
                    shareOnWhatsApp('*${_title.text.trim()}*\n\n${_body.text.trim()}\n\n$associationName\n$siteUrl'),
                icon: const Icon(Icons.share_outlined),
                label: Text(tr('Share on WhatsApp')),
              ),
            ]),
          ),
        ),
      );
}
