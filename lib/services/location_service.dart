import 'dart:async';
import 'dart:convert';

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
  static const _askedKey = 'location_permission_asked';
  /// 사용자가 직접 고른 위치만 저장한다.
  static const _savedLocationKey = 'picked_location';

  /// 예전 버전이 GPS 위치까지 저장하던 키. 남아 있으면 지운다.
  static const _legacyLocationKey = 'saved_location';

  final KakaoLocalService _kakao = KakaoLocalService();

  /// 앱 최초 실행 때 한 번만 위치 권한 팝업을 띄운다.
  /// 권한이 허용된 상태면 true.
  Future<bool> requestPermissionOnFirstLaunch() async {
    final prefs = await SharedPreferences.getInstance();
    var permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied &&
        !(prefs.getBool(_askedKey) ?? false)) {
      await prefs.setBool(_askedKey, true);
      permission = await Geolocator.requestPermission();
    }

    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  /// 위치 서비스와 권한을 확인한다. 권한이 없으면 팝업을 다시 띄우고,
  /// 그래도 쓸 수 없으면 [LocationException].
  Future<void> ensurePermission() async {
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
      throw const LocationException(
        LocationFailure.deniedForever,
        '위치 권한이 꺼져 있어요.\n설정에서 위치 권한을 허용해주세요.',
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

  Future<void> openSettingsFor(LocationFailure reason) {
    return reason == LocationFailure.serviceDisabled
        ? Geolocator.openLocationSettings()
        : Geolocator.openAppSettings();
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
