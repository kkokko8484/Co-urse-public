import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/consent_service.dart';
import 'package:course_app/services/member_profile.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-02 회원가입: 실명으로 가입하고, 실명·취향이 있어야 가입이 끝난다 (docs/specs/member_signup.md)
/// 2026-12-03: 예전 설문(분위기 등)으로 고른 취향은 새 설문으로 한 번 다시 골라야 가입이 끝난 것으로 본다.
/// 2026-12-08 보안 점검: 지금 문구로 개인정보 동의까지 해야 가입이 끝난다
final _consent = {'version': ConsentService.currentVersion, 'agreedAt': Timestamp.fromDate(DateTime(2026, 12, 8))};

void main() {
  group('실명 확인', () {
    test('한글 실명, 영문 이름은 받는다', () {
      expect(validateRealName('김민진'), isNull);
      expect(validateRealName('남궁민수'), isNull);
      expect(validateRealName('이윤'), isNull);
      expect(validateRealName('Minjin Kim'), isNull);
      expect(validateRealName('  김민진  '), isNull, reason: '앞뒤 빈칸은 지우고 본다');
    });

    test('비었거나 한 글자면 안내한다', () {
      expect(validateRealName(null), '이름을 입력해 주세요.');
      expect(validateRealName('   '), '이름을 입력해 주세요.');
      expect(validateRealName('김'), '이름을 두 글자 이상 적어 주세요.');
    });

    test('숫자·기호·이모지·자음만 쓴 닉네임은 받지 않는다', () {
      for (final nickname in ['민진123', '코스왕!', '민진😀', 'ㅋㅋ', '김ㅁㅈ', 'min_jin']) {
        expect(validateRealName(nickname), '실명을 한글이나 영문으로 적어 주세요.', reason: nickname);
      }
    });

    test('20자를 넘으면 안내한다', () {
      expect(validateRealName('A' * 20), isNull);
      expect(validateRealName('A' * 21), '이름은 20자까지 적을 수 있어요.');
    });

    test('저장할 때는 앞뒤 빈칸을 지우고 가운데 빈칸은 하나로', () {
      expect(normalizeRealName('  Minjin   Kim '), 'Minjin Kim');
      expect(normalizeRealName('김민진'), '김민진');
    });
  });

  group('화면에 보일 이름', () {
    test('실명이 있으면 실명, 없으면 예전 닉네임', () {
      expect(displayNameOf({'name': '김민진', 'nickname': '코스왕'}), '김민진');
      expect(displayNameOf({'nickname': '코스왕'}), '코스왕');
      expect(displayNameOf({'name': '  ', 'nickname': '코스왕'}), '코스왕');
      expect(displayNameOf({}), isNull);
      expect(displayNameOf(null), isNull);
    });
  });

  group('가입 상태', () {
    test('실명과 취향이 둘 다 있어야 가입이 끝난 것', () {
      // 지금 설문으로 고른 취향 (저장할 때 설문 모양 번호를 같이 적는다)
      final complete = MemberProfileStatus.of({
        'name': '김민진',
        'consent': _consent,
        'preferences': {
          'version': UserPreferences.currentVersion,
          'foodTypes': ['한식'],
          'conditions': ['식사:단체석'],
          'priorities': ['가성비'],
          'budget': '1~2만원',
        },
      });
      expect(complete.isComplete, isTrue);
      expect(complete.needsPreferences, isFalse);

      // 구글·카카오로 처음 로그인한 직후 (회원 문서에 이름·취향이 아직 없다)
      final social = MemberProfileStatus.of({'email': 'a@b.c', 'profileImage': null});
      expect(social.hasName, isFalse);
      expect(social.hasPreferences, isFalse);
      expect(social.isComplete, isFalse);

      // 이메일 가입 직후 (이름은 가입 화면에서 받았고, 취향은 아직)
      final email = MemberProfileStatus.of({'name': '김민진', 'nickname': '김민진'});
      expect(email.hasName, isTrue);
      expect(email.hasPreferences, isFalse);

      // 예전 계정: 닉네임만 있고 실명이 없으면 실명을 다시 받는다
      final old = MemberProfileStatus.of({
        'nickname': '코스왕',
        'preferences': {'moods': ['조용한']},
      });
      expect(old.hasName, isFalse);
      expect(old.hasPreferences, isTrue);

      // 회원 문서가 아예 없을 때
      expect(MemberProfileStatus.of(null).isComplete, isFalse);
    });

    test('예전 설문(분위기)으로 고른 취향만 있으면 새 설문으로 다시 골라야 가입이 끝난 것', () {
      final old = MemberProfileStatus.of({
        'name': '김민진',
        'preferences': {
          'foodTypes': ['한식', '퓨전'],
          'moods': ['조용한'],
          'activities': ['게임·오락'],
          'priorities': ['가성비'],
          'budget': '~1만원',
          'dietaryRestrictions': ['갑각류'],
          'dietaryNote': '오이',
        },
      });
      expect(old.hasName, isTrue);
      expect(old.hasPreferences, isTrue);
      expect(old.preferencesOutdated, isTrue);
      expect(old.needsPreferences, isTrue);
      expect(old.isComplete, isFalse);

      // 다시 고를 때 채울 값: 예전 답을 새 설문 모양으로 옮긴 것 (못 먹는 음식·알레르기는 잃지 않는다)
      final saved = old.preferences!;
      expect(saved.foodTypes, ['한식', '아시아']);
      expect(saved.activities, ['놀이']);
      expect(saved.priorities, ['가성비']);
      expect(saved.budget, '1~2만원');
      expect(saved.dietaryRestrictions, ['갑각류']);
      expect(saved.dietaryNote, '오이');
      expect(saved.conditions, isEmpty, reason: '예전 분위기는 칸별 자리 조건과 뜻이 달라서 옮기지 않는다');

      // 실명도 없는 예전 계정은 이름과 취향 둘 다
      final oldNickname = MemberProfileStatus.of({
        'nickname': '코스왕',
        'preferences': {'moods': ['조용한']},
      });
      expect(oldNickname.hasName, isFalse);
      expect(oldNickname.needsPreferences, isTrue);
    });

    test('새 설문으로 저장한 취향은 번호가 없어도 자리 조건 칸이 있으면 지금 것으로 본다', () {
      // 설문 모양 번호를 저장하기 전에 새 설문으로 저장한 취향 (자리 조건을 안 골라도 빈 칸이 저장된다)
      final noVersion = MemberProfileStatus.of({
        'name': '김민진',
        'consent': _consent,
        'preferences': {'foodTypes': ['한식'], 'conditions': <String>[], 'budget': '1~2만원'},
      });
      expect(noVersion.preferencesOutdated, isFalse);
      expect(noVersion.isComplete, isTrue);

      expect(UserPreferences.isCurrentMap({'version': UserPreferences.currentVersion}), isTrue);
      expect(UserPreferences.isCurrentMap({'version': 1, 'moods': ['조용한']}), isFalse);
      expect(UserPreferences.isCurrentMap({'moods': ['조용한']}), isFalse);
      // 새 설문으로 저장하는 값에는 늘 자리 조건 칸이 있다
      expect(UserPreferences.isCurrentMap(const UserPreferences().toMap()), isTrue);
    });
  });
}
