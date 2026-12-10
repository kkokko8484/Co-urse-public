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

  test("최근 90일 글 수('요즘 인기' 점수)에서 협찬·체험단 표시 글은 빼고, 영업 확인에는 그대로 쓴다", () {
    final since = now.subtract(const Duration(days: 90));
    final posts = [
      ('<b>리엠피레</b> 내돈내산 후기', DateTime(2026, 10, 1)),
      ('리엠피레 체험단으로 다녀왔어요', DateTime(2026, 10, 5)),
      ('리엠피레 업체로부터 제공받아 작성', DateTime(2026, 10, 7)),
      // '광고 아님'이라고 밝힌 정직한 후기는 센다
      ('리엠피레 #광고아님 또 가고 싶은 곳', DateTime(2026, 10, 9)),
    ];
    expect(BlogActivityService.countSince(posts, core: '리엠피레', since: since), 2);
    expect(
      BlogActivityService.isRecent([posts[1]], core: '리엠피레', now: now),
      isTrue,
    );
  });

  test('웨이팅 얘기가 나온 글 수: 이름이 들어간 최근 1년 글만, 기다리지 않았다는 글은 빼고', () {
    final counts = BlogActivityService.waitMentions([
      ('<b>조조칼국수</b> 웨이팅 실화? 외국인 줄 서는 이유', DateTime(2026, 10, 1)),
      ('성수 조조칼국수 캐치테이블로 대기 걸고 다녀옴', DateTime(2026, 9, 3)),
      ('조조칼국수 평일 점심 웨이팅 없이 바로 입장', DateTime(2026, 8, 1)),
      ('조조칼국수 웨이팅이 없었어요', DateTime(2026, 7, 1)),
      ('조조칼국수 칼국수 맛있다', DateTime(2026, 6, 1)),
      ('성수 맛집 웨이팅 모음', DateTime(2026, 10, 2)), // 가게 이름 없음
      ('조조칼국수 웨이팅 후기', DateTime(2025, 6, 1)), // 1년 넘음
    ], core: '조조칼국수', now: now);
    expect(counts.named, 5);
    expect(counts.waits, 2);
  });

  test('웨이팅이 긴 곳: 4개 이상, 또는 3개 이상이면서 글의 1/3 이상 (실측 기준)', () {
    BlogActivity a(int waits, int named) =>
        (recent: true, recentPosts: 0, namedPosts: named, waitPosts: waits, reservePosts: 0, mustPosts: 0, noReservePosts: 0);
    expect(BlogActivityService.looksBusy(a(14, 38)), isTrue); // 런던베이글뮤지엄
    expect(BlogActivityService.looksBusy(a(4, 43)), isTrue); // 다운타우너 한남
    expect(BlogActivityService.looksBusy(a(3, 6)), isTrue);
    expect(BlogActivityService.looksBusy(a(3, 20)), isFalse);
    expect(BlogActivityService.looksBusy(a(2, 38)), isFalse); // 카멜커피 성수
    expect(BlogActivityService.looksBusy(a(0, 46)), isFalse); // 커피 리브레 연남
    expect(BlogActivityService.looksBusy(null), isFalse);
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
