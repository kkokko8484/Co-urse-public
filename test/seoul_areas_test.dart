import 'package:course_app/data/seoul_areas.dart';
import 'package:flutter_test/flutter_test.dart';

bool _isHangul(String text) {
  if (text.isEmpty) return false;
  final code = text.codeUnitAt(0);
  return code >= 0xAC00 && code <= 0xD7A3;
}

void main() {
  group('탐색 동네 목록 (서울 주요 장소 70곳)', () {
    test('70곳이고 이름·코드가 겹치지 않는다', () {
      expect(seoulAreas, hasLength(70));
      expect(seoulAreas.map((area) => area.name).toSet(), hasLength(70));
      expect(seoulAreas.map((area) => area.code).toSet(), hasLength(70));
    });

    test('권역마다 동네가 있고, 동네의 구가 그 권역에 든다', () {
      for (final region in SeoulRegion.values) {
        final areas = seoulAreasIn(region);
        expect(areas, isNotEmpty, reason: region.label);
        final districts = region.districts.split('·');
        for (final area in areas) {
          expect(districts.any(area.gu.startsWith), isTrue, reason: '${area.name}(${area.gu}) → ${region.label}');
        }
      }
    });

    test('가운데 점이 서울 안에 있다', () {
      for (final area in seoulAreas) {
        expect(area.lat, inInclusiveRange(37.41, 37.72), reason: area.name);
        expect(area.lng, inInclusiveRange(126.76, 127.19), reason: area.name);
      }
    });

    test('권역 안에서는 가나다 순이고, 영문 이름은 맨 뒤', () {
      for (final region in SeoulRegion.values) {
        final names = seoulAreasIn(region).map((area) => area.name).toList();
        final hangul = names.where(_isHangul).toList();
        expect(hangul, [...hangul]..sort(), reason: region.label);
        expect(names.take(hangul.length), hangul, reason: region.label);
      }
    });

    test('대표 동네는 모두 목록에 있다', () {
      for (final name in featuredAreaNames) {
        expect(seoulAreaNamed(name), isNotNull, reason: name);
      }
    });

    test('검색어는 짧은 이름·원래 이름·합친 이름에 맞고, 띄어쓰기·대소문자는 무시한다', () {
      expect(seoulAreaNamed('성수')!.matches('성수카페'), isTrue);
      expect(seoulAreaNamed('이태원')!.matches('이태원역'), isTrue);
      expect(seoulAreaNamed('홍대')!.matches('홍대 입구'), isTrue);
      expect(seoulAreaNamed('DMC')!.matches('dmc'), isTrue);
      expect(seoulAreaNamed('성수')!.matches('  '), isFalse);
      expect(seoulAreaNamed('성수')!.matches('망원'), isFalse);
    });

    test('기준 위치로 바꾸면 이름은 짧은 이름, x는 경도·y는 위도', () {
      final seongsu = seoulAreaNamed('성수')!;
      final location = seongsu.toLocation();
      expect(location.displayName, '성수');
      expect(location.address, '서울 성동구');
      expect(location.x, seongsu.lng);
      expect(location.y, seongsu.lat);
    });
  });

  group('서울 밖 주요 동네 (2026-12-09 전국)', () {
    test('지역마다 동네가 있고, 이름·코드가 서울 목록과도 겹치지 않는다', () {
      for (final province in Province.values.where((p) => p != Province.seoul)) {
        expect(areasByCity(province), isNotEmpty, reason: province.label);
      }
      expect(allAreas.map((a) => a.name).toSet(), hasLength(allAreas.length));
      expect(allAreas.map((a) => a.code).toSet(), hasLength(allAreas.length));
    });

    test('가운데 점이 한국 안이고 서울 밖 시도이며, 시군구를 안다 (세종 빼고)', () {
      for (final area in otherAreas) {
        expect(area.lat, inInclusiveRange(33.0, 38.7), reason: area.name);
        expect(area.lng, inInclusiveRange(124.5, 131.0), reason: area.name);
        expect(area.sido, isNot('서울'), reason: area.name);
        if (area.city != '세종') expect(area.gu, isNotEmpty, reason: area.name);
      }
    });

    test('주소 앞부분은 시도 + 시군구', () {
      expect(seoulAreaNamed('서면')!.toLocation().address, '부산 부산진구');
      expect(seoulAreaNamed('행궁동')!.toLocation().address, '경기 수원시 팔달구');
      expect(seoulAreaNamed('충장로')!.toLocation().address, '광주 동구');
      expect(seoulAreaNamed('세종 나성동')!.toLocation().address, '세종');
      expect(seoulAreaNamed('성수')!.toLocation().address, '서울 성동구');
    });

    test('가까운 지역·동네: 해운대 근처는 부산·경남, 위치가 없거나 먼 바다면 서울', () {
      expect(provinceNear(35.16, 129.16), Province.busanGyeongnam);
      expect(provinceNear(37.54, 127.05), Province.seoul);
      expect(provinceNear(null, null), Province.seoul);
      expect(provinceNear(30.0, 125.0), Province.seoul);
      expect(nearestAreas(35.16, 129.16, 2).map((a) => a.name), contains('해운대'));
    });
  });
}
