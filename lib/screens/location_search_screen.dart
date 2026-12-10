import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/kakao_local_service.dart';
import '../services/location_service.dart';
import '../widgets/location_blocked_help.dart';

export '../models/models.dart' show SelectedLocation;

class LocationSearchScreen extends StatefulWidget {
  /// 키워드 검색 (검색어, 기준 경도 x, 기준 위도 y). 비우면 카카오 키워드 검색. 테스트에서 바꿔 끼운다.
  final Future<List<KakaoPlace>> Function(String query, double x, double y)? searchKeyword;

  /// 주소 검색. 비우면 카카오 주소 검색. 테스트에서 바꿔 끼운다.
  final Future<List<KakaoAddress>> Function(String query)? searchAddress;

  const LocationSearchScreen({
    super.key,
    this.searchKeyword,
    this.searchAddress,
  });

  /// 기준 위치에서 이 거리 안의 결과를 먼저 보여 준다. 밖의 결과도 버리지 않고 뒤에 둔다. (2026-11-25 사용 테스트 S9)
  static const double nearMeters = 50000;

  /// 기준 위치가 없을 때 쓰는 곳: 서울시청 (S9)
  static const SelectedLocation defaultCenter = SelectedLocation(
    displayName: '서울시청',
    address: '',
    x: 126.9780,
    y: 37.5665,
  );

  @override
  State<LocationSearchScreen> createState() =>
      _LocationSearchScreenState();
}

class _LocationSearchScreenState
    extends State<LocationSearchScreen> {
  final TextEditingController _controller =
  TextEditingController();

  final KakaoLocalService _kakao =
  KakaoLocalService();

  final LocationService _locationService = LocationService();

  bool _locating = false;

  List<KakaoPlace> _placeResults = [];
  List<KakaoAddress> _addressResults = [];

  bool _loading = false;

  /// 2026-11-24 버그 점검 L7: 검색을 끝까지 마친 검색어. 결과가 0건이면 처음 안내 대신 "검색 결과가 없어요"를 보여 준다.
  /// (검색 전이거나 실패하면 null)
  String? _searchedQuery;

  /// L7: 검색 요청 번호. 늦게 온 예전 검색 결과는 버린다.
  int _searchRun = 0;

  /// 검색 기준 위치: 홈 기준 위치, 없으면 서울시청 (2026-11-25 사용 테스트 S9)
  SelectedLocation get _center =>
      CourseApiServiceLocation.selectedLocation ??
      LocationSearchScreen.defaultCenter;

  Future<List<KakaoPlace>> _keyword(String query, SelectedLocation center) =>
      widget.searchKeyword?.call(query, center.x, center.y) ??
      _kakao.searchKeyword(query, x: center.x, y: center.y);

  Future<List<KakaoAddress>> _address(String query) =>
      widget.searchAddress?.call(query) ?? _kakao.searchAddress(query);

  /// 기준 위치에서 [LocationSearchScreen.nearMeters] 안인지 (S9)
  static bool _isNear(SelectedLocation center, double x, double y) =>
      Geolocator.distanceBetween(center.y, center.x, y, x) <=
      LocationSearchScreen.nearMeters;

  /// 가까운 결과(50km 안)를 앞에, 나머지를 뒤에 둔다. 묶음 안은 카카오가 준 순서 그대로이고, 먼 결과도 버리지 않는다. (S9)
  static List<T> _nearFirst<T>(
    List<T> items,
    SelectedLocation center,
    (double, double) Function(T) coordOf,
  ) {
    final near = <T>[];
    final far = <T>[];
    for (final item in items) {
      final (x, y) = coordOf(item);
      (_isNear(center, x, y) ? near : far).add(item);
    }
    return [...near, ...far];
  }

  /// 로마자로만 친 검색어인지 (예: seongsu). 한글이 섞여 있으면 아니다. (S9)
  static bool _isRomanized(String query) =>
      RegExp(r'[A-Za-z]').hasMatch(query) &&
      !RegExp(r'[ㄱ-ㅎㅏ-ㅣ가-힣]').hasMatch(query);

  /// S9: 로마자 동네 이름에 'station'을 붙여 한 번 더 찾는다. 실패하면 빈 목록 (첫 검색 결과는 그대로 보여 준다)
  Future<List<KakaoPlace>> _stationFallback(
    String query,
    SelectedLocation center,
  ) async {
    try {
      return await _keyword('$query station', center);
    } catch (e) {
      debugPrint('역 이름으로 다시 찾기 실패: $e');
      return const [];
    }
  }

  /// S9: 검색어를 다 지우면 지난 결과·"결과가 없어요"를 지우고 처음 안내로 돌아간다.
  void _onQueryChanged(String text) {
    if (text.trim().isNotEmpty) return;
    if (!_loading &&
        _searchedQuery == null &&
        _placeResults.isEmpty &&
        _addressResults.isEmpty) {
      return;
    }

    setState(() {
      _searchRun++; // 아직 오고 있는 검색 결과는 버린다
      _loading = false;
      _searchedQuery = null;
      _placeResults = [];
      _addressResults = [];
    });
  }

  Future<void> _search() async {
    final query = _controller.text.trim();

    if (query.isEmpty) {
      return;
    }

    FocusScope.of(context).unfocus();

    final run = ++_searchRun;
    // 지금 화면에 있고, 이 요청이 가장 최근 것인지
    bool latest() => mounted && run == _searchRun;

    setState(() {
      _loading = true;
      _searchedQuery = null;
      _placeResults = [];
      _addressResults = [];
    });

    // S9: 기준 위치 좌표를 같이 넘겨서, 같은 이름이 여러 곳이면 가까운 곳을 고르게 한다.
    final center = _center;

    try {
      // 1. 장소명/지역명/역명 등을 키워드로 검색
      var placeResults = await _keyword(query, center);

      if (!latest()) return;

      // S9: 'seongsu'처럼 로마자로 친 동네 이름은 카카오가 지명 '성수면'(전북)으로 읽어 먼 곳만 준다.
      // 좌표를 넘겨도 더 가까운 '진안군 성수면'으로 바뀔 뿐이고, 'seongsu station'으로 찾으면 성수역이 먼저 나온다. (11/25 직접 요청해 확인)
      // 그래서 50km 안 결과가 하나도 없으면 'station'을 붙여 한 번 더 찾고 합친다.
      if (_isRomanized(query) &&
          !query.toLowerCase().contains('station') &&
          !placeResults.any((p) => _isNear(center, p.x, p.y))) {
        final more = await _stationFallback(query, center);

        if (!latest()) return;

        final seen = {for (final p in placeResults) p.id};
        placeResults = [
          ...placeResults,
          ...more.where((p) => p.id.isEmpty || seen.add(p.id)),
        ];
      }

      // 키워드 검색 결과가 있으면 가까운 곳부터 표시
      if (placeResults.isNotEmpty) {
        setState(() {
          _placeResults = _nearFirst(placeResults, center, (p) => (p.x, p.y));
          _searchedQuery = query;
        });
        return;
      }

      // 2. 키워드 결과가 없으면 주소 검색
      final addressResults = await _address(query);

      if (!latest()) return;

      setState(() {
        _addressResults =
            _nearFirst(addressResults, center, (a) => (a.x, a.y));
        _searchedQuery = query;
      });
    } catch (e) {
      debugPrint('동네 검색 실패: $e');
      if (!mounted || run != _searchRun) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '검색하지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.',
          ),
        ),
      );
    } finally {
      if (latest()) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  void _selectPlace(KakaoPlace place) {
    final location = SelectedLocation(
      displayName: place.name,
      address: place.roadAddressName.isNotEmpty
          ? place.roadAddressName
          : place.addressName,
      x: place.x,
      y: place.y,
    );

    Navigator.of(context).pop(location);
  }

  void _selectAddress(KakaoAddress address) {
    final location = SelectedLocation(
      displayName: address.shortName,
      address: address.addressName,
      x: address.x,
      y: address.y,
    );

    Navigator.of(context).pop(location);
  }

  /// GPS로 현재 위치를 받아 바로 선택한다.
  Future<void> _useCurrentLocation() async {
    if (_locating) return;

    FocusScope.of(context).unfocus();
    setState(() => _locating = true);

    try {
      final location = await _locationService.getCurrentLocation();

      if (!mounted) return;
      Navigator.of(context).pop(location);
    } on LocationException catch (e) {
      if (!mounted) return;
      await _showLocationError(e);
    } catch (e) {
      // 2026-11-24 버그 점검 (L17과 같은 문제): 카카오·네트워크 오류 원문(영어, 좌표가 든 주소)은 화면에 보이지 않게 한다.
      debugPrint('현재 위치 가져오기 실패: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('현재 위치를 가져오지 못했어요.\n인터넷 연결을 확인하고 다시 시도해 주세요.')),
      );
    } finally {
      if (mounted) {
        setState(() => _locating = false);
      }
    }
  }

  Future<void> _showLocationError(LocationException e) async {
    // 2026-12-10 웹에서 막혔으면 열린 곳(사파리·카카오톡·네이버 앱 등)에 맞춰 푸는 방법을 보여 준다
    if (kIsWeb && e.reason == LocationFailure.deniedForever) return showLocationBlockedHelp(context);
    // 웹은 기기 설정을 열 수 없어서 [설정 열기]를 두지 않는다 (문구가 브라우저 설정을 알려 준다)
    final needsSettings = e.reason != LocationFailure.denied && LocationService.canOpenSettings;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: Text(e.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('닫기'),
          ),
          if (needsSettings)
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _locationService.openSettingsFor(e.reason);
              },
              child: const Text('설정 열기'),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasPlaceResults = _placeResults.isNotEmpty;
    final hasAddressResults = _addressResults.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('만날 장소 선택'),
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 20,
        ),
        child: Column(
          children: [
            const SizedBox(height: 8),

            TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              // S9: 검색어를 다 지우면 처음 안내로
              onChanged: _onQueryChanged,
              decoration: InputDecoration(
                hintText: '주소나 장소를 검색해주세요',
                prefixIcon: const Icon(
                  Icons.search,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(
                    Icons.arrow_forward,
                  ),
                  onPressed: _search,
                ),
              ),
            ),

            const SizedBox(height: 10),

            // 현재 위치로 설정
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: _locating ? null : _useCurrentLocation,
                icon: _locating
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location, size: 18),
                label: Text(_locating ? '현재 위치 확인 중...' : '현재 위치로 설정'),
              ),
            ),

            const SizedBox(height: 20),

            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 30),
                child: CircularProgressIndicator(),
              )
            // L7: 검색했는데 0건이면 처음 안내문 대신 따로 알려 준다.
            else if (!hasPlaceResults &&
                !hasAddressResults &&
                _searchedQuery != null)
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Column(
                  children: [
                    Text(
                      '"$_searchedQuery" 검색 결과가 없어요',
                      textAlign: TextAlign.center,
                      style: AppText.bodyStrong,
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '역 이름이나 동네 이름, 주소로 찾아보세요.',
                      textAlign: TextAlign.center,
                      style: AppText.label,
                    ),
                  ],
                ),
              )
            else if (!hasPlaceResults &&
                !hasAddressResults)
              const Padding(
                padding: EdgeInsets.only(top: 40),
                child: Text(
                  '주소나 장소를 검색해보세요.',
                  style: AppText.label,
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  itemCount: hasPlaceResults
                      ? _placeResults.length
                      : _addressResults.length,
                  separatorBuilder: (_, __) =>
                  const Divider(height: 1),
                  itemBuilder: (context, index) {
                    // 장소 검색 결과
                    if (hasPlaceResults) {
                      final item =
                      _placeResults[index];

                      final address =
                      item.roadAddressName.isNotEmpty
                          ? item.roadAddressName
                          : item.addressName;

                      return ListTile(
                        contentPadding:
                        const EdgeInsets.symmetric(
                          vertical: 8,
                        ),
                        leading: const Icon(
                          Icons.location_on_outlined,
                          color: AppColors.primary,
                        ),
                        title: Text(
                          item.name,
                          style: AppText.bodyStrong,
                        ),
                        subtitle: Padding(
                          padding:
                          const EdgeInsets.only(
                            top: 5,
                          ),
                          child: Text(
                            address,
                            style: AppText.caption,
                          ),
                        ),
                        onTap: () =>
                            _selectPlace(item),
                      );
                    }

                    // 주소 검색 결과
                    final item =
                    _addressResults[index];

                    return ListTile(
                      contentPadding:
                      const EdgeInsets.symmetric(
                        vertical: 8,
                      ),
                      leading: const Icon(
                        Icons.location_on_outlined,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        item.shortName,
                        style: AppText.bodyStrong,
                      ),
                      subtitle: Padding(
                        padding:
                        const EdgeInsets.only(
                          top: 5,
                        ),
                        child: Text(
                          item.addressName,
                          style: AppText.caption,
                        ),
                      ),
                      onTap: () =>
                          _selectAddress(item),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}