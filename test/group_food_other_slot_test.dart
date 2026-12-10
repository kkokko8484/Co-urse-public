import 'package:course_app/services/group_recommend_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('식사에서 빠진 음식을 술집 칸이 챙기면 만족도가 오른다', () {
    final taste = MemberTaste(foods: ['일식']);
    SatisfactionStop stop(String slot, String category, String name) =>
        (slot: slot, category: category, name: name, price: null, busy: false, verified: '');
    final meal = stop('식사', '음식점 > 양식 > 이탈리안', '파스타집');
    final plain = GroupRecommendService.memberSatisfaction(
        taste, [meal, stop('술집', '음식점 > 술집 > 호프,요리주점', '호프집')], walkMinutes: 10);
    final izakaya = GroupRecommendService.memberSatisfaction(
        taste, [meal, stop('술집', '음식점 > 술집 > 일본식주점', '이자카야 하루')], walkMinutes: 10);
    expect(izakaya, greaterThan(plain));
  });
}
