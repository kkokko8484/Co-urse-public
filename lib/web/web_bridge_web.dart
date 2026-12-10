import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

/// 웹 구현. 앱용 빈 구현은 web_bridge_stub.dart.

JSObject get _location => globalContext.getProperty<JSObject>('location'.toJS);
JSObject get _localStorage => globalContext.getProperty<JSObject>('localStorage'.toJS);

String get browserOrigin => _location.getProperty<JSString>('origin'.toJS).toDart;

bool get inKakaoTalkBrowser {
  try {
    final navigator = globalContext.getProperty<JSObject>('navigator'.toJS);
    final agent = navigator.getProperty<JSString?>('userAgent'.toJS)?.toDart ?? '';
    return agent.toUpperCase().contains('KAKAOTALK');
  } catch (_) {
    return false;
  }
}

void openOutsideKakaoTalk({String? url}) {
  // 카카오톡이 알아듣는 주소: 이 페이지를 기본 브라우저(아이폰 사파리·안드로이드 크롬)로 다시 연다.
  // [url]: 초대·코스 링크로 열었으면 그 링크 (앱이 시작할 때 주소창에서 지워서 지금 주소에는 없다)
  final here = url ?? _location.getProperty<JSString>('href'.toJS).toDart;
  _location.setProperty('href'.toJS, 'kakaotalk://web/openExternal?url=${Uri.encodeComponent(here)}'.toJS);
}

String get browserUserAgent {
  try {
    final navigator = globalContext.getProperty<JSObject>('navigator'.toJS);
    return navigator.getProperty<JSString?>('userAgent'.toJS)?.toDart ?? '';
  } catch (_) {
    return '';
  }
}

String get browserHref {
  try {
    return _location.getProperty<JSString>('href'.toJS).toDart;
  } catch (_) {
    return '';
  }
}

void openInChrome() {
  // 안드로이드가 알아듣는 주소: 크롬 앱으로 이 페이지를 연다 (크롬이 없으면 아무 일도 없다)
  final here = Uri.tryParse(browserHref);
  if (here == null || here.host.isEmpty) return;
  final rest = here.toString().substring('${here.scheme}://'.length);
  _location.setProperty('href'.toJS, 'intent://$rest#Intent;scheme=${here.scheme};package=com.android.chrome;end'.toJS);
}

void replaceBrowserUrl(String url) {
  try {
    // Flutter가 history.state에 쓰는 값은 그대로 두고 주소만 바꾼다.
    // (callMethod는 null 인자를 '없음'으로 보고 빼 버려서 VarArgs로 보낸다)
    final history = globalContext.getProperty<JSObject>('history'.toJS);
    history.callMethodVarArgs<JSAny?>('replaceState'.toJS, [
      history.getProperty<JSAny?>('state'.toJS),
      ''.toJS,
      url.toJS,
    ]);
  } catch (e) {
    debugPrint('주소창 바꾸기 실패: $e');
  }
}

String? _stringProp(JSObject object, String key) {
  final value = object.getProperty<JSAny?>(key.toJS);
  if (value == null || !value.typeofEquals('string')) return null;
  return (value as JSString).toDart;
}

String? _storageGet(String key) {
  try {
    return _localStorage.callMethod<JSString?>('getItem'.toJS, key.toJS)?.toDart;
  } catch (_) {
    return null;
  }
}

void _storageRemove(String key) {
  try {
    _localStorage.callMethod<JSAny?>('removeItem'.toJS, key.toJS);
  } catch (_) {}
}

/// sessionStorage(이 탭) 또는 localStorage. 사파리 개인 정보 보호 설정 등으로 막혀 있으면 null
JSObject? _webStorage(bool session) {
  try {
    return globalContext.getProperty<JSObject?>((session ? 'sessionStorage' : 'localStorage').toJS);
  } catch (_) {
    return null;
  }
}

String? webStorageRead(String key, {bool session = true}) {
  try {
    return _webStorage(session)?.callMethod<JSString?>('getItem'.toJS, key.toJS)?.toDart;
  } catch (_) {
    return null;
  }
}

void webStorageWrite(String key, String? value, {bool session = true}) {
  try {
    final storage = _webStorage(session);
    if (storage == null) return;
    if (value == null) {
      storage.callMethod<JSAny?>('removeItem'.toJS, key.toJS);
    } else {
      storage.callMethod<JSAny?>('setItem'.toJS, key.toJS, value.toJS);
    }
  } catch (e) {
    // 저장 공간이 꽉 찼거나 막혀 있으면 이번에는 못 쓴다
    debugPrint('브라우저 저장소에 쓰기 실패: $e');
  }
}

void onPageHidden(void Function() callback) {
  final document = globalContext.getProperty<JSObject>('document'.toJS);
  // 다른 탭·앱으로 가면 visibilitychange(hidden), 다른 주소로 넘어가거나 닫으면 pagehide.
  // 사파리는 가려진 뒤 곧 페이지를 멈추므로 이벤트 안에서 바로(기다리지 않고) 부른다.
  final onVisibility = ((JSObject _) {
    if (document.getProperty<JSString?>('visibilityState'.toJS)?.toDart == 'hidden') callback();
  }).toJS;
  document.callMethod<JSAny?>('addEventListener'.toJS, 'visibilitychange'.toJS, onVisibility);
  globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'pagehide'.toJS, ((JSObject _) => callback()).toJS);
}

/// 새 버전이 배포됐으면, 페이지로 돌아올 때 다시 불러온다 (2026-12-10).
/// 사파리는 뒤로 간 탭을 그대로 두었다가 돌아오면 예전 코드를 그대로 이어서 돌린다. 그래서 배포한 수정이
/// 탭을 새로 열기 전까지 하나도 안 보였다. 처음 열 때 main.dart.js의 ETag를 적어 두고, 다시 보일 때마다
/// 서버 것과 비교해 다르면 [beforeReload](보던 화면 적기)를 부르고 새로 불러온다. (보던 화면은 screen_restore가 되살린다)
void reloadWhenNewVersion({required void Function() beforeReload}) {
  String? loaded;
  var checking = false;
  _deployTag().then((t) => loaded = t);
  final document = globalContext.getProperty<JSObject>('document'.toJS);
  final onVisibility = ((JSObject _) {
    if (document.getProperty<JSString?>('visibilityState'.toJS)?.toDart != 'visible') return;
    if (checking) return;
    checking = true;
    _deployTag().then((now) {
      checking = false;
      if (now == null) return;
      if (loaded == null) {
        loaded = now;
        return;
      }
      if (now == loaded) return;
      // 같은 새 버전으로 계속 되풀이하지 않게: 이 탭에서 그 버전으로 이미 다시 불렀으면 그만
      if (webStorageRead('reloadedFor') == now) return;
      webStorageWrite('reloadedFor', now);
      beforeReload();
      _location.callMethod<JSAny?>('reload'.toJS);
    });
  }).toJS;
  document.callMethod<JSAny?>('addEventListener'.toJS, 'visibilitychange'.toJS, onVisibility);
  // 사파리가 멈춰 둔 페이지를 그대로 꺼내 보여 줄 때(pageshow persisted)도 같은 검사
  globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'pageshow'.toJS, onVisibility);
}

/// 서버에 있는 main.dart.js의 표시 (배포마다 바뀜). 못 읽으면 null
Future<String?> _deployTag() async {
  try {
    final options = JSObject()
      ..setProperty('method'.toJS, 'HEAD'.toJS)
      ..setProperty('cache'.toJS, 'no-store'.toJS);
    final response = await globalContext
        .callMethod<JSPromise<JSObject>>('fetch'.toJS, 'main.dart.js'.toJS, options)
        .toDart;
    if (response.getProperty<JSBoolean>('ok'.toJS).toDart != true) return null;
    final headers = response.getProperty<JSObject>('headers'.toJS);
    final etag = headers.callMethod<JSString?>('get'.toJS, 'etag'.toJS)?.toDart;
    return etag ?? headers.callMethod<JSString?>('get'.toJS, 'last-modified'.toJS)?.toDart;
  } catch (_) {
    return null;
  }
}

/// 지금 기다리는 로그인 창을 취소로 끝내는 함수 ([openLoginPopup]). 기다리는 창이 없으면 null
void Function()? _stopLoginWait;

/// 로그인 팝업(아이폰 사파리에서는 새 탭)을 열고, 돌아온 주소의 값들을 돌려준다.
/// 돌아오는 페이지(web/kakao_callback.html)가 두 가지로 알려 준다:
/// 1) 이 창으로 postMessage, 2) localStorage[resultKey] (로그인 사이트가 opener를 끊어도 받을 수 있게).
/// 사용자가 창을 그냥 닫으면 null.
/// 반드시 버튼을 누른 그 순간(첫 await 전)에 불러야 한다. 아니면 브라우저가 팝업을 막는다.
///
/// [sameTabKey]: 팝업을 못 여는 브라우저(카카오톡 안 브라우저 등)에서는 이 탭에서 로그인 창으로 간다 (2026-12-09).
/// 이 탭의 sessionStorage에 그 표시를 남기면, 돌아오는 페이지가 보고 바로 앱으로 되돌아온다.
/// 그 뒤 로그인은 앱이 다시 열리면서 마저 끝낸다 (kakao_web_login.dart의 '로그인 중' 표시).
/// 이때 돌려주는 Future는 끝나지 않는다 (이 페이지는 곧 떠난다).
Future<Map<String, String>?> openLoginPopup(String url, {required String resultKey, String? sameTabKey}) {
  // 앞에서 연 로그인 창을 기다리는 중이면(그 탭을 둔 채 돌아와 다시 누름) 그 기다림은 취소로 끝낸다.
  // 안 그러면 앞의 기다림이 새 로그인의 결과를 먼저 가져가서 새 로그인이 끝나지 않는다.
  // (창 이름이 같아서 앞의 창이 열려 있으면 그 창에 새 로그인 주소가 열린다)
  _stopLoginWait?.call();
  _storageRemove(resultKey);
  // 새 팝업은 이 탭의 sessionStorage를 복사해 가므로, 지난번에 남은 '이 탭에서 로그인' 표시를 먼저 지운다
  if (sameTabKey != null) webStorageWrite(sameTabKey, null);

  final popup = globalContext.callMethod<JSObject?>(
    'open'.toJS,
    url.toJS,
    'co_course_login'.toJS,
    'width=480,height=720'.toJS,
  );
  if (popup == null) {
    if (sameTabKey != null) {
      webStorageWrite(sameTabKey, '1');
      _location.setProperty('href'.toJS, url.toJS);
      return Completer<Map<String, String>?>().future;
    }
    return Future.error(StateError('팝업이 막혔어요. 브라우저에서 팝업을 허용해 주세요.'));
  }

  final completer = Completer<Map<String, String>?>();
  Timer? poll;
  DateTime? closedAt;
  late final JSFunction onMessage;
  late final void Function() stop;

  void finish(Map<String, String>? result) {
    if (completer.isCompleted) return;
    if (identical(_stopLoginWait, stop)) _stopLoginWait = null;
    poll?.cancel();
    globalContext.callMethod<JSAny?>('removeEventListener'.toJS, 'message'.toJS, onMessage);
    _storageRemove(resultKey);
    completer.complete(result);
  }

  Map<String, String> fromJson(Map<String, dynamic> json) => {
        for (final e in json.entries)
          if (e.value is String) e.key: e.value as String,
      };

  onMessage = ((JSObject event) {
    if (_stringProp(event, 'origin') != browserOrigin) return;
    final data = event.getProperty<JSAny?>('data'.toJS);
    if (data == null || !data.typeofEquals('object')) return;
    final object = data as JSObject;
    if (_stringProp(object, 'type') != resultKey) return;
    finish({
      for (final key in const ['code', 'state', 'error', 'error_description'])
        if (_stringProp(object, key) != null) key: _stringProp(object, key)!,
    });
  }).toJS;
  globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'message'.toJS, onMessage);

  final startedAt = DateTime.now();
  poll = Timer.periodic(const Duration(milliseconds: 400), (_) {
    final stored = _storageGet(resultKey);
    if (stored != null) {
      try {
        finish(fromJson(Map<String, dynamic>.from(jsonDecode(stored) as Map)));
      } catch (_) {
        finish(null);
      }
      return;
    }
    // 창이 닫혔으면 결과가 늦게 저장될 수 있어 1.5초 더 기다린 뒤 취소로 본다.
    bool closed;
    try {
      closed = popup.getProperty<JSBoolean?>('closed'.toJS)?.toDart ?? false;
    } catch (_) {
      closed = false;
    }
    if (closed) {
      closedAt ??= DateTime.now();
      if (DateTime.now().difference(closedAt!) > const Duration(milliseconds: 1500)) finish(null);
    }
    if (DateTime.now().difference(startedAt) > const Duration(minutes: 10)) finish(null);
  });

  stop = () => finish(null);
  _stopLoginWait = stop;
  return completer.future;
}

// ── 나침반 (2026-12-09) ──────────────────────────────────────
// 앱은 가속도·자기장 센서를 직접 읽지만([CompassService]), 브라우저에서는 그 센서를 못 읽어서
// 걸어서 안내의 내 방향이 아이폰 사파리·안드로이드 크롬 모두 안 나왔다. 브라우저의 폰 방향 이벤트로 대신한다.

/// 아이폰 사파리는 폰 방향을 권한을 받은 뒤에만 알려 준다. 권한 창은 버튼을 누른 그 순간(첫 await 전)에 불러야 뜬다.
/// 권한이 필요 없는 브라우저(안드로이드 크롬 등)에서는 아무 일도 하지 않는다. 거절해도 길 안내는 GPS 진행 방향으로 된다.
void requestCompassPermission() {
  try {
    final type = globalContext.getProperty<JSAny?>('DeviceOrientationEvent'.toJS);
    if (type == null || !type.typeofEquals('function')) return;
    final request = (type as JSObject).getProperty<JSAny?>('requestPermission'.toJS);
    if (request == null || !request.typeofEquals('function')) return;
    final promise = type.callMethod<JSPromise<JSAny?>?>('requestPermission'.toJS);
    promise?.toDart.then(
      (state) => debugPrint('나침반 권한: ${state is JSString ? state.toDart : state}'),
      onError: (Object e) => debugPrint('나침반 권한을 묻지 못했어요: $e'),
    );
  } catch (e) {
    debugPrint('나침반 권한을 묻지 못했어요: $e');
  }
}

/// 브라우저의 폰 방향 이벤트를 그대로 넘긴다 (계산은 CompassService.headingFromWebOrientation).
/// - 아이폰 사파리: deviceorientation의 webkitCompassHeading (자북 기준). 권한을 받기 전에는 이벤트가 오지 않는다.
/// - 안드로이드 크롬 등: deviceorientationabsolute(지구 기준)의 alpha·beta·gamma
/// - screenAngle: 화면을 가로로 돌린 각도
/// 방향 센서가 없는 기기(PC 등)에서는 아무 이벤트도 오지 않는다.
Stream<({double? iosHeading, double? alpha, double? beta, double? gamma, bool absolute, double screenAngle})>
    webOrientationEvents() {
  late final StreamController<
      ({double? iosHeading, double? alpha, double? beta, double? gamma, bool absolute, double screenAngle})> controller;
  JSFunction? listener;
  var eventName = 'deviceorientation';
  controller = StreamController(
    onListen: () {
      try {
        if (globalContext.hasProperty('ondeviceorientationabsolute'.toJS).toDart) {
          eventName = 'deviceorientationabsolute';
        }
        listener = ((JSObject event) {
          if (controller.isClosed) return;
          final absolute = event.getProperty<JSAny?>('absolute'.toJS);
          controller.add((
            iosHeading: _numberProp(event, 'webkitCompassHeading'),
            alpha: _numberProp(event, 'alpha'),
            beta: _numberProp(event, 'beta'),
            gamma: _numberProp(event, 'gamma'),
            absolute: absolute != null && absolute.typeofEquals('boolean') && (absolute as JSBoolean).toDart,
            screenAngle: _screenAngle(),
          ));
        }).toJS;
        globalContext.callMethod<JSAny?>('addEventListener'.toJS, eventName.toJS, listener);
      } catch (e) {
        debugPrint('나침반 이벤트를 받을 수 없어요: $e');
      }
    },
    onCancel: () {
      final l = listener;
      if (l == null) return;
      try {
        globalContext.callMethod<JSAny?>('removeEventListener'.toJS, eventName.toJS, l);
      } catch (_) {}
      listener = null;
    },
  );
  return controller.stream;
}

double? _numberProp(JSObject object, String key) {
  final value = object.getProperty<JSAny?>(key.toJS);
  if (value == null || !value.typeofEquals('number')) return null;
  final number = (value as JSNumber).toDartDouble;
  return number.isFinite ? number : null;
}

/// 화면이 세로에서 돌아간 각도 (세로 0, 왼쪽으로 눕히면 90). 모르면 0
double _screenAngle() {
  try {
    final screen = globalContext.getProperty<JSObject?>('screen'.toJS);
    final orientation = screen?.getProperty<JSObject?>('orientation'.toJS);
    final angle = orientation == null ? null : _numberProp(orientation, 'angle');
    if (angle != null) return angle;
    return _numberProp(globalContext, 'orientation') ?? 0; // 예전 아이폰 사파리
  } catch (_) {
    return 0;
  }
}

/// 지도 iframe([HtmlFrame]) 위에 그린 버튼이 눌리게 하는 받침 (2026-12-09).
/// 웹에서는 iframe 위를 누르면, 그 자리에 앱이 버튼을 그려 두었어도 터치가 iframe 안으로 가서 버튼이 안 눌린다
/// (아이폰 사파리: 일정 상세의 뒤로·공유·더보기, 걸어서 안내의 길안내·안내 종료가 안 눌렸다).
/// [child] 뒤에 보이지 않는 빈 div를 깔면 브라우저가 터치를 그 div(앱 쪽)로 보내고, 앱이 [child]에 전한다
/// (Flutter 팀 pointer_interceptor 패키지와 같은 방법). 앱(안드로이드·iOS)에서는 [child] 그대로다.
class AboveFrame extends StatelessWidget {
  const AboveFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: HtmlElementView.fromTagName(
            tagName: 'div',
            isVisible: false,
            onElementCreated: (Object element) {
              final style = (element as JSObject).getProperty<JSObject>('style'.toJS);
              style.setProperty('width'.toJS, '100%'.toJS);
              style.setProperty('height'.toJS, '100%'.toJS);
            },
          ),
        ),
        child,
      ],
    );
  }
}

int _nextFrameId = 0;

/// HTML 한 장을 iframe(srcdoc)으로 띄운다. 앱의 WebView처럼
/// - 페이지 안 `FlutterMap.postMessage('...')` → [onMessage]
/// - [run] → 페이지 안에서 스크립트 실행
class HtmlFrame {
  HtmlFrame({required String html, required this.onMessage}) : _id = 'html-frame-${_nextFrameId++}' {
    _iframe = (globalContext.getProperty<JSObject>('document'.toJS))
        .callMethod<JSObject>('createElement'.toJS, 'iframe'.toJS);
    final style = _iframe.getProperty<JSObject>('style'.toJS);
    style.setProperty('border'.toJS, 'none'.toJS);
    style.setProperty('width'.toJS, '100%'.toJS);
    style.setProperty('height'.toJS, '100%'.toJS);
    style.setProperty('display'.toJS, 'block'.toJS);
    _iframe.setProperty('srcdoc'.toJS, _withBridge(html).toJS);

    ui_web.platformViewRegistry.registerViewFactory(_id, (int viewId) => _iframe);

    _listener = ((JSObject event) {
      final data = event.getProperty<JSAny?>('data'.toJS);
      if (data == null || !data.typeofEquals('object')) return;
      final object = data as JSObject;
      if (_stringProp(object, '__htmlFrame') != _id) return;
      final message = _stringProp(object, 'm');
      if (message != null) onMessage(message);
    }).toJS;
    globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'message'.toJS, _listener);
  }

  final String _id;
  final void Function(String message) onMessage;
  late final JSObject _iframe;
  late final JSFunction _listener;

  /// 페이지 맨 앞에 FlutterMap(앱 WebView의 JavaScript 채널과 같은 이름)과 명령 받기를 넣는다.
  String _withBridge(String html) {
    final bridge = '''
<script>
  window.FlutterMap = { postMessage: function (m) { parent.postMessage({ __htmlFrame: '$_id', m: String(m) }, '*'); } };
  window.addEventListener('message', function (e) {
    var d = e.data;
    if (d && d.__htmlFrameRun === '$_id') {
      try { (0, eval)(d.s); } catch (err) { FlutterMap.postMessage('error:' + err.message); }
    }
  });
</script>''';
    final at = html.indexOf('<head>');
    if (at < 0) return bridge + html;
    return html.substring(0, at + 6) + bridge + html.substring(at + 6);
  }

  Widget get view => HtmlElementView(viewType: _id);

  /// 지도가 터치를 받을지. 이 화면 위에 메뉴·대화상자가 떠 있을 때는 false로 둬서,
  /// 지도 위에 겹친 메뉴를 누른 터치가 지도로 가지 않게 한다 (2026-12-09, [AboveFrame] 참고).
  set acceptsTouch(bool value) {
    _iframe
        .getProperty<JSObject>('style'.toJS)
        .setProperty('pointerEvents'.toJS, (value ? '' : 'none').toJS);
  }

  void run(String script) {
    final window = _iframe.getProperty<JSObject?>('contentWindow'.toJS);
    if (window == null) return;
    final message = JSObject()
      ..setProperty('__htmlFrameRun'.toJS, _id.toJS)
      ..setProperty('s'.toJS, script.toJS);
    window.callMethod<JSAny?>('postMessage'.toJS, message, '*'.toJS);
  }

  void dispose() {
    globalContext.callMethod<JSAny?>('removeEventListener'.toJS, 'message'.toJS, _listener);
  }
}
