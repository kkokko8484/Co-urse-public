// 모임 추천 시나리오 시험 (2026-11-26)
//
// 페르소나 모임(2~6명)으로 실제 추천 엔진(GroupRecommendService.buildCandidates)을 돌리고
// 결과를 로컬 시험 서버에 저장한다. 앱 화면·Firestore는 건드리지 않는다.
//
// 실행: flutter build web --release -t tool/group_sim/group_sim_main.dart \
//         --dart-define-from-file=dart_defines.json -o build/group_sim_web
//       시험 서버(scenarios.json 제공 + POST /save 저장)로 띄운 뒤 ?label=이름&only=S01,S02 로 연다.
import 'dart:convert';

import 'package:course_app/firebase_options.dart';
import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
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
    situationNote: (s['situationNote'] ?? '') as String,
    date: DateTime.parse(s['date'] as String),
    startTime: TimeOfDay(hour: int.parse(hm[0]), minute: int.parse(hm[1])),
    durationHours: (s['hours'] as num).toInt(),
    meetingLocation: SelectedLocation(
      displayName: loc['name'] as String,
      address: (loc['address'] ?? '') as String,
      x: (loc['x'] as num).toDouble(),
      y: (loc['y'] as num).toDouble(),
    ),
    courseSlots: _strings(s['slots']),
    cafeKind: s['cafeKind'] as String?,
    maxWalkMinutes: (s['walk'] as num?)?.toInt() ?? 20,
    deadline: null,
    inviteCode: '000000',
    honoreeId: s['honoree'] as String?,
    expectedCount: members.length,
  );
}

GroupSurveyAnswer _answer(Map<String, dynamic> m) {
  final p = (m['prefs'] as Map<String, dynamic>? ?? const {});
  return GroupSurveyAnswer(
    userId: m['id'] as String,
    note: (m['note'] ?? '') as String,
    preferences: UserPreferences(
      foodTypes: _strings(p['foods']),
      // 2026-12-03 설문 바꾸기 3단계: 분위기(moods)는 없앴다. 시나리오의 moods는 읽지 않고, 칸별 자리 조건은 'conditions' ('식사:단체석', '주차')
      conditions: _strings(p['conditions']),
      activities: _strings(p['activities']),
      priorities: _strings(p['priorities']),
      budget: p['budget'] as String?,
      avoidFactors: _strings(p['avoid']),
      dietaryRestrictions: _strings(p['dietary']),
      dietaryNote: (p['dietaryNote'] ?? '') as String,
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
  final label = params['label'] ?? 'run';
  final only = {for (final s in (params['only'] ?? '').split(',')) if (s.trim().isNotEmpty) s.trim()};
  final res = await http.get(Uri.base.resolve('sim/scenarios.json'));
  final list = (jsonDecode(utf8.decode(res.bodyBytes)) as List<dynamic>).cast<Map<String, dynamic>>();
  _show('시나리오 ${list.length}개 (label=$label${only.isEmpty ? '' : ', only=${only.join(',')}'})');

  for (final s in list) {
    final id = s['id'] as String;
    if (only.isNotEmpty && !only.contains(id)) continue;
    _logs.clear();
    final members = (s['members'] as List<dynamic>).cast<Map<String, dynamic>>();
    final watch = Stopwatch()..start();
    final out = <String, dynamic>{'id': id};
    try {
      final candidates = await GroupRecommendService().buildCandidates(
        session: _session(s),
        answers: [for (final m in members) _answer(m)],
        nicknames: {for (final m in members) m['id'] as String: m['nick'] as String},
      );
      out['candidates'] = [for (final c in candidates) c.toMap()];
    } catch (e, st) {
      out['error'] = '$e';
      out['stack'] = '$st';
    }
    out['seconds'] = watch.elapsedMilliseconds / 1000;
    out['logs'] = List.of(_logs);
    await _save('$label/$id.json', out);
    _show('$id ${out['seconds']}초 ${out['error'] ?? '후보 ${(out['candidates'] as List?)?.length ?? 0}개'}');
  }
  await _save('$label/_DONE.json', {'done': true});
  _show('모두 끝');
}
