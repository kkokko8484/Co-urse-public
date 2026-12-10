import 'package:course_app/models/models.dart';
import 'package:course_app/screens/place_detail_screen.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 탐색 탭에서 누른 카카오 가게
const _kakao = KakaoPlace(
  id: '123',
  name: '루멕',
  categoryName: '음식점 > 카페 > 커피전문점',
  addressName: '서울 중구 만리동2가 1',
  roadAddressName: '서울 중구 만리재로35길 44',
  phone: '02-318-1292',
  placeUrl: 'https://place.map.kakao.com/123',
  x: 126.965,
  y: 37.556,
  distance: 115,
  categoryGroupCode: 'CE7',
);

CourseStop _stop({String timeRange = '', String reason = ''}) => CourseStop(
      category: '카페',
      timeRange: timeRange,
      name: '루멕',
      info: '음식점 > 카페 > 커피전문점 · 서울 중구 만리재로35길 44',
      icon: Icons.local_cafe_rounded,
      color: const Color(0xFFC98B4A),
      x: 126.965,
      y: 37.556,
      placeUrl: 'https://place.map.kakao.com/123',
      reason: reason,
    );

void main() {
  testWidgets('탐색 탭에서 열면 번호·칸 줄 없이 이름·업종·주소, 아래에 고정 버튼', (tester) async {
    var started = 0;
    await tester.pumpWidget(MaterialApp(
      home: PlaceDetailScreen(
        stop: _stop(),
        kakaoPlace: _kakao,
        bottomBar: TextButton(onPressed: () => started++, child: const Text('여기서 코스 만들기')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('루멕'), findsOneWidget);
    expect(find.text('커피전문점'), findsOneWidget);
    expect(find.text('서울 중구 만리재로35길 44'), findsOneWidget);
    // 코스 순서 번호와 칸 이름은 코스 안에서만
    expect(find.text('1'), findsNothing);
    expect(find.text('카페'), findsNothing);
    // 전화번호는 탐색에서 받은 카카오 가게 것을 바로 쓴다
    expect(find.text('전화'), findsOneWidget);

    await tester.tap(find.text('여기서 코스 만들기'));
    expect(started, 1);
  });

  testWidgets('코스 속 장소로 열면 번호·칸·시간 줄과 추천 이유를 그대로 보여 준다', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: PlaceDetailScreen(
        index: 0,
        stop: _stop(timeRange: '18:00 ~ 19:00', reason: '식사 후 가볍게 들르기 좋은 카페'),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('1'), findsOneWidget);
    expect(find.text('카페'), findsOneWidget);
    expect(find.text('18:00 ~ 19:00'), findsOneWidget);
    expect(find.text('식사 후 가볍게 들르기 좋은 카페'), findsOneWidget);
  });
}
