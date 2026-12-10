import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'kakao_local_service.dart';

enum LocationFailure { serviceDisabled, denied, deniedForever }

class LocationException implements Exception {
  final LocationFailure reason;
  final String message;

  const LocationException(this.reason, this.message);

  @override
  String toString() => message;
}

/// GPS 현재 위치와 홈 상단 기준 위치(저장된 위치)를 관리한다.
class LocationService {
  /// 사용자가 직접 고른 위치만 저장한다.
  static const _savedLocationKey = 'picked_location';

  /// 예전 버전이 GPS 위치까지 저장하던 키. 남아 있으면 지운다.
  static const _legacyLocationKey = 'saved_location';

  /// 이번 실행에서 사용자가 기준 위치를 직접 골랐는지 (홈 상단·탐색·만날 곳 화면이 같이 쓴다).
  /// true면 늦게 온 GPS 위치가 고른 위치를 덮지 않는다. 로그아웃하면 홈이 false로 되돌린다.
  // 2026-11-24 버그 점검 M29: 예전엔 홈 상단에서 고를 때만 남아서, 탐색에서 고른 동네가 GPS로 덮였다.
  static bool userPickedLocation = false;

  final KakaoLocalService _kakao = KakaoLocalService();

  /// 앱을 켤 때 위치 권한을 묻는다. 권한이 허용된 상태면 true.
  /// 2026-12-08 피드백: 예전엔 맨 처음 한 번만 물어서, 한 번 거절하거나 '이번만 허용'을 고르면
  /// 다음 실행부터 다시 묻지 않고 현재 위치를 못 가져왔다. 이제 허용 전이면 켤 때마다 묻는다.
  /// (안드로이드는 두 번 거절하면 스스로 더 띄우지 않고, '다시 묻지 않음'(deniedForever)이면 묻지 않는다.
  ///  웹은 브라우저가 허용·차단을 기억한다.)
  ///
  /// 2026-12-10 웹: 켜자마자 브라우저 팝업을 띄우면 이유를 모른 채 '허용 안 함'을 누르기 쉽고, 사파리는 그 답을 기억해
  /// 다시 묻지 않았다. 웹은 이미 허용된 경우에만 true를 돌려주고 묻지 않는다. 묻는 건 홈의 [현재 위치 쓰기]를 눌렀을 때.
  Future<bool> requestPermissionOnLaunch() async {
    var permission = await Geolocator.checkPermission();
    if (kIsWeb) return permission == LocationPermission.always || permission == LocationPermission.whileInUse;

    if (permission == LocationPermission.denied ||
        (kIsWeb && permission == LocationPermission.unableToDetermine)) {
      permission = await Geolocator.requestPermission();
    }

    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  /// 위치 서비스와 권한을 확인한다. 권한이 없으면 팝업을 다시 띄우고,
  /// 그래도 쓸 수 없으면 [LocationException].
  Future<void> ensurePermission() async {
    // 웹: geolocator_web의 requestPermission은 위치를 못 받기만 해도(실내·시간 초과) '막힘'으로 돌려줘서,
    // 허용해 놓고도 '위치 권한이 막혀 있어요'가 떴다 (2026-12-10). 웹은 확실히 막힌 경우만 여기서 알리고,
    // 묻는 건 위치를 받을 때 브라우저가 한다 ([_currentPositionOnWeb]).
    if (kIsWeb) {
      if (await Geolocator.checkPermission() == LocationPermission.deniedForever) throw _webBlocked;
      return;
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationException(
        LocationFailure.serviceDisabled,
        '위치 서비스가 꺼져 있어요.\n기기 설정에서 위치를 켜주세요.',
      );
    }

    var permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      throw const LocationException(
        LocationFailure.denied,
        '위치 권한을 허용해야 현재 위치로 설정할 수 있어요.',
      );
    }

    if (permission == LocationPermission.deniedForever) {
      // 웹은 앱 설정을 열 수 없어서([canOpenSettings]) 어디서 켜는지 글로 알린다
      throw LocationException(
        LocationFailure.deniedForever,
        kIsWeb
            ? '이 사이트의 위치 권한이 막혀 있어요.\n브라우저(사파리) 설정에서 이 사이트의 위치를 허용해 주세요.'
            : '위치 권한이 꺼져 있어요.\n설정에서 위치 권한을 허용해주세요.',
      );
    }
  }

  /// 현재 GPS 위치를 카카오 주소로 변환해서 돌려준다.
  /// 권한이 없으면 권한 팝업을 다시 띄우고, 실패하면 [LocationException].
  Future<SelectedLocation> getCurrentLocation() async {
    await ensurePermission();

    final position = await _currentPosition();

    // 카카오 API는 x = 경도, y = 위도
    final address = await _kakao.coordToAddress(
      x: position.longitude,
      y: position.latitude,
    );

    final regionName = [address?.region2, address?.region3]
        .whereType<String>()
        .where((part) => part.isNotEmpty)
        .join(' ');

    // 주소를 못 찾으면(한국 밖 위치 등) "현재 위치" 같은 이름 없는 위치로 쓰지 않는다.
    // 이 위치로는 주변 가게도 찾을 수 없어서, 부르는 쪽이 저장된 위치나 직접 고르기로 대신한다.
    if (address == null || regionName.isEmpty) {
      throw Exception('현재 위치의 주소를 찾지 못했어요. 동네를 직접 골라 주세요.');
    }

    return SelectedLocation(
      displayName: regionName,
      address: address.roadAddressName.isNotEmpty
          ? address.roadAddressName
          : address.addressName,
      x: position.longitude,
      y: position.latitude,
    );
  }

  /// 현재 GPS 좌표.
  /// 위치가 그대로면(에뮬레이터, 실내) 새 위치가 늦게 오거나 안 와서 시간 초과가 나므로,
  /// 2분 안에 받은 위치가 있으면 그걸 바로 쓰고, 시간 초과면 마지막으로 알던 위치로 대신한다.
  Future<Position> _currentPosition() async {
    if (kIsWeb) return _currentPositionOnWeb();
    final last = await Geolocator.getLastKnownPosition();
    if (last != null &&
        DateTime.now().difference(last.timestamp) < const Duration(minutes: 2)) {
      return last;
    }

    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 10),
        ),
      );
    } on TimeoutException {
      if (last != null) return last;
      // GPS 신호를 못 받은 경우 (실내, 에뮬레이터). 원래 오류 문구 대신 알아듣기 쉽게 알린다.
      throw Exception('GPS 신호를 받지 못했어요. 잠시 후 다시 시도하거나 동네를 검색해 주세요.');
    }
  }

  /// 웹에서 위치가 막혔을 때 (화면은 [LocationFailure.deniedForever]를 보고 열린 곳에 맞춘 안내 창을 띄운다)
  static const _webBlocked = LocationException(
    LocationFailure.deniedForever,
    '이 사이트의 위치가 막혀 있어요.\n브라우저나 폰 설정에서 이 사이트의 위치를 허용해 주세요.',
  );

  /// 웹(geolocator_web) 현재 위치 (2026-12-09: 웹에서 '현재 위치'가 늘 실패했다).
  /// - 마지막 위치(getLastKnownPosition)는 웹에서 지원하지 않아 부르는 순간 오류가 난다
  ///   → 2분 안에 받은 위치는 브라우저가 가진 것을 쓰게 한다 (maximumAge, 앱의 '2분 안 마지막 위치'와 같은 뜻).
  /// - timeLimit은 웹에서 마이크로초로 넘어가 10초가 약 2.8시간이 된다 → 넘기지 않고 여기서 10초를 잰다.
  /// - 2026-12-10: 실내에서 10초 안에 못 받으면 바로 실패였다 → 한 번 더, 30분 안에 받은 위치까지 받아들이며 기다린다.
  ///   거부(code 1)면 다시 해도 같으니 바로 [_webBlocked]. 처음 묻는 팝업을 사용자가 읽는 동안은 시간을 재지 않게 넉넉히 둔다.
  Future<Position> _currentPositionOnWeb() async {
    Future<Position> once(Duration maximumAge, Duration wait) => Geolocator.getCurrentPosition(
          locationSettings: WebSettings(accuracy: LocationAccuracy.medium, maximumAge: maximumAge),
        ).timeout(wait);
    try {
      try {
        return await once(const Duration(minutes: 5), const Duration(seconds: 20));
      } on PermissionDeniedException {
        rethrow;
      } catch (e) {
        debugPrint('웹 현재 위치 첫 시도 실패, 한 번 더: $e');
        return await once(const Duration(minutes: 30), const Duration(seconds: 12));
      }
    } on PermissionDeniedException {
      throw _webBlocked;
    } catch (e) {
      debugPrint('웹 현재 위치 실패: $e');
      throw Exception('GPS 신호를 받지 못했어요. 잠시 후 다시 시도하거나 동네를 검색해 주세요.');
    }
  }

  /// 기기 설정(위치·앱 권한)을 열 수 있는지. 웹은 브라우저가 막아서 열 수 없다 (geolocator_web이 오류를 낸다).
  static bool get canOpenSettings => !kIsWeb;

  Future<void> openSettingsFor(LocationFailure reason) async {
    if (!canOpenSettings) return;
    await (reason == LocationFailure.serviceDisabled
        ? Geolocator.openLocationSettings()
        : Geolocator.openAppSettings());
  }

  /// 홈 상단 기준 위치 저장/불러오기 (배달 앱처럼 다음 실행 때도 유지)
  Future<void> saveLocation(SelectedLocation location) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_savedLocationKey, jsonEncode(location.toMap()));
  }

  /// 로그아웃하면 저장된 위치를 지워 처음 상태로 돌린다.
  Future<void> clearSavedLocation() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_savedLocationKey);
    await prefs.remove(_legacyLocationKey);
  }

  Future<SelectedLocation?> loadSavedLocation() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_legacyLocationKey);
    final raw = prefs.getString(_savedLocationKey);
    if (raw == null) return null;

    try {
      final location = SelectedLocation.fromMap(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (location == null) return null;
      // 예전 버전이 저장한 이름 없는 위치("현재 위치")나 한국 밖 좌표는 쓰지 않는다.
      // (이 위치로는 주변 가게를 찾을 수 없어 탐색·추천이 비게 된다)
      final inKorea = location.x >= 124 && location.x <= 132 &&
          location.y >= 33 && location.y <= 39;
      if (location.displayName == '현재 위치' || !inKorea) {
        await prefs.remove(_savedLocationKey);
        return null;
      }
      return location;
    } catch (_) {
      return null;
    }
  }
}
