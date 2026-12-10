import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/gemini_service.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/member_alias.dart';
import 'package:flutter_test/flutter_test.dart';

/// 모임 AI 요청에 참여자 이름이 가지 않는지 (2026-12-09 개인정보: 무료 Gemini에 건강 정보가 이름과 같이 가지 않게).
/// 고르는 데 쓰는 정보(취향·못 먹는 것·알레르기 표시·메모·주인공)는 그대로 가야 한다 (코스가 달라지지 않게).
void main() {
  const nicknames = {'u1': '준호', 'u2': '서연', 'u3': '하늘'};
  const answers = [
    GroupSurveyAnswer(
      userId: 'u1',
      preferences: UserPreferences(
        foodTypes: ['양식'],
        dietaryRestrictions: ['갑각류'],
        dietaryStrict: true,
        dietaryNote: '새우, 서연이랑 같은 땅콩',
      ),
      note: '서연이 생일이라 케이크 먹고 싶어요',
    ),
    GroupSurveyAnswer(userId: 'u2', preferences: UserPreferences(activities: ['방탈출'], budget: '2~3만원'), note: ''),
    GroupSurveyAnswer(userId: 'u3', preferences: UserPreferences(), note: '하늘공원 가고 싶어요'),
  ];
  final alias = MemberAlias([for (final a in answers) a.userId], nicknames);
  List<String> foodsOf(GroupSurveyAnswer a) => a.preferences.foodTypes;

  tearDown(() => GeminiService.debugAnswer = null);

  test('참여자 줄: 이름 대신 번호, 취향·못 먹는 것·알레르기·메모·주인공은 그대로', () {
    final first = GroupRecommendService.memberLine(answers[0], foodsOf, alias, 'u2');
    expect(first, startsWith('- m1: '));
    expect(first, contains('못 먹는 것 갑각류 (조금도 안 됨·알레르기)'));
    expect(first, contains('그 밖에 못 먹는 것 새우, m2이랑 같은 땅콩'));
    expect(first, contains('메모 "m2이 생일이라 케이크 먹고 싶어요"'));
    for (final name in nicknames.values) {
      expect(first, isNot(contains(name)));
    }

    final honoree = GroupRecommendService.memberLine(answers[1], foodsOf, alias, 'u2');
    expect(honoree, startsWith('- [주인공] m2: '));
    expect(honoree, contains('활동 방탈출'));
    expect(honoree, contains('예산 2~3만원'));

    // 메모 속 '하늘공원'은 장소 이름이라 그대로 (사람 이름 '하늘'과 겹쳐도)
    expect(GroupRecommendService.memberLine(answers[2], foodsOf, alias, 'u2'), '- m3: 메모 "하늘공원 가고 싶어요"');
  });

  test('후보 설명: AI에게 이름 없이 보내고, 답의 번호는 이름으로 되돌린다', () async {
    final sent = <String>[];
    GeminiService.debugAnswer = (prompt) async {
      sent.add(prompt);
      return {
        'candidates': [
          {
            'id': 'A',
            'title': 'm2 생일 코스',
            'summary': 'm1과 m3 모두 즐기는 코스',
            'reasons': [
              {'member': 'm1', 'reason': '양식을 골라서 파스타집을 넣었어요'},
              {'member': 'm2', 'reason': 'm2가 원한 방탈출이 있어요'},
              {'member': 'm7', 'reason': '없는 사람'},
            ],
          },
        ],
      };
    };

    final texts = await GroupAiService().explainCandidates(
      candidates: {
        'A': '[기준: 모두의 취향] 식사 파스타집 → 활동 방탈출 / 도보 10분 / 사람별 표시 '
            '${alias.label('u1')} 0.8(잘 맞아요), ${alias.label('u2')} 0.9(잘 맞아요), ${alias.label('u3')} 0.5(괜찮아요)',
      },
      members: {for (final a in answers) a.userId: '메모 "${alias.mask(a.note)}"'},
      alias: alias,
    );

    expect(sent, hasLength(1));
    expect(sent.single, contains('m1: 메모 "m2이 생일이라 케이크 먹고 싶어요"'));
    expect(sent.single, isNot(contains('준호')));
    expect(sent.single, isNot(contains('서연')));
    expect(sent.single.replaceAll('하늘공원', ''), isNot(contains('하늘')));

    final a = texts['A']!;
    expect(a.title, '서연 생일 코스');
    expect(a.summary, '준호와 하늘 모두 즐기는 코스');
    expect(a.reasons, {'u1': '양식을 골라서 파스타집을 넣었어요', 'u2': '서연이 원한 방탈출이 있어요'});
  });

  test('메모 읽기: 메모 속 이름은 친구로 바꿔 보내고, 읽은 조건은 쓴 사람에게', () async {
    final sent = <String>[];
    GeminiService.debugAnswer = (prompt) async {
      sent.add(prompt);
      return {
        'members': [
          {'id': 'm1', 'avoid': <String>[], 'dietary': <String>[], 'likeFoods': ['케이크'], 'dislikeFoods': <String>[]},
        ],
      };
    };

    final hints = await GroupAiService().readMemos(
      {for (final a in answers) a.userId: alias.mask(GroupRecommendService.memoText(a), replacement: '친구')},
      avoidOptions: const ['시끄러운 곳'],
      dietaryOptions: const ['갑각류'],
      foodOptions: const ['양식'],
    );

    expect(sent.single, contains('m1: "친구이 생일이라 케이크 먹고 싶어요 / 못 먹는 음식: 새우, 친구이랑 같은 땅콩"'));
    expect(sent.single, isNot(contains('서연')));
    expect(sent.single, contains('하늘공원 가고 싶어요'));
    expect(hints['u1']?.likeFoods, ['케이크']);
  });
}
