import 'package:edu_planner_ai/features/assignments/models/assignment_model.dart';
import 'package:edu_planner_ai/features/home/providers/home_provider.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 12, 1, 12);

AssignmentModel a(String subject, {bool done = false, int dueInDays = 3}) => AssignmentModel(
      id: '$subject-$done-$dueInDays',
      userId: 'u',
      title: 't',
      subject: subject,
      dueDate: now.add(Duration(days: dueInDays)),
      status: done ? AssignmentStatus.completed : AssignmentStatus.notStarted,
      createdAt: now,
    );

void main() {
  test('counts per subject, sorted by name', () {
    final stats = weakAreaStats([a('数学'), a('数学', done: true), a('英語', dueInDays: -2)], now);
    expect(stats.map((s) => s['subject']), ['数学', '英語']..sort());
    final math = stats.firstWhere((s) => s['subject'] == '数学');
    expect(math['totalCount'], 2);
    expect(math['completedCount'], 1);
    expect(math['overdueCount'], 0);
    expect(stats.firstWhere((s) => s['subject'] == '英語')['overdueCount'], 1);
  });

  test('more subjects than the server accepts: the weakest 20 are sent', () {
    final stats = weakAreaStats([
      for (var i = 0; i < 24; i++) a('done${i.toString().padLeft(2, '0')}', done: true),
      a('zz_overdue', dueInDays: -5),
      a('zz_unfinished'),
    ], now);
    expect(stats.length, maxWeakAreaSubjects);
    final names = stats.map((s) => s['subject']).toList();
    expect(names, containsAll(['zz_overdue', 'zz_unfinished']));
    expect(names, List.of(names)..sort(), reason: 'stable order keeps the cache signature stable');
  });
}
