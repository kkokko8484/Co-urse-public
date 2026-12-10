/// 웹에서 위치가 막혔을 때, 열린 곳(브라우저·앱 안 브라우저·기기)에 맞춰 푸는 방법을 고른다 (2026-12-10).
///
/// 브라우저는 '거부'라는 사실만 알려 주고 어디서 막혔는지(사이트·브라우저 앱·폰 전체)는 알려 주지 않는다.
/// 그래서 가장 흔한 곳부터 차례로 보여 준다. 열린 곳은 userAgent로만 가늠한다.
library;

/// 안내 창 아래 버튼이 할 일
enum LocationHelpAction {
  /// 버튼 없음 (설정에서 직접 바꾸기)
  none,

  /// 카카오톡 안 브라우저 → 기본 브라우저(사파리·크롬)로 다시 열기 (카카오톡이 지원하는 주소)
  openOutsideKakaoTalk,

  /// 안드로이드 앱 안 브라우저 → 크롬으로 다시 열기 (intent 주소)
  openInChrome,

  /// 아이폰 앱 안 브라우저(네이버 등) → 사파리로 넘길 방법이 없어 주소를 복사해 사파리에 붙여 넣게 한다
  copyAddress,
}

class LocationHelp {
  /// 창 제목
  final String title;

  /// 첫 줄 설명
  final String lead;

  /// 차례로 해 볼 것 (한 줄에 하나)
  final List<String> steps;

  /// 아래 버튼
  final LocationHelpAction action;

  const LocationHelp({required this.title, required this.lead, required this.steps, this.action = LocationHelpAction.none});

  /// 버튼 글
  String? get actionLabel => switch (action) {
        LocationHelpAction.none => null,
        LocationHelpAction.openOutsideKakaoTalk => '기본 브라우저로 열기',
        LocationHelpAction.openInChrome => '크롬으로 열기',
        LocationHelpAction.copyAddress => '주소 복사하기',
      };

  /// 앱 안 브라우저를 띄운 앱 이름 (없으면 null). 사파리·크롬·삼성 인터넷 등 보통 브라우저면 null.
  static String? inAppName(String userAgent) {
    final ua = userAgent.toUpperCase();
    if (ua.contains('KAKAOTALK')) return '카카오톡';
    // 네이버 앱: 'NAVER(inapp; search; …)'. 네이버 웨일 브라우저('WHALE')는 보통 브라우저라 뺀다
    if (ua.contains('NAVER(') || ua.contains('NAVER/')) return '네이버';
    if (ua.contains('INSTAGRAM')) return '인스타그램';
    if (ua.contains('FBAN') || ua.contains('FBAV') || ua.contains('FB_IAB')) return '페이스북';
    if (ua.contains(' LINE/')) return '라인';
    if (ua.contains('DAUMAPPS')) return '다음';
    if (ua.contains('BAND/')) return '밴드';
    if (ua.contains('EVERYTIMEAPP')) return '에브리타임';
    return null;
  }

  static bool isIos(String userAgent) {
    final ua = userAgent.toUpperCase();
    // 아이패드는 '데스크톱 사이트'로 열리면 맥처럼 보이므로 Macintosh + 모바일 표시도 본다
    return ua.contains('IPHONE') || ua.contains('IPAD') || ua.contains('IPOD') ||
        (ua.contains('MACINTOSH') && ua.contains('MOBILE/'));
  }

  static bool isAndroid(String userAgent) => userAgent.toUpperCase().contains('ANDROID');

  /// [userAgent]에 맞는 안내
  static LocationHelp forUserAgent(String userAgent) {
    final ua = userAgent.toUpperCase();
    final app = inAppName(userAgent);
    final ios = isIos(userAgent);
    final android = isAndroid(userAgent);

    if (app != null) {
      if (app == '카카오톡') {
        return LocationHelp(
          title: '카카오톡 안에서는 위치를 받기 어려워요',
          lead: '아래 버튼으로 ${ios ? '사파리' : '크롬'}에서 다시 열면 위치를 물어봐요.',
          steps: [
            if (ios) '그래도 안 되면 아이폰 설정 → 개인정보 보호 및 보안 → 위치 서비스 → 카카오톡 → \'앱을 사용하는 동안\'',
            if (android) '그래도 안 되면 폰 설정 → 애플리케이션 → 카카오톡 → 권한 → 위치 → 허용',
          ],
          action: LocationHelpAction.openOutsideKakaoTalk,
        );
      }
      if (ios) {
        return LocationHelp(
          title: '$app 앱의 위치 권한이 꺼져 있어요',
          lead: '$app 안에서 연 페이지는 $app 앱의 위치 권한을 따라요.',
          steps: [
            '아이폰 설정 → 개인정보 보호 및 보안 → 위치 서비스 → $app → \'앱을 사용하는 동안\'',
            '또는 아래 버튼으로 주소를 복사해 사파리에 붙여 넣어 열어 주세요',
          ],
          action: LocationHelpAction.copyAddress,
        );
      }
      return LocationHelp(
        title: '$app 안에서는 위치를 받기 어려워요',
        lead: '아래 버튼으로 크롬에서 다시 열면 위치를 물어봐요.',
        steps: [
          if (android) '그래도 안 되면 폰 설정 → 애플리케이션 → $app → 권한 → 위치 → 허용',
        ],
        action: android ? LocationHelpAction.openInChrome : LocationHelpAction.copyAddress,
      );
    }

    if (ios) {
      // 아이폰의 크롬·엣지·파이어폭스·웨일도 속은 사파리라 사이트 설정은 비슷하지만, 폰 설정의 앱 이름이 다르다
      final browser = ua.contains('CRIOS')
          ? '크롬'
          : ua.contains('FXIOS')
              ? 'Firefox'
              : ua.contains('EDGIOS')
                  ? 'Edge'
                  : ua.contains('WHALE')
                      ? '웨일'
                      : null;
      if (browser != null) {
        return LocationHelp(
          title: '이 사이트의 위치가 막혀 있어요',
          lead: '아래 순서대로 확인해 주세요.',
          steps: [
            '아이폰 설정 → 개인정보 보호 및 보안 → 위치 서비스가 켜져 있는지',
            '같은 화면 목록의 $browser → \'앱을 사용하는 동안\'',
            '$browser로 돌아와 페이지를 새로 고친 뒤 다시 눌러 주세요',
          ],
        );
      }
      return const LocationHelp(
        title: '이 사이트의 위치가 막혀 있어요',
        lead: '아래 순서대로 확인해 주세요.',
        steps: [
          '주소창 왼쪽 \'가가\'(aA) → 웹 사이트 설정 → 위치 → \'허용\' 또는 \'묻기\'',
          '그래도 안 되면 아이폰 설정 → 개인정보 보호 및 보안 → 위치 서비스를 켜고, 목록의 \'Safari 웹 사이트\' → \'앱을 사용하는 동안\'',
          '바꾼 뒤 페이지를 새로 고치고 다시 눌러 주세요',
        ],
      );
    }

    if (android) {
      final samsung = ua.contains('SAMSUNGBROWSER');
      final browser = samsung ? '삼성 인터넷' : '크롬';
      return LocationHelp(
        title: '이 사이트의 위치가 막혀 있어요',
        lead: '아래 순서대로 확인해 주세요.',
        steps: [
          '주소창 왼쪽 아이콘 → 권한(사이트 설정) → 위치 → \'허용\'',
          '폰 위쪽을 내려 \'위치\'가 켜져 있는지',
          '그래도 안 되면 폰 설정 → 애플리케이션 → $browser → 권한 → 위치 → 허용',
        ],
      );
    }

    return const LocationHelp(
      title: '이 사이트의 위치가 막혀 있어요',
      lead: '아래 순서대로 확인해 주세요.',
      steps: [
        '주소창 왼쪽 자물쇠(사이트 정보) → 위치 → \'허용\'',
        '바꾼 뒤 페이지를 새로 고치고 다시 눌러 주세요',
      ],
    );
  }
}
