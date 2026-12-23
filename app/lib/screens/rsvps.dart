import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../models.dart';
import '../store.dart';
import '../widgets.dart';
import 'feedback.dart';
import 'members.dart';

/// Who answered an invitation, and who each member will bring. For admins.
class RsvpScreen extends StatelessWidget {
  const RsvpScreen(this.eventId, {super.key});
  final String eventId;

  @override
  Widget build(BuildContext context) {
    final members = context.watch<Store>().members;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Who is coming'))),
      body: PageWidth(
        child: Loader<Map<String, ({bool coming, Party party})>>(
          load: (api) async => {
            for (final r in (await api.get('/events/$eventId/attendance'))['rsvps'] as List)
              r['member_id'] as String: (coming: r['coming'] as bool, party: Party.fromJson(r as Json)),
          },
          builder: (context, answers) {
            final coming = members.where((m) => answers[m.id]?.coming ?? false).toList();
            final notComing = members.where((m) => answers[m.id]?.coming == false).toList();
            final waiting = members.where((m) => m.isActive && !answers.containsKey(m.id)).length;
            final others = coming.fold(0, (n, m) => n + answers[m.id]!.party.guests);
            return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
              Text(tr('{0} people are coming', [coming.length + others]),
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              Text(tr('{0} members + {1} others', [coming.length, others]), style: const TextStyle(fontSize: 16)),
              if (coming.isNotEmpty) SectionTitle(tr('Coming ({0})', [coming.length])),
              for (final m in coming) _Answer(m, answers[m.id]!.party),
              if (notComing.isNotEmpty) SectionTitle(tr('Not coming ({0})', [notComing.length])),
              for (final m in notComing) _Answer(m, null),
              SectionTitle(tr('No answer yet ({0})', [waiting])),
            ]);
          },
        ),
      ),
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer(this.member, this.party);
  final Member member;

  /// Null when they are not coming.
  final Party? party;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(
          child: ListTile(
            leading: Avatar.member(member),
            title: Text(member.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(formatPhone(member.phone)),
              if (party case final p?)
                if (p.guests == 0)
                  Text(tr('Coming alone'))
                else ...[
                  for (final f in member.family)
                    if (p.familyIds.contains(f.id)) Text('+ ${f.name}${f.relation == null ? '' : ' (${tr(f.relation!)})'}'),
                  for (final name in p.names) Text('+ $name'),
                  if (p.others > p.names.length) Text(tr('+ {0} more (no name given)', [p.others - p.names.length])),
                ],
            ]),
            trailing: party == null ? null : Text('${party!.guests + 1}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            onTap: () => push(context, MemberScreen(member.id)),
          ),
        ),
      );
}
