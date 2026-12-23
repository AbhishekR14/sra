import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sra/export.dart';
import 'package:sra/import.dart';
import 'package:sra/models.dart';
import 'package:sra/screens/profile.dart';

Member person(String name, [String? phone]) => Member.fromJson({
      'id': name, 'name': name, 'phone': phone, 'photo_version': 0, 'role': 'member', 'joined_on': '2026-01-01',
    });

void main() {
  final people = [person('Anil Kumar', '9845012345'), person('Kumar Swamy', '9900112345'), person('S. Lakshmi', '9845099999'), person('Zoya')];
  List<String> find(String q) => searchMembers(people, q).map((m) => m.name).toList();

  test('search finds names and numbers from the first letters', () {
    expect(find(''), hasLength(4));
    expect(find('k'), ['Kumar Swamy', 'Anil Kumar']);
    expect(find('ANI ku'), ['Anil Kumar']);
    expect(find('lak'), ['S. Lakshmi']);
    expect(find('umar'), isEmpty);
    expect(find('98'), ['Anil Kumar', 'S. Lakshmi']);
    expect(find('98450 1'), ['Anil Kumar']);
    expect(find('+91 99001'), ['Kumar Swamy']);
    expect(find('2345'), ['Anil Kumar', 'Kumar Swamy']);
    expect(find('234'), isEmpty);
  });

  test('only our own QR codes are accepted', () {
    const id = '3f0c1f6e-6a52-4b0e-9d53-0a4b8f0a1c2d';
    final link = parseCheckin('https://sra.example/#/checkin/$id/aB_9-xYz');
    expect(link?.eventId, id);
    expect(link?.code, 'aB_9-xYz');
    expect(parseCheckin('upi://pay?pa=someone@bank'), isNull);
    expect(parseCheckin(''), isNull);
  });

  test('links from browser notifications', () {
    const id = '0b5f7a52-3c1e-4f0a-9d55-2f1d2a3b4c5d';
    expect(parseEventLink('/event/$id'), id);
    expect(parseEventLink('/checkin/$id/abc'), isNull);
    expect(parseEventLink(''), isNull);
  });

  test('the invitation has the website first, then the app after an empty line', () {
    expect(inviteText('https://x/sra.apk'), matches(RegExp(r'\n\nWebsite: .*\n\nAndroid app: https://x/sra\.apk\n\nRegister')));
    expect(inviteText(null), isNot(contains('Android')));
  });

  test('version comparison', () {
    expect(isNewer('1.0.10', '1.0.9'), isTrue);
    expect(isNewer('1.1.0', '1.0.9+12'), isTrue);
    expect(isNewer('1.0.0', '1.0.0'), isFalse);
    expect(isNewer('0.9.9', '1.0.0'), isFalse);
    expect(isNewer(null, '1.0.0'), isFalse);
  });

  test('CSV import copes with headings, quotes and separators', () {
    expect(pickColumns(parseCsv('\uFEFFSl No,Mobile No,Member Name\r\n1,98765 43210,"Rao, Asha"\r\n2,,Ravi\r\n,,\r\n')),
        [(name: 'Rao, Asha', phone: '98765 43210'), (name: 'Ravi', phone: '')]);
    expect(pickColumns(parseCsv('Asha;9876543210\nRavi;9876543211')),
        [(name: 'Asha', phone: '9876543210'), (name: 'Ravi', phone: '9876543211')]);
    expect(pickColumns(parseCsv('1,2\n3,4')), isEmpty);
  });

  test('Excel import reads numbers stored as numbers', () {
    final book = Excel.createExcel();
    final sheet = book['Sheet1'];
    sheet.appendRow([TextCellValue('Residents list')]);
    sheet.appendRow([TextCellValue('Name'), TextCellValue('Phone Number')]);
    sheet.appendRow([TextCellValue('Asha'), const IntCellValue(9876543210)]);
    sheet.appendRow([TextCellValue('Ravi'), const DoubleCellValue(9876543211)]);
    expect(readMemberFile('list.XLSX', Uint8List.fromList(book.encode()!)),
        [(name: 'Asha', phone: '9876543210'), (name: 'Ravi', phone: '9876543211')]);
  });

  test('Excel import reads files saved by other programs', () {
    expect(readMemberFile('x.xlsx', File('test/files/other_program.xlsx').readAsBytesSync()), [
      (name: 'Vasudha Hegde', phone: '9731100001'),
      (name: 'Yashas Gowda', phone: '+91 97311 00002'),
      (name: 'Bad Number', phone: '12345'),
      (name: 'Anil Kumar', phone: '9845010000'),
    ]);
  });

  test('report choices: members only or everyone, who came or the full list', () {
    final report = Report(DateTime(2026), DateTime(2026, 12), {
      'events': [
        {'id': 'e', 'name': 'Habba', 'venue': '', 'starts_at': '2026-09-13T12:00:00Z', 'members': 1, 'guests': 4},
      ],
      'members': [
        {
          'name': 'Asha', 'status': 'active', 'count': 1, 'held': 1, 'guests': 4,
          'attended': {'e': 4},
          'came': {'e': {'guest_names': ['Ravi'], 'family_ids': ['m']}},
          'family': [
            {'id': 'm', 'name': 'Meena', 'relation': 'Daughter', 'removed': true},
            {'id': 'k', 'name': 'Kiran', 'relation': null, 'removed': false},
          ],
        },
        {'name': 'Bala', 'status': 'active', 'count': 0, 'held': 1, 'guests': 0, 'attended': <String, dynamic>{}, 'came': <String, dynamic>{}, 'family': []},
      ],
    });
    final event = report.events.single, asha = report.allMembers.first;
    expect(report.members.map((m) => m.name), ['Asha']);
    expect(report.attendees(event).map((a) => a.name), ['Asha']);
    expect(report.totalFor(event), 1);

    report
      ..everyone = true
      ..fullList = true;
    expect(report.members.map((m) => m.name), ['Asha', 'Bala']);
    expect(report.attendees(event).map((a) => a.name), ['Asha', 'Meena', 'Ravi', '2 more (no name given)']);
    expect(report.totalFor(event), 5);
    expect(report.familyOf(asha).map((f) => f.name), ['Meena', 'Kiran']);
    report.fullList = false;
    expect(report.familyOf(asha).map((f) => f.name), ['Meena']);
    expect(asha.attended['e']!.label(asha.family), '+4 (Meena, Ravi)');
  });
}
