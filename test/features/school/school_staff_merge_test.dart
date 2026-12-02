import 'dart:async';

import 'package:edu_planner_ai/features/school/school_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const school = {'name': 'Tokyo School', 'courses': ['A']};
  const staff = {
    'admins': ['adm'],
    'teachers': ['t@tokyo.ac.jp'],
    'teacherProfiles': {
      't@tokyo.ac.jp': {'name': '大谷'}
    },
  };

  test('waits for both docs, then merges the staff half into the school', () async {
    final s = StreamController<Map?>();
    final st = StreamController<Map>();
    final seen = [];
    final sub = SchoolRepository.mergeSchoolWithStaff('tokyo.ac.jp', s.stream, st.stream).listen(seen.add);

    s.add(school);
    await pumpEventQueue();
    expect(seen, isEmpty, reason: 'a teacher must not flash as a student');

    st.add(staff);
    await pumpEventQueue();
    expect(seen.single.name, 'Tokyo School');
    expect(seen.single.isAdmin('adm'), isTrue);
    expect(seen.single.isTeacher('x', 'T@tokyo.ac.jp'), isTrue);
    expect(seen.single.profileOf('t@tokyo.ac.jp')?.name, '大谷');
    await sub.cancel();
    await s.close();
    await st.close();
  });

  test('a student (staff doc unreadable) gets the school without staff data', () async {
    final seen = await SchoolRepository.mergeSchoolWithStaff(
            'tokyo.ac.jp', Stream.value(school), Stream.value(const {}))
        .first;
    expect(seen!.courses, ['A']);
    expect(seen.admins, isEmpty);
    expect(seen.teachers, isEmpty);
  });

  test('a school not migrated yet keeps its legacy staff fields', () async {
    final seen = await SchoolRepository.mergeSchoolWithStaff(
            'tokyo.ac.jp', Stream.value({...school, ...staff}), Stream.value(const {}))
        .first;
    expect(seen!.isAdmin('adm'), isTrue);
  });

  test('no school doc means no school', () async {
    expect(
        await SchoolRepository.mergeSchoolWithStaff('tokyo.ac.jp', Stream.value(null), Stream.value(staff)).first,
        isNull);
  });
}
