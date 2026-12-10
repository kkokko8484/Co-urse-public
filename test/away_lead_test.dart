import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/ride_legs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

StartPlace _shop(double x, double y, {bool away = true}) => StartPlace(
      id: '1', name: '고른 가게', categoryName: '음식점 > 한식', categoryGroupCode: 'FD6',
      addressName: '', roadAddressName: '', phone: '', placeUrl: '', x: x, y: y, away: away,
    );

CourseFlowData _flow(TransportMode mode, StartPlace shop) => CourseFlowData(mode: FlowMode.friends)
  ..date = DateTime(2026, 12, 19)
  ..startTime = const TimeOfDay(hour: 12, minute: 0)
  ..durationHours = 4
  ..transportMode = mode
  ..meetingLocation = const SelectedLocation(displayName: '만나는 곳', address: '', x: 126.9236, y: 37.5571)
  ..startPlace = shop
  ..courseSlots.addAll(['식사', '카페']);

void main() {
  test('고른 가게가 걸어서 15분쯤 떨어져 있으면 그만큼 늦게 시작', () {
    final flow = _flow(TransportMode.walk, _shop(126.9236, 37.5655)); // 북쪽 약 930m
    final lead = RideLegs.awayLead(flow);
    expect(lead, greaterThan(0));
    expect(CourseApiService().timeSlotsFor(flow, ['식사', '카페']).first, isNot(startsWith('12:00')));
  });

  test('바로 옆 가게거나 직접 고른 가게가 아니면 비우지 않는다', () {
    expect(RideLegs.awayLead(_flow(TransportMode.walk, _shop(126.9238, 37.5573))), 0);
    expect(RideLegs.awayLead(_flow(TransportMode.walk, _shop(126.9236, 37.5655, away: false))), 0);
  });

  test('먼 가게까지 대중교통이면 탈것 시간만큼, 장소 사이 탈것은 다시 넣지 않는다', () {
    final flow = _flow(TransportMode.transit, _shop(127.0560, 37.5445)); // 성수
    expect(RideLegs.awayIsRide(flow), isTrue);
    expect(RideLegs.awayLead(flow), greaterThan(15));
  });
}
