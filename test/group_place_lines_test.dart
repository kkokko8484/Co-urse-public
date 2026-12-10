import 'package:course_app/models/group.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 2026-12-10 장소 카드: 후기 일부 줄 대신 AI가 요약한 한 줄
void main() {
  const stops = [
    GroupStop(
      category: '식사',
      timeRange: '15:00 ~ 16:35',
      name: '카미야',
      info: '음식점 > 일식 > 돈까스,우동 · 서울 마포구 · 300m',
      placeId: '1',
      placeUrl: '',
      verified: '단체석 있다는 후기 "…단체석 가능 추천메뉴 : 히레/치즈가츠…"',
    ),
    GroupStop(category: '카페', timeRange: '16:45 ~ 17:40', name: '애프터눈커피', info: '음식점 > 카페 > 디저트카페', placeId: '2', placeUrl: ''),
  ];

  test('AI에게 넘길 장소 정보: 칸·업종·확인한 정보', () {
    final places = GroupRecommendService.placesOf([
      const GroupCandidate(id: 'A', title: '', stops: stops, satisfaction: {}, score: 0, walkMinutes: 0),
    ]);
    expect(places['카미야'], startsWith('식사 (돈까스,우동) / '));
    expect(places['카미야'], contains('히레'));
    expect(places['애프터눈커피'], '카페 (디저트카페)');
  });

  test('AI가 쓴 한 줄을 카드 한 줄로, 못 쓴 곳은 그대로', () {
    const text = GroupCandidateText(
      title: '',
      summary: '',
      reasons: {},
      placeLines: {'카미야': '히레·치즈가츠가 인기인 돈가스집'},
    );
    final out = GroupRecommendService.withPlaceLines(stops, text);
    expect(out[0].reason, '히레·치즈가츠가 인기인 돈가스집');
    expect(out[0].verified, stops[0].verified);
    expect(out[1].reason, '');
    expect(GroupRecommendService.withPlaceLines(stops, null)[0].reason, '');
  });
}
