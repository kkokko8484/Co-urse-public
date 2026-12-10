import 'package:course_app/services/member_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('새 비밀번호 규칙', () {
    expect(validateNewPassword('abc123'), '비밀번호는 8자 이상이어야 합니다.');
    expect(validateNewPassword('abcdefgh'), '영문과 숫자를 섞어 주세요.');
    expect(validateNewPassword('12345678'), '영문과 숫자를 섞어 주세요.');
    expect(validateNewPassword('abcd 1234'), '비밀번호에는 빈칸을 넣을 수 없어요.');
    expect(validateNewPassword('aaaa1111'), '더 다양한 글자를 섞어 주세요.');
    expect(validateNewPassword('minsu2026!', email: 'minsu@example.com'), '이메일 아이디가 들어가지 않게 적어 주세요.');
    expect(validateNewPassword('course2026', email: 'minsu@example.com'), isNull);
  });
}
