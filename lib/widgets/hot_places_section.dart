import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/google_places_service.dart';
import '../services/hot_place_service.dart';
import '../services/place_info_service.dart';
import 'hot_place_sheet.dart';

/// 홈 '요즘 뜨는 곳' (docs/specs/home_hot_places.md, 시안 A '사진 카드 그대로')
/// 동네 칩(기준 위치에서 가까운 동네가 맨 앞) + 요즘 뜨는 곳 사진 카드 + 많이 찾아가는 곳 목록.
/// 카드를 누르면 '왜 뜨는 곳인가요?' 시트 → [이 장소로 코스 짜기].
/// 홈의 다른 칸과 같은 모양: 제목 줄, 좌우 20 여백, 200×248 사진 카드.
class HotPlacesSection extends StatefulWidget {
  const HotPlacesSection({super.key});

  @override
  State<HotPlacesSection> createState() => _HotPlacesSectionState();
}

class _HotPlacesSectionState extends State<HotPlacesSection> {
  static const double _cardWidth = 200;
  static const double _cardHeight = 248;

  /// 홈 카드로는 이만큼만
  static const int _cardLimit = 10;

  final HotPlaceService _service = HotPlaceService();
  late Future<List<HotArea>> _future;

  SelectedLocation? _location;

  /// 사용자가 고른 동네 (없으면 맨 앞 동네)
  String? _selectedCode;

  @override
  void initState() {
    super.initState();
    _location = CourseApiServiceLocation.selectedLocation;
    _future = _load();
    CourseApiServiceLocation.changes.addListener(_onLocationChanged);
  }

  @override
  void dispose() {
    CourseApiServiceLocation.changes.removeListener(_onLocationChanged);
    super.dispose();
  }

  Future<List<HotArea>> _load() async {
    try {
      return await _service.loadAreas();
    } catch (e) {
      // 못 읽어도 홈은 그대로 쓴다 (안내와 [다시 시도]만 보인다).
      // 2026-11-24 버그 점검 L15: 실패를 빈 목록으로 바꿔서 '모으고 있어요'에서 멈췄다.
      debugPrint('요즘 뜨는 곳 불러오기 실패: $e');
      rethrow;
    }
  }

  void _retry() {
    setState(() {
      _future = _load();
    });
  }

  void _onLocationChanged() {
    if (!mounted) return;
    setState(() {
      _location = CourseApiServiceLocation.selectedLocation;
      // 기준 위치가 바뀌면 새 위치에서 가장 가까운 동네부터 다시 보여 준다.
      _selectedCode = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<HotArea>>(
      future: _future,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final location = _location;
        final areas = HotPlaceService.order(
          snapshot.data ?? const [],
          lat: location?.y,
          lng: location?.x,
        );
        final selected = areas.isEmpty
            ? null
            : areas.firstWhere((a) => a.code == _selectedCode, orElse: () => areas.first);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: SizedBox(
                height: 36,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('요즘 뜨는 곳', style: AppText.title3),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text('최근 4주 블로그 글이 늘었고, 구글 리뷰로도 확인된 곳이에요', style: AppText.caption),
            ),
            const SizedBox(height: 14),
            if (loading)
              _placeholder()
            else if (snapshot.hasError)
              _infoCard(
                icon: Icons.wifi_off_rounded,
                title: '불러오지 못했어요',
                subtitle: '인터넷 연결을 확인하고 다시 시도해 주세요',
                onRetry: _retry,
              )
            else if (selected == null)
              _infoCard(
                icon: Icons.local_fire_department_outlined,
                title: '동네별로 요즘 뜨는 곳을 모으고 있어요',
                subtitle: '매일 새벽 동네마다 블로그 글을 새로 세요',
              )
            else ...[
              _areaChips(areas, selected),
              const SizedBox(height: 14),
              ..._areaBody(selected),
            ],
          ],
        );
      },
    );
  }

  Widget _areaChips(List<HotArea> areas, HotArea selected) {
    // 2026-11-24 버그 점검 L19: 3km 안에 동네가 없으면(예: 서울 밖) 핀을 붙이지 않는다.
    final nearestCode = HotPlaceService.nearAreaCode(areas, lat: _location?.y, lng: _location?.x);
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: areas.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final area = areas[index];
          return _AreaChip(
            label: area.short,
            selected: area.code == selected.code,
            near: area.code == nearestCode,
            onTap: () => setState(() => _selectedCode = area.code),
          );
        },
      ),
    );
  }

  List<Widget> _areaBody(HotArea area) {
    final shown = area.shown.take(_cardLimit).toList();
    return [
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text('${area.short}은(는) 아직 확인을 마친 뜨는 곳이 없어요', style: AppText.label),
        )
      else
        SizedBox(
          height: _cardHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: shown.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) => _HotPlaceCard(
              area: area,
              place: shown[index],
              walkMinutes: HotPlaceService.walkMinutes(_location, shown[index].lat, shown[index].lng),
              onTap: () => showHotPlaceSheet(context, area: area, place: shown[index]),
            ),
          ),
        ),
      if (area.popularShown.isNotEmpty) ...[
        const SizedBox(height: 16),
        _PopularBox(area: area, location: _location),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        child: Text(
          [
            '${area.baseLabel} · 카카오 블로그 · Google 지도',
            HotPlaceService.areaAttribution,
            if (area.popularShown.isNotEmpty) HotPlaceService.popularAttribution,
          ].join('\n'),
          style: AppText.small.copyWith(color: AppColors.textSecondary),
        ),
      ),
    ];
  }

  Widget _placeholder() {
    return SizedBox(
      height: _cardHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 2,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, __) => Container(
          width: _cardWidth,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
        ),
      ),
    );
  }

  /// 안내 카드 (홈 '다가오는 일정'이 없을 때 카드와 같은 모양). [onRetry]가 있으면 오른쪽에 [다시 시도].
  Widget _infoCard({required IconData icon, required String title, required String subtitle, VoidCallback? onRetry}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md + 2),
              ),
              child: Icon(icon, size: 24, color: AppColors.textTertiary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.headline),
                  const SizedBox(height: 2),
                  Text(subtitle, style: AppText.caption),
                ],
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(foregroundColor: AppColors.primary),
                child: const Text('다시 시도', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 동네 칩. 선택하면 연한 주황 바탕 + 주황 테두리, 기준 위치에서 가장 가까운 동네엔 핀.
class _AreaChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool near;
  final VoidCallback onTap;

  const _AreaChip({required this.label, required this.selected, required this.near, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: near ? '$label, 기준 위치와 가장 가까운 동네' : label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.fromLTRB(near ? 10 : 14, 0, 14, 0),
          decoration: BoxDecoration(
            color: selected ? AppColors.primarySoft : AppColors.background,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? AppColors.primary : AppColors.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (near) ...[
                Icon(Icons.location_on_rounded, size: 16, color: selected ? AppColors.primary : AppColors.textTertiary),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? AppColors.primaryDark : AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 가게 사진·리뷰 수 (볼 때마다 가져온다). 2026-12-10 구글 대신 카카오맵 정보 ([PlaceInfoService.lookupById])
class HotPlaceGoogle {
  HotPlaceGoogle._();

  static final GooglePlacesService _places = GooglePlacesService();

  /// 앱이 켜져 있는 동안만 기억한다 (같은 카드를 다시 그릴 때 또 부르지 않게)
  static final Map<String, Future<GooglePlace?>> _cache = {};

  /// 정보를 못 받은 때 (1분 지나면 다시 묻는다)
  static final Map<String, DateTime> _missAt = {};

  /// [kakaoId]: 카카오 장소 id
  static Future<GooglePlace?> of(String? kakaoId) {
    if (kakaoId == null || kakaoId.isEmpty) return Future.value(null);
    if (_missAt[kakaoId] case final at? when DateTime.now().difference(at) > const Duration(minutes: 1)) {
      _missAt.remove(kakaoId);
      _cache.remove(kakaoId);
    }
    return _cache.putIfAbsent(kakaoId, () async {
      GooglePlace? found;
      try {
        found = await PlaceInfoService().lookupById('${PlaceInfoService.kakaoIdPrefix}$kakaoId');
      } catch (e) {
        debugPrint('동네 맛집 카카오맵 정보 실패: $e');
      }
      // 못 받았으면(연결 끊김 등) 1분 뒤 잊어서 그다음에 다시 묻는다. 바로 잊으면 정보 없는 가게를
      // 화면이 다시 그려질 때마다 물어서 카드가 깜빡인다 (2026-12-10 점검)
      if (found == null) _missAt[kakaoId] = DateTime.now();
      return found;
    });
  }

  static String? photoUrl(GooglePlace? place, {int maxWidth = 400}) {
    if (place == null || place.photoNames.isEmpty) return null;
    return _places.photoUrl(place.photoNames.first, maxWidth: maxWidth);
  }
}

/// 요즘 뜨는 곳 사진 카드 (홈 사진 카드와 같은 모양: 200×248, 왼쪽 위 알약, 아래 흰 글자)
class _HotPlaceCard extends StatelessWidget {
  final HotArea area;
  final HotPlace place;
  final int? walkMinutes;
  final VoidCallback onTap;

  const _HotPlaceCard({required this.area, required this.place, required this.walkMinutes, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final where = walkMinutes == null ? area.short : '도보 $walkMinutes분 · ${area.short}';
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: _HotPlacesSectionState._cardWidth,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          child: FutureBuilder<GooglePlace?>(
            future: HotPlaceGoogle.of(place.kakaoId),
            builder: (context, snapshot) {
              final google = snapshot.data;
              final photo = HotPlaceGoogle.photoUrl(google);
              final reviews = google?.userRatingCount ?? 0;
              return Stack(
                fit: StackFit.expand,
                children: [
                  photo == null
                      ? _fallback()
                      : Image.network(
                          photo,
                          // 웹: 카카오 사진 서버는 CORS가 없어 <img>로 그린다 (2026-12-10)
                          webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                          headers: GooglePlacesService.imageHeaders(photo),
                          fit: BoxFit.cover,
                          loadingBuilder: (context, child, progress) =>
                              progress == null ? child : Container(color: AppColors.surface),
                          errorBuilder: (_, __, ___) => _fallback(),
                        ),
                  // 사진 아래쪽을 어둡게 해서 글자가 잘 보이게
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x11000000), Color(0x00000000), Color(0xE6000000)],
                        stops: [0.0, 0.4, 1.0],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 14,
                    left: 14,
                    right: 14,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (place.shortCategory.isNotEmpty) _Tag(place.shortCategory),
                        _Tag(place.trendLabel, rising: true),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          place.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, height: 1.4, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          where,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          reviews > 0 ? '블로그 ${place.recent} · 카카오맵 리뷰 $reviews' : '최근 4주 블로그 글 ${place.recent}개',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: Color(0xDDFFFFFF)),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _fallback() => Container(
        color: AppColors.primarySoft,
        alignment: Alignment.center,
        child: Icon(
          place.group == '카페' ? Icons.local_cafe_outlined : Icons.restaurant_outlined,
          size: 36,
          color: AppColors.primary,
        ),
      );
}

class _Tag extends StatelessWidget {
  final String label;

  /// '평소의 N배' 알약 (위쪽 화살표 + 진한 주황 글자)
  final bool rising;

  const _Tag(this.label, {this.rising = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(rising ? 8 : 10, 6, 10, 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rising) ...[
            const Icon(Icons.arrow_upward_rounded, size: 13, color: AppColors.primaryDark),
            const SizedBox(width: 2),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: rising ? FontWeight.w700 : FontWeight.w600,
              color: rising ? AppColors.primaryDark : AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 많이 찾아가는 곳 (관광공사 운전자 음식점 검색 순위, 체인 제외). 회색 상자 안 목록.
class _PopularBox extends StatelessWidget {
  final HotArea area;
  final SelectedLocation? location;

  const _PopularBox({required this.area, required this.location});

  @override
  Widget build(BuildContext context) {
    final month = area.popularMonthLabel;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl - 4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                const Expanded(child: Text('많이 찾아가는 곳', style: AppText.headline)),
                Text(
                  [if (month.isNotEmpty) month, '${area.gu} T맵 운전자 검색'].join(' · '),
                  style: AppText.small.copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 2),
            const Text('광고 글이 아니라 실제로 찾아간 기록이에요', style: AppText.caption),
            const SizedBox(height: 4),
            for (final (i, place) in area.popularShown.indexed)
              _PopularRow(
                area: area,
                place: place,
                walkMinutes: HotPlaceService.walkMinutes(location, place.lat, place.lng),
                divider: i < area.popularShown.length - 1,
              ),
          ],
        ),
      ),
    );
  }
}

class _PopularRow extends StatelessWidget {
  final HotArea area;
  final PopularPlace place;
  final int? walkMinutes;
  final bool divider;

  const _PopularRow({required this.area, required this.place, required this.walkMinutes, required this.divider});

  @override
  Widget build(BuildContext context) {
    final sub = [
      if (place.category.isNotEmpty) place.category,
      walkMinutes == null ? area.short : '도보 $walkMinutes분',
    ].join(' · ');
    return InkWell(
      onTap: () => showPopularPlaceSheet(context, area: area, place: place),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: divider ? const Border(bottom: BorderSide(color: AppColors.divider)) : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.bodyStrong),
                  const SizedBox(height: 2),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (place.rankLabel.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: AppColors.divider),
                ),
                child: Text(
                  place.rankLabel,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
