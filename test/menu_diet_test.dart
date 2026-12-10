import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_hours_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => KakaoHoursService.fake = null);

  test('대표 메뉴 앞 3개에 매운 메뉴가 있으면 못 먹는 음식으로 본다', () async {
    KakaoHoursService.fake = (ids) async => {
          '901': const KakaoPlaceHours(menu: [('풍남골뱅이', 29000), ('계란말이', 6000)]),
          '902': const KakaoPlaceHours(menu: [('숯불돼지갈비', 16000), ('숯불 닭갈비', 14000)]),
          '903': const KakaoPlaceHours(menu: [('명품LA소갈비', 22000), ('와규모듬', 119000), ('수제돼지갈비', 21000), ('매콤돼지갈비', 22000)]),
        };
    await KakaoHoursService.fetch(['901', '902', '903']);
    expect(CourseApiService.menuDietConflict('901', ['매운 음식']), '매운 음식');
    expect(CourseApiService.menuDietConflict('902', ['매운 음식']), '매운 음식');
    // 넷째 메뉴부터는 보지 않는다 (대표 메뉴가 아니다)
    expect(CourseApiService.menuDietConflict('903', ['매운 음식']), isNull);
    expect(CourseApiService.menuDietConflict('901', const []), isNull);
    expect(CourseApiService.menuDietConflict('999', ['매운 음식']), isNull);
  });
}
