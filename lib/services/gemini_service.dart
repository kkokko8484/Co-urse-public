import 'dart:convert';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/material.dart';

/// Firebase AI Logic(Agent Platform Gemini API, 구 Vertex AI)로 Gemini를 호출한다.
/// 앱에는 Gemini 키가 없고, Firebase 프로젝트 설정으로 인증한다.
/// Gemini Developer API는 결제 계정이 연결되면 AI Studio 선불 잔액에서 빠져서(잔액 0이면 429 거절)
/// Google Cloud 결제(무료 체험 크레딧)로 처리되는 Agent Platform을 쓴다.
/// 사용 전 Firebase 콘솔 → AI Logic → 설정에서 Agent Platform Gemini API를 켜야 한다.
class GeminiService {
  /// 가볍고 저렴한 모델. 더 좋은 답이 필요하면 'gemini-3.5-flash'로 바꾼다.
  static const String _modelName = 'gemini-3.1-flash-lite';

  final GenerativeModel _model;

  GeminiService({String? systemInstruction})
      : _model = FirebaseAI.agentPlatform().generativeModel(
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
    final model = FirebaseAI.agentPlatform().generativeModel(
      model: _modelName,
      systemInstruction:
          systemInstruction == null ? null : Content.system(systemInstruction),
      generationConfig: GenerationConfig(
        responseMimeType: 'application/json',
        responseSchema: schema,
      ),
    );

    debugPrint('Gemini JSON 요청: $prompt');
    final response =
        await model.generateContent([Content.text(prompt)]).timeout(timeout);
    final text = response.text?.trim() ?? '';
    debugPrint('Gemini JSON 응답: $text');

    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Gemini 응답이 JSON 객체가 아니에요.');
    }
    return decoded;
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
