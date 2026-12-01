import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/models/job.dart';
import 'package:mileage_log/services/jobs.dart';
import 'package:mileage_log/services/settings_sync.dart';

void main() {
  // A session that ended while the phone app was closed is shared from the
  // background, so the Mac's Billing shows it without opening the phone.
  final job = Job(
    id: 'school',
    start: DateTime(2026, 11, 25, 16),
    end: DateTime(2026, 11, 25, 16, 25),
    clients: const ['Cromwell Valley Elementary'],
    lastActivity: DateTime(2026, 11, 25, 16, 40),
  );
  final summary = summarizeJob(job, const [], DateTime(2026, 11, 25, 17));
  final morning = summarizeJob(
    Job(
      id: 'morning',
      start: DateTime(2026, 11, 25, 10, 43),
      end: DateTime(2026, 11, 25, 10, 59),
      clients: const ['Clinic'],
    ),
    const [],
    DateTime(2026, 11, 25, 17),
  );
  final other = {
    ...jobDocFromLocal([morning]),
    'client:c': SyncField({'name': 'Clinic'}, DateTime.utc(2026, 11, 1)),
  };

  test('adds the ended session, keeping everything else', () {
    final doc = withJob(other, summary)!;
    expect(doc.keys, containsAll([...other.keys, 'job:school']));
    final shared = jobsFromDoc(otherDeviceJobs(doc, {}));
    expect(shared.map((j) => j.job.id), unorderedEquals(['morning', 'school']));
    expect(shared.where((j) => j.job.id == 'school').single.job.clients, [
      'Cromwell Valley Elementary',
    ]);
  });

  test('nothing to write when it is already there as it is', () {
    final doc = withJob(other, summary)!;
    expect(withJob(doc, summary), isNull);
  });
}
