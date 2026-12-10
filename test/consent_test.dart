// 개인정보 동의 (2026-12-08 보안 점검)
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:course_app/data/privacy_policy.dart';
import 'package:course_app/services/consent_service.dart';
import 'package:course_app/services/member_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 8);

  test('동의 기록이 없으면 지금 문구로 동의하지 않은 것', () {
    final status = ConsentStatus.fromUserData({'name': '홍길동'});
    expect(status.isCurrent, isFalse);
    expect(status.health, isFalse);
    expect(status.noticeDue(now), isFalse);
  });

  test('지금 판으로 동의했으면 통과, 1년이 지나면 다시 알린다', () {
    final agreed = DateTime(2025, 12, 1);
    final status = ConsentStatus.fromUserData({
      'consent': {
        'version': ConsentService.currentVersion,
        'agreedAt': Timestamp.fromDate(agreed),
        'health': true,
      },
    });
    expect(status.isCurrent, isTrue);
    expect(status.health, isTrue);
    expect(status.noticeDue(now), isTrue);
    expect(status.copyWith(noticedAt: now).noticeDue(now), isFalse);
  });

  test('예전 판 동의는 다시 받는다', () {
    final status = ConsentStatus.fromUserData({
      'consent': {'version': 0, 'agreedAt': Timestamp.fromDate(now)},
    });
    expect(status.isCurrent, isFalse);
  });

  test('가입 상태: 이름·취향이 있어도 동의가 없으면 가입이 안 끝난 것', () {
    final data = {
      'name': '홍길동',
      'preferences': {'version': 2, 'foodTypes': ['한식'], 'conditions': <String>[]},
    };
    final before = MemberProfileStatus.of(data);
    expect(before.needsConsent, isTrue);
    expect(before.isComplete, isFalse);
    final after = MemberProfileStatus.of({
      ...data,
      'consent': {'version': ConsentService.currentVersion, 'agreedAt': Timestamp.fromDate(now), 'health': false},
    });
    expect(after.needsConsent, isFalse);
  });

  test('처리방침: 필수·선택(건강 정보)·보관 기간·이메일 안 모음이 들어 있다', () {
    final text = PrivacyPolicy.sections.expand((s) => s.lines).join('\n');
    expect(text, contains('[선택] 건강 정보'));
    expect(text, contains('30일 뒤 자동으로 지웁니다'));
    expect(text, contains('이메일 주소는 로그인 서비스'));
    expect(text, contains('1년'));
  });
}
