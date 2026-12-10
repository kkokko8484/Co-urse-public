import 'package:course_app/models/models.dart';
import 'package:course_app/screens/group_edit_chat_screen.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CourseStop _stop(String category, String name, {double x = 127.0, double y = 37.5}) => CourseStop(
      category: category,
      timeRange: '',
      name: name,
      info: '',
      icon: Icons.place,
      color: Colors.orange,
      x: x,
      y: y,
    );

void main() {
  final course = [_stop('식사', '덕자네방앗간'), _stop('카페', '베이커스트 브라운'), _stop('활동', '더 클렌체 갤러리')];

  /// 찾은 장소와 받은 인자를 기록하는 가짜 검색
  ({ChatStopFinder find, List<Map<String, Object?>> calls}) fakeFinder({String? fail}) {
    final calls = <Map<String, Object?>>[];
    Future<CourseStop?> find(CourseStop stop, Set<String> exclude,
        {double? nearX, double? nearY, double? nextX, double? nextY, List<String>? queries, String wish = ''}) async {
      calls.add({'slot': stop.category, 'old': stop.name, 'exclude': exclude, 'nearX': nearX, 'nextX': nextX, 'queries': queries, 'wish': wish});
      if (stop.category == fail) return null;
      return _stop(stop.category, '새 ${stop.category}', x: 200);
    }

    return (find: find, calls: calls);
  }

  test('카페는 조용한 곳으로 바꾸고 활동은 뺀다', () async {
    final f = fakeFinder();
    final result = await applyChatEdits(
      course,
      const [
        ChatEditAction(type: 'replace', slot: '카페', wish: '조용한', queries: ['조용한 카페']),
        ChatEditAction(type: 'remove', slot: '활동'),
      ],
      find: f.find,
    );

    expect(result.stops.map((s) => s.name), ['덕자네방앗간', '새 카페']);
    expect(result.notes, isEmpty);
    // 앞 장소(식사) 근처에서, 사용자가 바란 검색어로, 지금 코스 장소는 빼고 찾는다
    expect(f.calls.single['nearX'], 127.0);
    expect(f.calls.single['queries'], ['조용한 카페']);
    expect(f.calls.single['wish'], '조용한');
    expect(f.calls.single['exclude'] as Set<String>, containsAll(['베이커스트 브라운', '더 클렌체 갤러리']));
  });

  test('밥을 마지막에: 순서만 바꾸고 장소는 찾지 않는다', () async {
    final f = fakeFinder();
    final result = await applyChatEdits(course, const [ChatEditAction(type: 'last', slot: '식사')], find: f.find);
    expect(result.stops.map((s) => s.category), ['카페', '활동', '식사']);
    expect(f.calls, isEmpty);
  });

  test('없는 칸을 넣으면 식사 → 카페 → 활동 순서 자리에, 만나는 곳 근처에서 찾는다', () async {
    final f = fakeFinder();
    final result = await applyChatEdits(
      [_stop('카페', '베이커스트 브라운')],
      const [ChatEditAction(type: 'add', slot: '식사')],
      find: f.find,
      meetX: 126.9,
      meetY: 37.4,
    );
    expect(result.stops.map((s) => s.category), ['식사', '카페']);
    expect(f.calls.single['nearX'], 126.9);
    // 처음 추천 검색어를 쓰도록 비워서 넘긴다
    expect(f.calls.single['queries'], isNull);
  });

  test('바꾸기를 순서보다 나중에 해서 새 앞 장소 근처에서 찾는다', () async {
    final f = fakeFinder();
    await applyChatEdits(
      course,
      const [
        ChatEditAction(type: 'replace', slot: '카페'),
        ChatEditAction(type: 'first', slot: '활동'),
      ],
      find: f.find,
    );
    // 활동 → 식사 → 카페가 되니 카페의 앞 장소는 식사 (좌표는 같지만 호출은 한 번)
    expect(f.calls.single['slot'], '카페');
  });

  test('걸어갈 거리 안에 없으면 그대로 두고 알려 준다', () async {
    final f = fakeFinder(fail: '카페');
    final result = await applyChatEdits(
      course,
      const [ChatEditAction(type: 'replace', slot: '카페', wish: '조용한')],
      find: f.find,
    );
    expect(result.stops.map((s) => s.name), course.map((s) => s.name));
    expect(result.notes.single, contains('조용한 카페'));
  });

  test('한 곳만 남았으면 빼지 않는다', () async {
    final result = await applyChatEdits(
      [_stop('식사', '덕자네방앗간')],
      const [ChatEditAction(type: 'remove', slot: '식사')],
      find: fakeFinder().find,
    );
    expect(result.stops, hasLength(1));
    expect(result.notes, hasLength(1));
  });

  test('이미 있는 칸을 넣으라고 하면 그대로 둔다', () async {
    final f = fakeFinder();
    final result = await applyChatEdits(course, const [ChatEditAction(type: 'add', slot: '카페')], find: f.find);
    expect(result.stops, hasLength(3));
    expect(f.calls, isEmpty);
    expect(result.notes, hasLength(1));
  });

  test('이미 3곳이면 술집을 넣지 않고 한 곳을 빼라고 알려 준다 (최대 3곳)', () async {
    final f = fakeFinder();
    final result = await applyChatEdits(course, const [ChatEditAction(type: 'add', slot: '술집')], find: f.find);
    expect(result.stops.map((s) => s.name), course.map((s) => s.name));
    expect(f.calls, isEmpty);
    expect(result.notes.single, contains('한 곳을 빼야'));
  });

  test('술자리를 피하고 싶은 친구가 있으면 술집은 찾지 않고 그 이유를 알려 준다 (누군지는 밝히지 않음)', () async {
    final f = fakeFinder();
    final result = await applyChatEdits(
      [_stop('식사', '덕자네방앗간'), _stop('카페', '베이커스트 브라운')],
      const [ChatEditAction(type: 'add', slot: '술집')],
      find: f.find,
      barAllowed: false,
    );
    expect(result.stops, hasLength(2));
    expect(f.calls, isEmpty);
    expect(result.notes.single, contains('술자리를 피하고 싶은 친구'));
    expect(result.notes.single, isNot(contains('걸어서')));
  });

  test('활동을 빼고 술집을 넣으면 술집은 2차라 맨 뒤에', () async {
    final f = fakeFinder();
    final result = await applyChatEdits(
      course,
      const [
        ChatEditAction(type: 'add', slot: '술집'),
        ChatEditAction(type: 'remove', slot: '활동'),
      ],
      find: f.find,
    );
    expect(result.stops.map((s) => s.category), ['식사', '카페', '술집']);
    // 앞 장소(카페) 근처에서 찾는다
    expect(f.calls.single['slot'], '술집');
  });

  // 2026-11-24 버그 점검 H2: 가운데 칸을 바꾸면 다음 장소 좌표도 넘겨서 두 구간 모두 걷는 시간을 확인하게 한다
  test('가운데 칸을 바꿀 때 다음 장소 좌표를 넘긴다', () async {
    final f = fakeFinder();
    final c = [_stop('식사', 'A', x: 126.1), _stop('카페', 'B', x: 126.2), _stop('활동', 'C', x: 126.3)];
    await applyChatEdits(c, const [ChatEditAction(type: 'replace', slot: '카페')], find: f.find);
    expect(f.calls.single['nearX'], 126.1);
    expect(f.calls.single['nextX'], 126.3);
  });

  test('맨 뒤 칸을 바꾸면 다음 장소가 없다', () async {
    final f = fakeFinder();
    await applyChatEdits(course, const [ChatEditAction(type: 'replace', slot: '활동')], find: f.find);
    expect(f.calls.single['nextX'], isNull);
  });
}
