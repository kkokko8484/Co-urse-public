import 'package:course_app/models/models.dart';
import 'package:course_app/screens/group_edit_chat_screen.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CourseStop _stop(String category, String name, {String time = ''}) => CourseStop(
      category: category,
      timeRange: time,
      name: name,
      info: '',
      icon: Icons.place,
      color: Colors.orange,
      x: 127.0,
      y: 37.5,
    );

/// 2026-11-24 버그 점검 M4: 채팅으로 칸을 넣거나 바꿀 때 그 자리의 시간대로 장소를 찾는다
void main() {
  /// 찾을 때 받은 장소(시간대 포함)를 기록하는 가짜 검색
  ({ChatStopFinder find, List<CourseStop> asked}) finder() {
    final asked = <CourseStop>[];
    Future<CourseStop?> find(CourseStop stop, Set<String> exclude,
        {double? nearX, double? nearY, double? nextX, double? nextY, List<String>? queries, String wish = ''}) async {
      asked.add(stop);
      return _stop(stop.category, '새 ${stop.category}');
    }

    return (find: find, asked: asked);
  }

  // 칸 순서 → "자리번호 칸" 시간대 (실제로는 CourseApiService.timeSlotsFor)
  List<String> slots(List<String> categories) => [
        for (var i = 0; i < categories.length; i++) '$i번 ${categories[i]}',
      ];

  test('없는 칸을 넣으면 넣을 자리의 시간대로 찾는다 (시작 시각의 정시가 아니라)', () async {
    final f = finder();
    final result = await applyChatEdits(
      [_stop('카페', '베이커스트', time: '18:30 ~ 20:00')],
      const [ChatEditAction(type: 'add', slot: '식사')],
      find: f.find,
      timeSlotsFor: slots,
    );
    expect(result.stops.map((s) => s.category), ['식사', '카페']);
    expect(f.asked.single.timeRange, '0번 식사');
  });

  test('순서를 바꾼 뒤 바꾸는 칸은 바뀐 자리의 시간대로 찾는다', () async {
    final f = finder();
    await applyChatEdits(
      [
        _stop('식사', '덕자네', time: '18:00 ~ 19:30'),
        _stop('카페', '브라운', time: '19:30 ~ 20:30'),
        _stop('활동', '갤러리', time: '20:30 ~ 22:00'),
      ],
      const [
        ChatEditAction(type: 'replace', slot: '카페'),
        ChatEditAction(type: 'first', slot: '활동'),
      ],
      find: f.find,
      timeSlotsFor: slots,
    );
    // 활동 → 식사 → 카페가 되어 카페는 2번 자리
    expect(f.asked.single.timeRange, '2번 카페');
    expect(f.asked.single.name, '브라운');
  });

  test('시간대 계산을 안 넘기면 예전처럼 그대로', () async {
    final f = finder();
    await applyChatEdits(
      [_stop('식사', '덕자네', time: '18:00 ~ 19:30')],
      const [ChatEditAction(type: 'replace', slot: '식사')],
      find: f.find,
    );
    expect(f.asked.single.timeRange, '18:00 ~ 19:30');
  });
}
