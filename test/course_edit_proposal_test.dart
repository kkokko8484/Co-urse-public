import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/screens/group_course_edit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GroupStop _g(String category, String name) => GroupStop(
      category: category,
      timeRange: '18:00 ~ 19:30',
      name: name,
      info: '',
      placeId: name,
      placeUrl: '',
    );

CourseStop _c(String category, String name) => CourseStop(
      category: category,
      timeRange: '18:00 ~ 19:30',
      name: name,
      info: '',
      icon: Icons.place,
      color: Colors.orange,
    );

void main() {
  final before = [_g('식사', '토속촌'), _g('카페', '스타벅스'), _g('활동', '서울숲')];

  group('수정 제안: 무엇이 바뀌었는지', () {
    test('같은 칸 장소를 바꾸면 "카페: A → B"', () {
      final changes = describeChanges(before, [_c('식사', '토속촌'), _c('카페', '블루보틀'), _c('활동', '서울숲')]);
      expect(changes, ['카페: 스타벅스 → 블루보틀']);
    });

    test('빼면 "활동 빼기", 순서가 같으면 순서 줄은 없다', () {
      final changes = describeChanges(before, [_c('식사', '토속촌'), _c('카페', '스타벅스')]);
      expect(changes, ['활동 빼기 (서울숲)']);
    });

    test('순서만 바꾸면 "순서 바꾸기"', () {
      final changes = describeChanges(before, [_c('카페', '스타벅스'), _c('식사', '토속촌'), _c('활동', '서울숲')]);
      expect(changes, ['순서 바꾸기: 카페 → 식사 → 활동']);
    });

    test('바뀐 게 없으면 빈 목록 (제안을 보내지 않는다)', () {
      expect(describeChanges(before, [_c('식사', '토속촌'), _c('카페', '스타벅스'), _c('활동', '서울숲')]), isEmpty);
    });
  });

  group('수정 제안: 과반 찬성', () {
    test('2명이면 2명, 3명이면 2명, 4명이면 3명이 찬성해야 반영', () {
      expect(CourseEditProposal.needed(2), 2);
      expect(CourseEditProposal.needed(3), 2);
      expect(CourseEditProposal.needed(4), 3);
    });

    test('제안이 저장되고 다시 읽힌다', () {
      final p = CourseEditProposal(
        id: '1',
        byUserId: 'u1',
        byNickname: '소정',
        changes: const ['카페: 스타벅스 → 블루보틀'],
        title: '코스',
        stops: before,
        baseVersion: 0,
        approvals: const ['u1'],
        rejections: const [],
        status: CourseEditStatus.open,
        createdAt: DateTime(2026, 11, 12),
      );
      final read = CourseEditProposal.fromMap(p.toMap());
      expect(read.status, CourseEditStatus.open);
      expect(read.approvedBy('u1'), isTrue);
      expect(read.stops.length, 3);
    });
  });
}
