import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

class FeedbackForm extends StatefulWidget {
  const FeedbackForm({super.key, this.eventId});

  /// Null for something about the association in general.
  final String? eventId;

  @override
  State<FeedbackForm> createState() => _FeedbackFormState();
}

class _FeedbackFormState extends State<FeedbackForm> {
  final _message = TextEditingController();
  var _kind = 'feedback';

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'feedback', label: Text(tr('Feedback'))),
                ButtonSegment(value: 'complaint', label: Text(tr('Complaint'))),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _message,
              minLines: 3,
              maxLines: null,
              maxLength: 2000,
              decoration: InputDecoration(hintText: widget.eventId == null ? tr('What should the association know?') : tr('What went well, or what should be better?'), counterText: ''),
            ),
            const SizedBox(height: 14),
            ActionButton(
              label: tr('Send to admins'),
              onPressed: () async {
                await context
                    .read<Store>()
                    .api
                    .post(widget.eventId == null ? '/feedback' : '/events/${widget.eventId}/feedback', {'kind': _kind, 'message': _message.text});
                _message.clear();
                if (context.mounted) showMessage(context, tr('Thank you. The admins will read it.'));
              },
            ),
          ]),
        ),
      );
}

/// Feedback or a complaint that is not about an event. Admins can also read everything from here.
class FeedbackScreen extends StatelessWidget {
  const FeedbackScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Feedback or complaint'))),
        body: PageWidth(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            if (context.watch<Store>().me?.isAdmin ?? false) ...[
              Card(
                child: ListTile(
                  leading: Icon(Icons.rate_review_outlined, color: context.accent),
                  title: Text(tr('Read feedback and complaints')),
                  subtitle: Text(tr('Everything members sent. Only admins can see this.')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => push(context, const FeedbackList()),
                ),
              ),
              const SizedBox(height: 20),
            ],
            Text(tr('Tell the association about anything, such as security, water, roads or an idea. For an event, open that event and write there.'), style: TextStyle(fontSize: 16)),
            const SizedBox(height: 14),
            const FeedbackForm(),
          ]),
        ),
      );
}

class FeedbackList extends StatefulWidget {
  const FeedbackList({super.key, this.eventId});

  /// Null to show everything, about events and in general.
  final String? eventId;

  @override
  State<FeedbackList> createState() => _FeedbackListState();
}

class _FeedbackListState extends State<FeedbackList> {
  late final String? eventId = widget.eventId;
  final _deleted = <String>{};

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Feedback'))),
        body: PageWidth(
          child: Loader<List<EventFeedback>>(
            load: (api) async =>
                [for (final j in await api.get(eventId == null ? '/feedback' : '/events/$eventId/feedback') as List) EventFeedback.fromJson(j as Json)],
            builder: (context, all) {
              final items = [for (final f in all) if (!_deleted.contains(f.id)) f];
              return items.isEmpty
                ? EmptyState(icon: Icons.rate_review_outlined, text: tr('No feedback yet.'))
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, i) {
                      final f = items[i];
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Avatar(name: f.name, path: '/members/${f.memberId}/photo', version: f.photoVersion),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(f.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                                  Text('${formatPhone(f.phone)} · ${formatWhen(f.createdAt)}',
                                      style: TextStyle(fontSize: 13, color: context.muted)),
                                ]),
                              ),
                              if (f.isComplaint) TagChip(tr('Complaint'), color: context.danger),
                              if (context.read<Store>().me?.isMainAdmin ?? false)
                                IconButton(
                                    tooltip: tr('Delete'),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () async {
                                      if (await askAndDelete(context,
                                              title: tr('Delete this message?'),
                                              text: tr('What {0} wrote is removed for all admins. This cannot be undone.', [f.name]),
                                              path: '/feedback/${f.id}') &&
                                          mounted) {
                                        setState(() => _deleted.add(f.id));
                                      }
                                    },
                                    icon: Icon(Icons.delete_outline, size: 20, color: context.danger)),
                            ]),
                            if (eventId == null) ...[
                              const SizedBox(height: 8),
                              Text(f.eventName ?? tr('About the association'), style: TextStyle(fontWeight: FontWeight.w600, color: context.accent)),
                            ],
                            const SizedBox(height: 10),
                            SelectionArea(child: Text(f.message, style: const TextStyle(fontSize: 16, height: 1.4))),
                          ]),
                        ),
                      );
                    },
                  );
            },
          ),
        ),
      );
}

/// Loads something once and shows progress, an error with a retry button, or the result.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function(Api api) load;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load(context.read<Store>().api);

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _future,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (s.hasError) {
            return Center(
              child: EmptyState(
                icon: Icons.cloud_off,
                text: s.error is ApiError ? '${s.error}' : tr('Something went wrong.'),
                action: FilledButton(
                    onPressed: () => setState(() => _future = widget.load(context.read<Store>().api)),
                    child: Text(tr('Try again'))),
              ),
            );
          }
          return widget.builder(context, s.data as T);
        },
      );
}
