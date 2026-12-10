class ApiKeys {
  ApiKeys._();

  static const kakaoRestApiKey = String.fromEnvironment(
    'KAKAO_REST_API_KEY',
  );

  static const naverClientId = String.fromEnvironment(
    'NAVER_CLIENT_ID',
  );

  static const naverClientSecret = String.fromEnvironment(
    'NAVER_CLIENT_SECRET',
  );

  static const tmapAppKey = String.fromEnvironment(
    'TMAP_APP_KEY',
  );

  static const googlePlacesApiKey = String.fromEnvironment(
    'GOOGLE_PLACES_API_KEY',
  );

  /// Gemini API 무료 키 (결제를 연결하지 않은 별도 프로젝트에서 만든 키, 2026-12-09).
  /// 있으면 GeminiService가 Gemini API를 직접 부르고, 없으면 Firebase AI Logic을 쓴다.
  static const geminiApiKey = String.fromEnvironment(
    'GEMINI_API_KEY',
  );
}