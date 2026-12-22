import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

typedef ImportRow = ({String name, String phone});

List<ImportRow> readMemberFile(String fileName, Uint8List bytes) =>
    pickColumns(fileName.toLowerCase().endsWith('.csv') ? parseCsv(utf8.decode(bytes, allowMalformed: true)) : _readExcel(bytes));

/// Reads the text of the first sheet. An .xlsx file is a zip of XML files.
List<List<String>> _readExcel(Uint8List bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  XmlDocument? open(String path) {
    final file = zip.findFile(path);
    return file == null ? null : XmlDocument.parse(utf8.decode(file.content));
  }

  Iterable<XmlElement> all(XmlNode? node, String name) => 
      node?.descendantElements.where((e) => e.localName == name) ?? const [];
  String text(XmlNode node) => all(node, 't')
      // Skip pronunciation hints, which some languages add next to the text.
      .where((t) => (t.parent as XmlElement?)?.localName != 'rPh')
      .map((t) => t.innerText)
      .join();

  final sheetId = all(open('xl/workbook.xml'), 'sheet').first.attributes.firstWhere((a) => a.localName == 'id').value;
  final target = all(open('xl/_rels/workbook.xml.rels'), 'Relationship')
      .firstWhere((r) => r.getAttribute('Id') == sheetId)
      .getAttribute('Target')!;
  final sheet = open(target.startsWith('/') ? target.substring(1) : 'xl/$target');
  final shared = [for (final item in all(open('xl/sharedStrings.xml'), 'si')) text(item)];

  String value(XmlElement cell) {
    final raw = all(cell, 'v').firstOrNull?.innerText ?? '';
    switch (cell.getAttribute('t')) {
      case 's':
        return shared[int.parse(raw)];
      case 'inlineStr':
        return text(cell);
      case 'str' || 'b' || 'e':
        return raw;
    }
    // Phone numbers are often stored as numbers, sometimes written like 9.8765E9.
    final number = double.tryParse(raw);
    return number != null && number == number.roundToDouble() ? number.toStringAsFixed(0) : raw;
  }

  final rows = <List<String>>[];
  for (final row in all(sheet, 'row')) {
    final cells = <String>[];
    for (final cell in all(row, 'c')) {
      // Empty cells are left out of the file, so use the address (such as "C4") to find the column.
      final letters = RegExp('^[A-Z]+').stringMatch(cell.getAttribute('r') ?? '');
      final column = letters?.codeUnits.fold(0, (n, c) => n * 26 + c - 64) ?? cells.length + 1;
      while (cells.length < column) {
        cells.add('');
      }
      cells[column - 1] = value(cell).trim();
    }
    rows.add(cells);
  }
  return rows;
}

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
