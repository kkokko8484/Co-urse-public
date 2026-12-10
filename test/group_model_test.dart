import 'package:course_app/models/group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('후보의 기준·AI 표시·장소 검증 정보·이유가 저장되고 다시 읽힌다', () {
    const candidate = GroupCandidate(
      id: 'C',
      title: '검증된 서촌 인기 코스',
      stops: [
        GroupStop(
          category: '식사',
          timeRange: '18:00 ~ 19:30',
          name: '토속촌삼계탕',
          info: '삼계탕 · 서울 종로구',
          placeId: '123',
          placeUrl: '',
          verified: '평점 4.4(5000) · 최근 3개월 블로그 30개',
          reason: '리뷰가 많고 꾸준히 인기 있는 곳이라 실패가 없어요',
        ),
      ],
      satisfaction: {'u1': 1.0},
      score: 1.5,
      walkMinutes: 0,
      criterion: '요즘 인기',
      aiGenerated: true,
    );

    final read = GroupCandidate.fromMap(candidate.toMap());
    expect(read.criterion, '요즘 인기');
    expect(read.aiGenerated, isTrue);
    expect(read.stops.single.verified, contains('블로그 30개'));
    expect(read.stops.single.reason, isNotEmpty);
  });

  test('예전 후보(새 항목 없음)도 그대로 읽힌다', () {
    final read = GroupCandidate.fromMap({
      'id': 'A',
      'title': '예전 후보',
      'stops': [
        {'category': '카페', 'timeRange': '19:30 ~ 21:00', 'name': '카페', 'info': '', 'placeId': '1', 'placeUrl': ''},
      ],
      'satisfaction': {'u1': 0.6},
      'score': 1.0,
      'walkMinutes': 5,
    });
    expect(read.criterion, isEmpty);
    expect(read.aiGenerated, isFalse);
    expect(read.stops.single.verified, isEmpty);
    expect(read.notice, isEmpty);
  });

  test('대기실·설문에 보일 코스 구성 한 줄: 안 골랐으면 식사 → 카페 → 활동, 카페 종류와 술집 표시', () {
    GroupSession session({List<String> slots = const [], String? cafeKind}) => GroupSession(
          id: 's1',
          hostId: 'h',
          title: '모임',
          status: GroupStatus.collecting,
          situation: null,
          date: DateTime(2026, 11, 28),
          startTime: const TimeOfDay(hour: 18, minute: 0),
          durationHours: 4,
          meetingLocation: null,
          courseSlots: slots,
          cafeKind: cafeKind,
          deadline: null,
          inviteCode: 'ABC123',
        );

    expect(session().courseLabel, '식사 → 카페 → 활동');
    expect(session().hasBar, isFalse);
    // 2026-12-03: 카페 종류는 동네 카페 / 프랜차이즈
    final withBar = session(slots: ['식사', '카페', '술집'], cafeKind: '동네');
    expect(withBar.courseLabel, '식사 → 동네 카페 → 술집');
    expect(withBar.hasBar, isTrue);
    expect(session(slots: ['카페', '활동'], cafeKind: '프랜차이즈').courseLabel, '프랜차이즈 카페 → 활동');
  });

  test('예전 생일 모임은 축하할 날이 되고, 상황 줄에 생일이 남는다 (2026-12-03 상황 목록 바꿈)', () {
    GroupSession session(String? situation, String note) => GroupSession(
          id: 's1',
          hostId: 'h',
          title: '모임',
          status: GroupStatus.collecting,
          situation: situation,
          situationNote: note,
          date: DateTime(2026, 11, 28),
          startTime: const TimeOfDay(hour: 18, minute: 0),
          durationHours: 4,
          meetingLocation: null,
          deadline: null,
          inviteCode: 'ABC123',
        );

    expect(session('축하할 날', '생일').situationLabel, '축하할 날 (생일)');
    expect(session('축하할 날', '').situationLabel, '축하할 날');
    expect(session('기타', '동호회 정모').situationLabel, '동호회 정모');
    expect(session('기타', '').situationLabel, isNull);
  });

  test('술집 대신 바꾼 안내가 저장되고 다시 읽힌다', () {
    const candidate = GroupCandidate(
      id: 'A',
      title: '서촌 코스',
      stops: [],
      satisfaction: {},
      score: 1,
      walkMinutes: 0,
    );
    final read = GroupCandidate.fromMap(candidate.withNotice('술자리를 피하고 싶은 친구가 있어서 술집 대신 카페로 짰어요').toMap());
    expect(read.notice, contains('술집 대신 카페로'));
    expect(read.id, 'A');
  });
}
