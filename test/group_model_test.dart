import 'package:course_app/models/group.dart';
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
  });
}
