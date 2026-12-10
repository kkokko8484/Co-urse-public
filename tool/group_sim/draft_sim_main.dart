// 시연용 모임 시나리오로 '처음 코스 1개'(GroupRecommendService.buildDraft)를 돌린다 (2026-12-08).
// 지금 앱이 쓰는 의견 받기 흐름의 첫 코스와 같은 함수다. 카카오·Google·TMAP·Gemini를 실제로 부르고, Firestore에는 쓰지 않는다.
//
// 실행: python -I -X utf8 tool/group_sim/make_demo_scenarios.py
//       flutter build web --release -t tool/group_sim/draft_sim_main.dart --dart-define-from-file=dart_defines.json -o build/group_sim_web
//       시험 서버(.claude/launch.json 'group-sim')로 띄운 뒤 http://localhost:8770/?label=이름&only=D01,D02
//       판정: python -I -X utf8 tool/group_sim/judge_draft.py 이름
import 'dart:convert';

import 'package:course_app/firebase_options.dart';
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/group_consensus.dart';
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

GroupSession _session(Map<String, dynamic> s) {
  final loc = s['location'] as Map<String, dynamic>;
  final hm = (s['start'] as String).split(':');
  final members = (s['members'] as List<dynamic>).cast<Map<String, dynamic>>();
  final host = members.firstWhere((m) => m['host'] == true, orElse: () => members.first)['id'] as String;
  return GroupSession(
    id: 'sim-${s['id']}',
    hostId: host,
    title: s['id'] as String,
    status: GroupStatus.generating,
    situation: s['situation'] as String?,
    date: DateTime.parse(s['date'] as String),
    startTime: TimeOfDay(hour: int.parse(hm[0]), minute: int.parse(hm[1])),
    durationHours: (s['hours'] as num).toInt(),
    meetingLocation: SelectedLocation(
      displayName: loc['name'] as String,
      address: '',
      x: (loc['x'] as num).toDouble(),
      y: (loc['y'] as num).toDouble(),
    ),
    courseSlots: _strings(s['slots']),
    cafeKind: s['cafeKind'] as String?,
    maxWalkMinutes: (s['walk'] as num?)?.toInt() ?? 20,
    transportMode: TransportMode.fromName(s['transport'] as String?),
    reachRange: ReachRange.fromMinutes((s['reach'] as num?)?.toInt()),
    deadline: null,
    inviteCode: '000000',
    honoreeId: s['honoree'] as String?,
    expectedCount: members.length,
    opinionFlow: true,
  );
}

GroupSurveyAnswer _answer(Map<String, dynamic> m) {
  final p = (m['prefs'] as Map<String, dynamic>? ?? const {});
  return GroupSurveyAnswer(
    userId: m['id'] as String,
    note: (m['note'] ?? '') as String,
    // 2026-12-09 설문 '중요한 순서대로 눌러 주세요' (칸 순위)
    slotRanks: _strings(p['slotRanks']),
    preferences: UserPreferences(
      foodTypes: _strings(p['foods']),
      conditions: _strings(p['conditions']),
      activities: _strings(p['activities']),
      budget: p['budget'] as String?,
      avoidFactors: _strings(p['avoid']),
      dietaryRestrictions: _strings(p['dietary']),
      dietaryStrict: p['strict'] == true,
    ),
  );
}

Future<void> _save(String name, Object body) => http.post(
      Uri.base.resolve('save?name=${Uri.encodeQueryComponent(name)}'),
      headers: {'Content-Type': 'application/json; charset=utf-8'},
      body: jsonEncode(body, toEncodable: (o) => o.toString()),
    );

Future<void> _run() async {
  final params = Uri.base.queryParameters;
  // 주소에 label이 없으면 돌리지 않는다: 시험 서버를 열자마자 기본 시나리오 24개가 실제 API(요금)로 돌던 것을 막는다 (2026-12-09)
  if (params['label'] == null) {
    _show('주소에 ?label=이름&file=시나리오.json&only=V01 처럼 붙여야 돌아요 (실수로 돌지 않게)');
    return;
  }
  final label = params['label']!;
  final file = params['file'] ?? 'demo_scenarios.json';
  final only = {for (final s in (params['only'] ?? '').split(',')) if (s.trim().isNotEmpty) s.trim()};
  final res = await http.get(Uri.base.resolve('sim/$file'));
  final list = (jsonDecode(utf8.decode(res.bodyBytes)) as List<dynamic>).cast<Map<String, dynamic>>();
  _show('시나리오 ${list.length}개 (label=$label${only.isEmpty ? '' : ', only=${only.join(',')}'})');

  for (final s in list) {
    final id = s['id'] as String;
    if (only.isNotEmpty && !only.contains(id)) continue;
    _logs.clear();
    final members = (s['members'] as List<dynamic>).cast<Map<String, dynamic>>();
    final watch = Stopwatch()..start();
    final out = <String, dynamic>{'id': id, 'desc': s['desc']};
    try {
      final draft = await GroupRecommendService().buildDraft(
        session: _session(s),
        answers: [for (final m in members) _answer(m)],
        nicknames: {for (final m in members) m['id'] as String: m['nick'] as String},
      );
      final state = draft.state;
      final stops = [for (final p in state.draft) GroupConsensus.stopOf(p)];
      out['candidate'] = draft.candidate.toMap();
      out['satisfaction'] = draft.candidate.satisfaction;
      out['fit'] = {for (final e in state.tastes.entries) e.key: GroupRecommendService.fitDetail(e.value, stops)};
      out['label'] = {for (final e in draft.candidate.satisfaction.entries) e.key: GroupRecommendService.fitLabel(e.value)};
      out['course'] = [for (final p in state.draft) {'slot': p.slot, 'name': p.name, 'cat': p.categoryName, 'verified': p.verified}];
      out['pool'] = {
        for (final e in state.pool.entries)
          e.key: [for (final p in e.value) {'name': p.name, 'cat': p.categoryName, 'verified': p.verified}],
      };
      // 이 후보로 가장 잘 맞출 수 있었던 값 (사람마다 혼자라면 받을 수 있는 최고) — 엔진 탓인지 후보 탓인지 가르려고
      final ranked = GroupConsensus.rankCourses(
          order: state.order, options: state.pool, tastes: state.tastes, rule: state.rule, limit: 1 << 30);
      out['bestFor'] = {
        for (final id in state.tastes.keys)
          id: ranked.isEmpty ? null : ranked.map((c) => c.satisfaction[id] ?? 0).reduce((a, b) => a > b ? a : b),
      };
      out['combos'] = ranked.length;
      // 시연처럼 한 명 이상이 'AI에게 수정 요청하기'로 말하고 마감에 합친다 (2026-12-09: 여러 명 'requests')
      final reqs = <Map<String, dynamic>>[
        if (s['request'] case final Map<String, dynamic> one) one,
        for (final r in (s['requests'] as List<dynamic>? ?? const [])) r as Map<String, dynamic>,
      ];
      if (reqs.isNotEmpty) {
        final service = GroupRecommendService();
        final session = _session(s);
        final answers = [for (final m in members) _answer(m)];
        final nicknames = {for (final m in members) m['id'] as String: m['nick'] as String};
        final byUser = <String, List<GroupRequest>>{};
        final reqOut = <Map<String, dynamic>>[];
        for (final req in reqs) {
          // 2026-12-08 B안: 말을 칩 값으로 바꾼 뒤(앱에서는 사람이 '이렇게 알아들었어요' 카드로 확인) 그 값으로 찾는다
          final user = req['user'] as String;
          final text = req['text'] as String;
          final understood = await service.understandRequest(session: session, state: state, text: text);
          // 앱의 '이렇게 알아들었어요' 카드에서 남길 칸 (slot 하나 또는 slots 여러 개, 없으면 AI가 고른 그대로)
          final hints = <String>{
            if (req['slot'] case final String one) one,
            for (final s in (req['slots'] as List<dynamic>? ?? const [])) s as String,
          };
          final picks = [for (final p in understood.picks) if (hints.isEmpty || hints.contains(p.slot)) p];
          final heard = [for (final p in understood.picks) '${p.slot}: ${p.phrase}'];
          final added = byUser.putIfAbsent(user, () => <GroupRequest>[]);
          final before = added.length;
          final replies = <String>[
            if (picks.isEmpty) understood.structure ? RequestReplies.structure : RequestReplies.unclear,
          ];
          for (final pick in picks) {
            final taken = await service.takePick(
              session: session,
              state: state,
              userId: user,
              pick: pick,
              text: text,
              existing: added,
            );
            added.addAll(taken.added);
            replies.add(taken.reply);
          }
          reqOut.add({
            'user': user,
            'text': text,
            'reply': replies.join(' '),
            'heard': heard,
            'picks': [for (final p in picks) '${p.slot}: ${p.phrase}'],
            'added': [
              for (final r in added.skip(before))
                {'slot': r.slot, 'summary': r.summary, 'pool': [for (final p in r.pool) p.name]},
            ],
          });
        }
        out['request'] = reqOut.length == 1 ? reqOut.first : reqOut;
        byUser.removeWhere((_, v) => v.isEmpty);
        if (byUser.isNotEmpty) {
          final merged = await service.mergeOpinions(
            session: session,
            draft: draft.candidate,
            state: state,
            requests: byUser,
            answers: answers,
            nicknames: nicknames,
          );
          out['merged'] = {
            'stops': [for (final st in merged.candidate.stops) '${st.category}:${st.name}'],
            'candidate': merged.candidate.toMap(),
            'satisfaction': merged.candidate.satisfaction,
            'results': [for (final r in merged.results) '${r.slot} ${r.summary}: ${r.from} → ${r.to} (${r.outcome})'],
          };
        }
      }
    } catch (e, st) {
      out['error'] = '$e';
      out['stack'] = '$st';
    }
    out['seconds'] = watch.elapsedMilliseconds / 1000;
    out['logs'] = List.of(_logs);
    await _save('$label/$id.json', out);
    final sat = (out['satisfaction'] as Map?)?.values.map((v) => (v as num).toStringAsFixed(2)).join(' ');
    _show('$id ${out['seconds']}초 ${out['error'] ?? sat}');
  }
  await _save('$label/_DONE.json', {'done': true});
  _show('모두 끝');
}
