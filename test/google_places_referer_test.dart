import 'package:course_app/services/google_places_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 구글 키를 우리 웹 주소에서 온 요청만 받게 막은 뒤(2026-12-09 보안 점검 1번),
// 휴대폰 앱·PC 시험 도구는 출처 주소를 직접 붙여야 장소 검색·사진이 된다.
void main() {
  test('웹이 아니면 키 헤더에 출처 주소가 붙는다', () {
    final headers = GooglePlacesService.keyHeaders();
    expect(headers.containsKey('X-Goog-Api-Key'), isTrue);
    expect(headers['Referer'], GooglePlacesService.appReferer);
    expect(GooglePlacesService.appReferer, 'https://course-80961.web.app/');
  });

  test('구글 사진 주소에만 출처 헤더를 붙인다', () {
    final url = GooglePlacesService().photoUrl('places/abc/photos/xyz');
    expect(GooglePlacesService.imageHeaders(url), {'Referer': GooglePlacesService.appReferer});
    expect(GooglePlacesService.imageHeaders('https://k.kakaocdn.net/profile.jpg'), isNull);
    expect(GooglePlacesService.imageHeaders(null), isNull);
  });
}
