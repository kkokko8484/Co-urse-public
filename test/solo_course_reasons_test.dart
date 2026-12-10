import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_course_reasons.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/solo_course_reasons.dart';
import 'package:course_app/services/visit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-09 상황별 추천 결과의 'AI가 이렇게 짠 이유' 띠·창·배지 (모임 대기실 가독성 C안을 상황별에도)
/// 안내 문장은 CourseApiService가 만드는 말 그대로 받아 이유·주의로 나눈다.
void main() {
  CourseStop stop(String category, String name, {String verified = ''}) => CourseStop(
        category: category,
        timeRange: '18:00 ~ 19:00',
        name: name,
        info: '$category · 서울',
        icon: Icons.place,
        color: Colors.orange,
        verified: verified,
      );

  RecommendedCourse course({
    String notice = '',
    String summary = '',
    bool ai = true,
    List<String> skipped = const [],
    List<CourseStop>? stops,
  }) =>
      RecommendedCourse(
        headerTitle: '코스',
        stops: stops ?? [stop('식사', '밥집'), stop('디저트', '케이크집'), stop('활동', '공방')],
        estimatedDuration: '3시간',
        detail: const PlaceDetail(
          category: '',
          rating: 0,
          reviewCount: 0,
          description: '',
          hours: '',
          menu: '',
          priceRange: '',
          facility: '',
          icon: Icons.place,
          color: Colors.white,
        ),
        summary: summary,
        aiGenerated: ai,
        notice: notice,
        skippedPlaces: skipped,
      );

  KakaoPlace place(String name, String category) => KakaoPlace(
        id: name,
        name: name,
        categoryName: category,
        addressName: '서울',
        roadAddressName: '',
        phone: '',
        placeUrl: '',
        x: 127.0,
        y: 37.5,
        distance: 0,
      );

  test('안내 줄마다 짧은 제목을 붙이고, 코스를 바꾼 이유를 먼저 늘어놓는다', () {
    final c = course(
      notice: [
        '잠깐 들르기 좋은 셀프사진관은 코스 가까이에서 찾지 못했어요',
        '이 동네는 가게가 적어서 조금 멀리까지 찾았어요',
        '비 예보(80%)가 있어서 활동은 실내로 골랐어요. 우산을 챙기세요',
        CourseApiService.missingSlotsNotice(['카페'], 15),
        '식사는 근처에 다른 곳이 없어서 같은 곳을 다시 넣었어요',
        '밤 늦게는 연 카페가 적어서 카페 대신 술집을 넣었어요',
        '영화는 2시간쯤 걸려서 이번 코스 시간에는 넣지 못했어요. 함께 보낼 시간을 늘리면 넣을 수 있어요',
        '처음 보는 안내',
      ].join('\n'),
      skipped: ['모퉁이 디저트', '작은 술집'],
    );
    final reasons = SoloCourseReasons.reasonsOf(c);
    expect([for (final r in reasons) r.title], [
      '비 예보라 실내로',
      '카페 대신 술집으로',
      '카페는 빼고',
      '영화는 못 넣음',
      '조금 멀리까지 찾음',
      '같은 곳 다시 넣음',
      '지난번 아쉬웠던 곳 뺌',
      '잠깐 들를 곳',
      '알아 둘 것',
    ]);
    // 설명은 원래 안내 문장 그대로
    expect(reasons[2].text, CourseApiService.missingSlotsNotice(['카페'], 15));
    final skipped = reasons.firstWhere((r) => r.kind == CourseReasonKind.skipped);
    expect(skipped.text, VisitRules.skippedNotice(['모퉁이 디저트', '작은 술집']));
    expect(skipped.actionLabel, '관리');
    // 띠 아랫줄은 코스를 바꾼 이유 두 개
    expect(SoloCourseReasons.preview(c, reasons), '비 예보라 실내로 · 카페 대신 술집으로');
    // 이유뿐이면 주의는 없다
    expect(SoloCourseReasons.cautionsOf(c, dietary: false), isEmpty);
  });

  test('고른 음식·활동 대신 넣은 곳은 그 칸 카드에 회색 배지', () {
    final c = course(
      notice: [
        '근처에서 브런치 가게를 찾지 못해서 다른 양식 가게로 골랐어요',
        '밤에는 전시·공방 장소가 대부분 닫아서 그 시간에 갈 수 있는 곳으로 골랐어요',
      ].join('\n'),
    );
    final reasons = SoloCourseReasons.reasonsOf(c);
    expect([for (final r in reasons) r.title], ['고른 음식 대신 넣은 곳', '고른 활동 대신 넣은 곳']);
    expect(SoloCourseReasons.preview(c, reasons), '대신 고른 음식 · 대신 넣은 활동');
    final badges = SoloCourseReasons.badgesFor(c.stops, reasons, const []);
    expect(badges[0], [(label: '대신 넣은 곳', warn: false)]);
    expect(badges[1], isEmpty);
    expect(badges[2], [(label: '대신 넣은 곳', warn: false)]);

    for (final line in [
      '근처에서 고른 음식(한식, 일식)을 찾지 못해서 다른 음식으로 골랐어요',
      '근처에 스케이트장이 없어서 같은 운동 중에서 볼링장으로 골랐어요',
      '근처에서 고른 활동(방탈출)을 찾지 못해서 다른 활동으로 골랐어요',
    ]) {
      expect(SoloCourseReasons.reasonsOf(course(notice: line)).single.kind, CourseReasonKind.swap, reason: line);
    }
  });

  test('1순위 대신 다른 순위 음식이면 몇 순위인지 배지로', () {
    final second = SoloCourseReasons.reasonsOf(
      course(notice: '1순위 양식 브런치 가게가 근처에 마땅치 않아 2순위인 한식 가게로 골랐어요'),
    ).single;
    expect(second.title, '1순위 대신 2순위 음식');
    expect(second.badge, '2순위 음식');
    final typed = SoloCourseReasons.reasonsOf(
      course(notice: '1순위 양식 가게가 근처에 마땅치 않아 직접 적은 칼국수 가게로 골랐어요'),
    ).single;
    expect(typed.title, '1순위 대신 직접 적은 음식');
  });

  test('주의는 이유와 따로: 웨이팅·영업시간·예산은 그곳에, 알레르기는 먹는 곳마다 주황 배지', () {
    final stops = [
      stop('식사', '줄서는집', verified: '평점 4.5(120) · ${CourseApiService.busyLabel}'),
      stop('디저트', '케이크집', verified: CourseApiService.overBudgetLabel),
      stop('활동', '공방', verified: CourseApiService.hoursUnknownLabel),
    ];
    final c = course(
      stops: stops,
      notice: [
        '근처에 다른 곳이 없어서 웨이팅 후기가 많은 줄서는집이 들어갔어요',
        '영업시간을 확인하지 못한 곳이 있어요. 가기 전에 꼭 확인해 주세요',
        '근처에 예산에 맞는 카페가 없어서 예산보다 비쌀 수 있는 곳을 넣었어요',
      ].join('\n'),
    );
    final reasons = SoloCourseReasons.reasonsOf(c);
    expect(reasons, isEmpty);
    final cautions = SoloCourseReasons.cautionsOf(c, dietary: true);
    expect([for (final r in cautions) r.title], ['웨이팅이 길 수 있어요', '영업시간 확인', '예산보다 비쌀 수 있어요', '알레르기 확인']);
    expect(cautions.last.text, SoloCourseReasons.dietaryText);
    final badges = SoloCourseReasons.badgesFor(stops, reasons, cautions);
    expect(badges[0], [(label: '웨이팅 많음', warn: true), (label: '알레르기 확인', warn: true)]);
    // 디저트 가게도 카페 칸이라 먹는 곳
    expect(badges[1], [(label: '예산 넘을 수 있음', warn: true), (label: '알레르기 확인', warn: true)]);
    expect(badges[2], [(label: '영업시간 확인', warn: true)]);
    // 주의는 띠 미리 보기에 넣지 않는다
    expect(SoloCourseReasons.preview(c, reasons), '');
  });

  test('바뀐 시간에 닫았을 수 있는 곳은 이름으로, 확인한 정보가 없는 예산 주의는 안내에 적힌 칸으로', () {
    final c = course(
      notice: [
        '밥집·공방은 바뀐 시간에 문을 닫았을 수 있어요. 가기 전에 영업시간을 확인해 주세요',
        '근처에 예산에 맞는 식사가 없어서 예산보다 비쌀 수 있는 곳을 넣었어요',
      ].join('\n'),
    );
    final cautions = SoloCourseReasons.cautionsOf(c, dietary: false);
    final badges = SoloCourseReasons.badgesFor(c.stops, const [], cautions);
    expect(badges[0], [(label: '영업시간 확인', warn: true), (label: '예산 넘을 수 있음', warn: true)]);
    expect(badges[1], isEmpty);
    expect(badges[2], [(label: '영업시간 확인', warn: true)]);
  });

  test('추천 엔진이 만든 안내 문장을 그대로 알아본다 (courseNotices)', () {
    final data = CourseFlowData(mode: FlowMode.solo)..avoidFactors.add('웨이팅이 긴 곳');
    final meal = place('줄서는집', '음식점 > 한식');
    final bar = place('작은 술집', '음식점 > 술집 > 호프,요리주점');
    final lines = CourseApiService.courseNotices(
      data,
      chosen: [('식사', meal), ('술집', bar)],
      checkedInfo: (p) => p == meal
          ? '${CourseApiService.busyLabel} · ${CourseApiService.hoursUnknownLabel}'
          : CourseApiService.overBudgetLabel,
    );
    final c = course(notice: lines.join('\n'), stops: [stop('식사', '줄서는집'), stop('술집', '작은 술집')]);
    final reasons = SoloCourseReasons.reasonsOf(c);
    final cautions = SoloCourseReasons.cautionsOf(c, dietary: false);
    expect([for (final r in reasons) r.title], ['카페 대신 술집으로']);
    expect([for (final r in cautions) r.title], ['웨이팅이 길 수 있어요', '영업시간 확인', '예산보다 비쌀 수 있어요']);
    expect(reasons.where((r) => r.kind == CourseReasonKind.other), isEmpty);
  });

  test('이유가 없으면 띠 아랫줄은 AI 한 줄 소개, 그것도 없으면 빈 글자', () {
    final summary = course(summary: '비 오는 날 실내에서 즐기는 강남 코스예요');
    expect(SoloCourseReasons.preview(summary, const []), '비 오는 날 실내에서 즐기는 강남 코스예요');
    expect(SoloCourseReasons.hasAny(summary, const [], const []), isTrue);
    final empty = course();
    expect(SoloCourseReasons.preview(empty, const []), '');
    expect(SoloCourseReasons.hasAny(empty, const [], const []), isFalse);
  });

  test('AI가 짜지 않은 코스는 띠 제목에 AI를 쓰지 않는다', () {
    expect(SoloCourseReasons.titleFor(course()), GroupCourseReasons.title);
    expect(SoloCourseReasons.titleFor(course(ai: false)), SoloCourseReasons.plainTitle);
  });
}
