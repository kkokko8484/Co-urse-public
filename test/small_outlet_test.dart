// 2026-12-10 사용자: 쇼핑 칸은 큰 곳만 남기고, 상설 할인매장처럼 크지 않은 곳은 아예 빼기
// (해운대 '백화점·쇼핑몰' 칸에 '인디안 상설해운대점'이 들어갔다)
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

KakaoPlace _p(String name, String category) => KakaoPlace(
      id: name,
      name: name,
      categoryName: category,
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 129.16,
      y: 35.16,
      distance: 0,
    );

void main() {
  group('한 브랜드 할인 매장은 빼고 큰 아울렛만', () {
    test('한 브랜드 상설 매장은 뺀다', () {
      final shops = [
        _p('인디안 상설해운대점', '가정,생활 > 상설할인매장 > 의류할인매장'),
        _p('크로커다일레이디 해운대점', '가정,생활 > 상설할인매장'),
        _p('올리비아로렌 아울렛 센텀점', '가정,생활 > 상설할인매장 > 의류할인매장'),
      ];
      for (final p in shops) {
        expect(CourseApiService.isSmallOutlet(p), isTrue, reason: p.name);
        expect(CourseApiService.fitsSlot(p, '활동'), isFalse, reason: p.name);
      }
    });

    test('여러 가게가 모인 큰 아울렛·백화점·쇼핑몰은 남긴다', () {
      final big = [
        _p('신세계사이먼 부산프리미엄아울렛', '가정,생활 > 상설할인매장 > 신세계아울렛'),
        _p('롯데프리미엄아울렛 동부산점', '가정,생활 > 상설할인매장 > 롯데아울렛'),
        _p('NC백화점 해운대점', '가정,생활 > 상설할인매장'),
        _p('뉴코아아울렛 평촌점', '가정,생활 > 상설할인매장 > 뉴코아아울렛'),
        _p('신세계센텀시티', '가정,생활 > 백화점 > 신세계백화점'),
        _p('스타필드 하남', '가정,생활 > 복합쇼핑몰 > 스타필드'),
      ];
      for (final p in big) {
        expect(CourseApiService.isSmallOutlet(p), isFalse, reason: p.name);
        expect(CourseApiService.fitsSlot(p, '활동'), isTrue, reason: p.name);
      }
    });

    test('상설할인매장이 아닌 활동(소품샵·방탈출)은 그대로', () {
      expect(CourseApiService.fitsSlot(_p('오브젝트 소품샵', '가정,생활 > 인테리어장식판매'), '활동'), isTrue);
      expect(CourseApiService.fitsSlot(_p('비밀의화원 방탈출', '가정,생활 > 여가시설 > 방탈출카페'), '활동'), isTrue);
    });
  });
}
