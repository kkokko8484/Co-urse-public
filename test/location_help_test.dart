import 'package:course_app/services/location_help.dart';
import 'package:flutter_test/flutter_test.dart';

// 2026-12-10 웹 위치가 막혔을 때 열린 곳에 맞춘 안내
void main() {
  const iosSafari =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1';
  const iosNaver =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 NAVER(inapp; search; 2000; 12.10.3; 15PRO)';
  const iosKakao =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 KAKAOTALK 10.9.0';
  const iosChrome =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 Mobile/15E148 Safari/604.1';
  const androidChrome =
      'Mozilla/5.0 (Linux; Android 14; SM-S921N) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  const androidNaver =
      'Mozilla/5.0 (Linux; Android 14; SM-S921N; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/131.0.0.0 Mobile Safari/537.36 NAVER(inapp; search; 2000; 12.10.3)';
  const androidInstagram =
      'Mozilla/5.0 (Linux; Android 14; SM-S921N; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/131.0.0.0 Mobile Safari/537.36 Instagram 358.0.0.39.94 Android';
  const desktopChrome =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  test('앱 안 브라우저 이름을 알아본다', () {
    expect(LocationHelp.inAppName(iosNaver), '네이버');
    expect(LocationHelp.inAppName(iosKakao), '카카오톡');
    expect(LocationHelp.inAppName(androidInstagram), '인스타그램');
    expect(LocationHelp.inAppName(iosSafari), isNull);
    expect(LocationHelp.inAppName(androidChrome), isNull);
  });

  test('아이폰 사파리: 사이트 설정과 Safari 웹 사이트 위치를 알려 준다', () {
    final help = LocationHelp.forUserAgent(iosSafari);
    expect(help.action, LocationHelpAction.none);
    expect(help.steps.join(), contains('웹 사이트 설정'));
    expect(help.steps.join(), contains('Safari 웹 사이트'));
  });

  test('아이폰 네이버 앱: 네이버 앱 위치 권한과 주소 복사', () {
    final help = LocationHelp.forUserAgent(iosNaver);
    expect(help.action, LocationHelpAction.copyAddress);
    expect(help.steps.first, contains('위치 서비스 → 네이버'));
  });

  test('카카오톡: 기본 브라우저로 열기', () {
    final help = LocationHelp.forUserAgent(iosKakao);
    expect(help.action, LocationHelpAction.openOutsideKakaoTalk);
    expect(help.lead, contains('사파리'));
  });

  test('아이폰 크롬: 폰 설정의 크롬 위치', () {
    final help = LocationHelp.forUserAgent(iosChrome);
    expect(help.steps.join(), contains('크롬'));
    expect(help.steps.join(), isNot(contains('Safari 웹 사이트')));
  });

  test('안드로이드: 앱 안이면 크롬으로 열기, 크롬이면 사이트 권한', () {
    expect(LocationHelp.forUserAgent(androidNaver).action, LocationHelpAction.openInChrome);
    expect(LocationHelp.forUserAgent(androidInstagram).action, LocationHelpAction.openInChrome);
    final chrome = LocationHelp.forUserAgent(androidChrome);
    expect(chrome.action, LocationHelpAction.none);
    expect(chrome.steps.join(), contains('사이트 설정'));
  });

  test('컴퓨터: 자물쇠 안내', () {
    expect(LocationHelp.forUserAgent(desktopChrome).steps.first, contains('자물쇠'));
  });
}
