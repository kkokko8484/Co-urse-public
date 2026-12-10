import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../web/web_bridge.dart';

/// 웹(아이폰 사파리)에서 보던 화면 되살리기 (2026-12-09).
///
/// 사파리는 다른 탭이나 앱(네이버 지도·카카오맵·카카오톡 등)에 다녀오는 동안 메모리가 모자라면 이 탭을
/// 내려 두었다가, 돌아오면 페이지를 처음부터 다시 연다. 그러면 앱이 홈부터 다시 시작해서 보던 추천 코스·
/// 장소 정보가 사라졌다 (일정에 등록하기 전의 추천 코스는 이 탭의 메모리에만 있다).
///
/// 그래서 지금 열려 있는 화면들을 순서대로 브라우저 저장소에 적어 두고, 다시 열리면 같은 화면을 같은 순서로
/// 쌓는다 (screens/screen_restorer.dart). 되살릴 화면의 State는 [RestorableScreen]을 붙인다.
/// - 적는 때: 화면이 열리고 닫힐 때·값이 바뀔 때(잠깐 모아서), 그리고 페이지가 가려지는 그 순간(다른 탭·앱으로 갈 때).
/// - 적는 곳: 이 탭의 sessionStorage(6시간), 그리고 localStorage(30분, 홈 화면에 추가한 앱이 꺼졌다 켜질 때처럼
///   탭 기록이 없는 경우).
/// - 같은 계정일 때만 되살린다. 초대·코스 링크로 열었으면 링크가 먼저다.
/// 앱(안드로이드)에서는 아무것도 하지 않는다.
class ScreenRestore {
  ScreenRestore._();
  static final ScreenRestore instance = ScreenRestore._();

  static const String storageKey = 'course_app.screens';
  static const int version = 1;

  /// 같은 탭(sessionStorage)에 남은 기록은 이 시간까지 되살린다
  static const Duration sessionMaxAge = Duration(hours: 6);

  /// 탭 기록이 없을 때 localStorage에 남은 기록은 이 시간까지만 (오래전에 본 화면이 갑자기 뜨지 않게)
  static const Duration localMaxAge = Duration(minutes: 30);

  /// 웹에서만 켠다. 테스트는 직접 켜고 [storage]를 바꿔 쓴다.
  @visibleForTesting
  bool enabled = kIsWeb;

  /// 브라우저 저장소 (테스트는 가짜로 바꾼다)
  @visibleForTesting
  RestoreStorage storage = const BrowserStorage();

  /// 지금 계정 (테스트는 바꾼다)
  @visibleForTesting
  String Function() currentUid = () => FirebaseAuth.instance.currentUser?.uid ?? '';

  /// 지금 시각 (테스트는 바꾼다)
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// 열린 순서대로 (아래 화면 → 위 화면)
  final List<RestorableScreen> _screens = [];
  int _tab = 0;
  Timer? _debounce;
  bool _listening = false;

  /// 되살리는 동안에는 적지 않는다 (반만 쌓인 화면으로 덮어쓰지 않게)
  bool _restoring = false;

  /// 되살리는 쪽이 기다리는 화면 ([waitFor])
  final List<(bool Function(RestorableScreen), Completer<bool>)> _waiters = [];

  void _listen() {
    if (_listening) return;
    _listening = true;
    onPageHidden(saveNow);
  }

  /// [RestorableScreen.initState]가 부른다
  void opened(RestorableScreen screen) {
    if (!enabled || screen.restoreKind == null) return;
    _listen();
    _screens.add(screen);
    for (final w in List.of(_waiters)) {
      if (w.$1(screen)) {
        _waiters.remove(w);
        if (!w.$2.isCompleted) w.$2.complete(true);
      }
    }
    changed();
  }

  /// [RestorableScreen.dispose]가 부른다
  void closed(RestorableScreen screen) {
    if (_screens.remove(screen)) changed();
  }

  /// 홈 아래 탭을 바꿨을 때 (home_screen.dart)
  void setTab(int tab) {
    if (!enabled || _tab == tab) return;
    _tab = tab;
    _listen();
    changed();
  }

  /// 적을 값이 바뀌었을 때. 잠깐 모아서 한 번에 적는다 (가려지는 순간에는 [saveNow]가 바로 적는다)
  void changed() {
    if (!enabled) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), saveNow);
  }

  /// 지금 열린 화면들 (아래 → 위). 아직 적을 값이 없는 화면은 뺀다
  List<SavedScreen> get openScreens {
    final out = <SavedScreen>[];
    for (final s in _screens) {
      if (!s.mounted) continue;
      final kind = s.restoreKind;
      if (kind == null) continue;
      try {
        final data = s.restoreData();
        if (data != null) out.add(SavedScreen(kind, data));
      } catch (e) {
        debugPrint('화면 기록 만들기 실패 ($kind): $e');
      }
    }
    return out;
  }

  /// 지금 화면들을 바로 적는다
  void saveNow() {
    _debounce?.cancel();
    if (!enabled || _restoring) return;
    final saved = SavedScreens(
      uid: currentUid(),
      tab: _tab,
      at: clock(),
      screens: openScreens,
    );
    final text = saved.encode();
    storage.write(storageKey, text, session: true);
    storage.write(storageKey, text, session: false);
  }

  /// 앱을 켤 때 한 번: 되살릴 기록을 꺼내고 저장소에서는 지운다
  /// (되살리다 문제가 생겨도 다음에 또 같은 화면으로 열리지 않게. 다시 쌓인 화면이 곧 새로 적는다).
  /// 되살릴 것이 없거나, 초대·코스 링크로 열었거나, 너무 오래된 기록이면 null.
  SavedScreens? take({Uri? url}) {
    if (!enabled) return null;
    final session = storage.read(storageKey, session: true);
    final local = storage.read(storageKey, session: false);
    storage.write(storageKey, null, session: true);
    storage.write(storageKey, null, session: false);
    if (_hasLink(url ?? Uri.base)) return null;

    final now = clock();
    SavedScreens? fresh(String? raw, Duration maxAge) {
      final saved = SavedScreens.decode(raw);
      if (saved == null) return null;
      final age = now.difference(saved.at);
      if (age.isNegative || age > maxAge) return null;
      return saved;
    }

    final saved = fresh(session, sessionMaxAge) ?? fresh(local, localMaxAge);
    if (saved == null || (saved.screens.isEmpty && saved.tab == 0)) return null;
    return saved;
  }

  /// 초대(?invite=)·받은 코스(?s=, ?c=) 링크로 열렸는지 (invite_link_service.dart가 연다)
  static bool _hasLink(Uri url) {
    final q = url.queryParameters;
    return q.containsKey('invite') || q.containsKey('s') || q.containsKey('c');
  }

  /// 되살리는 동안 [body]를 부르고, 끝나면 다시 쌓인 화면을 적는다
  Future<void> restoring(Future<void> Function() body) async {
    _restoring = true;
    try {
      await body();
      // 쌓은 화면들이 만들어진(initState) 뒤에 적는다
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      _restoring = false;
      saveNow();
    }
  }

  /// [test]에 맞는 화면이 열릴 때까지 기다린다 (일정 상세처럼 다른 화면이 대신 여는 것). 시간 안에 안 열리면 false
  Future<bool> waitFor(bool Function(RestorableScreen screen) test, {Duration timeout = const Duration(seconds: 10)}) {
    for (final s in _screens) {
      if (test(s)) return Future.value(true);
    }
    final completer = Completer<bool>();
    final waiter = (test, completer);
    _waiters.add(waiter);
    return completer.future.timeout(timeout, onTimeout: () {
      _waiters.remove(waiter);
      return false;
    });
  }

  @visibleForTesting
  void resetForTest() {
    _screens.clear();
    _waiters.clear();
    _tab = 0;
    _debounce?.cancel();
    _restoring = false;
  }
}

/// 되살릴 수 있는 화면의 State에 붙인다.
/// [restoreKind]로 화면 종류를, [restoreData]로 다시 만드는 데 필요한 값을 알려 준다.
/// setState를 부를 때마다 잠깐 모아서 다시 적는다.
mixin RestorableScreen<T extends StatefulWidget> on State<T> {
  /// 화면 종류 (screen_restorer.dart가 이 이름으로 다시 만든다). null이면 이 화면은 적지 않는다
  String? get restoreKind;

  /// 다시 만드는 데 필요한 값 (JSON으로 바꿀 수 있는 값만). null이면 아직 적을 것이 없다 (예: 코스를 기다리는 중)
  Map<String, dynamic>? restoreData();

  @override
  void initState() {
    super.initState();
    ScreenRestore.instance.opened(this);
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    ScreenRestore.instance.changed();
  }

  @override
  void dispose() {
    ScreenRestore.instance.closed(this);
    super.dispose();
  }
}

/// 적어 둔 화면 하나
class SavedScreen {
  final String kind;
  final Map<String, dynamic> data;

  const SavedScreen(this.kind, this.data);
}

/// 적어 둔 화면들
class SavedScreens {
  /// 그때 로그인한 계정 (로그인 안 했으면 빈 글자)
  final String uid;

  /// 홈 아래 탭
  final int tab;
  final DateTime at;

  /// 아래 → 위
  final List<SavedScreen> screens;

  const SavedScreens({required this.uid, required this.tab, required this.at, required this.screens});

  String encode() => jsonEncode({
        'v': ScreenRestore.version,
        'uid': uid,
        'tab': tab,
        'at': at.millisecondsSinceEpoch,
        'screens': [
          for (final s in screens) {'k': s.kind, 'd': s.data},
        ],
      });

  static SavedScreens? decode(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map || json['v'] != ScreenRestore.version || json['at'] is! num) return null;
      return SavedScreens(
        uid: json['uid'] is String ? json['uid'] as String : '',
        tab: json['tab'] is num ? (json['tab'] as num).toInt() : 0,
        at: DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()),
        screens: [
          if (json['screens'] is List)
            for (final s in json['screens'] as List)
              if (s is Map && s['k'] is String && s['d'] is Map)
                SavedScreen(s['k'] as String, Map<String, dynamic>.from(s['d'] as Map)),
        ],
      );
    } catch (e) {
      debugPrint('적어 둔 화면 읽기 실패: $e');
      return null;
    }
  }
}

/// 브라우저 저장소 (sessionStorage / localStorage)
abstract class RestoreStorage {
  const RestoreStorage();
  String? read(String key, {required bool session});
  void write(String key, String? value, {required bool session});
}

/// 진짜 브라우저 저장소 (앱에서는 아무것도 읽고 쓰지 않는다). 카카오 로그인 이어 받기도 쓴다 (kakao_web_login.dart)
class BrowserStorage extends RestoreStorage {
  const BrowserStorage();

  @override
  String? read(String key, {required bool session}) => webStorageRead(key, session: session);

  @override
  void write(String key, String? value, {required bool session}) => webStorageWrite(key, value, session: session);
}
