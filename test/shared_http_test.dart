import 'package:course_app/services/shared_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-11-25 코스 만들기 속도: 앱 전체가 같이 쓰는 HTTP 연결 (keep-alive)
void main() {
  test('앱을 감싸면 그 안의 http.Client()는 공유 클라이언트다 (http.get·post·Firebase AI가 같은 연결을 쓴다)', () {
    expect(SharedHttp.run(() => http.Client()), isA<SharedClient>());
  });

  test('http.get 등이 요청마다 close()를 불러도 공유 연결은 닫지 않는다', () async {
    var calls = 0;
    final inner = MockClient((request) async {
      calls++;
      return http.Response('ok', 200);
    });
    final client = SharedClient(inner)..close();
    await client.get(Uri.parse('https://example.com/a'));
    await client.get(Uri.parse('https://example.com/b'));
    expect(calls, 2);
  });

  test('쉬던 연결이 끊겨 실패하면 같은 요청(방법·헤더·본문)을 한 번만 다시 보낸다', () async {
    final sent = <String>[];
    final inner = MockClient((request) async {
      sent.add('${request.method} ${request.headers['x-test']} ${request.body}');
      if (sent.length == 1) throw http.ClientException('Connection closed before full header was received');
      return http.Response('ok', 200);
    });
    final response = await SharedClient(inner).post(
      Uri.parse('https://example.com/route'),
      headers: {'x-test': '1'},
      body: '{"q":1}',
    );
    expect(response.body, 'ok');
    expect(sent, ['POST 1 {"q":1}', 'POST 1 {"q":1}']);
  });

  test('다시 보내도 실패하면 오류를 그대로 알린다 (세 번 보내지 않는다)', () async {
    var calls = 0;
    final inner = MockClient((request) async {
      calls++;
      throw http.ClientException('offline');
    });
    await expectLater(
      SharedClient(inner).get(Uri.parse('https://example.com')),
      throwsA(isA<http.ClientException>()),
    );
    expect(calls, 2);
  });
}
