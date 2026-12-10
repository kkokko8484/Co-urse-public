import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/screens/group_course_edit.dart';
import 'package:course_app/services/group_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GroupStop _g(String category, String name) => GroupStop(
      category: category,
      timeRange: '',
      name: name,
      info: '',
      placeId: name,
      placeUrl: '',
    );

CourseEditProposal _p(
  String user,
  List<GroupStop> stops, {
  int minute = 0,
  List<String>? approvals,
  CourseEditStatus status = CourseEditStatus.open,
  List<GroupStop> baseStops = const [],
  int baseVersion = 0,
}) =>
    CourseEditProposal(
      id: '$user$minute',
      byUserId: user,
      byNickname: user,
      changes: const ['바꿈'],
      title: '코스',
      stops: stops,
      baseVersion: baseVersion,
      baseStops: baseStops,
      approvals: approvals ?? [user],
      rejections: const [],
      status: status,
      createdAt: DateTime(2026, 11, 24, 12, minute),
    );

List<String> _names(List<GroupStop> stops) => [for (final s in stops) s.name];

void main() {
  const merge = GroupService.mergeEdits;
  final v0 = [_g('식사', '토속촌'), _g('카페', '스타벅스'), _g('활동', '서울숲')];
  // A의 카페 수정이 반영된 코스 (1번)
  final v1 = [_g('식사', '토속촌'), _g('카페', '블루보틀'), _g('활동', '서울숲')];

  group('H8: 편집을 연 때의 코스에서 바꾼 칸만 반영한다', () {
    test('B가 v0에서 활동만 바꿨으면, 그사이 반영된 A의 카페 수정을 되돌리지 않는다', () {
      final b = _p('b', [_g('식사', '토속촌'), _g('카페', '스타벅스'), _g('활동', 'N서울타워')], baseStops: v0);
      final result = merge(v1, [b]);
      expect(_names(result.stops), ['토속촌', '블루보틀', 'N서울타워']);
      expect(result.changes, ['활동: 서울숲 → N서울타워 · b']);
      expect(result.conflicts, isEmpty);
    });

    test('그사이 같은 칸이 다르게 바뀌었으면 그 요청은 통째로 빠지고 칸을 알려 준다', () {
      final b = _p('b', [_g('식사', '토속촌'), _g('카페', '테라로사'), _g('활동', 'N서울타워')], baseStops: v0);
      final result = merge(v1, [b]);
      expect(_names(result.stops), _names(v1));
      expect(result.conflicts, {'b0': ['카페']});
    });

    test('다시 얹기: 새 코스 기준으로 바뀐 칸만 담고, 겹치면 빠진다', () {
      final ok = GroupService.rebaseEdit(
        _p('b', [_g('식사', '토속촌'), _g('카페', '스타벅스'), _g('활동', 'N서울타워')], baseStops: v0),
        v1,
        1,
      );
      expect(ok.conflict, isEmpty);
      expect(_names(ok.proposal!.stops), ['토속촌', '블루보틀', 'N서울타워']);
      expect(_names(ok.proposal!.baseStops), _names(v1));
      expect(ok.proposal!.baseVersion, 1);
      expect(ok.proposal!.changes, ['활동: 서울숲 → N서울타워']);

      final clash = GroupService.rebaseEdit(
        _p('b', [_g('식사', '토속촌'), _g('카페', '테라로사'), _g('활동', '서울숲')], baseStops: v0),
        v1,
        1,
      );
      expect(clash.proposal, isNull);
      expect(clash.conflict, ['카페']);
    });

    test('같은 장소로 이미 바뀌었으면 겹친 게 아니라 바꿀 게 없는 것', () {
      final same = GroupService.rebaseEdit(
        _p('b', [_g('식사', '토속촌'), _g('카페', '블루보틀'), _g('활동', '서울숲')], baseStops: v0),
        v1,
        1,
      );
      expect(same.proposal, isNull);
      expect(same.conflict, isEmpty);
    });

    test('바뀐 내용 표시도 칸마다 같은 기준 (describeChanges)', () {
      CourseStop c(String category, String name) =>
          CourseStop(category: category, timeRange: '', name: name, info: '', icon: Icons.place, color: Colors.orange);
      expect(
        describeChanges(v0, [c('카페', '블루보틀'), c('식사', '토속촌'), c('활동', '서울숲')]),
        ['카페: 스타벅스 → 블루보틀', '순서 바꾸기: 카페 → 식사 → 활동'],
      );
      expect(describeChanges(v0, [c('식사', '토속촌'), c('디저트', '케이크집'), c('활동', '서울숲')]),
          ['카페: 스타벅스 → 케이크집']);
    });
  });

  group('H7: 방장 요청은 다른 요청이 찬반 중이어도 바로 반영', () {
    final hostEdit = _p('a', v1, status: CourseEditStatus.accepted, baseStops: v0);
    // 친구는 v0에서 활동을 빼자고 요청해 둔 상태
    final friendEdit = _p('b', [_g('식사', '토속촌'), _g('카페', '스타벅스')], minute: 1, baseStops: v0);

    test('방장 요청만 반영할 것으로 담고, 다른 요청은 찬반 중으로 남긴다', () {
      final round = GroupService.settleEditRound([hostEdit, friendEdit], 3, courseVersion: 0, hostId: 'a');
      expect(round.done, isFalse);
      expect(round.accepted.map((p) => p.byUserId), ['a']);
      expect(round.proposals[1].status, CourseEditStatus.open);
    });

    test('방장을 모르면 예전처럼 다 정해질 때까지 기다린다', () {
      final round = GroupService.settleEditRound([hostEdit, friendEdit], 3, courseVersion: 0);
      expect(round.accepted, isEmpty);
    });

    test('방장 요청이 반영된 뒤 남은 요청은 새 코스 위에 얹혀 다음 반영 때 함께 들어간다', () {
      final applied = merge(v0, [hostEdit], hostId: 'a');
      expect(_names(applied.stops), _names(v1));
      final rebased = GroupService.rebaseEdit(friendEdit, applied.stops, 1);
      expect(_names(rebased.proposal!.stops), ['토속촌', '블루보틀']);
      expect(rebased.proposal!.changes, ['활동 빼기 (서울숲)']);
    });
  });

  group('M14: 같은 칸이 겹치면 방장 요청 → 찬성 수 → 나중에 올린 요청', () {
    final terarosa = [_g('식사', '토속촌'), _g('카페', '테라로사'), _g('활동', '서울숲')];

    test('방장 요청은 찬성이 적어도 이긴다', () {
      final result = merge(
        v0,
        [
          _p('a', terarosa, approvals: ['a']),
          _p('b', v1, minute: 1, approvals: ['b', 'c', 'd']),
        ],
        hostId: 'a',
      );
      expect(result.stops[1].name, '테라로사');
      expect(result.changes, ['카페: 스타벅스 → 테라로사 · a']);
    });

    test('방장 요청이 아니면 찬성한 사람이 많은 쪽', () {
      final result = merge(v0, [
        _p('x', terarosa, approvals: ['x']),
        _p('y', v1, minute: 1, approvals: ['y', 'z']),
      ]);
      expect(result.stops[1].name, '블루보틀');
    });

    test('찬성 수가 같으면 나중에 올린 쪽 (다시 올리면 최신 의도로 본다)', () {
      final result = merge(v0, [
        _p('later', terarosa, minute: 5, approvals: ['later', 'z']),
        _p('earlier', v1, minute: 1, approvals: ['earlier', 'z']),
      ]);
      expect(result.stops[1].name, '테라로사');
    });
  });

  group('M15: 순서만 바꾼 요청도 반영', () {
    test('밥을 마지막에', () {
      final result = merge(v0, [_p('a', [v0[1], v0[2], v0[0]])]);
      expect(_names(result.stops), ['스타벅스', '서울숲', '토속촌']);
      expect(result.changes, ['순서 바꾸기: 카페 → 활동 → 식사 · a']);
    });

    test('순서 바꾸기와 다른 사람의 장소 바꾸기를 함께 반영', () {
      final result = merge(v0, [
        _p('a', [v0[1], v0[2], v0[0]]),
        _p('b', v1, minute: 1),
      ]);
      expect(_names(result.stops), ['블루보틀', '서울숲', '토속촌']);
    });

    test('그사이 순서가 바뀌었으면 순서를 바꾼 요청은 겹쳐서 빠진다', () {
      final reordered = [v0[1], v0[0], v0[2]]; // 카페 → 식사 → 활동이 먼저 반영됨
      final result = merge(reordered, [_p('a', [v0[1], v0[2], v0[0]], baseStops: v0)]);
      expect(result.conflicts['a0'], ['순서']);
      expect(_names(result.stops), _names(reordered));
    });
  });

  group('L8: 합친 코스는 최대 3곳, 한 곳은 남긴다', () {
    final two = [_g('식사', '토속촌'), _g('카페', '스타벅스')];

    test('추가가 겹쳐 4곳이 되면 뒤로 밀린 추가는 빼고 알린다', () {
      final result = merge(two, [
        _p('a', [...two, _g('활동', '서울숲')], approvals: ['a', 'x']),
        _p('b', [...two, _g('술집', '와인바')], minute: 1),
      ]);
      expect(_names(result.stops), ['토속촌', '스타벅스', '서울숲']);
      expect(result.dropped, ['술집']);
      expect(result.changes.last, contains('술집 추가는 코스가 최대 3곳이라 빠졌어요'));
    });

    test('서로 다른 칸을 다 빼서 비면 첫 칸은 남긴다', () {
      final result = merge(two, [
        _p('a', [two[1]]),
        _p('b', [two[0]], minute: 1),
      ]);
      expect(_names(result.stops), ['토속촌']);
      expect(result.changes, ['카페 빼기 (스타벅스) · b', '코스에는 한 곳은 있어야 해서 식사은(는) 남겼어요']);
    });
  });

  group('요청 저장', () {
    test('기준 코스와 빠진 이유가 저장되고, 예전 요청은 비어 있다', () {
      final p = _p('a', v1, baseStops: v0).copyWith(note: '그사이 카페가 먼저 바뀌어서 빠졌어요.');
      final read = CourseEditProposal.fromMap(p.toMap());
      expect(_names(read.baseStops), _names(v0));
      expect(read.note, contains('빠졌어요'));

      final old = CourseEditProposal.fromMap({'id': '1', 'byUserId': 'a', 'stops': [], 'status': 'open'});
      expect(old.baseStops, isEmpty);
      expect(old.note, isEmpty);
    });
  });

  group('고친 코스의 이름 (2026-11-25: 한옥달을 뺐는데 "한옥달에서 즐기는 저녁"이 남았다)', () {
    final session = GroupSession(
      id: 's',
      hostId: 'a',
      title: '모임',
      status: GroupStatus.confirmed,
      situation: null,
      date: DateTime(2026, 11, 30), // 월요일
      startTime: const TimeOfDay(hour: 18, minute: 0),
      durationHours: 4,
      meetingLocation: const SelectedLocation(displayName: '배화여자대학교', address: '서울 종로구 필운대로1길 34', x: 126.97, y: 37.58),
      deadline: null,
      inviteCode: 'ABCDEF',
    );
    // 모임 후보 장소의 정보는 "업종 맨 끝 칸 · 주소"
    GroupStop stop(String category, String name, String kind) => GroupStop(
          category: category,
          timeRange: '',
          name: name,
          info: '$kind · 서울 종로구 필운대로 1',
          placeId: name,
          placeUrl: '',
        );
    final hanokdal = stop('식사', '한옥달', '한식');
    final sweet = stop('카페', '통인스윗', '디저트카페');
    final park = stop('활동', '사직근린공원', '도시근린공원');
    final confirmed = [hanokdal, sweet, park];
    final winner = GroupCandidate(
      id: 'A',
      title: '한옥달에서 즐기는 저녁',
      stops: confirmed,
      satisfaction: const {},
      score: 0,
      walkMinutes: 0,
    );

    test('장소를 빼거나 바꾸면 고친 코스의 느낌으로 다시 짓는다 (만날 곳·가게 이름 없이)', () {
      expect(GroupService.editedTitle(session, winner, [sweet, park]), '디저트와 산책으로 채운 저녁');
      expect(
        GroupService.editedTitle(session, winner, [stop('식사', '옥루몽', '한정식'), sweet, park]),
        '한정식, 디저트, 산책으로 채운 저녁',
      );
    });

    test('순서를 바꿔도 다시 짓고, 처음 코스 그대로면 처음 이름', () {
      expect(GroupService.editedTitle(session, winner, [sweet, hanokdal, park]), '디저트, 한식, 산책으로 채운 저녁');
      expect(GroupService.editedTitle(session, winner, confirmed), '한옥달에서 즐기는 저녁');
    });
  });
}
