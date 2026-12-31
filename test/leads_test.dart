import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/models/lead.dart';
import 'package:mileage_log/services/sheet_time.dart';

void main() {
  const header = [
    'Timestamp',
    'Name',
    'Phone number',
    'Email',
    'Address',
    'What can I help you with?',
    'How did you hear about me? If one of my previous clients referred '
        'you, please include their name.',
  ];

  test('form responses become leads, newest first', () {
    final leads = parseFormResponses([
      header,
      [
        '11/2/2026 9:15:00',
        'Pat Example',
        '555-0100',
        '',
        '1 Main St',
        'Garage',
        'Instagram',
      ],
      ['11/17/2026 14:03:22', 'Sam Sample', '555-0199', 's@example.com'],
    ]);
    expect([for (final l in leads) l.name], ['Sam Sample', 'Pat Example']);
    final pat = leads.last;
    expect(pat.submittedAt, DateTime(2026, 11, 2, 9, 15));
    expect(pat.phone, '555-0100');
    expect(pat.address, '1 Main St');
    expect(pat.help, 'Garage');
    expect(pat.heardFrom, 'Instagram');
    // Short rows (unanswered questions at the end) are fine.
    expect(leads.first.help, '');
  });

  test('times are moved from the spreadsheet\'s time zone to this '
      'device\'s', () {
    // 7:00 AM in California is 3:00 PM UTC, whatever the device's zone.
    final pacific = sheetClock('America/Los_Angeles');
    expect(
      pacific(DateTime(2026, 12, 30, 7)),
      DateTime.utc(2026, 12, 30, 15).toLocal(),
    );
    // Summer time: 7:00 AM in California is 2:00 PM UTC.
    expect(
      pacific(DateTime(2026, 7, 1, 7)),
      DateTime.utc(2026, 7, 1, 14).toLocal(),
    );
    final eastern = sheetClock('America/New_York');
    expect(
      eastern(DateTime(2026, 12, 30, 10)),
      DateTime.utc(2026, 12, 30, 15).toLocal(),
    );
    // No zone, or one that isn't known: left as it is.
    expect(
      sheetClock(null)(DateTime(2026, 12, 30, 7)),
      DateTime(2026, 12, 30, 7),
    );
    expect(
      sheetClock('Nowhere/Else')(DateTime(2026, 12, 30, 7)),
      DateTime(2026, 12, 30, 7),
    );

    final leads = parseFormResponses([
      header,
      ['12/30/2026 7:05:00', 'Pat Example'],
    ], toLocal: pacific);
    expect(
      leads.single.submittedAt,
      DateTime.utc(2026, 12, 30, 15, 5).toLocal(),
    );
    // Its ID is still the form's own text, so notes and status stay.
    expect(leads.single.id, '12/30/2026 7:05:00|Pat Example');
  });

  test('columns are found by question, in any order', () {
    final leads = parseFormResponses([
      ['Email', 'Timestamp', 'Name'],
      ['a@example.com', '11/17/2026 8:00:00', 'Avery'],
    ]);
    expect(leads.single.email, 'a@example.com');
    expect(leads.single.name, 'Avery');
  });

  test('the same response always gets the same ID', () {
    List<Lead> read() => parseFormResponses([
      header,
      ['11/17/2026 14:03:22', 'Sam Sample'],
    ]);
    expect(read().single.id, read().single.id);
  });

  test('client notes keep what they wrote', () {
    final lead = parseFormResponses([
      header,
      ['11/2/2026 9:15:00', 'Pat', '', '', '', 'Garage', 'Jo Client'],
    ]).single;
    expect(
      lead.notesForClient((d) => '${d.month}/${d.day}'),
      'From the website form, 11/2.\n'
      'What can I help you with? Garage\n'
      'How they heard about us: Jo Client',
    );
    expect(
      lead.notesForClient(
        (d) => '${d.month}/${d.day}',
        notes: 'Called 11/3, wants a Saturday\n',
      ),
      'From the website form, 11/2.\n'
      'What can I help you with? Garage\n'
      'How they heard about us: Jo Client\n'
      '\n'
      'Called 11/3, wants a Saturday',
      reason: 'notes typed on the lead come along',
    );
  });

  test('a lead\'s notes are kept through status changes and syncing', () {
    const open = LeadState(LeadStatus.open, notes: 'Left a voicemail');
    final made = open.withStatus(LeadStatus.converted, clientId: 'c1');
    expect(made.notes, 'Left a voicemail');
    expect(made.clientId, 'c1');
    final back = LeadState.fromJson(
      jsonDecode(jsonEncode(made.toJson())) as Map<String, dynamic>,
    );
    expect(
      (back.status, back.clientId, back.notes),
      (LeadStatus.converted, 'c1', 'Left a voicemail'),
    );
    expect(LeadState.open.toJson().containsKey('notes'), isFalse);
    expect(made.withNotes('Booked').status, LeadStatus.converted);
  });
}
