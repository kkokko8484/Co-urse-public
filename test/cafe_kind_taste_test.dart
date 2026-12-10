import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/screens/preference_screen.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/widgets/place_condition_picker.dart';
import 'package:course_app/widgets/primary_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08 카페 종류(상관없음·동네 카페·프랜차이즈)를 약속 정보 화면에서 취향 화면으로 옮겼다 (시안 3안).
/// 피드백 "약속 정보 화면에서 카페만 종류를 따로 묻는 게 어색하다". 자리 조건 카페 줄 제목 옆에서 작게 고르고,
/// 자리 조건(넓은 자리·디저트 맛집 등)과 같이 고를 수 있다. 내 취향에도 저장하고, 모임은 각자 고른 것을 합친다.
void main() {
  void phone(WidgetTester tester) {
    // 작은 휴대폰 화면 (넘치면 테스트가 실패한다)
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Finder option(String label) => find.byKey(ValueKey('cafeKind:$label'));

  bool isOn(WidgetTester tester, String label) =>
      tester.widget<Semantics>(find.ancestor(of: option(label), matching: find.byType(Semantics)).first).properties.selected ??
      false;

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  group('자리 조건 고르기: 카페 줄 옆 카페 종류', () {
    Future<List<String?>> pump(WidgetTester tester, List<String> slots, {String? kind, bool withToggle = true}) async {
      phone(tester);
      final picked = <String?>[];
      final conditions = <String>{};
      // 한 테스트에서 두 번 띄울 때 새 화면으로 바뀌게 (같은 MaterialApp이면 첫 화면이 남는다)
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => PlaceConditionPicker(
              slots: slots,
              selected: conditions,
              onChanged: () {},
              cafeKind: kind,
              onCafeKindChanged: withToggle ? (k) => setState(() => picked.add(kind = k)) : null,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return picked;
    }

    testWidgets('카페 줄 제목 옆에 셋이 나오고 기본은 상관없음, 누르면 그 값으로', (tester) async {
      final picked = await pump(tester, ['식사', '카페']);
      expect(find.text('카페'), findsOneWidget);
      expect(isOn(tester, '상관없음'), isTrue);
      expect(isOn(tester, '동네 카페'), isFalse);
      expect(isOn(tester, '프랜차이즈'), isFalse);

      await tap(tester, option('프랜차이즈'));
      expect(picked.last, '프랜차이즈');
      expect(isOn(tester, '프랜차이즈'), isTrue);
      expect(isOn(tester, '상관없음'), isFalse);

      await tap(tester, option('동네 카페'));
      expect(picked.last, '동네');
      await tap(tester, option('상관없음'));
      expect(picked.last, isNull);
      expect(isOn(tester, '상관없음'), isTrue);
    });

    testWidgets('카페 칸이 없거나 고르는 곳을 안 주면 보이지 않는다', (tester) async {
      await pump(tester, ['식사', '술집']);
      expect(option('프랜차이즈'), findsNothing);

      await pump(tester, ['카페'], withToggle: false);
      expect(find.text('카페'), findsOneWidget);
      expect(option('프랜차이즈'), findsNothing);
    });
  });

  group('취향 화면', () {
    Future<CourseFlowData> pump(WidgetTester tester, {String? kind, bool editingProfile = false}) async {
      phone(tester);
      final data = CourseFlowData(mode: FlowMode.solo)
        ..courseSlots.add('카페')
        ..cafeKind = kind;
      await tester.pumpWidget(MaterialApp(
        home: PreferenceScreen(data: data, stepIndex: 5, stepTotal: 6, editingProfile: editingProfile),
      ));
      await tester.pumpAndSettle();
      return data;
    }

    testWidgets('카페 종류와 넓은 자리를 같이 고르면 둘 다 이번 코스에 들어간다', (tester) async {
      final data = await pump(tester);
      expect(isOn(tester, '상관없음'), isTrue);

      await tap(tester, option('프랜차이즈'));
      await tap(tester, find.text('넓은 공간감').last);
      // 카페 종류를 골라도 자리 조건은 그대로 하나 고를 수 있다
      expect(isOn(tester, '프랜차이즈'), isTrue);
      expect(find.textContaining('넓고 자리가 많다는 후기가 있는 곳', findRichText: true), findsOneWidget);

      // 늘 묻는 질문 (우선순위·예산)
      await tap(tester, find.text('맛집').last);
      await tap(tester, find.text('1~2만원').last);
      final next = find.widgetWithText(PrimaryButton, '다음');
      await tap(tester, next);
      expect(data.cafeKind, '프랜차이즈');
      expect(data.conditions, ['카페:넓은 자리']);
    });

    testWidgets('저장해 둔 카페 종류가 골라져 있고, 내 취향 편집에도 나온다', (tester) async {
      await pump(tester, kind: '동네', editingProfile: true);
      expect(isOn(tester, '동네 카페'), isTrue);
      expect(isOn(tester, '상관없음'), isFalse);
    });
  });

  group('내 취향 저장', () {
    test('저장·불러오기·요약에 카페 종류가 들어간다 (모르는 값과 예전 취향은 상관없음)', () {
      const prefs = UserPreferences(conditions: ['카페:디저트 맛집'], cafeKind: '동네');
      expect(prefs.toMap()['cafeKind'], '동네');
      expect(UserPreferences.fromMap(prefs.toMap()).cafeKind, '동네');
      expect(UserPreferences.fromMap({'cafeKind': '커피'}).cafeKind, isNull);
      expect(UserPreferences.fromMap({'conditions': <String>[]}).cafeKind, isNull);
      expect(prefs.summaryLines.single, contains('동네 카페'));
      expect(const UserPreferences().summaryLines, isEmpty);
    });

    test('저장된 취향을 이번 흐름에 채우고, 흐름에서 다시 취향으로 옮긴다', () {
      final data = CourseFlowData(mode: FlowMode.solo)
        ..applyPreferences(const UserPreferences(cafeKind: '프랜차이즈'));
      expect(data.cafeKind, '프랜차이즈');
      expect(data.toPreferences().cafeKind, '프랜차이즈');
      data.applyPreferences(const UserPreferences());
      expect(data.cafeKind, isNull);
    });
  });

  group('모임: 각자 고른 카페 종류 합치기', () {
    GroupSession session({String? honoree}) => GroupSession(
          id: 's1',
          hostId: 'host',
          title: '모임',
          status: GroupStatus.collecting,
          situation: null,
          date: DateTime(2026, 12, 18),
          startTime: const TimeOfDay(hour: 18, minute: 0),
          durationHours: 4,
          meetingLocation: null,
          courseSlots: const ['식사', '카페'],
          cafeKind: null,
          deadline: null,
          inviteCode: 'ABC123',
          honoreeId: honoree,
        );
    GroupSurveyAnswer answer(String userId, String? kind) =>
        GroupSurveyAnswer(userId: userId, preferences: UserPreferences(cafeKind: kind), note: '');

    test('많이 고른 쪽, 상관없음은 세지 않는다', () {
      expect(
        GroupRecommendService.cafeKindFor(session(), [
          answer('host', null),
          answer('a', '프랜차이즈'),
          answer('b', null),
        ]),
        '프랜차이즈',
        reason: '상관없다는 두 사람은 어느 쪽이든 괜찮다',
      );
      expect(
        GroupRecommendService.cafeKindFor(session(), [
          answer('a', '프랜차이즈'),
          answer('b', '동네'),
          answer('c', '동네'),
        ]),
        '동네',
      );
      expect(GroupRecommendService.cafeKindFor(session(), [answer('host', null), answer('a', null)]), isNull);
      expect(GroupRecommendService.cafeKindFor(session(), const []), isNull);
    });

    test('주인공은 2배, 같으면 주인공 → 방장 → 응답 순', () {
      // 주인공 프랜차이즈(2) : 동네 한 명(1)
      expect(
        GroupRecommendService.cafeKindFor(session(honoree: 'a'), [answer('b', '동네'), answer('a', '프랜차이즈')]),
        '프랜차이즈',
      );
      // 주인공 프랜차이즈(2) : 동네 두 명(2) → 같으면 주인공 쪽
      expect(
        GroupRecommendService.cafeKindFor(
            session(honoree: 'a'), [answer('b', '동네'), answer('host', '동네'), answer('a', '프랜차이즈')]),
        '프랜차이즈',
      );
      // 주인공 프랜차이즈(2) : 동네 세 명(3)
      expect(
        GroupRecommendService.cafeKindFor(session(honoree: 'a'),
            [answer('b', '동네'), answer('c', '동네'), answer('host', '동네'), answer('a', '프랜차이즈')]),
        '동네',
      );
      // 주인공이 없고 1 : 1이면 방장 쪽 (응답 순서와 상관없이)
      expect(
        GroupRecommendService.cafeKindFor(session(), [answer('a', '프랜차이즈'), answer('host', '동네')]),
        '동네',
      );
    });
  });
}
