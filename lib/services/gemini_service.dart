import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';

/// Gemini를 부른다. 2026-12-09부터 길이 둘이다. 2026-12-10부터 키가 있으면 둘 다 쓴다: 유료(아래 두 번째 길) 먼저,
/// 실패하면 무료 키 ([_asker] 참고).
/// - `GEMINI_API_KEY`(dart_defines.json)가 있으면: 결제를 연결하지 않은 별도 프로젝트의 무료 키로 Gemini API(REST)를
///   직접 부른다. 2026-12-08에 course-80961의 결제가 무료 체험 계정(2026-11-16 이후 시작)으로 바뀌었는데, 그 크레딧으로는
///   Gemini 값을 낼 수 없어서다. 같은 모델이라 답은 같다. 무료 등급 한도(AI Studio에서 확인): 1분 15번·하루 500번
///   (한국 시간 오후 5시에 다시 참). 무료 등급은 구글이 질문·답을 서비스 개선에 쓸 수 있다. 키 줄을 지우면 아래 길로 돌아간다.
/// - 없으면: Firebase AI Logic. 기본은 Gemini Developer API([FirebaseAI.googleAI])인데, course-80961은 결제 계정이 붙어 있어
///   무료 등급이 아니라 AI Studio 선불 등급이다 → 선불 충전(최소 $5) 뒤에 쓴다 (잔액이 0이면
///   "Your prepayment credits are depleted"로 거절, 2026-12-08 실측). 결제 계정을 유료로 올려 Agent Platform
///   (구 Vertex AI)으로 쓰려면 `--dart-define=GEMINI_BACKEND=agent`. 두 API 모두 Firebase 콘솔 → AI Logic에서 켜져 있다.
class GeminiService {
  /// 'agent'면 Agent Platform(유료 결제 필요), 아니면 Gemini Developer API 무료 등급
  static const String _backend = String.fromEnvironment('GEMINI_BACKEND');

  static FirebaseAI get _ai => _backend == 'agent' ? FirebaseAI.agentPlatform() : FirebaseAI.googleAI();

  /// 앱을 켠 뒤 Gemini에 실제로 보낸 요청 수 (다시 보낸 것 포함). 무료 등급 한도 재기용
  static int requestCount = 0;

  /// 무료 키로 Gemini API를 직접 부르는지 (2026-12-09)
  static bool get usesApiKey => ApiKeys.geminiApiKey.isNotEmpty;

  /// 시험용: 정해 두면 Gemini를 부르지 않고 이 함수가 [generateJson]에 답한다. AI에게 가는 글에 참여자 이름이
  /// 없는지 확인할 때 쓴다 (2026-12-09, member_alias.dart). 앱에서는 늘 null.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String prompt)? debugAnswer;

  /// 가볍고 저렴한 모델. 더 좋은 답이 필요하면 'gemini-3.5-flash'로 바꾼다.
  /// 빌드할 때 `--dart-define=GEMINI_MODEL=...`로 바꿀 수 있다 (2026-12-09 밤: 3.1-flash-lite가 무료 키로 계속 503일 때
  /// 같은 키로 gemini-3.5-flash-lite는 1초 안에 답했다). 값이 없으면 지금 모델 그대로.
  static const String _modelName = String.fromEnvironment('GEMINI_MODEL', defaultValue: 'gemini-3.1-flash-lite');

  final GenerativeModel _model;

  GeminiService({String? systemInstruction})
      : _model = _ai.generativeModel(
    model: _modelName,
    systemInstruction: systemInstruction == null
        ? null
        : Content.system(systemInstruction),
  );

  /// 정해진 형식([schema])의 JSON으로 답을 받는다.
  /// [timeout] 안에 답이 없거나 형식이 깨지면 예외를 던지므로, 부르는 쪽에서 대체 동작을 준비한다.
  static Future<Map<String, dynamic>> generateJson(
    String prompt, {
    required Schema schema,
    String? systemInstruction,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final fake = debugAnswer;
    if (fake != null) return fake(prompt);
    final ask = _asker(prompt, schema: schema, systemInstruction: systemInstruction);

    debugPrint('Gemini JSON 요청: $prompt');
    // 2026-12-08: 가끔 답이 오래 없으면 같은 요청을 한 번 더 보내고 먼저 온 답을 쓴다 ([hedged])
    final answer = await hedged(
      (left) => retryOnRateLimit(
        (rest) {
          requestCount++;
          return ask(rest);
        },
        timeout: left,
      ),
      timeout: timeout,
    );
    final text = answer.trim();
    debugPrint('Gemini JSON 응답: $text');

    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Gemini 응답이 JSON 객체가 아니에요.');
    }
    return decoded;
  }

  /// 사진 한 장과 함께 물어보고 정해진 형식([schema])의 JSON으로 답을 받는다 (2026-12-07 캡처로 장소 찾기).
  /// 사진은 이 요청에만 쓰고 저장하지 않는다. 실패하면 [generateJson]처럼 예외를 던진다.
  static Future<Map<String, dynamic>> generateJsonWithImage(
    String prompt, {
    required Uint8List bytes,
    required String mimeType,
    required Schema schema,
    String? systemInstruction,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final ask = _asker(
      prompt,
      schema: schema,
      systemInstruction: systemInstruction,
      imageMimeType: mimeType,
      imageBytes: bytes,
    );

    debugPrint('Gemini 사진 JSON 요청: $prompt (${bytes.length}B, $mimeType)');
    final answer = await retryOnRateLimit(
      (left) {
        requestCount++;
        return ask(left);
      },
      timeout: timeout,
    );
    final text = answer.trim();
    debugPrint('Gemini 사진 JSON 응답: $text');

    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Gemini 응답이 JSON 객체가 아니에요.');
    }
    return decoded;
  }

  /// 한 번 묻고 답 글을 받는 함수 ([Duration]은 이번에 쓸 시간 한도). 무료 키가 있으면 Gemini API를 직접,
  /// 없으면 Firebase AI Logic([_ai])으로 묻는다. 사진은 [imageBytes]가 있을 때만 붙인다.
  ///
  /// 2026-12-10: 무료 키가 붐벼 503이 잇따라서(3.1-flash-lite 5번 중 5번), course-80961에 AI Studio 선불 ₩8,000을 넣고
  /// **유료(Firebase AI Logic) 먼저 → 실패하면 무료 키([freeFallbackModel])**로 묻는다. 유료는 무료보다 먼저 처리되고
  /// 질문·답을 학습에 쓰지 않는다. 무료 먼저로 되돌리려면 `--dart-define=GEMINI_FREE_FIRST=true`.
  static Future<String> Function(Duration) _asker(
    String prompt, {
    required Schema schema,
    String? systemInstruction,
    String? imageMimeType,
    Uint8List? imageBytes,
  }) {
    final paid = _paidAsker(
      prompt,
      schema: schema,
      systemInstruction: systemInstruction,
      imageMimeType: imageMimeType,
      imageBytes: imageBytes,
    );
    if (!usesApiKey) return paid;
    final body = jsonEncode(restBody(
      prompt,
      schema: schema,
      systemInstruction: systemInstruction,
      imageMimeType: imageMimeType,
      imageBytes: imageBytes,
    ));
    Future<String> free(Duration left) =>
        _post(body, model: freeFirst ? _modelName : freeFallbackModel).timeout(left);
    return fallbackAsker(freeFirst ? free : paid, freeFirst ? paid : free, label: freeFirst ? '무료' : '유료');
  }

  /// 무료 키를 먼저 쓰는지 (기본은 유료 먼저, 2026-12-10)
  static const bool freeFirst = bool.fromEnvironment('GEMINI_FREE_FIRST');

  /// 유료가 안 될 때 무료 키로 물을 모델. 무료 등급은 모델마다 서버·한도가 따로라 유료와 다른 모델을 쓴다
  /// (2026-12-10 18시: 3.1-flash-lite는 무료로 503, 3.5-flash-lite는 같은 키로 1.9초에 답했다)
  static const String freeFallbackModel =
      String.fromEnvironment('GEMINI_FREE_MODEL', defaultValue: 'gemini-3.5-flash-lite');

  /// [first]로 묻고, 실패하면(시간 초과는 빼고) 남은 시간 안에서 [second]로 한 번 더 묻는다.
  /// 남은 시간이 [minRetryTime]보다 적으면 [first]의 실패를 그대로 알린다.
  @visibleForTesting
  static Future<String> Function(Duration) fallbackAsker(
    Future<String> Function(Duration) first,
    Future<String> Function(Duration) second, {
    String label = '첫',
  }) =>
      (left) async {
        final watch = Stopwatch()..start();
        try {
          return await first(left);
        } catch (e) {
          final rest = left - watch.elapsed;
          if (e is TimeoutException || rest < minRetryTime) rethrow;
          debugPrint('Gemini $label 경로 실패($e): 다른 경로로 한 번 더 묻는다');
          return second(rest);
        }
      };

  /// Firebase AI Logic([_ai], course-80961 결제)으로 묻는 함수
  static Future<String> Function(Duration) _paidAsker(
    String prompt, {
    required Schema schema,
    String? systemInstruction,
    String? imageMimeType,
    Uint8List? imageBytes,
  }) {
    final model = _ai.generativeModel(
      model: _modelName,
      systemInstruction: systemInstruction == null ? null : Content.system(systemInstruction),
      generationConfig: GenerationConfig(
        responseMimeType: 'application/json',
        responseSchema: schema,
      ),
    );
    final content = imageBytes == null
        ? Content.text(prompt)
        : Content.multi([TextPart(prompt), InlineDataPart(imageMimeType ?? 'image/jpeg', imageBytes)]);
    return (left) => model.generateContent([content]).timeout(left).then((response) => response.text ?? '');
  }

  static const String _restBase = 'https://generativelanguage.googleapis.com/v1beta/models';

  /// 무료 키로 Gemini API에 한 번 묻고 답 글을 돌려준다. 키는 헤더로만 보낸다 (주소·로그·예외에 쓰지 않는다).
  /// 200이 아니면 [GeminiApiException] (429면 [isRateLimited], 503이면 [isOverloaded]).
  static Future<String> _post(String body, {String model = _modelName}) async {
    final response = await http.post(
      Uri.parse('$_restBase/$model:generateContent'),
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': ApiKeys.geminiApiKey,
      },
      body: body,
    );
    final reply = utf8.decode(response.bodyBytes);
    if (response.statusCode != 200) {
      throw GeminiApiException(response.statusCode, restErrorMessage(reply));
    }
    return restText(jsonDecode(reply));
  }

  /// Gemini API 요청 본문. 시스템 지시는 있을 때만, 사진은 [imageBytes]가 있을 때만 넣는다.
  /// 답 형식은 firebase_ai의 [Schema.toJson] 그대로 (부르는 쪽이 만든 [Schema]를 바꾸지 않아도 된다).
  @visibleForTesting
  static Map<String, Object> restBody(
    String prompt, {
    required Schema schema,
    String? systemInstruction,
    String? imageMimeType,
    Uint8List? imageBytes,
  }) =>
      {
        if (systemInstruction != null)
          'systemInstruction': {
            'parts': [
              {'text': systemInstruction},
            ],
          },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': prompt},
              if (imageBytes != null)
                {
                  'inlineData': {
                    'mimeType': imageMimeType ?? 'image/jpeg',
                    'data': base64Encode(imageBytes),
                  },
                },
            ],
          },
        ],
        'generationConfig': {
          'responseMimeType': 'application/json',
          'responseSchema': schema.toJson(),
        },
      };

  /// Gemini API 답에서 글을 꺼낸다: 첫 후보의 부분 가운데 생각(thought)이 아닌 글을 이어 붙인다.
  /// 후보가 없거나 글이 비면 예외 (부르는 쪽이 기본 방식으로 넘어간다).
  @visibleForTesting
  static String restText(Object? reply) {
    final candidates = reply is Map ? reply['candidates'] : null;
    if (candidates is! List || candidates.isEmpty) {
      final feedback = reply is Map ? reply['promptFeedback'] : null;
      final blocked = feedback is Map ? feedback['blockReason'] : null;
      throw FormatException('Gemini 답에 후보가 없어요${blocked == null ? '' : ' ($blocked)'}');
    }
    final first = candidates.first;
    final content = first is Map ? first['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    final text = [
      if (parts is List)
        for (final part in parts)
          if (part is Map && part['thought'] != true && part['text'] is String) part['text'] as String,
    ].join();
    if (text.trim().isEmpty) {
      final reason = first is Map ? first['finishReason'] : null;
      throw FormatException('Gemini 답이 비었어요${reason == null ? '' : ' ($reason)'}');
    }
    return text;
  }

  /// 200이 아닌 답에서 오류 글(error.message)을 꺼낸다. JSON이 아니면 답 앞부분.
  @visibleForTesting
  static String restErrorMessage(String reply) {
    try {
      final decoded = jsonDecode(reply);
      final error = decoded is Map ? decoded['error'] : null;
      final message = error is Map ? error['message'] : null;
      if (message is String && message.isNotEmpty) return message;
    } on FormatException {
      // JSON이 아니면 아래에서 앞부분을 쓴다
    }
    return reply.length > 200 ? reply.substring(0, 200) : reply;
  }

  /// 요청 한도(429)에 걸렸을 때 쉬는 시간과, 다시 물을 때 남아 있어야 하는 최소 시간
  static const Duration rateLimitDelay = Duration(milliseconds: 1500);
  static const Duration minRetryTime = Duration(seconds: 2);

  /// 요청 한도(429) 거절인지. Agent Platform은 429를 "Resource exhausted. Please try again later." 글로 돌려준다
  /// (firebase_ai의 [ServerException]. 2026-12-05 설문 반영 확인 실측). Developer API 무료 등급은 "quota"·"rate limit" 글.
  /// 무료 키로 직접 부를 때는 [GeminiApiException]의 상태 코드 429 (2026-12-09)
  static bool isRateLimited(Object error) =>
      (error is GeminiApiException && error.statusCode == 429) ||
      (error is FirebaseAIException &&
          RegExp(r'resource exhausted|resource_exhausted|error-code-429|quota|rate limit', caseSensitive: false)
              .hasMatch(error.message));

  /// 무료 키로 부를 때 요청이 몰려 잘렸는지 (503 UNAVAILABLE "This model is currently experiencing high demand").
  /// 무료 등급은 붐비면 먼저 버리는 용량(sheddable)을 쓰고 유료 등급은 보호된다 (AI Studio 상태 페이지).
  /// 2026-12-09 0시 무렵(미국 아침) 실측: gemini-3.1-flash-lite가 무료 키로 연달아 503이었다
  static bool isOverloaded(Object error) => error is GeminiApiException && error.statusCode == 503;

  /// [call]을 부르고, 요청 한도(429)에 걸리면 [delay] 쉬고 한 번만 다시 부른다 (2026-12-07, 바뀐 설문 반영 확인 5절:
  /// 혼자 코스 54번 중 8번이 429로 실패해 코스 소개가 비거나 직접 적은 음식이 빠졌다).
  /// 무료 키가 요청 몰림(503, [isOverloaded])으로 잘렸을 때도 같게 한 번만 다시 묻는다 (2026-12-09).
  /// 다시 부를 때도 처음 [timeout] 안에서 남은 시간만 쓴다 (코스 만들기가 더 늦어지지 않게). 남은 시간이
  /// [minRetryTime]보다 적으면 다시 묻지 않는다. [call]은 이번에 쓸 시간 한도를 받는다.
  static Future<T> retryOnRateLimit<T>(
    Future<T> Function(Duration left) call, {
    required Duration timeout,
    Duration delay = rateLimitDelay,
  }) async {
    final watch = Stopwatch()..start();
    try {
      return await call(timeout);
    } catch (e) {
      final left = timeout - watch.elapsed - delay;
      final overloaded = isOverloaded(e);
      if (!(overloaded || isRateLimited(e)) || left < minRetryTime) rethrow;
      debugPrint(overloaded
          ? 'Gemini 요청 몰림(503): ${delay.inMilliseconds}ms 쉬고 한 번 더 묻는다'
          : 'Gemini 요청 한도(429): ${delay.inMilliseconds}ms 쉬고 한 번 더 묻는다');
      await Future<void>.delayed(delay);
      return call(left);
    }
  }

  /// 같은 요청을 한 번 더 보내기 전에 기다리는 가장 긴 시간 ([hedged])
  static const Duration hedgeDelay = Duration(milliseconds: 4500);

  /// [timeout]에 맞춘 다시 보내기 전 기다리는 시간: [hedgeDelay]와 [timeout]의 절반 중 짧은 것
  /// (6초짜리 요청은 3초 뒤). 긴 답을 받는 요청(12초 넘게 기다리는 후기 요약·사진)은 보통도 오래 걸려서 다시 보내지 않는다 (null).
  static Duration? hedgeDelayFor(Duration timeout) {
    if (timeout > const Duration(seconds: 12)) return null;
    final half = timeout ~/ 2;
    return half < hedgeDelay ? half : hedgeDelay;
  }

  /// 마지막으로 한 번 더 보낼 때 남겨 두는 시간 (보통 답이 2초 안팎이라 3초면 받을 수 있다)
  static const Duration lastHedgeLeft = Duration(seconds: 3);

  /// 같은 요청을 더 보낼 때들 (2026-12-08 혼자 코스 시험: 한 번 더 보내도 100번 중 1~5번은 두 요청 모두 답이 없었다).
  /// 첫 번째는 [hedgeDelayFor], 두 번째는 [lastHedgeLeft]를 남기고 (10초 요청은 4.5초·7초 뒤).
  /// 두 번째가 첫 번째보다 1초 넘게 늦지 않으면(6초 요청) 한 번만. 다시 보내지 않는 요청은 빈 목록.
  static List<Duration> hedgeDelaysFor(Duration timeout) {
    final first = hedgeDelayFor(timeout);
    if (first == null) return const [];
    final last = timeout - lastHedgeLeft;
    return [first, if (last >= first + const Duration(seconds: 1)) last];
  }

  /// 같은 요청 두 번 중 먼저 온 답 (2026-12-08 실측: 혼자 코스 AI 기획을 72번 불렀더니 보통 2초 안팎에 답이 오는데
  /// 11번(15%)은 10초가 지나도 답이 없어 AI 없이 짠 코스가 나왔다. 생각 설정(기본·최소·낮음)과 관계없이 비슷했다).
  /// [delays](없으면 [after] 하나, 그것도 없으면 [hedgeDelaysFor])마다 그때까지 답이 없으면 같은 요청을 한 번 더 보내고
  /// 먼저 온 답을 쓴다. 모든 요청이 처음 [timeout] 안에서 끝난다 (코스 만들기가 더 늦어지지 않게). 남은 시간이
  /// [minRetryTime]보다 적으면 더 보내지 않는다. 처음 요청이 다시 보내기 전에 실패하면(연결 오류 등) 바로 실패를 알리고,
  /// 모두 실패하면 마지막 실패를 알린다. [call]은 이번에 쓸 시간 한도를 받는다.
  static Future<T> hedged<T>(
    Future<T> Function(Duration left) call, {
    required Duration timeout,
    Duration? after,
    List<Duration>? delays,
  }) {
    final waits = delays ?? (after != null ? [after] : hedgeDelaysFor(timeout));
    if (waits.isEmpty) return call(timeout);
    final watch = Stopwatch()..start();
    final done = Completer<T>();
    var running = 0;
    var sent = 0;
    final timers = <Timer>[];
    void stopTimers() {
      for (final t in timers) {
        t.cancel();
      }
    }

    void attempt(Duration left) {
      running++;
      final nth = ++sent;
      Future.sync(() => call(left)).then(
        (value) {
          if (done.isCompleted) return;
          stopTimers();
          if (nth > 1) debugPrint('Gemini 답: $nth번째 요청이 ${watch.elapsed.inMilliseconds}ms에 먼저 왔다');
          done.complete(value);
        },
        onError: (Object e, StackTrace s) {
          running--;
          // 다른 요청이 아직 답을 기다리면 그 답을 기다린다
          if (done.isCompleted || running > 0) return;
          stopTimers();
          done.completeError(e, s);
        },
      );
    }

    for (final wait in waits) {
      timers.add(Timer(wait, () {
        if (done.isCompleted || running == 0) return;
        final left = timeout - watch.elapsed;
        if (left < minRetryTime) return;
        debugPrint('Gemini 답이 ${wait.inMilliseconds}ms 넘게 없어서 같은 요청을 한 번 더 보낸다');
        attempt(left);
      }));
    }
    attempt(timeout);
    return done.future;
  }

  /// 프롬프트를 보내고 답변 텍스트를 받는다. 답이 비면 빈 문자열.
  Future<String> generateText(String prompt) async {
    debugPrint('==============================');
    debugPrint('Gemini 요청');
    debugPrint('프롬프트: $prompt');

    final response = await _model.generateContent([
      Content.text(prompt),
    ]);

    final text = response.text?.trim() ?? '';

    debugPrint('응답: $text');
    debugPrint('==============================');

    return text;
  }
}

/// 무료 키로 Gemini API를 직접 부를 때 200이 아닌 답 (2026-12-09). [message]는 답의 error.message (키는 들어가지 않는다)
class GeminiApiException implements Exception {
  const GeminiApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'GeminiApiException($statusCode): $message';
}
