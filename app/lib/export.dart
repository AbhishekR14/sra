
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
import 'models.dart';
import 'widgets.dart';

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
        attended = Map<String, int>.from(j['attended'] as Map),
        count = j['count'],
        held = j['held'],
        guests = j['guests'];
  final String name, phone, tag;
  final bool movedOut;

  /// Number of people brought along, for each event attended.
  final Map<String, int> attended;
  final int count, held, guests;
  int get percent => held == 0 ? 0 : (count * 100 / held).round();
}

class Report {
  Report(this.from, this.to, Json j)
      : events = [for (final e in j['events'] as List) ReportEvent.fromJson(e as Json)],
        members = [for (final m in j['members'] as List) ReportMember.fromJson(m as Json)];
  final DateTime from, to;
  final List<ReportEvent> events;
  final List<ReportMember> members;

  static final _month = DateFormat('MMM y');
  String get period => from == to ? _month.format(from) : '${_month.format(from)} to ${_month.format(to)}';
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

    final people = book['Members'];
    book.delete('Sheet1');
    add(people, ['$associationName: attendance, $period'], heading: true);
    add(
        people,
        [
          'Name', 'Phone', 'Tag', 'Attended', 'Events held', 'Percent', 'People brought',
          for (final e in events) '${e.name} (${DateFormat('d MMM y').format(e.startsAt)})',
        ],
        heading: true);
    for (final m in members) {
      add(people, [
        m.movedOut ? '${m.name} (moved out)' : m.name, m.phone, m.tag, m.count, m.held, m.percent, m.guests,
        for (final e in events)
          m.attended[e.id] == null ? '' : (m.attended[e.id] == 0 ? 'Yes' : 'Yes +${m.attended[e.id]}'),
      ]);
    }
    people.setColumnWidth(0, 28);
    people.setColumnWidth(1, 14);
    people.setColumnWidth(2, 18);

    final list = book['Events'];
    add(list, ['Event', 'Date', 'Venue', 'Members', 'Others', 'Total'], heading: true);
    for (final e in events) {
      add(list, [e.name, formatWhen(e.startsAt), e.venue, e.members, e.guests, e.total]);
    }
    list.setColumnWidth(0, 28);
    list.setColumnWidth(1, 28);
    list.setColumnWidth(2, 22);
    return ExportFile('$_fileName.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        Uint8List.fromList(book.encode()!));
  }

  Future<ExportFile> toPdf() async {
    final doc = pw.Document(theme: await _pdfTheme());
    final logo = await _logo();
    pw.Widget table(List<String> head, List<List<Object>> data, Map<int, pw.TableColumnWidth> widths) =>
        pw.TableHelper.fromTextArray(
          headers: head,
          data: data,
          columnWidths: widths,
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 10),
          headerDecoration: const pw.BoxDecoration(color: _navy),
          cellStyle: const pw.TextStyle(fontSize: 10),
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          headerAlignment: pw.Alignment.centerLeft,
        );
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      maxPages: 200,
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
            ]),
          ),
        ]),
        pw.SizedBox(height: 18),
        pw.Text('Events', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        table(['Event', 'Date', 'Members', 'Others', 'Total'],
            [for (final e in events) [e.name, dayFormat.format(e.startsAt), e.members, e.guests, e.total]],
            const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2), 2: pw.FlexColumnWidth(), 3: pw.FlexColumnWidth(), 4: pw.FlexColumnWidth()}),
        pw.SizedBox(height: 18),
        pw.Text('Members', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        table(['Name', 'Phone', 'Attended', 'Percent', 'People brought'], [
          for (final m in members)
            [m.movedOut ? '${m.name} (moved out)' : m.name, m.phone, '${m.count} of ${m.held}', m.held == 0 ? '-' : '${m.percent}%', m.guests],
        ], const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(1.6), 2: pw.FlexColumnWidth(1.2), 3: pw.FlexColumnWidth(), 4: pw.FlexColumnWidth(1.3)}),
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
        pw.Text(formatWhen(e.startsAt), style: const pw.TextStyle(fontSize: 16)),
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
    throw ApiError('The file could not be saved');
  }
  if (context.mounted && (saved != null || kIsWeb)) showMessage(context, 'Saved ${file.name}');
}

Future<void> shareFile(ExportFile file) => SharePlus.instance
    .share(ShareParams(files: [XFile.fromData(file.bytes, mimeType: file.type, name: file.name)], fileNameOverrides: [file.name]));
