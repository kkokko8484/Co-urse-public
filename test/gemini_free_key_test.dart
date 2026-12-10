import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:course_app/services/gemini_service.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-09: Gemini 무료 키로 Gemini API를 직접 부르는 길
/// ([GeminiService.restBody]·[GeminiService.restText]·[GeminiApiException]).
void main() {
  group('유료 먼저, 실패하면 무료 (2026-12-10)', () {
    test('기본은 유료 먼저, 무료 예비 모델은 3.5-flash-lite', () {
      expect(GeminiService.freeFirst, isFalse);
      expect(GeminiService.freeFallbackModel, 'gemini-3.5-flash-lite');
    });

    test('첫 경로가 되면 두 번째는 부르지 않는다', () async {
      var second = 0;
      final ask = GeminiService.fallbackAsker((_) async => 'paid', (_) async {
        second++;
        return 'free';
      });
      expect(await ask(const Duration(seconds: 10)), 'paid');
      expect(second, 0);
    });

    test('첫 경로가 실패하면 남은 시간으로 두 번째에 묻는다', () async {
      Duration? given;
      final ask = GeminiService.fallbackAsker(
        (_) async => throw Exception('Your prepayment credits are depleted'),
        (left) async {
          given = left;
          return 'free';
        },
      );
      expect(await ask(const Duration(seconds: 10)), 'free');
      expect(given, isNotNull);
      expect(given! <= const Duration(seconds: 10), isTrue);
    });

    test('시간 초과거나 남은 시간이 모자라면 두 번째로 넘어가지 않는다', () async {
      var second = 0;
      Future<String> free(Duration _) async {
        second++;
        return 'free';
      }

      final timedOut = GeminiService.fallbackAsker((_) async => throw TimeoutException('late'), free);
      await expectLater(timedOut(const Duration(seconds: 10)), throwsA(isA<TimeoutException>()));
      final short = GeminiService.fallbackAsker((_) async => throw Exception('503'), free);
      await expectLater(short(const Duration(seconds: 1)), throwsException);
      expect(second, 0);
    });
  });

  group('무료 키 요청 한도', () {
    test('429면 한도, 500이면 아니다', () {
      expect(
        GeminiService.isRateLimited(const GeminiApiException(429, 'Resource has been exhausted (e.g. check quota).')),
        isTrue,
      );
      expect(GeminiService.isRateLimited(const GeminiApiException(500, 'Internal error encountered.')), isFalse);
    });

    test('429면 쉬고 한 번 더 묻는다', () async {
      var calls = 0;
      final result = await GeminiService.retryOnRateLimit(
        (left) async {
          calls++;
          if (calls == 1) throw const GeminiApiException(429, 'Resource has been exhausted');
          return 'ok';
        },
        timeout: const Duration(seconds: 10),
        delay: Duration.zero,
      );
      expect(result, 'ok');
      expect(calls, 2);
    });

    test('503(요청 몰림)도 쉬고 한 번 더 묻고, 500은 다시 묻지 않는다', () async {
      expect(GeminiService.isOverloaded(const GeminiApiException(503, 'This model is currently experiencing high demand.')), isTrue);
      expect(GeminiService.isOverloaded(const GeminiApiException(429, 'Resource has been exhausted')), isFalse);
      expect(GeminiService.isOverloaded(const GeminiApiException(500, 'Internal error encountered.')), isFalse);

      var calls = 0;
      final result = await GeminiService.retryOnRateLimit(
        (left) async {
          calls++;
          if (calls == 1) throw const GeminiApiException(503, 'This model is currently experiencing high demand.');
          return 'ok';
        },
        timeout: const Duration(seconds: 10),
        delay: Duration.zero,
      );
      expect(result, 'ok');
      expect(calls, 2);

      calls = 0;
      await expectLater(
        GeminiService.retryOnRateLimit<String>(
          (left) async {
            calls++;
            throw const GeminiApiException(500, 'Internal error encountered.');
          },
          timeout: const Duration(seconds: 10),
          delay: Duration.zero,
        ),
        throwsA(isA<GeminiApiException>()),
      );
      expect(calls, 1);
    });
  });

  group('답 글 꺼내기', () {
    test('생각(thought) 부분은 빼고 글만 이어 붙인다', () {
      final reply = {
        'candidates': [
          {
            'content': {
              'role': 'model',
              'parts': [
                {'text': '먼저 조건을 따져 보면...', 'thought': true},
                {'text': '{"ok":'},
                {'text': '"yes"}'},
              ],
            },
            'finishReason': 'STOP',
          },
        ],
      };
      expect(GeminiService.restText(reply), '{"ok":"yes"}');
    });

    test('후보가 없으면 예외', () {
      expect(() => GeminiService.restText({'candidates': []}), throwsFormatException);
      expect(
        () => GeminiService.restText({
          'promptFeedback': {'blockReason': 'SAFETY'},
        }),
        throwsFormatException,
      );
      expect(() => GeminiService.restText(null), throwsFormatException);
    });

    test('생각만 있고 글이 비면 예외', () {
      final reply = {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': '생각만', 'thought': true},
              ],
            },
            'finishReason': 'MAX_TOKENS',
          },
        ],
      };
      expect(() => GeminiService.restText(reply), throwsFormatException);
    });

    test('오류 답에서 error.message를 꺼낸다', () {
      const reply = '{"error":{"code":429,"message":"Resource has been exhausted","status":"RESOURCE_EXHAUSTED"}}';
      expect(GeminiService.restErrorMessage(reply), 'Resource has been exhausted');
      expect(GeminiService.restErrorMessage('<html>Bad Gateway</html>'), '<html>Bad Gateway</html>');
    });
  });

  group('요청 본문', () {
    final schema = Schema.object(properties: {'ok': Schema.string()});

    test('글만 물을 때: 시스템 지시가 없으면 빼고, 답 형식은 Schema.toJson 그대로', () {
      final body = GeminiService.restBody('안녕', schema: schema);
      expect(body.containsKey('systemInstruction'), isFalse);
      expect(body['contents'], [
        {
          'role': 'user',
          'parts': [
            {'text': '안녕'},
          ],
        },
      ]);
      expect(body['generationConfig'], {
        'responseMimeType': 'application/json',
        'responseSchema': schema.toJson(),
      });
      expect(() => jsonEncode(body), returnsNormally);
    });

    test('시스템 지시와 사진이 있으면 넣는다', () {
      final body = GeminiService.restBody(
        '이 가게 찾아 줘',
        schema: schema,
        systemInstruction: '짧게 답해',
        imageMimeType: 'image/png',
        imageBytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(body['systemInstruction'], {
        'parts': [
          {'text': '짧게 답해'},
        ],
      });
      final parts = ((body['contents'] as List).single as Map)['parts'] as List;
      expect(parts.first, {'text': '이 가게 찾아 줘'});
      expect(parts.last, {
        'inlineData': {'mimeType': 'image/png', 'data': base64Encode([1, 2, 3])},
      });
    });
  });
}
