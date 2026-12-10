import 'dart:async';

import 'package:course_app/services/gemini_service.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08: AI 답이 가끔 10초 넘게 없어서(72번 중 11번) 같은 요청을 한 번 더 보내고 먼저 온 답을 쓴다 ([GeminiService.hedged]).
void main() {
  late DebugPrintCallback originalPrint;

  setUp(() {
    originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });

  tearDown(() => debugPrint = originalPrint);

  const timeout = Duration(seconds: 3);
  const after = Duration(milliseconds: 200);

  test('답이 빨리 오면 한 번만 보낸다', () async {
    var calls = 0;
    final result = await GeminiService.hedged((left) async {
      calls++;
      return 'ok';
    }, timeout: timeout, after: after);
    expect(result, 'ok');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(calls, 1, reason: '답이 온 뒤에는 다시 보내지 않는다');
  });

  test('처음 요청이 멈추면 한 번 더 보내고 그 답을 쓴다 (처음 시간 한도 안에서)', () async {
    final limits = <Duration>[];
    final watch = Stopwatch()..start();
    final result = await GeminiService.hedged((left) {
      limits.add(left);
      if (limits.length == 1) return Completer<String>().future.timeout(left); // 멈춘 요청
      return Future.value('두 번째 답');
    }, timeout: timeout, after: after);
    expect(result, '두 번째 답');
    expect(limits, hasLength(2));
    expect(limits.first, timeout);
    expect(limits.last, lessThan(timeout - after + const Duration(milliseconds: 50)));
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('처음 요청이 다시 보내기 전에 실패하면 바로 실패를 알린다 (다시 보내지 않는다)', () async {
    var calls = 0;
    await expectLater(
      GeminiService.hedged<String>((left) async {
        calls++;
        throw ServerException('Internal error');
      }, timeout: timeout, after: after),
      throwsA(isA<ServerException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(calls, 1);
  });

  test('두 번째 요청이 실패하면 처음 요청의 답을 기다린다', () async {
    var calls = 0;
    final result = await GeminiService.hedged((left) async {
      calls++;
      if (calls == 1) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return '처음 답';
      }
      throw ServerException('Internal error');
    }, timeout: timeout, after: after);
    expect(result, '처음 답');
    expect(calls, 2);
  });

  test('둘 다 답이 없으면 처음 시간 한도에 실패한다 (더 늦어지지 않는다)', () async {
    final watch = Stopwatch()..start();
    await expectLater(
      GeminiService.hedged<String>((left) => Completer<String>().future.timeout(left),
          timeout: const Duration(milliseconds: 2600), after: after),
      throwsA(isA<TimeoutException>()),
    );
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 3000)));
  });

  test('남은 시간이 모자라면 다시 보내지 않는다', () async {
    var calls = 0;
    await expectLater(
      GeminiService.hedged<String>((left) {
        calls++;
        return Completer<String>().future.timeout(left);
      }, timeout: const Duration(milliseconds: 2100), after: after),
      throwsA(isA<TimeoutException>()),
    );
    expect(calls, 1, reason: '2.1초 중 0.2초 뒤면 남은 시간(1.9초)이 최소 2초보다 적다');
  });

  // 2026-12-08 혼자 코스 시험: 한 번 더 보내도 100번 중 1~5번은 두 요청 모두 답이 없었다 → 3초를 남기고 한 번 더
  test('두 요청이 모두 멈추면 세 번째 요청을 보내고 그 답을 쓴다', () async {
    final limits = <Duration>[];
    final result = await GeminiService.hedged((left) {
      limits.add(left);
      if (limits.length < 3) return Completer<String>().future.timeout(left);
      return Future.value('세 번째 답');
    }, timeout: const Duration(seconds: 5), delays: const [Duration(milliseconds: 200), Duration(milliseconds: 400)]);
    expect(result, '세 번째 답');
    expect(limits, hasLength(3));
    expect(limits.last, lessThan(const Duration(milliseconds: 4650)));
  });

  test('먼저 온 답이 있으면 남은 때에 더 보내지 않는다', () async {
    var calls = 0;
    final result = await GeminiService.hedged((left) async {
      final nth = ++calls;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return '답 $nth';
    }, timeout: const Duration(seconds: 5), delays: const [Duration(milliseconds: 200), Duration(milliseconds: 600)]);
    expect(result, '답 1');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(calls, 2, reason: '0.2초에 한 번 더 보냈지만, 0.3초에 답이 와서 0.6초에는 보내지 않는다');
  });

  test('더 보낼 때: 10초 요청은 4.5초·7초, 12초는 4.5초·9초, 6초는 3초 한 번, 25초는 보내지 않는다', () {
    expect(GeminiService.hedgeDelaysFor(const Duration(seconds: 10)),
        const [Duration(milliseconds: 4500), Duration(seconds: 7)]);
    expect(GeminiService.hedgeDelaysFor(const Duration(seconds: 12)),
        const [Duration(milliseconds: 4500), Duration(seconds: 9)]);
    expect(GeminiService.hedgeDelaysFor(const Duration(seconds: 6)), const [Duration(seconds: 3)]);
    expect(GeminiService.hedgeDelaysFor(const Duration(seconds: 25)), isEmpty);
  });

  test('기다리는 시간: 10초 요청은 4.5초, 6초 요청은 3초, 25초(후기 요약·사진)는 다시 보내지 않는다', () {
    expect(GeminiService.hedgeDelayFor(const Duration(seconds: 10)), const Duration(milliseconds: 4500));
    expect(GeminiService.hedgeDelayFor(const Duration(seconds: 12)), const Duration(milliseconds: 4500));
    expect(GeminiService.hedgeDelayFor(const Duration(seconds: 6)), const Duration(seconds: 3));
    expect(GeminiService.hedgeDelayFor(const Duration(seconds: 25)), isNull);
  });
}
