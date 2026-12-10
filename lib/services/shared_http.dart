import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// 앱 전체가 같이 쓰는 HTTP 연결 (keep-alive). 2026-11-25 코스 만들기 속도 개선.
///
/// `http.get`·`http.post`는 부를 때마다 새 연결을 열고 닫아서, 요청마다 연결 준비(DNS·TCP·TLS)를 다시 한다.
/// 실측(2026-11-25, 이 PC): 연결 준비만 TMAP 약 240ms, Google 130~170ms, 카카오 60~120ms, Gemini 130~370ms.
/// 코스 하나를 만들 때 이런 요청이 수십 번 차례로 이어져서 몇 초가 연결 준비에 쓰였다.
///
/// main()에서 [run]으로 앱 전체를 감싸면 그 안에서 만드는 `http.Client()`가 모두 한 연결 묶음을 같이 쓴다.
/// (`http.get`·`http.post`가 속으로 만드는 것, Firebase AI·이미지 캐시 같은 패키지가 만드는 것 모두)
/// 쉬는 연결은 15초 뒤에 닫힌다 (dart:io 기본값).
/// 테스트는 자기 `http.runWithClient`로 가짜 클라이언트를 넣으므로 영향이 없다.
class SharedHttp {
  SharedHttp._();

  /// [body]를 공유 연결 안에서 실행한다.
  static R run<R>(R Function() body) {
    // 감싸기 전에 진짜 클라이언트를 만든다. (감싼 뒤에 http.Client()를 부르면 아래 공유 클라이언트가 나온다)
    final shared = http.Client();
    return http.runWithClient(body, () => SharedClient(shared));
  }
}

/// 공유 연결에 요청을 넘기는 얇은 클라이언트.
/// `http.get` 등은 요청 하나가 끝날 때마다 close()를 부르는데, 공유 연결은 닫지 않는다.
@visibleForTesting
class SharedClient extends http.BaseClient {
  final http.Client _inner;

  SharedClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // 쉬던 연결을 서버가 막 닫았으면 응답을 받기 전에 끊긴다. 그때는 한 번만 새 연결로 다시 보낸다.
    // (본문을 그대로 다시 보낼 수 있는 http.Request만. 앱의 요청은 모두 검색·조회라 두 번 가도 괜찮다)
    final again = request is http.Request ? copyRequest(request) : null;
    try {
      return await _inner.send(request);
    } on http.ClientException catch (e) {
      if (again == null) rethrow;
      debugPrint('연결이 끊겨 한 번 더 보냄 (${request.url.host}): ${e.message}');
      return _inner.send(again);
    }
  }

  /// 아직 보내지 않은 요청의 복사본 (보낸 요청은 다시 보낼 수 없다)
  @visibleForTesting
  static http.Request copyRequest(http.Request r) => http.Request(r.method, r.url)
    ..followRedirects = r.followRedirects
    ..maxRedirects = r.maxRedirects
    ..persistentConnection = r.persistentConnection
    ..headers.addAll(r.headers)
    ..bodyBytes = r.bodyBytes;

  @override
  void close() {}
}
