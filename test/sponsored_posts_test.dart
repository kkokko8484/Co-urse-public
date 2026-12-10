import 'package:course_app/services/sponsored_posts.dart';
import 'package:flutter_test/flutter_test.dart';

/// 협찬·광고 표시 알아보기 (후기 요약 근거 글과 '요즘 인기' 블로그 글 수에서 함께 쓴다)
void main() {
  test('협찬·체험단·제공 표시가 있으면 협찬 글', () {
    expect(SponsoredPosts.looksSponsored('업체로부터 제공받아 작성한 글입니다'), isTrue);
    expect(SponsoredPosts.looksSponsored('리엠피레 체험단으로 다녀왔어요'), isTrue);
    expect(SponsoredPosts.looksSponsored('[레뷰] 리엠피레 파스타'), isTrue);
  });

  test("'광고 아님'·'협찬X'·'내돈내산'처럼 아니라고 밝힌 글은 협찬 글이 아니다", () {
    expect(SponsoredPosts.looksSponsored('#광고아님 #내돈내산 리엠피레 후기'), isFalse);
    expect(SponsoredPosts.looksSponsored('광고 아니고 직접 사 먹은 후기'), isFalse);
    expect(SponsoredPosts.looksSponsored('협찬X 솔직후기'), isFalse);
    expect(SponsoredPosts.looksSponsored('체험단 아니에요! 재방문'), isFalse);
    expect(SponsoredPosts.looksSponsored('내 돈 내 산 리엠피레'), isFalse);
    expect(SponsoredPosts.looksSponsored('광고 없는 솔직 후기'), isFalse);
  });

  test("'내돈내산 아님'은 직접 사지 않았다는 뜻이라 협찬 글", () {
    expect(SponsoredPosts.looksSponsored('내돈내산 아님, 소정의 원고료를 받았어요'), isTrue);
    expect(SponsoredPosts.looksSponsored('이번 글은 내돈내산X'), isTrue);
  });

  test('아무 표시가 없으면 협찬 글이 아니다', () {
    expect(SponsoredPosts.looksSponsored('리엠피레 파스타 맛있어요'), isFalse);
  });
}
