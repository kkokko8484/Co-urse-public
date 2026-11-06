import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import 'gemini_service.dart';
import 'kakao_local_service.dart';

/// AI가 정한 코스 기획: 칸 순서, 칸마다 카카오 검색어, 콘셉트
class AiCoursePlan {
  final List<String> slots;
  final Map<String, List<String>> queries;
  final String concept;

  const AiCoursePlan({
    required this.slots,
    required this.queries,
    required this.concept,
  });
}

/// AI에게 보여 줄 후보 한 곳 (id는 이번 요청에서만 쓰는 짧은 번호)
class AiCandidate {
  final String id;
  final KakaoPlace place;

  /// 만날 장소에서 직선거리 (m)
  final int meters;

  /// Google Places 요약 (예: "평점 4.5(120) · 보통 가격"). 없으면 빈 문자열
  final String info;

  /// 기준점에서의 도보 시간(분)과 기준점 이름 (예: "만나는 곳에서", "1번 장소에서")
  final int walkMinutes;
  final String from;

  const AiCandidate({
    required this.id,
    required this.place,
    required this.meters,
    this.info = '',
    this.walkMinutes = 0,
    this.from = '만나는 곳에서',
  });
}

/// AI가 고른 결과: 코스 제목, 한 줄 소개, 칸마다 (후보 id, 추천 이유)
class AiCoursePick {
  final String title;
  final String summary;
  final Map<String, (String, String)> picks;

  const AiCoursePick({
    required this.title,
    required this.summary,
    required this.picks,
  });
}

/// 혼자 추천에서 Gemini가 맡는 일 (docs/specs/ai_course.md 2번)
/// ① 기획: 설문 답을 조합해 칸 순서와 검색어를 정한다.
/// ③ 선택: 코드가 거른 실제 후보 중에서 칸마다 한 곳을 고르고 이유를 쓴다.
/// 실패하면 null을 돌려주고, 부르는 쪽(코드)이 지금 방식으로 대신한다.
class AiCourseService {
  static const List<String> _slots = ['식사', '카페', '활동'];

  static const String _system =
      '너는 한국에서 약속 코스를 짜 주는 도우미다. '
      '사용자는 뭘 할지 정하지 못한 사람이고, 설문 답만 준다. '
      '답들을 따로 보지 말고 조합해서 상황을 읽어라 (예: 기념일 + 조용함 + 한식 → 분위기 있는 한식 다이닝). '
      '가게 이름을 지어내지 말고, 주어진 정보와 후보 안에서만 답한다. 한국어로 답한다.';

  /// 설문 답을 AI가 읽을 문장으로 정리한다. (사용자에게는 보이지 않는다)
  String _profile(CourseFlowData data) {
    final date = data.date;
    final start = data.startTime;
    final lines = <String>[
      if (date != null) '날짜: ${date.month}월 ${date.day}일 (${const ['월', '화', '수', '목', '금', '토', '일'][date.weekday - 1]})',
      '시작: ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}, ${data.durationHours}시간',
      if (data.meetingLocation != null) '만날 곳: ${data.meetingLocation!.displayName}',
      if (data.withWhom.isNotEmpty) '누구와: ${data.withWhom.join(', ')}',
      if (data.situation != null) '상황: ${data.situation}',
      if (data.foodTypes.isNotEmpty) '먹고 싶은 음식: ${data.foodTypes.join(', ')}',
      if (data.moods.isNotEmpty) '원하는 분위기: ${data.moods.join(', ')}',
      if (data.activities.isNotEmpty) '하고 싶은 활동: ${data.activities.join(', ')}',
      if (data.priorities.isNotEmpty) '중요한 것: ${data.priorities.join(', ')}',
      if (data.budget != null) '예산: ${data.budget}',
      if (data.avoidFactors.isNotEmpty) '피하고 싶은 것: ${data.avoidFactors.join(', ')}',
      if (data.dietaryRestrictions.isNotEmpty) '못 먹는 음식: ${data.dietaryRestrictions.join(', ')}',
      if (data.dietaryNote.trim().isNotEmpty) '음식 메모: ${data.dietaryNote.trim()}',
    ];
    return lines.join('\n');
  }

  /// ① 기획. [maxStops]는 함께 보낼 시간으로 정한 최대 장소 수.
  Future<AiCoursePlan?> plan(CourseFlowData data, {required int maxStops}) async {
    final schema = Schema.object(properties: {
      'slots': Schema.array(
        items: Schema.enumString(enumValues: _slots),
        description: '코스 순서. 식사·카페·활동 중에서 같은 칸 없이 정확히 $maxStops개',
      ),
      'queries': Schema.object(
        properties: {
          for (final slot in _slots)
            slot: Schema.array(
              items: Schema.string(),
              description: '$slot 칸의 카카오 장소 검색어 2~3개',
            ),
        },
        optionalProperties: _slots,
      ),
      'concept': Schema.string(description: '코스 콘셉트 한 줄'),
    });

    final prompt = '''
아래 사람에게 맞는 약속 코스를 기획해 줘.

${_profile(data)}

규칙:
${data.courseSlots.isNotEmpty ? '- 칸은 사용자가 고른 대로 정확히 이 순서: ${data.courseSlots.join(' → ')}. 바꾸거나 더하지 마.' : '- 칸은 식사, 카페, 활동 중에서 고르고 같은 칸은 한 번만. 꼭 $maxStops곳을 채워.'}
- 점심(11~14시)이나 저녁(17:30~20:30) 시간이 걸치면 식사를 넣고, 그 시간대에 오게 순서를 정해.
- 검색어는 카카오맵에서 가게를 찾을 짧은 말 (2~10자). 동네 이름이나 가게 이름은 넣지 마.
  예: "한정식", "루프탑 카페", "방탈출", "LP바"
- 피하고 싶은 것과 못 먹는 음식은 검색어에 넣지 마.
- 먹고 싶은 음식이 여러 개면 식사 검색어에 음식마다 하나씩 넣어 (예: 한식, 일식 → "한식", "스시").
- 키즈카페는 아이와 함께일 때 카페 칸에만 넣을 수 있어. 활동 칸에는 넣지 마.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      final slots = <String>[];
      for (final slot in (json['slots'] as List<dynamic>? ?? [])) {
        final name = slot.toString();
        if (_slots.contains(name) && !slots.contains(name)) slots.add(name);
      }
      if (slots.isEmpty) return null;
      // AI가 칸을 덜 채우면 빠진 칸을 뒤에 붙인다. (처음 제안은 항상 [maxStops]곳, 식사 위치는 코드가 다시 맞춘다)
      for (final slot in _slots) {
        if (slots.length >= maxStops) break;
        if (!slots.contains(slot)) slots.add(slot);
      }
      // 사용자가 고른 코스 구성이 있으면 AI 답과 상관없이 그 순서 (검색어도 그 칸들로 받는다)
      if (data.courseSlots.isNotEmpty) {
        slots
          ..clear()
          ..addAll(data.courseSlots);
      }

      final rawQueries = json['queries'] as Map<String, dynamic>? ?? {};
      final queries = <String, List<String>>{
        for (final slot in slots)
          slot: [
            for (final q in (rawQueries[slot] as List<dynamic>? ?? []))
              if (q.toString().trim().isNotEmpty && q.toString().trim().length <= 20)
                q.toString().trim(),
          ].take(3).toList(),
      };

      return AiCoursePlan(
        slots: slots.take(maxStops).toList(),
        queries: queries,
        concept: json['concept']?.toString() ?? '',
      );
    } catch (e) {
      debugPrint('AI 코스 기획 실패, 기본 방식으로 진행: $e');
      return null;
    }
  }

  /// 직접 찾기에 쓴 문장("조용하고 창가 자리 있는 카페")을 그 칸의 카카오 검색어 1~3개로 바꾼다.
  /// 실패하면 null (문장을 그대로 검색한다).
  Future<List<String>?> queriesFromSentence(String slot, String sentence) async {
    final schema = Schema.object(properties: {
      'queries': Schema.array(
        items: Schema.string(),
        description: '카카오맵 장소 검색어 1~3개',
      ),
    });

    final prompt = '''
사용자가 코스의 "$slot" 칸에 넣을 곳을 이렇게 찾고 있어: "$sentence"
카카오맵에서 가게를 찾을 짧은 검색어(2~10자) 1~3개로 바꿔 줘.
- 반드시 "$slot"에 맞는 가게 종류로만 (식사 = 음식점·술집, 카페 = 카페·디저트, 활동 = 놀거리·전시·공원 등)
- 동네 이름이나 가게 이름은 사용자가 직접 쓴 경우에만 넣어.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
        timeout: const Duration(seconds: 6),
      );
      final queries = [
        for (final q in (json['queries'] as List<dynamic>? ?? []))
          if (q.toString().trim().isNotEmpty && q.toString().trim().length <= 20)
            q.toString().trim(),
      ].take(3).toList();
      return queries.isEmpty ? null : queries;
    } catch (e) {
      debugPrint('AI 문장 검색어 변환 실패, 문장 그대로 검색: $e');
      return null;
    }
  }

  /// ③ 선택. [candidates]는 칸마다 코드가 거른 후보.
  /// [fixed]: 이미 정해진 1번 장소 (예: "식사: 스시 하루"). 2·3번을 고를 때 넘긴다.
  Future<AiCoursePick?> pick(
    CourseFlowData data,
    AiCoursePlan plan,
    Map<String, List<AiCandidate>> candidates, {
    String? fixed,
    String? note,
  }) async {
    final schema = Schema.object(properties: {
      'title': Schema.string(description: '코스 제목, 20자 이내'),
      'summary': Schema.string(description: '코스 한 줄 소개, 40자 이내'),
      'picks': Schema.array(
        items: Schema.object(properties: {
          'slot': Schema.enumString(enumValues: _slots),
          'id': Schema.string(description: '후보 목록에 있는 id'),
          'reason': Schema.string(description: '이 사람에게 이곳을 추천하는 이유, 40자 이내'),
        }),
      ),
    });

    final buffer = StringBuffer();
    for (final slot in candidates.keys) {
      final list = candidates[slot] ?? const [];
      if (list.isEmpty) continue;
      buffer.writeln('[$slot]');
      for (final c in list) {
        buffer.writeln(
          '${c.id}: ${c.place.name} / ${c.place.categoryName}'
          ' / ${c.from} 도보 약 ${c.walkMinutes}분'
          '${c.info.isEmpty ? '' : ' / ${c.info}'}',
        );
      }
    }

    final prompt = '''
아래 사람에게 맞게 칸마다 후보 중 한 곳을 골라 줘.

${_profile(data)}
코스 콘셉트: ${plan.concept}
코스 순서: ${plan.slots.join(' → ')}
${fixed == null ? '' : '이미 정한 1번 장소: $fixed\n'}${note == null ? '' : '$note\n'}
후보 (칸마다 검증된 순서: 평점·리뷰 수·최근 블로그 글이 좋은 곳이 위):
$buffer
규칙:
- 반드시 후보 목록에 있는 id만 골라. 고를 칸마다 한 곳.
- 후보는 모두 걸어서 20분 안이야. 거리보다 이 사람의 취향과 검증된 정도(위쪽 후보)를 우선해.
  15분 넘게 걷는 곳을 고르면 이유에 "조금 걷지만 ~해서 추천해요"처럼 써.
- 평점이 있으면 참고하되, 평점이 없거나 "리뷰 n개뿐"인 가게도 취향에 맞으면 골라도 돼. 리뷰가 적은 가게를 평점으로 칭찬하지 마.
- 추천 이유는 이 사람의 설문 답과 연결해서 써. 후보에 없는 사실(메뉴, 가격, 평점)은 지어내지 마.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      final picks = <String, (String, String)>{};
      for (final item in (json['picks'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final slot = item['slot']?.toString() ?? '';
        if (!_slots.contains(slot) || picks.containsKey(slot)) continue;
        picks[slot] = (
          item['id']?.toString() ?? '',
          item['reason']?.toString().trim() ?? '',
        );
      }

      return AiCoursePick(
        title: json['title']?.toString().trim() ?? '',
        summary: json['summary']?.toString().trim() ?? '',
        picks: picks,
      );
    } catch (e) {
      debugPrint('AI 코스 선택 실패, 기본 방식으로 진행: $e');
      return null;
    }
  }
}

/// 이미 정해진 장소들에 추천 이유만 쓰게 한다.
/// (다시 추천·교체·AI 실패로 코드가 고른 장소는 AI 이유가 없어서, 코스 화면에서 그 장소만 이유가 비던 문제)
extension AiCourseReasons on AiCourseService {
  /// [places]마다 이유 한 줄. 실패하면 null. 결과 길이는 [places]와 같다 (못 쓴 곳은 빈 문자열).
  Future<List<String>?> explain(
    CourseFlowData data,
    List<({String name, String category, String info})> places,
  ) async {
    if (places.isEmpty) return const [];
    final schema = Schema.object(properties: {
      'reasons': Schema.array(
        items: Schema.object(properties: {
          'index': Schema.integer(description: '장소 번호'),
          'reason': Schema.string(description: '이 사람에게 이곳을 추천하는 이유, 40자 이내'),
        }),
      ),
    });

    final list = StringBuffer();
    for (var i = 0; i < places.length; i++) {
      final p = places[i];
      list.writeln('${i + 1}: ${p.name} / ${p.category}${p.info.isEmpty ? '' : ' / ${p.info}'}');
    }

    final prompt = '''
아래 사람의 코스에 들어간 장소마다 추천 이유를 한 줄씩 써 줘.

${_profile(data)}
장소:
$list
규칙:
- 이유는 이 사람의 설문 답(누구와, 상황, 분위기, 취향)과 연결해서 40자 이내로.
- 장소 정보에 없는 사실(메뉴, 가격, 평점)은 지어내지 마. 리뷰가 적은 곳을 평점으로 칭찬하지 마.
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: AiCourseService._system,
      );
      final reasons = List.filled(places.length, '');
      for (final item in (json['reasons'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final index = ((item['index'] as num?)?.toInt() ?? 0) - 1;
        if (index < 0 || index >= places.length) continue;
        reasons[index] = item['reason']?.toString().trim() ?? '';
      }
      return reasons;
    } catch (e) {
      debugPrint('AI 추천 이유 쓰기 실패: $e');
      return null;
    }
  }
}

/// 모임 메모에서 읽어 낸 조건 (앱 설문 선택지 안의 값만)
class MemoHints {
  final List<String> avoidFactors;
  final List<String> dietaryRestrictions;
  final List<String> likeFoods;
  final List<String> dislikeFoods;

  const MemoHints({
    this.avoidFactors = const [],
    this.dietaryRestrictions = const [],
    this.likeFoods = const [],
    this.dislikeFoods = const [],
  });
}

/// 모임 후보 하나에 대한 AI 설명
class GroupCandidateText {
  final String title;
  final String summary;

  /// userId → 이 사람에게 이 코스가 맞는(또는 아쉬운) 이유
  final Map<String, String> reasons;

  const GroupCandidateText({
    required this.title,
    required this.summary,
    required this.reasons,
  });
}

/// 모임 후보 한 코스의 AI 기획: 기준(A/B/C), 기준에 맞춘 콘셉트, 칸마다 검색어
class GroupCoursePlan {
  final String id;
  final String concept;
  final Map<String, List<String>> queries;

  const GroupCoursePlan({required this.id, required this.concept, required this.queries});
}

/// AI ① 결과: 모임 정리 한 단락 + 기준이 다른 세 코스 기획
class GroupPlan {
  final String summary;
  final List<GroupCoursePlan> courses;

  const GroupPlan({required this.summary, required this.courses});
}

/// 모임에서 Gemini가 맡는 일 (docs/specs/group_recommend.md 4번)
/// ① 모두의 설문·메모·주인공을 읽고 모임을 정리하고, 기준이 다른 세 코스를 기획한다.
/// ② 코스마다 코드가 거른 실제 후보 중에서 장소를 고른다 (AiCourseService.pick).
/// ③ 후보 제목·소개·멤버별 이유를 쓴다. 메모 해석도 맡는다.
class GroupAiService {
  static const String _system =
      '너는 친구 모임의 약속 코스를 정리해 주는 도우미다. '
      '주어진 정보 안에서만 답하고, 없는 사실은 지어내지 않는다. 한국어로 답한다.';

  /// 한 줄 메모 해석. [notes]: userId → 메모. [options]: 앱 설문 선택지.
  /// 메모에서 읽은 조건을 선택지 값으로만 돌려준다. 실패하면 빈 결과.
  Future<Map<String, MemoHints>> readMemos(
    Map<String, String> notes, {
    required List<String> avoidOptions,
    required List<String> dietaryOptions,
    required List<String> foodOptions,
  }) async {
    final entries = notes.entries.where((e) => e.value.trim().isNotEmpty).toList();
    if (entries.isEmpty) return const {};

    final ids = [for (var i = 0; i < entries.length; i++) 'm${i + 1}'];
    Schema list(List<String> values) =>
        Schema.array(items: Schema.enumString(enumValues: values));

    final schema = Schema.object(properties: {
      'members': Schema.array(
        items: Schema.object(properties: {
          'id': Schema.enumString(enumValues: ids),
          'avoid': list(avoidOptions),
          'dietary': list(dietaryOptions),
          'likeFoods': list(foodOptions),
          'dislikeFoods': list(foodOptions),
        }),
      ),
    });

    final prompt = '''
모임 참여자들이 설문에 남긴 한 줄 메모야. 메모에서 코스에 반영할 조건만 골라 줘.
메모에 없는 조건은 넣지 마. 해당 없으면 빈 목록.

${[for (var i = 0; i < entries.length; i++) '${ids[i]}: "${entries[i].value.trim()}"'].join('\n')}

- avoid: 피하고 싶은 것 (예: "많이 걷기 싫어요" → 걷는 거리가 먼 곳)
- dietary: 못 먹는 음식
- likeFoods / dislikeFoods: 먹고 싶은 / 먹기 싫은 음식 종류
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      List<String> pickFrom(dynamic raw, List<String> allowed) => [
            for (final v in (raw as List<dynamic>? ?? []))
              if (allowed.contains(v.toString())) v.toString(),
          ];

      final result = <String, MemoHints>{};
      for (final item in (json['members'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final index = ids.indexOf(item['id']?.toString() ?? '');
        if (index < 0) continue;
        result[entries[index].key] = MemoHints(
          avoidFactors: pickFrom(item['avoid'], avoidOptions),
          dietaryRestrictions: pickFrom(item['dietary'], dietaryOptions),
          likeFoods: pickFrom(item['likeFoods'], foodOptions),
          dislikeFoods: pickFrom(item['dislikeFoods'], foodOptions),
        );
      }
      return result;
    } catch (e) {
      debugPrint('AI 메모 해석 실패, 메모 없이 진행: $e');
      return const {};
    }
  }

  /// ① 모임 정리 + 기준이 다른 세 코스 기획 (1번 호출).
  /// [members]: 참여자마다 설문 요약 한 줄 (주인공이면 앞에 표시). [criteria]: 코스 id → 기준 설명.
  /// [slots]: 방장이 정한 칸 순서 (세 코스 모두 같다). 실패하면 null (기존 점수 계산으로 만든다).
  Future<GroupPlan?> planCourses({
    required List<String> members,
    required String meeting,
    required List<String> slots,
    required Map<String, String> criteria,
  }) async {
    final kinds = slots.toSet().toList();
    final schema = Schema.object(properties: {
      'summary': Schema.string(description: '이 모임 정리 (누구 생일인지, 공통 취향, 못 먹는 것 등), 80자 이내'),
      'courses': Schema.array(
        items: Schema.object(properties: {
          'id': Schema.enumString(enumValues: criteria.keys.toList()),
          'concept': Schema.string(description: '이 기준에 맞춘 코스 콘셉트 한 줄'),
          'queries': Schema.object(
            properties: {
              for (final slot in kinds)
                slot: Schema.array(
                  items: Schema.string(),
                  description: '$slot 칸의 카카오 장소 검색어 2~3개',
                ),
            },
            optionalProperties: kinds,
          ),
        }),
      ),
    });

    final prompt = '''
친구 모임의 코스 후보 ${criteria.length}개를 기획해 줘. 먼저 모임을 정리하고, 코스마다 아래 기준을 따라.

약속: $meeting
코스 순서 (세 코스 모두 같음): ${slots.join(' → ')}

참여자:
${members.join('\n')}

코스 기준:
${criteria.entries.map((e) => '${e.key}: ${e.value}').join('\n')}

규칙:
- 세 코스는 서로 다른 느낌이 나게 검색어를 정해. 같은 검색어를 되풀이하지 마.
- 검색어는 카카오맵에서 가게를 찾을 짧은 말 (2~10자). 동네 이름이나 가게 이름은 넣지 마. 예: "한정식", "루프탑 카페", "보드게임카페"
- 못 먹는 음식과 피하고 싶은 것은 검색어에 넣지 마.
- 정리와 콘셉트에 참여자 정보에 없는 사실을 지어내지 마.
''';

    try {
      final json = await GeminiService.generateJson(prompt, schema: schema, systemInstruction: _system);
      final courses = <GroupCoursePlan>[];
      for (final item in (json['courses'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id']?.toString() ?? '';
        if (!criteria.containsKey(id) || courses.any((c) => c.id == id)) continue;
        final raw = item['queries'] as Map<String, dynamic>? ?? {};
        courses.add(GroupCoursePlan(
          id: id,
          concept: item['concept']?.toString().trim() ?? '',
          queries: {
            for (final slot in kinds)
              slot: [
                for (final q in (raw[slot] as List<dynamic>? ?? []))
                  if (q.toString().trim().isNotEmpty && q.toString().trim().length <= 20) q.toString().trim(),
              ].take(3).toList(),
          },
        ));
      }
      if (courses.isEmpty) return null;
      return GroupPlan(summary: json['summary']?.toString().trim() ?? '', courses: courses);
    } catch (e) {
      debugPrint('AI 모임 기획 실패, 점수 계산으로 진행: $e');
      return null;
    }
  }

  /// 후보 제목·한 줄 소개·멤버별 이유. [candidates]: 후보 id → 코스 설명 줄,
  /// [members]: userId → (닉네임, 취향 요약). 실패하면 빈 결과(기존 제목 유지).
  Future<Map<String, GroupCandidateText>> explainCandidates({
    required Map<String, String> candidates,
    required Map<String, (String, String)> members,
  }) async {
    if (candidates.isEmpty) return const {};

    final memberIds = members.keys.toList();
    final labels = [for (var i = 0; i < memberIds.length; i++) 'm${i + 1}'];

    final schema = Schema.object(properties: {
      'candidates': Schema.array(
        items: Schema.object(properties: {
          'id': Schema.enumString(enumValues: candidates.keys.toList()),
          'title': Schema.string(description: '코스 제목, 20자 이내'),
          'summary': Schema.string(description: '한 줄 소개, 40자 이내'),
          'reasons': Schema.array(
            items: Schema.object(properties: {
              'member': Schema.enumString(enumValues: labels),
              'reason': Schema.string(description: '이 사람에게 맞는 점이나 아쉬운 점, 30자 이내'),
            }),
          ),
        }),
      ),
    });

    final prompt = '''
친구 모임의 후보 코스야. 후보마다 제목, 한 줄 소개, 참여자별 한 줄 이유를 써 줘.
만족도(0~1)가 낮은 사람에게는 아쉬운 점을 솔직하게 써도 돼. 후보끼리 차이가 드러나게 써.

참여자:
${[for (var i = 0; i < memberIds.length; i++) '${labels[i]}: ${members[memberIds[i]]!.$1} / ${members[memberIds[i]]!.$2}'].join('\n')}

후보:
${candidates.entries.map((e) => '[${e.key}] ${e.value}').join('\n')}
''';

    try {
      final json = await GeminiService.generateJson(
        prompt,
        schema: schema,
        systemInstruction: _system,
      );

      final result = <String, GroupCandidateText>{};
      for (final item in (json['candidates'] as List<dynamic>? ?? [])) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id']?.toString() ?? '';
        if (!candidates.containsKey(id)) continue;

        final reasons = <String, String>{};
        for (final r in (item['reasons'] as List<dynamic>? ?? [])) {
          if (r is! Map<String, dynamic>) continue;
          final index = labels.indexOf(r['member']?.toString() ?? '');
          final text = r['reason']?.toString().trim() ?? '';
          if (index >= 0 && text.isNotEmpty) reasons[memberIds[index]] = text;
        }

        result[id] = GroupCandidateText(
          title: item['title']?.toString().trim() ?? '',
          summary: item['summary']?.toString().trim() ?? '',
          reasons: reasons,
        );
      }
      return result;
    } catch (e) {
      debugPrint('AI 후보 설명 실패, 기본 제목으로 진행: $e');
      return const {};
    }
  }
}
