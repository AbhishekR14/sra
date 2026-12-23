import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config.dart';
import '../export.dart';
import '../l10n.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'events.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;
  bool _wrongCode = false;

  void _found(BarcodeCapture capture) {
    if (_done) return;
    for (final code in capture.barcodes) {
      final link = parseCheckin(code.rawValue ?? '');
      if (link != null) {
        _done = true;
        Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(builder: (_) => CheckinScreen(eventId: link.eventId, code: link.code)));
        return;
      }
    }
    if (!_wrongCode && capture.barcodes.isNotEmpty) setState(() => _wrongCode = true);
  }

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: Text(tr('Scan event QR'))),
        body: Stack(children: [
          MobileScanner(
            controller: _camera,
            onDetect: _found,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? tr('The camera is not allowed. Allow it for this app in your phone settings, then come back.')
                      : tr('The camera could not be opened. You can also ask an admin to mark you present.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              color: Colors.black87,
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
              child: Text(
                _wrongCode ? tr('That is not an event QR code. Point at the QR shown at the venue.') : tr('Point your camera at the QR code shown at the venue.'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ),
        ]),
      );
}

class CheckinScreen extends StatefulWidget {
  const CheckinScreen({super.key, required this.eventId, required this.code});
  final String eventId, code;

  @override
  State<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends State<CheckinScreen> {
  Party? _party;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    // The event may have been added after the list was last loaded.
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<Store>().refresh());
  }

  Future<void> _checkIn(Party party) async {
    final store = context.read<Store>();
    final p = await findLocation();
    store.putEvent(await store.api.post('/events/${widget.eventId}/checkin', {
      'code': widget.code,
      'lat': p.latitude,
      'lng': p.longitude,
      'accuracy': p.accuracy,
      'mocked': p.isMocked,
      ...party.toRequest(),
    }));
    if (mounted) setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    final e = context.watch<Store>().event(widget.eventId);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Mark my attendance'))),
      body: e == null
          ? EmptyState(icon: Icons.event, text: tr('Looking for this event. If it does not appear, check your internet.'))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: PageWidth(
                width: 480,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(e.name, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: context.accent)),
                  Text(formatWhen(e.startsAt), style: const TextStyle(fontSize: 16)),
                  const SizedBox(height: 24),
                  if (_done) ..._success(e) else ..._form(e),
                ]),
              ),
            ),
    );
  }

  List<Widget> _form(Event e) {
    final initial = e.attended ?? (e.coming == true ? e.rsvp! : const Party());
    return [
      if (e.attended != null) ...[
        Text(tr('You are already marked present. You can still correct the number of people.')),
        const SizedBox(height: 14),
      ],
      PartyEditor(
          initial: initial,
          family: context.watch<Store>().me?.family ?? const [],
          label: tr('Who came with you?'),
          onChanged: (p) => _party = p),
      const SizedBox(height: 24),
      ActionButton(label: tr('I am here'), icon: Icons.where_to_vote_outlined, onPressed: () => _checkIn(_party ?? initial)),
      const SizedBox(height: 12),
      Text(tr('Your location is checked once to confirm you are at the venue. It is not saved.'),
          textAlign: TextAlign.center, style: TextStyle(color: context.muted)),
    ];
  }

  List<Widget> _success(Event e) => [
        Icon(Icons.check_circle, color: context.good, size: 88),
        const SizedBox(height: 12),
        Text(tr('You are marked present'),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        Text(e.attended?.label(context.read<Store>().me?.family ?? const []) ?? '', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 24),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
      ];
}

String checkinLink(Event e) => '$siteUrl/#/checkin/${e.id}/${e.checkinCode}';

/// The QR code admins show on their phone or print for the entrance.
class QrScreen extends StatelessWidget {
  const QrScreen(this.eventId, {super.key});
  final String eventId;

  @override
  Widget build(BuildContext context) {
    final e = context.watch<Store>().event(eventId);
    if (e == null || e.checkinCode == null) return Scaffold(appBar: AppBar());
    return Scaffold(
      appBar: AppBar(title: Text(tr('Event QR'))),
      body: e.lat == null
          ? EmptyState(
              icon: Icons.wrong_location_outlined,
              text: tr('Set the event location first, so that members can check in only at the venue.'),
              action: FilledButton(onPressed: () => push(context, EventEditor(event: e)), child: Text(tr('Set location'))))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: PageWidth(
                width: 420,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(e.name,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: context.accent)),
                  const SizedBox(height: 16),
                  Card(child: Padding(padding: const EdgeInsets.all(20), child: QrImageView(data: checkinLink(e), backgroundColor: Colors.white))),
                  const SizedBox(height: 16),
                  Text(
                      tr('Members scan this in the app, or with the phone camera to use the website. It works from {0} to {1}, within {2} metres of the venue.',
                          [formatWhen(e.opensAt), formatEnd(e.opensAt, e.closesAt), e.radius]),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 20),
                  ActionButton(
                    label: tr('Save poster to print'),
                    icon: Icons.print_outlined,
                    outlined: true,
                    onPressed: () async {
                      final poster = await qrPoster(e, checkinLink(e));
                      if (context.mounted) await saveFile(context, poster);
                    },
                  ),
                ]),
              ),
            ),
    );
  }
}
