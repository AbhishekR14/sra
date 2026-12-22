import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';

typedef ImportRow = ({String name, String phone});

List<ImportRow> readMemberFile(String fileName, Uint8List bytes) =>
    pickColumns(fileName.toLowerCase().endsWith('.csv') ? parseCsv(utf8.decode(bytes, allowMalformed: true)) : _readExcel(bytes));

List<List<String>> _readExcel(Uint8List bytes) {
  final sheets = Excel.decodeBytes(bytes).tables.values.where((s) => s.rows.isNotEmpty);
  if (sheets.isEmpty) return [];
  return [
    for (final row in sheets.first.rows) [for (final cell in row) _cellText(cell?.value)],
  ];
}

String _cellText(CellValue? v) => switch (v) {
      null => '',
      // Excel stores phone numbers as numbers, which may come out as 9876543210.0.
      DoubleCellValue(:final value) => value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value',
      _ => v.toString().trim(),
    };

List<List<String>> parseCsv(String text) {
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  final firstLine = text.split('\n').first;
  final separator = [',', ';', '\t'].reduce((a, b) => b.allMatches(firstLine).length > a.allMatches(firstLine).length ? b : a);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  void endCell() {
    row.add(cell.toString().trim());
    cell.clear();
  }

  void endRow() {
    endCell();
    rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == separator) {
      endCell();
    } else if (c == '\n') {
      endRow();
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

/// Finds the name and phone columns from the headings, or from the contents if there are none.
List<ImportRow> pickColumns(List<List<String>> table) {
  final phoneHead = RegExp(r'phone|mobile|contact|number|cell', caseSensitive: false);
  final nameHead = RegExp(r'name', caseSensitive: false);
  final looksLikePhone = RegExp(r'^\+?[\d\s\-]{10,16}$');
  int name = -1, phone = -1, start = 0;

  for (var r = 0; r < table.length && r < 10; r++) {
    final n = table[r].indexWhere(nameHead.hasMatch);
    if (n >= 0) {
      name = n;
      phone = table[r].indexWhere((c) => phoneHead.hasMatch(c) && !nameHead.hasMatch(c));
      start = r + 1;
      break;
    }
  }
  if (name < 0) {
    for (final row in table) {
      phone = row.indexWhere(looksLikePhone.hasMatch);
      if (phone >= 0) break;
    }
    for (final row in table) {
      name = row.indexWhere((c) => RegExp(r'\p{L}{2}', unicode: true).hasMatch(c));
      if (name >= 0) break;
    }
    if (name < 0) return [];
  }
  String at(List<String> row, int i) => i >= 0 && i < row.length ? row[i] : '';
  return [
    for (final row in table.skip(start))
      if (at(row, name).isNotEmpty || at(row, phone).isNotEmpty) (name: at(row, name), phone: at(row, phone)),
  ];
}
