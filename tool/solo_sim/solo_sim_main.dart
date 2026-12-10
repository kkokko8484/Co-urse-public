// 혼자 코스 시나리오 시험 (2026-12-08)
//
// 여러 취향·장소·시간으로 실제 혼자 코스 엔진(CourseApiService.buildCourse)을 돌리고, 결과와 검사 값을 로컬 시험 서버에 저장한다.
// 카카오·Google·TMAP·Gemini를 실제로 부른다. Firestore에는 쓰지 않는다.
// 만족도는 모임과 같은 계산(GroupRecommendService.memberSatisfaction)을 한 사람에게 쓴다.
//
// 실행: flutter build web --release -t tool/solo_sim/solo_sim_main.dart --dart-define-from-file=dart_defines.json -o build/solo_sim_web
//       python -I tool/group_sim/server.py 8771 build/solo_sim_web tool/solo_sim build/solo_sim_results
//       http://localhost:8771/?label=이름&only=S01,S02  → 판정: python -I -X utf8 tool/solo_sim/judge_solo.py 이름
import 'dart:convert';

import 'package:course_app/firebase_options.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/chain_store.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/gemini_service.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

final _logs = <String>[];
final _screen = ValueNotifier<List<String>>(const []);

void _show(String line) {
  _screen.value = [..._screen.value, line];
  // ignore: avoid_print
  print('@@SIM $line');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) _logs.add(message);
    original(message, wrapWidth: wrapWidth);
  };
  runApp(MaterialApp(
    home: Scaffold(
      body: ValueListenableBuilder<List<String>>(
        valueListenable: _screen,
        builder: (context, lines, _) => ListView(
          padding: const EdgeInsets.all(12),
          children: [for (final l in lines) Text(l, style: const TextStyle(fontSize: 12))],
        ),
      ),
    ),
  ));
  await _run();
}

List<String> _strings(Object? v) => [for (final e in (v as List<dynamic>? ?? const [])) e.toString()];

CourseFlowData _flow(Map<String, dynamic> s) {
  final loc = s['location'] as Map<String, dynamic>;
  final hm = (s['start'] as String).split(':');
  final p = (s['prefs'] as Map<String, dynamic>? ?? const {});
  final data = CourseFlowData(mode: FlowMode.solo)
    ..date = DateTime.parse(s['date'] as String)
    ..startTime = TimeOfDay(hour: int.parse(hm[0]), minute: int.parse(hm[1]))
    ..durationHours = (s['hours'] as num).toInt()
    ..meetingLocation = SelectedLocation(
      displayName: loc['name'] as String,
      address: (loc['address'] ?? '') as String,
      x: (loc['x'] as num).toDouble(),
      y: (loc['y'] as num).toDouble(),
    )
    ..cafeKind = s['cafeKind'] as String?
    ..maxWalkMinutes = (s['walk'] as num?)?.toInt() ?? 20
    ..transportMode = TransportMode.fromName(s['transport'] as String?)
    ..reachRange = ReachRange.fromMinutes((s['reach'] as num?)?.toInt())
    ..situation = s['situation'] as String?
    ..situationNote = (s['situationNote'] ?? '') as String
    ..withWhomNote = (s['withNote'] ?? '') as String;
  // 칸을 먼저 넣는다 (술집을 골랐으면 applyPreferences가 저장된 '술자리' 피하기를 이번에만 뺀다)
  data.courseSlots.addAll(_strings(s['slots']));
  data.withWhom.addAll(_strings(s['with']));
  data.applyPreferences(UserPreferences(
    foodTypes: _strings(p['foods']),
    conditions: _strings(p['conditions']),
    activities: _strings(p['activities']),
    priorities: _strings(p['priorities']),
    budget: p['budget'] as String?,
    avoidFactors: _strings(p['avoid']),
    dietaryRestrictions: _strings(p['dietary']),
    dietaryNote: (p['dietaryNote'] ?? '') as String,
    dietaryStrict: p['strict'] == true,
  ));
  return data;
}

/// 코스 카드의 info 첫 마디 = 카카오 업종 전체 ("음식점 > 한식 > 육류,고기")
String _categoryOf(CourseStop stop) => stop.info.split(' · ').first.trim();

MemberTaste _tasteOf(CourseFlowData d) => MemberTaste(
      foods: List.of(d.foodTypes),
      conditions: d.activeConditions,
      activities: List.of(d.activities),
      avoid: List.of(d.avoidFactors),
      dietary: List.of(d.dietaryRestrictions),
      strictDietary: List.of(d.strictDietary),
    );

SatisfactionStop _stopOf(CourseStop s) => (
      slot: s.category,
      category: _categoryOf(s),
      name: s.name,
      price: GroupRecommendService.priceRankOf(s.verified),
      busy: GroupRecommendService.busyOf(s.verified),
      verified: s.verified,
    );

/// 장소 사이 직선거리 (m). 만나는 곳 → 1번은 [first]로 따로
List<int> _legs(CourseFlowData d, List<CourseStop> stops) {
  final out = <int>[];
  final m = d.meetingLocation!;
  double? px = m.x, py = m.y;
  for (final s in stops) {
    if (s.x == null || s.y == null || px == null || py == null) {
      out.add(-1);
    } else {
      out.add(GroupConsensus.metersBetween(px, py, s.x!, s.y!).round());
    }
    px = s.x;
    py = s.y;
  }
  return out;
}

/// 엔진 규칙으로 다시 보는 검사 (어긋나면 한 줄씩)
List<String> _checks(CourseFlowData d, RecommendedCourse course) {
  final problems = <String>[];
  final stops = course.stops;
  final names = <String>{};
  final dietary = d.dietaryRestrictions;
  for (final s in stops) {
    final cat = _categoryOf(s);
    if (!names.add(s.name)) problems.add('같은 곳 두 번: ${s.name}');
    if (s.category == '식사' || s.category == '카페' || s.category == '술집') {
      if (CourseApiService.isExcludedCategory(cat, dietary)) problems.add('못 먹는 음식 업종: ${s.name} ($cat)');
      if (CourseApiService.isExcludedName(s.name, dietary)) problems.add('못 먹는 음식 이름: ${s.name}');
      final strict = CourseApiService.dietaryAllergyConflict(cat, d.strictDietary);
      if (strict != null) problems.add('알레르기 재료 업종: ${s.name} ($cat, $strict)');
    }
    if (CourseApiService.hitsAvoidWords(cat, d.avoidFactors)) problems.add('피할 것 업종: ${s.name} ($cat, ${d.avoidFactors})');
    if (d.avoidFactors.contains('술자리') && s.category == '술집') problems.add('술자리 피함인데 술집: ${s.name}');
    if (GroupRecommendService.busyOf(s.verified) && CourseApiService.avoidsBusy(d.avoidFactors, s.category)) {
      problems.add('웨이팅 피함인데 웨이팅 후기 많음: ${s.name}');
    }
    final price = GroupRecommendService.priceRankOf(s.verified);
    final cap = switch (d.budget) { '1~2만원' => 1, '2~3만원' => 2, '3~5만원' => 3, _ => null };
    if (cap != null && price != null && price > cap) problems.add('예산(${d.budget}) 넘음: ${s.name} (가격대 $price) ${s.verified}');
    if (s.verified.contains(CourseApiService.overBudgetLabel)) problems.add('예산 넘는 곳 다시 넣음: ${s.name}');
    if (s.category == '카페' && d.cafeKind != null) {
      final chain = ChainStore.isChain(s.name, cat);
      if (d.cafeKind == '동네' && chain) problems.add('동네 카페인데 체인: ${s.name}');
      if (d.cafeKind == '프랜차이즈' && !chain) problems.add('프랜차이즈인데 개인 카페: ${s.name}');
    }
    if (s.x == null || s.y == null) problems.add('좌표 없음: ${s.name}');
  }
  final wanted = d.courseSlots;
  if (wanted.isNotEmpty) {
    final got = [for (final s in stops) s.category];
    for (final w in wanted) {
      if (!got.contains(w)) problems.add('고른 칸 빠짐: $w');
    }
  }
  return problems;
}

Map<String, dynamic> _stopMap(CourseStop s) => {
      'slot': s.category,
      'name': s.name,
      'cat': _categoryOf(s),
      'time': s.timeRange,
      'x': s.x,
      'y': s.y,
      'rating': s.rating,
      'reviews': s.ratingCount,
      'verified': s.verified,
      'reason': s.reason,
      'url': s.placeUrl,
    };

Map<String, dynamic> _evaluate(CourseFlowData d, RecommendedCourse course) {
  final taste = _tasteOf(d);
  final stops = [for (final s in course.stops) _stopOf(s)];
  final legs = _legs(d, course.stops);
  final between = legs.length <= 1 ? 0 : legs.skip(1).where((m) => m > 0).fold<int>(0, (a, b) => a + b);
  final walk = (between / GroupConsensus.metersPerMinute).round();
  return {
    'header': course.headerTitle,
    'summary': course.summary,
    'notice': course.notice,
    'duration': course.estimatedDuration,
    'ai': course.aiGenerated,
    'skipped': course.skippedPlaces,
    'stops': [for (final s in course.stops) _stopMap(s)],
    'legs': legs,
    'satisfaction': GroupRecommendService.memberSatisfaction(taste, stops, walkMinutes: walk),
    'fit': GroupRecommendService.fitDetail(taste, stops),
    'label': GroupRecommendService.fitLabel(GroupRecommendService.memberSatisfaction(taste, stops, walkMinutes: walk)),
    'problems': _checks(d, course),
  };
}

Future<void> _save(String name, Object body) => http.post(
      Uri.base.resolve('save?name=${Uri.encodeQueryComponent(name)}'),
      headers: {'Content-Type': 'application/json; charset=utf-8'},
      body: jsonEncode(body, toEncodable: (o) => o.toString()),
    );

Future<void> _run() async {
  final params = Uri.base.queryParameters;
  final label = params['label'] ?? 'solo';
  final file = params['file'] ?? 'solo_scenarios.json';
  final only = {for (final s in (params['only'] ?? '').split(',')) if (s.trim().isNotEmpty) s.trim()};
  final res = await http.get(Uri.base.resolve('sim/$file'));
  final list = (jsonDecode(utf8.decode(res.bodyBytes)) as List<dynamic>).cast<Map<String, dynamic>>();
  _show('시나리오 ${list.length}개 (label=$label${only.isEmpty ? '' : ', only=${only.join(',')}'})');
  final api = CourseApiService();

  for (final s in list) {
    final id = s['id'] as String;
    if (only.isNotEmpty && !only.contains(id)) continue;
    _logs.clear();
    final watch = Stopwatch()..start();
    final ai0 = GeminiService.requestCount;
    final out = <String, dynamic>{'id': id, 'desc': s['desc']};
    try {
      final data = _flow(s);
      out['walkLimit'] = data.walkLimit;
      final steps = <int>[];
      final course = await api.buildCourse(data, isAlternate: false, onProgress: steps.add);
      out['steps'] = steps;
      if (course == null) {
        out['error'] = 'null (결과 없음)';
      } else {
        out['course'] = _evaluate(data, course);
        out['seconds1'] = watch.elapsedMilliseconds / 1000;
        // 다시 추천 (같은 흐름으로 한 번 더): 보여 준 곳 뒤로 세우는지, 규칙은 그대로인지
        if (s['again'] == true) {
          final again = await api.buildCourse(data, isAlternate: true);
          out['again'] = again == null ? null : _evaluate(data, again);
        }
        // 한 칸 바꾸기 (화면의 '다른 곳 추천'과 같은 부름)
        final swapAt = (s['swap'] as num?)?.toInt();
        if (swapAt != null && swapAt < course.stops.length) {
          final stops = course.stops;
          final meeting = data.meetingLocation!;
          final next = swapAt + 1 < stops.length ? stops[swapAt + 1] : null;
          final alt = await api.findAlternative(
            data,
            stops[swapAt],
            {...stops.map((e) => e.name)},
            nearX: swapAt == 0 ? meeting.x : stops[swapAt - 1].x,
            nearY: swapAt == 0 ? meeting.y : stops[swapAt - 1].y,
            nextX: next?.x,
            nextY: next?.y,
          );
          if (alt == null) {
            out['swap'] = {'from': stops[swapAt].name, 'to': null};
          } else {
            final swapped = RecommendedCourse(
              headerTitle: course.headerTitle,
              stops: [for (var i = 0; i < stops.length; i++) i == swapAt ? alt : stops[i]],
              estimatedDuration: course.estimatedDuration,
              detail: course.detail,
            );
            out['swap'] = {'from': stops[swapAt].name, 'to': alt.name, 'eval': _evaluate(data, swapped)};
          }
        }
      }
    } catch (e, st) {
      out['error'] = '$e';
      out['stack'] = '$st';
    }
    out['seconds'] = watch.elapsedMilliseconds / 1000;
    out['aiRequests'] = GeminiService.requestCount - ai0;
    out['logs'] = List.of(_logs);
    await _save('$label/$id.json', out);
    final c = out['course'] as Map?;
    _show('$id ${out['seconds']}초 AI ${out['aiRequests']}번 ${out['error'] ?? '${(c?['satisfaction'] as num?)?.toStringAsFixed(2)} 문제 ${(c?['problems'] as List?)?.length}'}');
  }
  await _save('$label/_DONE.json', {'done': true});
  _show('모두 끝');
}
