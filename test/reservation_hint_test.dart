import 'package:course_app/models/models.dart';
import 'package:course_app/services/blog_activity_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/map_links.dart';
import 'package:course_app/services/reservation_hint.dart';
import 'package:course_app/widgets/course_timeline.dart';
import 'package:course_app/widgets/reservation_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

/// 2026-12-07 예약 권장 표시 (docs/specs/reservation.md)
KakaoPlace _place(String name, String category) => KakaoPlace(
      id: name,
      name: name,
      categoryName: category,
      addressName: '서울 마포구 서교동 1',
      roadAddressName: '서울 마포구 와우산로 1',
      phone: '',
      placeUrl: '',
      x: 126.92,
      y: 37.55,
      distance: 0,
    );

void main() {
  group('글 하나 읽기', () {
    test("꼭 해야 한다는 말: '예약 필수', '예약제', '예약 오픈'", () {
      expect(ReservationHint.classify('예약은 홈페이지에서 사전 예약이 필수! 건물 입구부터'), ReserveMention.strong);
      expect(ReservationHint.classify('여기는 100% 예약제로 운영돼요'), ReserveMention.strong);
      expect(ReservationHint.classify('지점마다 예약 오픈 시간이 다릅니다'), ReserveMention.strong);
      expect(ReservationHint.classify('예약 없이는 못 들어가요'), ReserveMention.strong);
      expect(ReservationHint.classify('주말은 꼭 예약하고 가세요'), ReserveMention.strong);
    });

    test('뒤집는 말은 필수로 세지 않는다', () {
      expect(ReservationHint.classify('예약 필수는 아니지만 하고 가면 편해요'), isNot(ReserveMention.strong));
      expect(ReservationHint.classify('예약 필수 X 바로 입장'), isNot(ReserveMention.strong));
    });

    test('예약 없이 갔다·예약 불가·워크인은 예약 얘기로 세지 않는다', () {
      expect(ReservationHint.classify('예약 없이 방문했는데 바로 앉았어요'), ReserveMention.negated);
      expect(ReservationHint.classify('예약 불가라서 웨이팅 했어요'), ReserveMention.negated);
      expect(ReservationHint.classify('예약은 안 받고 워크인만 가능'), ReserveMention.negated);
      expect(ReservationHint.classify('예약 필요 없어요'), ReserveMention.negated);
    });

    test('예약하고 갔다·할 수 있다는 말', () {
      expect(ReservationHint.classify('원래 더 가까운 곳 예약했는데 만차라서'), ReserveMention.soft);
      expect(ReservationHint.classify('네이버 예약 가능해요'), ReserveMention.soft);
      expect(ReservationHint.classify('전화 또는 홈페이지에서 예약 후 방문해 주세요'), ReserveMention.soft);
    });

    test("안내 틀 문구('예약 필요 여부: X')와 예약 얘기가 없는 글", () {
      expect(ReservationHint.classify('주차 O / 예약 필요 여부: X / 웨이팅 없음'), ReserveMention.none);
      expect(ReservationHint.classify('예약 여부 확인 필수'), ReserveMention.none);
      expect(ReservationHint.classify('분위기 좋은 카페'), ReserveMention.none);
    });
  });

  group('판단 (실측 기준)', () {
    ReservationHint? judge(String name, String category, int named, int reserves, {int musts = 0, int negated = 0}) =>
        ReservationHint.judge(name: name, category: category, named: named, reserves: reserves, musts: musts, negated: negated);

    test('예약제 업종은 글이 없어도 예약 필수', () {
      expect(judge('후즈데어', '여가시설 > 방탈출카페', 41, 2)?.reason, ReserveReason.category);
      expect(judge('945공방', '가정,생활 > 미술,공예 > 도자기', 7, 2)?.level, ReserveLevel.must);
      expect(judge('오마카세 오사이초밥 강남역점', '음식점 > 일식 > 초밥,롤', 19, 3)?.reason, ReserveReason.category);
      expect(judge('홍대 웯우드스튜디오', '미술,공예 > 목공예', 3, 0)?.isMust, isTrue);
    });

    test('예약 얘기 3개 이상 + 이름 글의 1/12 이상이면 추천', () {
      expect(judge('스시려프리미엄', '음식점 > 일식 > 초밥,롤', 41, 8)?.level, ReserveLevel.recommend); // 8×12 ≥ 41
      expect(judge('르오뇽', '음식점 > 양식 > 프랑스음식', 35, 5)?.level, ReserveLevel.recommend);
      expect(judge('델리카트슨 한남', '음식점 > 술집 > 와인바', 34, 3)?.level, ReserveLevel.recommend);
    });

    test('평범한 곳은 표시하지 않는다', () {
      expect(judge('토라비', '음식점 > 카페 > 디저트카페', 42, 0), isNull);
      expect(judge('권식족발', '음식점 > 한식 > 족발,보쌈', 44, 1), isNull);
      expect(judge('히어로보드게임카페 홍대1호점', '여가시설 > 보드카페', 31, 2), isNull);
      expect(judge('어딘가', '음식점 > 한식', 60, 4), isNull); // 4×12 < 60
    });

    test("'예약 필수' 글이 2개, 또는 1개 + 예약 얘기 3개면 필수", () {
      expect(judge('알라프리마', '음식점 > 양식', 26, 2, musts: 2)?.reason, ReserveReason.mustPosts);
      expect(judge('알라프리마', '음식점 > 양식', 26, 3, musts: 1)?.reason, ReserveReason.mustPosts);
      expect(judge('알라프리마', '음식점 > 양식', 26, 1, musts: 1), isNull);
    });

    test('예약을 안 받는다는 글이 더 많으면 표시하지 않는다', () {
      expect(judge('노예약집', '음식점 > 한식', 20, 3, negated: 4), isNull);
      expect(judge('노예약집', '음식점 > 한식', 20, 3, negated: 1)?.level, ReserveLevel.recommend);
    });
  });

  group('확인한 정보 한 줄', () {
    test('표시 찾기·빼기·저장 이름', () {
      const verified = '평점 4.6(320) · 비싼 편 · 예약 필수 후기 · 최근 3개월 블로그 12개(협찬 제외)';
      final hint = ReservationHint.ofVerified(verified)!;
      expect(hint.level, ReserveLevel.must);
      expect(hint.chipText, '예약 필수');
      expect(ReservationHint.withoutLabels(verified), '평점 4.6(320) · 비싼 편 · 최근 3개월 블로그 12개(협찬 제외)');
      expect(ReservationHint.fromCode(hint.code)?.reason, ReserveReason.mustPosts);
      expect(ReservationHint.fromCode('weird'), isNull);
      expect(ReservationHint.fromCode(''), isNull);
      expect(ReservationHint.ofVerified('평점 4.1(20)'), isNull);
      expect(ReservationHint.ofVerified('${ReservationHint.postsLabel} · 웨이팅 후기 많음')?.chipText, '예약 추천');
    });
  });

  group('블로그 글 세기', () {
    final now = DateTime(2026, 12, 7);
    const t = BlogActivityService.titleEnd;

    test('최근 1년 이름이 들어간 글만, 필수·했다·안 받는다를 따로 센다', () {
      final counts = BlogActivityService.reserveMentions([
        ('스시려 오마카세 후기$t주말은 예약 필수예요', DateTime(2026, 11, 1)),
        ('스시려 디너$t캐치테이블 예약하고 갔어요', DateTime(2026, 10, 1)),
        ('스시려 점심$t예약 없이 갔는데 자리 있었어요', DateTime(2026, 9, 1)),
        ('강남 맛집 모음$t예약 필수인 곳들', DateTime(2026, 11, 2)), // 이름이 없다
        ('스시려 작년$t예약 필수', DateTime(2025, 6, 1)), // 1년 전
      ], core: '스시려', now: now);
      expect(counts, (reserves: 2, musts: 1, negated: 1));
    });

    test('블로그를 못 봤어도 예약제 업종은 안다', () {
      expect(BlogActivityService.reservationOf(_place('셜록홈즈 방탈출', '여가시설 > 방탈출카페'), null)?.isMust, isTrue);
      expect(BlogActivityService.reservationOf(_place('카페', '음식점 > 카페'), null), isNull);
    });
  });

  group('지도 링크', () {
    test('찾을 말은 이름 + 구', () {
      expect(MapLinks.searchQuery('스시려', '서울 강남구 테헤란로 1'), '스시려 강남구');
      expect(MapLinks.searchQuery('스시려 강남구점', '서울 강남구 테헤란로 1'), '스시려 강남구점');
      expect(MapLinks.searchQuery('스시려', ''), '스시려');
      expect(MapLinks.searchQuery('스시려', '테헤란로 1'), '스시려');
      expect(MapLinks.searchQuery('카페', '경기 성남시 분당구 정자동'), '카페 성남시');
    });

    test('네이버 지도 앱·웹, 카카오맵 주소', () {
      expect(MapLinks.naverApp('스시려 강남구').toString(),
          'nmap://search?query=%EC%8A%A4%EC%8B%9C%EB%A0%A4+%EA%B0%95%EB%82%A8%EA%B5%AC&appname=com.example.course_app');
      final web = MapLinks.naverWeb('스시려 강남구');
      expect(web.host, 'map.naver.com');
      expect(Uri.decodeComponent(web.path), '/p/search/스시려 강남구');
      expect(MapLinks.kakao(name: '스시려', placeUrl: 'http://place.map.kakao.com/123').toString(), 'http://place.map.kakao.com/123');
      expect(MapLinks.kakao(name: '스시려', lat: 37.5, lng: 127.0).toString(), 'https://map.kakao.com/link/map/%EC%8A%A4%EC%8B%9C%EB%A0%A4,37.5,127.0');
      expect(MapLinks.kakao(name: '스시려').toString(), 'https://map.kakao.com/link/search/%EC%8A%A4%EC%8B%9C%EB%A0%A4');
    });

    test('네이버 지도: 앱이 있으면 앱, 없으면 웹', () async {
      final opened = <Uri>[];
      Future<bool> appMissing(Uri uri, LaunchMode mode) async {
        opened.add(uri);
        return uri.scheme != 'nmap';
      }

      expect(await MapLinks.openNaver('스시려', launcher: appMissing), isTrue);
      expect(opened.map((u) => u.scheme), ['nmap', 'https']);

      opened.clear();
      Future<bool> appThere(Uri uri, LaunchMode mode) async {
        opened.add(uri);
        return true;
      }

      expect(await MapLinks.openNaver('스시려', launcher: appThere), isTrue);
      expect(opened.map((u) => u.scheme), ['nmap']);

      Future<bool> broken(Uri uri, LaunchMode mode) async => throw Exception('no browser');
      expect(await MapLinks.openNaver('스시려', launcher: broken), isFalse);
    });
  });

  group('화면', () {
    CourseStop stop(String verified) => CourseStop(
          category: '식사',
          timeRange: '18:00 ~ 19:30',
          name: '스시려프리미엄',
          info: '음식점 > 일식 > 초밥,롤 · 서울 강남구 테헤란로 1 · 0.3km',
          icon: Icons.restaurant,
          color: Colors.orange,
          verified: verified,
        );

    Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

    testWidgets('코스 카드: [예약 필수] 표시, 회색 확인한 정보 줄에서는 빠지고, 누르면 예약 안내', (tester) async {
      const verified = '비싼 편 · 예약 필수 후기 · 최근 3개월 블로그 12개(협찬 제외)';
      await tester.pumpWidget(wrap(CourseStopTile(index: 0, stop: stop(verified), verified: verified, onTap: () {})));
      expect(find.text('예약 필수'), findsOneWidget);
      expect(find.textContaining('예약 필수 후기'), findsNothing);
      expect(find.textContaining('최근 3개월 블로그 12개'), findsOneWidget);

      await tester.tap(find.byType(ReservationChip));
      await tester.pumpAndSettle();
      expect(find.text('예약하고 가세요'), findsOneWidget);
      expect(find.text('네이버 지도에서 예약하기'), findsOneWidget);
      expect(find.text('카카오맵에서 보기'), findsOneWidget);
      expect(find.text('전화로 예약하기'), findsNothing); // 전화번호를 모르면 없다
      expect(find.textContaining("'예약 필수'라는 말이 여러 번"), findsOneWidget);
    });

    testWidgets('혼자 코스 결과처럼 확인한 정보를 따로 안 넘겨도 장소에 붙은 것으로 보인다', (tester) async {
      await tester.pumpWidget(wrap(CourseStopTile(index: 0, stop: stop('예약 후기 많음'), onTap: () {})));
      expect(find.text('예약 추천'), findsOneWidget);
    });

    testWidgets('예약 얘기가 없으면 아무 표시도 없다', (tester) async {
      await tester.pumpWidget(wrap(CourseStopTile(index: 0, stop: stop('비싼 편'), verified: '비싼 편', onTap: () {})));
      expect(find.byType(ReservationChip), findsNothing);
    });

    testWidgets('예약 안내 창: 전화번호를 알면 [전화로 예약하기]', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: ReservationSheet(
            hint: ReservationHint(ReserveLevel.must, ReserveReason.category),
            name: '셜록홈즈 방탈출',
            phone: '02-123-4567',
          ),
        ),
      ));
      expect(find.text('전화로 예약하기'), findsOneWidget);
      expect(find.textContaining('방탈출·공방·원데이클래스·오마카세는 대부분 예약제'), findsOneWidget);
    });
  });
}
