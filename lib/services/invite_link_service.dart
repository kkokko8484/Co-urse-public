import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kakao_flutter_sdk_share/kakao_flutter_sdk_share.dart';

import '../screens/group_join_screen.dart';
import '../screens/shared_course_screen.dart';
import '../web/web_bridge.dart';
import 'course_share_service.dart';
import 'push_service.dart';
import 'screen_restore.dart';

/// 카카오톡 초대 카드 (docs/specs/group_recommend.md 초대)
/// - 보내기: 카카오톡 공유 API의 텍스트 카드 + "Co:urse에서 참여하기" 버튼 ([inviteTemplate]).
///   버튼을 누르면 카카오톡이 `kakao{앱 키}://kakaolink?invite=초대코드`로 이 앱을 연다. (무료)
/// - 받기: 앱이 그 주소로 열리면 MainActivity가 주소를 맡아 두고, 앱이 준비되면 [start]가 가져가
///   초대 코드가 채워진 참여 화면을 연다. (카카오 SDK의 receiveKakaoScheme는 앱이 꺼져 있다가 열릴 때
///   Flutter가 준비되기 전에 주소를 넘겨 버려서 쓰지 않는다)
/// - 2026-12-07 카톡 코스 카드(services/course_share_service.dart)도 같은 길로 받는다: 주소에 ?s=문서 id(짧은 링크)나
///   ?c=코드(긴 링크)가 있으면 받은 코스 화면(SharedCourseScreen)을 연다. 카드는 웹 버전으로 열려서 보통은 웹에서 받는다.
class InviteLinkService {
  InviteLinkService._();
  static final InviteLinkService instance = InviteLinkService._();

  static const _channel = MethodChannel('course_app/invite');
  bool _started = false;

  /// 웹: 이 앱을 연 초대·코스 링크. 주소창에서는 지우지만 [reopenLink]가 쓴다
  String? _startLink;

  /// 웹: 카카오톡 안 브라우저에서 [브라우저로 열기]로 다시 열 주소 (mypage_screen.dart, 2026-12-09).
  /// 앱은 시작할 때 주소창에서 초대·코스 링크를 지우므로, 지금 주소를 그대로 넘기면 사파리에서 홈만 열리고
  /// 초대받은 모임 참여 화면이 사라졌다. 그래서 모임 참여 화면이 열려 있으면 그 초대 코드로, 아니면 앱을 연 링크로 연다.
  /// 둘 다 없으면 null (지금 주소).
  String? reopenLink() {
    for (final screen in ScreenRestore.instance.openScreens.reversed) {
      if (screen.kind != 'join') continue;
      final typed = screen.data['code'];
      final code = typed is String ? typed.trim().toUpperCase() : '';
      if (RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)) return '$browserOrigin/?invite=$code';
    }
    return _startLink;
  }

  /// 홈 화면이 처음 열릴 때 한 번 시작한다.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    // 웹: 초대 링크(https://course-80961.web.app/?invite=코드)나 코스 카드(?s=문서 id, ?c=코드)로 열렸으면 주소에서 꺼낸다.
    if (kIsWeb) {
      final link = Uri.base.toString();
      if (inviteCodeOf(link) == null && SharedCourse.shortIdOf(link) == null && SharedCourse.fromLink(link) == null) {
        return;
      }
      _startLink = link;
      replaceBrowserUrl(Uri.base.replace(queryParameters: const {}).toString().replaceFirst(RegExp(r'\?$'), ''));
      // 홈 화면을 만드는 중(initState)에 화면을 더 올리지 않도록 다음 프레임에 연다
      WidgetsBinding.instance.addPostFrameCallback((_) => _openLink(link));
      return;
    }
    // 앱이 켜져 있을 때 버튼을 누르면 MainActivity가 알려 준다.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'inviteLinkArrived') await _take();
    });
    // 앱이 꺼져 있다가 버튼으로 켜졌으면
    await _take();
  }

  Future<void> _take() async {
    String? link;
    try {
      link = await _channel.invokeMethod<String>('takeInviteLink');
    } catch (e) {
      debugPrint('초대 링크 확인 실패: $e');
      return;
    }
    _openLink(link);
  }

  /// 초대 → 짧은 코스 링크 → 긴 코스 링크 순서로 본다
  void _openLink(String? link) {
    final code = inviteCodeOf(link);
    if (code != null) {
      _open(code);
      return;
    }
    final shortId = SharedCourse.shortIdOf(link);
    if (shortId != null) {
      PushService.navigatorKey.currentState?.push(
        MaterialPageRoute(builder: (_) => SharedCourseLoaderScreen(id: shortId)),
      );
      return;
    }
    final course = SharedCourse.fromLink(link);
    if (course != null) _openCourse(course);
  }

  void _open(String code) {
    PushService.navigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => GroupJoinScreen(initialCode: code)),
    );
  }

  void _openCourse(SharedCourse course) {
    PushService.navigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => SharedCourseScreen(course: course)),
    );
  }

  /// 웹 버전 초대 링크. 누르면 웹에서 초대 코드가 채워진 참여 화면이 열린다.
  static String webInviteUrl(String code) => '$webAppUrl/?invite=$code';

  /// 카카오톡 버튼이 연 주소에서 초대 코드 (영문·숫자 6자리, 대문자로). 아니면 null.
  static String? inviteCodeOf(String? link) {
    if (link == null || link.isEmpty) return null;
    final uri = Uri.tryParse(link);
    final code = uri?.queryParameters['invite']?.trim().toUpperCase() ?? '';
    return RegExp(r'^[A-Z0-9]{6}$').hasMatch(code) ? code : null;
  }

  /// 카카오톡 초대 카드. 버튼(과 카드)을 누르면 앱이 열려 바로 참여 화면으로 간다.
  /// 앱이 없는 사람도 코드를 칠 수 있게 본문에 초대 코드를 같이 적는다.
  /// (텍스트 카드 본문은 200자까지)
  static TextTemplate inviteTemplate({
    required String title,
    required String schedule,
    String? place,
    required String code,
  }) {
    // 앱이 없는 사람(아이폰 등)은 웹 버전이 열린다. 웹 주소는 카카오 디벨로퍼스 > 플랫폼 > Web 사이트 도메인에 등록해야 한다.
    final web = Uri.parse(webInviteUrl(code));
    final link = Link(
      androidExecutionParams: {'invite': code},
      iosExecutionParams: {'invite': code},
      webUrl: web,
      mobileWebUrl: web,
    );
    final text = [
      'Co:urse에서 "$title" 코스를 같이 정해요!',
      '',
      '📅 $schedule',
      if (place != null && place.isNotEmpty) '📍 $place',
      '',
      '아래 버튼을 누르면 바로 참여할 수 있어요.',
      '(초대 코드 $code)',
    ].join('\n');
    return TextTemplate(
      text: text.length <= 200 ? text : '${text.substring(0, 199)}…',
      link: link,
      buttons: [Button(title: 'Co:urse에서 참여하기', link: link)],
    );
  }

  /// 웹에서 카카오톡 공유를 쓸 수 있는지: JavaScript 키가 있고, 폰 브라우저일 때 (컴퓨터 카카오톡으로는 웹 공유가 안 된다)
  static bool get webKakaoShareReady =>
      const String.fromEnvironment('KAKAO_JS_APP_KEY').isNotEmpty &&
      (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  /// 카카오톡 초대 카드를 보낸다. 카카오톡이 없거나 실패하면 false (그때는 글로 보낸다).
  /// 카카오 개발자 콘솔에 이 앱의 키 해시가 없으면 실패한다.
  static Future<bool> shareCard(TextTemplate template) async {
    // 웹은 폰 브라우저(아이폰·안드로이드)이고 JavaScript 키가 있을 때만 카드로 보낸다. 아니면 휴대폰 공유 창으로 (글에 웹 참여 링크).
    // 2026-12-10 아이폰 웹에서 [카카오톡]을 눌러도 공유 창이 떠서 카카오톡을 한 번 더 골라야 했다.
    if (kIsWeb && !webKakaoShareReady) return false;
    try {
      if (!await ShareClient.instance.isKakaoTalkSharingAvailable()) return false;
      await ShareClient.instance.shareDefault(template: template);
      return true;
    } catch (e) {
      debugPrint('카카오톡 초대 카드 보내기 실패, 글로 보냄: $e');
      return false;
    }
  }
}
