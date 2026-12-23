
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'api.dart';
import 'config.dart';
import 'l10n.dart';
import 'models.dart';
import 'widgets.dart' show showMessage;

// Reports and posters are always in English: they are shared with everyone, and the
// PDF writer cannot join Hindi and Kannada letters correctly.
final _day = DateFormat('EEE, d MMM y');
String _when(DateTime t) => '${_day.format(t)}, ${DateFormat('h:mm a').format(t)}';

class ExportFile {
  ExportFile(this.name, this.type, this.bytes);
  final String name, type;
  final Uint8List bytes;
}

class ReportEvent {
  ReportEvent.fromJson(Json j)
      : id = j['id'],
        name = j['name'],
        venue = j['venue'],
        startsAt = DateTime.parse(j['starts_at']).toLocal(),
        members = j['members'],
        guests = j['guests'];
  final String id, name, venue;
  final DateTime startsAt;
  final int members, guests;
  int get total => members + guests;
}

class ReportMember {
  ReportMember.fromJson(Json j)
      : name = j['name'],
        phone = j['phone'] ?? '',
        tag = j['tag'] ?? '',
        movedOut = j['status'] == 'left',
        family = FamilyMember.list(j['family']),
        attended = {
          for (final e in (j['attended'] as Map).entries)
            e.key as String: Party.fromJson({...j['came'][e.key] as Json, 'guests': e.value}),
        },
        count = j['count'],
        held = j['held'],
        guests = j['guests'];
  final String name, phone, tag;
  final bool movedOut;

  final List<FamilyMember> family;

  /// Who came along, for each event attended.
  final Map<String, Party> attended;
  final int count, held, guests;
  String get title => movedOut ? '$name (moved out)' : name;
  int get percent => held == 0 ? 0 : (count * 100 / held).round();
}

/// One person who came to an event.
///
/// [more] is set instead for a number of people whose names were not given.
typedef Attendee = ({String name, String type, String cameWith, int more});

class Report {
  Report(this.from, this.to, Json j)
      : events = [for (final e in j['events'] as List) ReportEvent.fromJson(e as Json)],
        allMembers = [for (final m in j['members'] as List) ReportMember.fromJson(m as Json)];

  final DateTime from, to;
  final List<ReportEvent> events;
  final List<ReportMember> allMembers;

  /// Count and list family members and guests too, not only members.
  bool everyone = false;

  /// Also list people who did not come to anything.
  bool fullList = false;

  List<ReportMember> get members => fullList ? allMembers : allMembers.where((m) => m.count > 0).toList();

  List<FamilyMember> familyOf(ReportMember m) =>
      m.family.where((f) => familyCount(m, f) > 0 || (fullList && !f.removed)).toList();

  int familyCount(ReportMember m, FamilyMember f) => m.attended.values.where((p) => p.familyIds.contains(f.id)).length;

  int totalFor(ReportEvent e) => everyone ? e.total : e.members;

  List<Attendee> attendees(ReportEvent e) => [
        for (final m in allMembers)
          if (m.attended[e.id] case final party?) ...[
            (name: m.title, type: 'Member', cameWith: '', more: 0),
            if (everyone) ...[
              for (final f in m.family)
                if (party.familyIds.contains(f.id)) (name: f.name, type: f.relation ?? 'Family', cameWith: m.name, more: 0),
              for (final name in party.names) (name: name, type: 'Guest', cameWith: m.name, more: 0),
              if (party.others > party.names.length)
                (
                  name: '${party.others - party.names.length} more (no name given)',
                  type: 'Guest',
                  cameWith: m.name,
                  more: party.others - party.names.length
                ),
            ],
          ],
      ];

  static final _month = DateFormat('MMM y');
  String get period => from == to ? _month.format(from) : '${_month.format(from)} to ${_month.format(to)}';
  String get description => '${everyone ? 'Members, family and guests' : 'Members only'}, ${fullList ? 'full list' : 'only those who came'}';
  String get _fileName => 'SRA attendance $period';

  ExportFile toExcel() {
    final book = xl.Excel.createExcel();
    final bold = xl.CellStyle(bold: true);
    void add(xl.Sheet sheet, List<Object> values, {bool heading = false}) {
      sheet.appendRow([for (final v in values) v is int ? xl.IntCellValue(v) : xl.TextCellValue('$v')]);
      if (!heading) return;
      for (var i = 0; i < values.length; i++) {
        sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: sheet.maxRows - 1)).cellStyle = bold;
      }
    }

    void widths(xl.Sheet sheet, List<double> values) {
      for (final (i, w) in values.indexed) {
        sheet.setColumnWidth(i, w);
      }
    }

    final people = book[everyone ? 'People' : 'Members'];
    book.delete('Sheet1');
    add(people, ['$associationName: attendance, $period. $description.'], heading: true);
    add(
        people,
        [
          'Name', if (everyone) 'Family of', 'Phone', 'Tag', 'Attended', 'Events held', 'Percent', if (everyone) 'People brought',
          for (final e in events) '${e.name} (${DateFormat('d MMM y').format(e.startsAt)})',
        ],
        heading: true);
    for (final m in members) {
      add(people, [
        m.title, if (everyone) '', m.phone, m.tag, m.count, m.held, m.percent, if (everyone) m.guests,
        for (final e in events)
          switch (m.attended[e.id]) {
            null => '',
            final p when everyone && p.others > 0 => 'Yes, +${p.others} guests',
            _ => 'Yes',
          },
      ]);
      if (!everyone) continue;
      for (final f in familyOf(m)) {
        add(people, [
          f.name, '${m.name}${f.relation == null ? '' : ' (${f.relation})'}', '', '', familyCount(m, f), '', '', '',
          for (final e in events) (m.attended[e.id]?.familyIds.contains(f.id) ?? false) ? 'Yes' : '',
        ]);
      }
    }
    widths(people, everyone ? [28, 28, 14, 18] : [28, 14, 18]);

    final list = book['Events'];
    add(list, ['Event', 'Date', 'Venue', 'Members', if (everyone) ...['Family and guests', 'Total']], heading: true);
    for (final e in events) {
      add(list, [e.name, _when(e.startsAt), e.venue, e.members, if (everyone) ...[e.guests, e.total]]);
    }
    widths(list, [28, 28, 28]);

    final came = book['Who came'];
    add(came, ['Event', 'Date', 'Name', if (everyone) ...['Type', 'Came with']], heading: true);
    for (final e in events) {
      for (final a in attendees(e)) {
        add(came, [e.name, _day.format(e.startsAt), a.name, if (everyone) ...[a.type, a.cameWith]]);
      }
    }
    widths(came, [28, 20, 28, 14, 28]);
    return ExportFile('$_fileName.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        Uint8List.fromList(book.encode()!));
  }

  Future<ExportFile> toPdf() async {
    final doc = pw.Document(theme: await _pdfTheme());
    final logo = await _logo();
    pw.Widget table(List<String> head, List<List<Object>> data, List<double> widths) => pw.TableHelper.fromTextArray(
          headers: head,
          data: data,
          columnWidths: {for (final (i, w) in widths.indexed) i: pw.FlexColumnWidth(w)},
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 10),
          headerDecoration: const pw.BoxDecoration(color: _navy),
          cellStyle: const pw.TextStyle(fontSize: 10),
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          headerAlignment: pw.Alignment.centerLeft,
        );
    pw.Widget heading(String text) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 18, bottom: 6),
        child: pw.Text(text, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)));
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      maxPages: 1000,
      footer: (c) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: const pw.TextStyle(fontSize: 9))),
      build: (_) => [
        pw.Row(children: [
          pw.Image(logo, width: 64),
          pw.SizedBox(width: 14),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(associationName, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _navy)),
              pw.Text('Attendance report: $period', style: const pw.TextStyle(fontSize: 12)),
              pw.Text(description, style: const pw.TextStyle(fontSize: 10)),
            ]),
          ),
        ]),
        heading('Events'),
        table(['Event', 'Date', 'Members', if (everyone) ...['Family and guests', 'Total']], [
          for (final e in events)
            [e.name, _day.format(e.startsAt), e.members, if (everyone) ...[e.guests, e.total]],
        ], [3, 2, 1, if (everyone) ...[1.6, 1]]),
        heading(everyone ? 'People' : 'Members'),
        table(['Name', if (everyone) 'Family of', 'Phone', 'Attended', 'Percent', if (everyone) 'Brought'], [
          for (final m in members) ...[
            [
              m.title, if (everyone) '', m.phone, '${m.count} of ${m.held}', m.held == 0 ? '-' : '${m.percent}%',
              if (everyone) m.guests,
            ],
            if (everyone)
              for (final f in familyOf(m)) [f.name, m.name, '', '${familyCount(m, f)}', '', ''],
          ],
        ], [3, if (everyone) 2.4, 1.6, 1.2, 1, if (everyone) 1]),
        for (final e in events) ...[
          heading('Who came to ${e.name}, ${_day.format(e.startsAt)} (${totalFor(e)})'),
          if (attendees(e).isEmpty) pw.Text('Nobody was marked present.', style: const pw.TextStyle(fontSize: 10))
          else
            table(['Name', if (everyone) ...['Type', 'Came with']],
                [for (final a in attendees(e)) [a.name, if (everyone) ...[a.type, a.cameWith]]], [3, if (everyone) ...[1.4, 3]]),
        ],
      ],
    ));
    return ExportFile('$_fileName.pdf', 'application/pdf', await doc.save());
  }
}

const _navy = PdfColor.fromInt(0xFF1B2F6B);

Future<pw.ThemeData> _pdfTheme() async => pw.ThemeData.withFont(
      base: pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf')),
      bold: pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf')),
    );

Future<pw.MemoryImage> _logo() async => pw.MemoryImage((await rootBundle.load('assets/logo.png')).buffer.asUint8List());

/// An A4 page for the entrance.
Future<ExportFile> qrPoster(Event e, String link) async {
  final doc = pw.Document(theme: await _pdfTheme());
  final logo = await _logo();
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    build: (_) => pw.Center(
      child: pw.Column(children: [
        pw.Image(logo, width: 110),
        pw.SizedBox(height: 14),
        pw.Text(associationName, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 16)),
        pw.SizedBox(height: 22),
        pw.Text(e.name,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 32, fontWeight: pw.FontWeight.bold, color: _navy)),
        pw.SizedBox(height: 6),
        pw.Text(_when(e.startsAt), style: const pw.TextStyle(fontSize: 16)),
        pw.SizedBox(height: 26),
        pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: link, width: 300, height: 300),
        pw.SizedBox(height: 26),
        pw.Text('Scan to mark your attendance', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text('Use the app, or your phone camera. Keep location turned on.', style: const pw.TextStyle(fontSize: 14)),
      ]),
    ),
  ));
  return ExportFile('QR ${e.name.replaceAll(RegExp(r'[^\w\s-]'), '')}.pdf', 'application/pdf', await doc.save());
}

/// Downloads on the website. On a phone, asks where to keep the file.
Future<void> saveFile(BuildContext context, ExportFile file) async {
  final Uri? saved;
  try {
    saved = await FilePicker.saveFile(fileName: file.name, bytes: file.bytes, mimeType: file.type);
  } catch (_) {
    throw ApiError(tr('The file could not be saved'));
  }
  if (context.mounted && (saved != null || kIsWeb)) showMessage(context, tr('Saved {0}', [file.name]));
}

Future<void> shareFile(ExportFile file) => SharePlus.instance
    .share(ShareParams(files: [XFile.fromData(file.bytes, mimeType: file.type, name: file.name)], fileNameOverrides: [file.name]));
