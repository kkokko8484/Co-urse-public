import 'package:course_app/models/models.dart';
import 'package:course_app/widgets/course_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 코스 카드의 "확인한 정보" 줄 (추천할 때 확인한 가격대·최근 블로그 글 수)
void main() {
  // 좌표가 없는 장소는 Google을 다시 조회하지 않는다 (테스트에서 인터넷 없이 그린다)
  const stop = CourseStop(
    category: '식사',
    timeRange: '18:00 ~ 19:30',
    name: '리엠피레',
    info: '음식점 > 양식 > 이탈리안 · 경기 광명시',
    icon: Icons.restaurant,
    color: Colors.orange,
    rating: 4.5,
    ratingCount: 120,
  );

  Future<void> pump(WidgetTester tester, String verified) => tester.pumpWidget(MaterialApp(
        home: Scaffold(body: CourseStopTile(index: 0, stop: stop, verified: verified, onTap: () {})),
      ));

  testWidgets('별점은 위 줄에 있으니 확인한 정보에서는 평점을 빼고 보여 준다', (tester) async {
    await pump(tester, '평점 4.5(120) · 보통 가격 · 최근 3개월 블로그 12개(협찬 제외)');
    await tester.pumpAndSettle();
    expect(find.text('확인한 정보 · 보통 가격 · 최근 3개월 블로그 12개(협찬 제외)'), findsOneWidget);
    // 새 카드(친구 디자인)는 별점과 리뷰 수를 따로 그린다: ★ 4.5 (120)
    expect(find.text('4.5'), findsOneWidget);
    expect(find.text(' (120)'), findsOneWidget);
  });

  testWidgets('확인한 정보가 없거나 평점뿐이면 줄을 그리지 않는다', (tester) async {
    await pump(tester, '평점 4.5(120)');
    await tester.pumpAndSettle();
    expect(find.textContaining('확인한 정보'), findsNothing);
  });
}
