import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

class FeedbackForm extends StatefulWidget {
  const FeedbackForm(this.eventId, {super.key});
  final String eventId;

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
              segments: const [
                ButtonSegment(value: 'feedback', label: Text('Feedback')),
                ButtonSegment(value: 'complaint', label: Text('Complaint')),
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
              decoration: const InputDecoration(hintText: 'What went well, or what should be better?', counterText: ''),
            ),
            const SizedBox(height: 8),
            const Text('Only association admins can read this. They will see your name.',
                style: TextStyle(color: Colors.black54)),
            const SizedBox(height: 14),
            ActionButton(
              label: 'Send to admins',
              onPressed: () async {
                await context
                    .read<Store>()
                    .api
                    .post('/events/${widget.eventId}/feedback', {'kind': _kind, 'message': _message.text});
                _message.clear();
                if (context.mounted) showMessage(context, 'Thank you. The admins will read it.');
              },
            ),
          ]),
        ),
      );
}

class FeedbackList extends StatelessWidget {
  const FeedbackList(this.eventId, {super.key});
  final String eventId;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Feedback')),
        body: PageWidth(
          child: Loader<List<EventFeedback>>(
            load: (api) async =>
                [for (final j in await api.get('/events/$eventId/feedback') as List) EventFeedback.fromJson(j as Json)],
            builder: (context, items) => items.isEmpty
                ? const EmptyState(icon: Icons.rate_review_outlined, text: 'No feedback for this event yet.')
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
                                      style: const TextStyle(fontSize: 13, color: Colors.black54)),
                                ]),
                              ),
                              if (f.isComplaint) const TagChip('Complaint', color: signalRed),
                            ]),
                            const SizedBox(height: 10),
                            SelectableText(f.message, style: const TextStyle(fontSize: 16, height: 1.4)),
                          ]),
                        ),
                      );
                    },
                  ),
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
                text: s.error is ApiError ? '${s.error}' : 'Something went wrong.',
                action: FilledButton(
                    onPressed: () => setState(() => _future = widget.load(context.read<Store>().api)),
                    child: const Text('Try again')),
              ),
            );
          }
          return widget.builder(context, s.data as T);
        },
      );
}
