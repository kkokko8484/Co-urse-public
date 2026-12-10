// 모임 대기실 '주인공' 칸 (2026-12-08 주인공 지정 시안 D안, lib/widgets/honoree_prompt.dart)
// 친구가 들어오면 방장에게 화면 안에서 한 번 묻고, 답하면 한 줄로 접는다 (모든 모임).
import 'package:course_app/widgets/honoree_prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('언제 어떤 모양으로 보이나 (modeFor)', () {
    HonoreePromptMode mode({
      bool isHost = true,
      bool collecting = true,
      bool hasHonoree = false,
      int memberCount = 2,
      bool? answered = false,
    }) =>
        HonoreePrompt.modeFor(
          isHost: isHost,
          collecting: collecting,
          hasHonoree: hasHonoree,
          memberCount: memberCount,
          answered: answered,
        );

    test('친구가 한 명이라도 들어오면 방장에게 묻는다', () {
      expect(mode(), HonoreePromptMode.ask);
      expect(mode(memberCount: 5), HonoreePromptMode.ask);
    });

    test('친구가 들어오기 전에는 숨긴다', () {
      expect(mode(memberCount: 1), HonoreePromptMode.hidden);
    });

    test('[없어요]나 고르기로 답했으면 한 줄로 접는다', () {
      expect(mode(answered: true), HonoreePromptMode.collapsed);
    });

    test('답했는지 불러오는 중에는 숨긴다 (묻는 띠가 깜빡이지 않게)', () {
      expect(mode(answered: null), HonoreePromptMode.hidden);
    });

    test('방장이 아니면 주인공이 없을 때 아무것도 안 보인다', () {
      expect(mode(isHost: false), HonoreePromptMode.hidden);
      expect(mode(isHost: false, answered: true), HonoreePromptMode.hidden);
    });

    test('주인공이 있으면 방장·친구 모두에게 한 줄로 보인다', () {
      expect(mode(hasHonoree: true), HonoreePromptMode.collapsed);
      expect(mode(hasHonoree: true, isHost: false), HonoreePromptMode.collapsed);
      expect(mode(hasHonoree: true, answered: null), HonoreePromptMode.collapsed);
    });

    test('응답을 모으는 동안만 보인다 (후보를 만든 뒤에는 바꿀 수 없다)', () {
      expect(mode(collecting: false), HonoreePromptMode.hidden);
      expect(mode(collecting: false, hasHonoree: true), HonoreePromptMode.hidden);
    });
  });

  group('화면', () {
    Future<void> pump(WidgetTester tester, HonoreePrompt prompt) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(padding: const EdgeInsets.all(20), child: prompt),
            ),
          ),
        );

    /// 그려진 글자 전부 (Text.rich 포함)
    List<String> allTexts(WidgetTester tester) => [
          for (final t in tester.widgetList<Text>(find.byType(Text))) t.data ?? t.textSpan?.toPlainText() ?? '',
        ];

    testWidgets('묻는 띠: 제목·설명과 두 버튼, 누르면 알린다', (tester) async {
      var picked = 0;
      var none = 0;
      await pump(
        tester,
        HonoreePrompt(
          mode: HonoreePromptMode.ask,
          canEdit: true,
          onPick: () => picked++,
          onNone: () => none++,
        ),
      );

      expect(find.text(HonoreePrompt.askTitle), findsOneWidget);
      expect(find.text(HonoreePrompt.askBody), findsOneWidget);

      await tester.tap(find.text(HonoreePrompt.pickLabel));
      await tester.tap(find.text(HonoreePrompt.noneLabel));
      expect(picked, 1);
      expect(none, 1);
    });

    testWidgets('접힌 줄 (주인공 없음): 방장은 정하기를 눌러 고른다', (tester) async {
      var picked = 0;
      await pump(
        tester,
        HonoreePrompt(mode: HonoreePromptMode.collapsed, canEdit: true, onPick: () => picked++),
      );

      expect(find.text(HonoreePrompt.noHonoreeText), findsOneWidget);
      expect(find.text('정하기'), findsOneWidget);
      expect(find.text(HonoreePrompt.askTitle), findsNothing);

      await tester.tap(find.text(HonoreePrompt.noHonoreeText));
      expect(picked, 1);
    });

    testWidgets('접힌 줄 (주인공 있음): 이름과 취향 2배, 바꾸기', (tester) async {
      var picked = 0;
      await pump(
        tester,
        HonoreePrompt(
          mode: HonoreePromptMode.collapsed,
          honoreeName: '지수',
          canEdit: true,
          onPick: () => picked++,
        ),
      );

      expect(find.text('주인공 지수 · 취향 2배'), findsOneWidget);
      expect(find.text('바꾸기'), findsOneWidget);

      await tester.tap(find.text('바꾸기'));
      expect(picked, 1);
    });

    testWidgets('방장이 아니면 누가 주인공인지만 보이고 누를 수 없다', (tester) async {
      var picked = 0;
      await pump(
        tester,
        HonoreePrompt(mode: HonoreePromptMode.collapsed, honoreeName: '지수', onPick: () => picked++),
      );

      expect(find.text('주인공 지수 · 취향 2배'), findsOneWidget);
      expect(find.text('바꾸기'), findsNothing);
      expect(find.text('정하기'), findsNothing);

      await tester.tap(find.text('주인공 지수 · 취향 2배'));
      expect(picked, 0);
    });

    testWidgets('숨김이면 아무것도 그리지 않는다', (tester) async {
      await pump(tester, const HonoreePrompt(mode: HonoreePromptMode.hidden));
      expect(find.byType(Text), findsNothing);
      expect(find.byType(InkWell), findsNothing);
    });

    testWidgets('이모지를 쓰지 않는다 (글자 배지·Material 아이콘만)', (tester) async {
      final prompts = [
        HonoreePrompt(mode: HonoreePromptMode.ask, canEdit: true, onPick: () {}, onNone: () {}),
        HonoreePrompt(mode: HonoreePromptMode.collapsed, canEdit: true, onPick: () {}),
        HonoreePrompt(mode: HonoreePromptMode.collapsed, honoreeName: '지수', canEdit: true, onPick: () {}),
      ];
      for (final prompt in prompts) {
        await pump(tester, prompt);
        for (final text in allTexts(tester)) {
          expect(text.runes.any((r) => r >= 0x1F000), isFalse, reason: text);
        }
      }
    });
  });
}
