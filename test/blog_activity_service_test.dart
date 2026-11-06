import 'package:course_app/services/blog_activity_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 10, 29);

  test('최근 1년 안에 가게 이름이 들어간 글이 있으면 영업 중으로 본다', () {
    expect(
      BlogActivityService.isRecent([
        ('하안동 파스타 <b>리엠피레</b>', DateTime(2026, 10, 15)),
      ], core: '리엠피레', now: now),
      isTrue,
    );
  });

  test('이름이 없는 엉뚱한 글만 최근에 있으면 세지 않는다', () {
    expect(
      BlogActivityService.isRecent([
        ('나른한 햇살 한 입 베어 물고', DateTime(2026, 10, 27)),
        ('리엠피레 다녀옴', DateTime(2024, 3, 1)),
      ], core: '리엠피레', now: now),
      isFalse,
    );
  });

  test('최근 90일 글 수: 이름이 들어간 글만, 기간 안만 센다', () {
    final since = now.subtract(const Duration(days: 90));
    expect(
      BlogActivityService.countSince([
        ('<b>리엠피레</b> 다녀왔어요', DateTime(2026, 10, 1)),
        ('리엠피레 파스타 후기', DateTime(2026, 9, 1)),
        ('광명 맛집 모음', DateTime(2026, 10, 20)),
        ('리엠피레 작년 방문', DateTime(2026, 5, 1)),
      ], core: '리엠피레', since: since),
      2,
    );
  });
}
