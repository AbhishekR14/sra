import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../config.dart';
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
              label: const Text('Send notification'))
          : null,
      body: RefreshIndicator(
        onRefresh: store.refresh,
        child: PageWidth(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
            if (store.notices.isEmpty)
              const EmptyState(icon: Icons.notifications_none, text: 'No notices yet. Messages from the association appear here.'),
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
                        Text(n.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text(n.body, style: const TextStyle(fontSize: 16, height: 1.4)),
                        const SizedBox(height: 8),
                        Text(formatWhen(n.createdAt), style: const TextStyle(fontSize: 13, color: Colors.black54)),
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
  const NoticeEditor({super.key, this.event});
  final Event? event;

  @override
  State<NoticeEditor> createState() => _NoticeEditorState();
}

class _NoticeEditorState extends State<NoticeEditor> {
  late final _title = TextEditingController(text: widget.event?.name);
  late final _body = TextEditingController(
      text: widget.event == null
          ? ''
          : 'Join us on ${formatWhen(widget.event!.startsAt)}${widget.event!.venue.isEmpty ? '' : ' at ${widget.event!.venue}'}.');

  /// What to tell the admin once the notice is out.
  String? _sent;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final store = context.read<Store>();
    if (!await confirm(context, 'Send to all members?', 'Everyone will see "${_title.text.trim()}".', 'Send')) return;
    final r = await store.api
        .post('/notices', {'title': _title.text, 'body': _body.text, 'eventId': widget.event?.id});
    if (!mounted) return;
    setState(() => _sent = r['pushReady'] as bool
        ? 'Sent to ${r['phones']} phones. It is also on the Notices page for everyone.'
        : 'Added to the Notices page. Phone notifications are not set up yet, so share it on WhatsApp too.');
    await store.refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Send notification')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: PageWidth(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_sent == null) ...[
                TextField(controller: _title, maxLength: 100, decoration: const InputDecoration(labelText: 'Title')),
                const SizedBox(height: 6),
                TextField(
                    controller: _body,
                    minLines: 4,
                    maxLines: null,
                    maxLength: 1000,
                    decoration: const InputDecoration(labelText: 'Message', alignLabelWithHint: true)),
              ] else ...[
                Text(_title.text.trim(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(_body.text.trim(), style: const TextStyle(fontSize: 16, height: 1.4)),
              ],
              const SizedBox(height: 14),
              if (_sent == null)
                ActionButton(label: 'Send to all members', icon: Icons.send, onPressed: _send)
              else ...[
                Card(child: ListTile(leading: const Icon(Icons.check_circle, color: present), title: Text(_sent!))),
                const SizedBox(height: 14),
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () =>
                    shareOnWhatsApp('*${_title.text.trim()}*\n\n${_body.text.trim()}\n\n$associationName\n$siteUrl'),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share on WhatsApp'),
              ),
            ]),
          ),
        ),
      );
}
