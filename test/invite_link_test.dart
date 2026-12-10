import 'package:course_app/services/invite_link_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 카카오톡 초대 카드: 버튼 주소에서 초대 코드 꺼내기, 카드 내용
void main() {
  test('버튼이 연 주소에서 초대 코드', () {
    expect(InviteLinkService.inviteCodeOf('kakao7467af://kakaolink?invite=WKXYMT'), 'WKXYMT');
    expect(InviteLinkService.inviteCodeOf('kakao7467af://kakaolink?invite=wkxymt'), 'WKXYMT');
    expect(InviteLinkService.inviteCodeOf('kakao7467af://kakaolink?invite=ABC'), isNull);
    expect(InviteLinkService.inviteCodeOf('kakao7467af://kakaolink?other=1'), isNull);
    expect(InviteLinkService.inviteCodeOf(null), isNull);
  });

  test('카드: 참여 버튼이 초대 코드를 담고, 본문에도 코드가 있고, 200자를 넘지 않는다', () {
    final card = InviteLinkService.inviteTemplate(
      title: '11/20 서울명예도로 가벼운 모임',
      schedule: '11월 20일 (금) 18:00 ~ 21:00',
      place: '서울명예도로 끼리끼리5길',
      code: 'WKXYMT',
    );
    expect(card.buttons!.single.title, 'Co:urse에서 참여하기');
    expect(card.buttons!.single.link.androidExecutionParams, {'invite': 'WKXYMT'});
    expect(card.text, contains('초대 코드 WKXYMT'));
    expect(card.text, contains('📍 서울명예도로 끼리끼리5길'));

    final long = InviteLinkService.inviteTemplate(title: '가' * 300, schedule: 's', code: 'WKXYMT');
    expect(long.text.length, lessThanOrEqualTo(200));
  });
}
