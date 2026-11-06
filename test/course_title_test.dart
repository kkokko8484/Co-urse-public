import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CourseFlowData _data({
  String? place,
  String address = '',
  List<String> who = const [],
  String? situation,
  List<String> activities = const [],
  int hour = 18,
  DateTime? date,
  FlowMode mode = FlowMode.solo,
  List<FriendInfo>? friends,
}) {
  final d = CourseFlowData(mode: mode, friends: friends)
    ..startTime = TimeOfDay(hour: hour, minute: 0)
    ..date = date ?? DateTime(2026, 11, 18) // 수요일
    ..situation = situation;
  if (place != null) {
    d.meetingLocation = SelectedLocation(displayName: place, address: address, x: 127, y: 37.5);
  }
  d.withWhom.addAll(who);
  d.activities.addAll(activities);
  return d;
}

void main() {
  test('합의한 예시', () {
    expect(CourseTitle.build(_data(place: '배화여자대학교', who: ['혼자'])), '배화여대에서 혼자 보내는 저녁');
    expect(CourseTitle.build(_data(place: '성수동', who: ['연인'], situation: '기념일')),
        '성수동에서 연인과 보내는 기념일');
    expect(
        CourseTitle.build(
            _data(place: '강남역', who: ['친구'], hour: 15, date: DateTime(2026, 11, 21))), // 토요일
        '강남역에서 친구와 보내는 주말 오후');
    expect(
        CourseTitle.build(_data(
          place: '홍대',
          situation: '생일',
          mode: FlowMode.friends,
          friends: const [FriendInfo('민지'), FriendInfo('수아'), FriendInfo('지호'), FriendInfo('나', isMe: true)],
        )),
        '홍대에서 4명이 함께하는 생일');
  });

  test('활동을 하나만 고르면 동사로', () {
    expect(CourseTitle.build(_data(place: '성수동', who: ['연인'], activities: ['쇼핑'], hour: 14)),
        '성수동에서 연인과 쇼핑하는 오후');
    expect(CourseTitle.build(_data(place: '성수동', who: ['연인'], activities: ['쇼핑', '전시'], hour: 14)),
        '성수동에서 연인과 보내는 오후');
  });

  test('소개팅은 누구와를 빼고', () {
    expect(CourseTitle.build(_data(place: '성수동', who: ['소개팅'])), '성수동에서의 소개팅');
  });

  test('정보가 빠져도 이름이 비지 않음', () {
    expect(CourseTitle.build(_data()), '저녁 코스');
    expect(CourseTitle.build(_data(who: ['연인'], situation: '기념일')), '연인과 보내는 기념일');
    expect(CourseTitle.build(_data(place: '성수동', hour: 10)), '성수동에서 보내는 브런치');
  });

  test('길면 동네(구)로 줄임', () {
    final title = CourseTitle.build(_data(
      place: '신세계사이먼파주프리미엄아울렛',
      address: '경기 파주시 탄현면 필승로 200',
      who: ['부모님'],
      situation: '활동적인 날',
    ));
    expect(title.length, lessThanOrEqualTo(CourseTitle.maxLength));
    expect(title, '파주시에서 부모님과 활동적인 하루');
  });
}
