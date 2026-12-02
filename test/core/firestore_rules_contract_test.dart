import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:edu_planner_ai/features/ai_chat/models/message_model.dart';
import 'package:edu_planner_ai/features/assignments/models/assignment_model.dart';
import 'package:edu_planner_ai/features/auth/models/user_model.dart';
import 'package:edu_planner_ai/features/groups/models/study_group_model.dart';
import 'package:edu_planner_ai/features/timetable/models/class_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// firestore.rules lists the fields each client-written collection may hold
/// and type-checks them. Those lists are written by hand, so this test reads
/// them back out of the rules file and holds what the models really write
/// against them. (A rule that expected `dayOfWeek` to be a number, while the
/// app writes '月', once blocked every timetable write.)
void main() {
  final rules = File('firestore.rules').readAsStringSync();

  List<String> keysOf(String function) {
    final body = RegExp('function $function\\(\\) \\{\\s*return \\[([^\\]]*)\\]').firstMatch(rules)!.group(1)!;
    return RegExp("'(\\w+)'").allMatches(body).map((m) => m.group(1)!).toList();
  }

  // key -> 'Number' | 'Time' | 'StringWithin', from every opt*(…, 'key' …) call in the rules.
  final typeOf = {
    for (final m in RegExp(r"opt(Number|Time|StringWithin)\((?:data|request\.resource\.data), '(\w+)'").allMatches(rules))
      m.group(2)!: m.group(1)!,
  };

  void check(String what, Map<String, dynamic> written, List<String> allowed) {
    expect(allowed, containsAll(written.keys), reason: '$what writes a field its rule does not allow');
    written.forEach((key, value) {
      expect(value, isNotNull, reason: '$what.$key: give the fixture a value so its type is checked');
      final matcher = switch (typeOf[key]) {
        'Number' => isA<num>(),
        'Time' => isA<Timestamp>(),
        'StringWithin' => isA<String>(),
        _ => anything,
      };
      expect(value, matcher, reason: '$what.$key is ${value.runtimeType}, the rule expects ${typeOf[key]}');
    });
  }

  final at = DateTime(2026, 12, 1);

  test('rules type-check at least the fields this test relies on', () {
    expect(typeOf, containsPair('dayOfWeek', 'StringWithin'));
    expect(typeOf, containsPair('period', 'Number'));
    expect(typeOf, containsPair('dueDate', 'Time'));
  });

  test('ClassModel.toFirestore fits the timetables rule', () {
    final model = ClassModel(
      id: 'c', userId: 'u', subject: '数学', teacher: '田中', room: '101', dayOfWeek: kWeekdayKanji.first,
      period: 2, createdAt: at, groupId: 'g', status: ClassStatus.cancelled, statusNote: 'n', statusDate: at,
    );
    check('ClassModel', model.toFirestore(), keysOf('classKeys'));
  });

  test('AssignmentModel.toFirestore fits the assignments rule', () {
    final model = AssignmentModel(
      id: 'a', userId: 'u', title: 't', subject: '数学', description: 'd', dueDate: at,
      status: AssignmentStatus.inProgress, difficulty: 3, progress: 0.5, createdAt: at,
      aiCompletionPercent: 80, aiMissingParts: const ['x'], aiAdvice: 'ok', aiAnalyzedAt: at,
    );
    check('AssignmentModel', model.toFirestore(), keysOf('assignmentKeys'));
  });

  test('UserModel.toFirestore fits the users rule', () {
    final model = UserModel(
      uid: 'u', name: 'n', email: 'e@school.test', photoUrl: 'https://x/y.png', classId: 'c', school: 's',
      schoolType: 'vocational', grade: '1', program: 'p', faculty: 'f', department: 'd', course: 'A',
      schoolDomain: 'school.test', aiFileConsentAt: at, aiFileConsentVersion: 1, createdAt: at,
    );
    check('UserModel', model.toFirestore(), keysOf('userKeys'));
  });

  test('StudyGroupModel.toFirestore fits the study_groups create rule', () {
    final allowed = RegExp(r"keys\(\)\.hasOnly\(\['name', 'code', [^\]]*\]\)").firstMatch(rules)!.group(0)!;
    final model = StudyGroupModel(id: 'g', name: 'G', code: 'ABCDEF', ownerId: 'u', memberIds: const ['u'], createdAt: at);
    check('StudyGroupModel', model.toFirestore(), RegExp("'(\\w+)'").allMatches(allowed).map((m) => m.group(1)!).toList());
  });

  test('MessageModel.toFirestore fits the ai_chats rule', () {
    final allowed = RegExp(r"keys\(\)\.hasOnly\(\['content', [^\]]*\]\)").firstMatch(rules)!.group(0)!;
    final model = MessageModel(id: 'm', content: 'hi', role: MessageRole.user, timestamp: at, botId: 'planner');
    check('MessageModel', model.toFirestore(), RegExp("'(\\w+)'").allMatches(allowed).map((m) => m.group(1)!).toList());
  });
}
