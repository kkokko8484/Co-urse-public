import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../screens/group_lobby_screen.dart';
import '../screens/home_screen.dart';
import '../screens/schedule_screen.dart';

/// 폰 상단에 뜨는 푸시 알림 (Firebase Cloud Messaging) (docs/specs/push.md)
/// - 이 폰의 알림 주소(토큰)를 `push_tokens/{토큰}`에 "누구의 폰인지"와 함께 저장한다.
///   모임이 바뀌면 서버 함수(functions/index.js)가 참여자들의 토큰을 찾아 푸시를 보낸다.
/// - 토큰을 문서 id로 써서, 한 폰에서 계정을 바꾸면 그 폰은 새 계정의 것이 된다.
/// - 앱이 켜져 있을 때는 푸시가 뜨지 않는다 (홈의 종 아이콘 알림이 같은 내용을 보여 준다).
/// - 푸시를 누르면 그 모임 대기실을 연다.
class PushService {
  PushService._();
  static final PushService instance = PushService._();

  /// 푸시를 눌렀을 때 화면을 열려고 MaterialApp에 건다.
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  static const String collection = 'push_tokens';

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  StreamSubscription<User?>? _authSub;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _openSub;
  bool _started = false;

  /// 홈 화면이 처음 열릴 때 한 번 시작한다.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    // 웹 버전(아이폰 사파리 등)은 푸시를 쓰지 않는다 (서비스 워커·홈 화면 추가가 있어야 해서). 알림은 앱에서만.
    if (kIsWeb) return;
    try {
      // 안드로이드 13 이상은 알림 권한을 물어야 한다. (거절해도 앱은 그대로 쓴다)
      await _messaging.requestPermission();
    } catch (e) {
      debugPrint('푸시 권한 요청 실패: $e');
    }

    // 로그인·계정 연결(게스트 → 회원)·토큰 바뀜마다 이 폰을 지금 계정에 다시 등록한다.
    _authSub = FirebaseAuth.instance.userChanges().listen((_) => _register());
    _tokenSub = _messaging.onTokenRefresh.listen(_save);

    // 앱이 백그라운드에 있을 때 푸시를 누르면
    _openSub = FirebaseMessaging.onMessageOpenedApp.listen(_open);
    // 앱이 꺼져 있을 때 푸시를 눌러 켰으면
    try {
      final initial = await _messaging.getInitialMessage();
      if (initial != null) _open(initial);
    } catch (e) {
      debugPrint('푸시로 연 화면 확인 실패: $e');
    }
  }

  Future<void> _register() async {
    try {
      final token = await _messaging.getToken();
      if (token != null) await _save(token);
    } catch (e) {
      debugPrint('푸시 토큰 등록 실패: $e');
    }
  }

  Future<void> _save(String token) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await _firestore.collection(collection).doc(token).set({
        'userId': uid,
        'platform': defaultTargetPlatform.name,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('푸시 토큰 저장 실패: $e');
    }
  }

  /// 로그아웃·탈퇴 전에 부른다: 이 폰으로 이 계정의 푸시가 더 오지 않게 한다.
  /// (로그아웃한 뒤에는 보안 규칙상 지울 수 없어서 먼저 지운다)
  /// 2026-11-24 버그 점검 L11: 오프라인이면 삭제가 서버에 닿을 때까지 끝나지 않아 로그아웃이 멈췄다.
  /// 그래서 3초만 기다리고 넘어간다. (다음에 이 폰으로 로그인하면 토큰 주인은 그 계정으로 바뀐다)
  Future<void> forgetThisDevice() async {
    try {
      await _deleteToken().timeout(const Duration(seconds: 3));
    } on TimeoutException {
      debugPrint('푸시 토큰 삭제: 응답이 없어 기다리지 않고 넘어가요');
    } catch (e) {
      debugPrint('푸시 토큰 삭제 실패: $e');
    }
  }

  Future<void> _deleteToken() async {
    if (kIsWeb) return;
    final token = await _messaging.getToken();
    if (token == null) return;
    await _firestore.collection(collection).doc(token).delete();
  }

  void _open(RemoteMessage message) {
    // 2026-12-07 내일 일정 알림 (functions/reminders.js): 일정 탭에서 그 일정 상세를 연다
    final scheduleId = scheduleIdOf(message.data);
    if (scheduleId != null) {
      final navigator = navigatorKey.currentState;
      navigator?.popUntil((route) => route.isFirst);
      HomeScreen.tabRequest.value = HomeScreen.scheduleTab;
      ScheduleScreen.openRequest.value = scheduleId;
      return;
    }
    final sessionId = sessionIdOf(message.data);
    if (sessionId == null) return;
    navigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => GroupLobbyScreen(sessionId: sessionId)),
    );
  }

  /// 푸시 데이터에서 열 모임 id (서버가 data.sessionId에 넣는다)
  static String? sessionIdOf(Map<String, dynamic> data) {
    final id = data['sessionId']?.toString() ?? '';
    return id.isEmpty ? null : id;
  }

  /// 푸시 데이터에서 열 일정 id (내일 일정 알림이 data.scheduleId에 넣는다)
  static String? scheduleIdOf(Map<String, dynamic> data) {
    final id = data['scheduleId']?.toString() ?? '';
    return id.isEmpty ? null : id;
  }

  Future<void> stop() async {
    await _authSub?.cancel();
    await _tokenSub?.cancel();
    await _openSub?.cancel();
    _authSub = null;
    _tokenSub = null;
    _openSub = null;
    _started = false;
  }
}
