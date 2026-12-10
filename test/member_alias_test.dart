import 'package:course_app/services/member_alias.dart';
import 'package:flutter_test/flutter_test.dart';

/// 모임 AI에게 이름 대신 번호로 알리고, 답의 번호를 이름으로 되돌리기 (2026-12-09 개인정보)
void main() {
  final alias = MemberAlias(['u1', 'u2', 'u3', 'u4'], {'u1': '준호', 'u2': '서연', 'u3': '하늘', 'u4': 'Mina'});

  group('번호', () {
    test('들어온 순서대로 m1, m2 …', () {
      expect(alias.label('u1'), 'm1');
      expect(alias.label('u3'), 'm3');
      expect(alias.label('모르는 사람'), '참여자');
      expect(alias.userIdOf('m2'), 'u2');
      expect(alias.userIdOf('m9'), isNull);
    });
  });

  group('직접 쓴 말 속 이름 가리기', () {
    test('이름 + 조사·호칭은 번호로', () {
      expect(alias.mask('준호 생일이라 케이크 먹고 싶어'), 'm1 생일이라 케이크 먹고 싶어');
      expect(alias.mask('서연이가 새우 알레르기 있어요'), 'm2이가 새우 알레르기 있어요');
      expect(alias.mask('준호가 매운 거 못 먹어요, 서연이랑 같이'), 'm1가 매운 거 못 먹어요, m2이랑 같이');
      expect(alias.mask('준호님은 술 안 마셔요'), 'm1님은 술 안 마셔요');
      expect(alias.mask('준호생일 축하'), 'm1생일 축하');
      expect(alias.mask('Mina랑 같이'), 'm4랑 같이');
      expect(alias.mask('(준호) 땅콩 알레르기'), '(m1) 땅콩 알레르기');
    });

    test('다른 낱말의 일부면 그대로', () {
      expect(alias.mask('하늘공원 가고 싶어요'), '하늘공원 가고 싶어요');
      expect(alias.mask('준호네집 근처'), '준호네집 근처');
      expect(alias.mask('김준호'), '김준호');
      expect(alias.mask('Minari 먹고 싶어'), 'Minari 먹고 싶어');
      expect(alias.mask(''), '');
    });

    test('바꿀 말을 정하면 그 말로 (메모 읽기용)', () {
      expect(alias.mask('준호가 새우 알레르기', replacement: '친구'), '친구가 새우 알레르기');
    });

    test('한 글자 이름은 그대로, 같은 이름 두 사람은 번호 대신 참여자', () {
      final same = MemberAlias(['a', 'b', 'c'], {'a': '봄', 'b': '민지', 'c': '민지'});
      expect(same.mask('봄이라 꽃 보고 싶어요'), '봄이라 꽃 보고 싶어요');
      expect(same.mask('민지가 고기 좋아해요'), '참여자가 고기 좋아해요');
    });
  });

  group('AI 답의 번호를 이름으로', () {
    test('조사는 이름에 맞게', () {
      expect(alias.restore('m1과 m2 모두 좋아하는 코스'), '준호와 서연 모두 좋아하는 코스');
      expect(alias.restore('m2는 조용한 자리를 원했어요'), '서연은 조용한 자리를 원했어요');
      expect(alias.restore('m1이 고른 양식'), '준호가 고른 양식');
      expect(alias.restore('m2를 위해 넣었어요'), '서연을 위해 넣었어요');
      expect(alias.restore('m1이랑 m2랑'), '준호랑 서연이랑');
      expect(alias.restore('m3으로'), '하늘로'); // ㄹ 받침은 '로'
      expect(alias.restore('주인공 m2예요'), '주인공 서연이에요');
      expect(alias.restore('m1이에요'), '준호예요');
      expect(alias.restore('m2와의 약속'), '서연과의 약속');
    });

    test('조사가 안 바뀌는 말·호칭', () {
      expect(alias.restore('m1의 생일'), '준호의 생일');
      expect(alias.restore('m2도 좋아해요'), '서연도 좋아해요');
      expect(alias.restore('m1님이 고른'), '준호님이 고른');
      expect(alias.restore('m2에게 맞아요'), '서연에게 맞아요');
    });

    test('한글로 끝나지 않는 이름은 AI 조사 그대로', () {
      expect(alias.restore('m4는 좋아해요'), 'Mina는 좋아해요');
    });

    test('번호가 아닌 것은 그대로', () {
      expect(alias.restore('300m 걸어요'), '300m 걸어요');
      expect(alias.restore('m9는 없어요'), 'm9는 없어요');
      expect(alias.restore('mm1'), 'mm1');
      expect(alias.restore('양식이 맞아요'), '양식이 맞아요');
      expect(alias.restore(''), '');
    });

    test('가린 말을 되돌리면 원래 말', () {
      for (final s in ['준호 생일이라', '서연이가 새우 알레르기', '준호님은 술 안 마셔요', '서연이랑 준호랑']) {
        expect(alias.restore(alias.mask(s)), s);
      }
    });
  });
}
