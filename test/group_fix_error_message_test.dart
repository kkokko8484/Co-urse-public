import 'dart:async';

import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-24 버그 점검 H11: 오류는 한국어로, 영어 원문은 보여 주지 않는다
void main() {
  bool hasHangul(String text) => RegExp('[가-힣]').hasMatch(text);

  test('Firestore 오류는 종류별 한국어 안내', () {
    final offline = groupErrorMessage(
      FirebaseException(plugin: 'cloud_firestore', code: 'unavailable', message: 'The service is currently unavailable.'),
    );
    expect(offline, contains('인터넷 연결'));
    expect(offline, isNot(contains('unavailable')));

    final denied = groupErrorMessage(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
    expect(hasHangul(denied), isTrue);
    expect(denied, isNot(contains('permission')));

    final other = groupErrorMessage(FirebaseException(plugin: 'cloud_firestore', code: 'internal', message: 'boom'));
    expect(other, '문제가 생겼어요. 잠시 후 다시 시도해 주세요.');
  });

  test('시간 제한이 지나면 연결을 확인하라고 안내', () {
    expect(groupErrorMessage(TimeoutException('late')), contains('인터넷 연결'));
  });

  test('로그인 연결 오류도 한국어', () {
    final text = groupErrorMessage(FirebaseAuthException(code: 'network-request-failed'));
    expect(text, contains('인터넷 연결'));
  });

  test('우리가 쓴 안내는 그대로, 영어 원문은 숨긴다', () {
    expect(groupErrorMessage(Exception('바뀐 곳이 없어요.')), '바뀐 곳이 없어요.');
    expect(groupErrorMessage(const NoCandidatesException()), contains('식당을 찾지 못했어요'));
    expect(groupErrorMessage(StateError('Bad state: no element')), '문제가 생겼어요. 잠시 후 다시 시도해 주세요.');
  });
}
