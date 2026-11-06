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
}