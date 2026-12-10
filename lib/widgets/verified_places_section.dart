import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../screens/verified_places_screen.dart';
import '../services/course_api_service.dart';
import '../services/verified_place_service.dart';
import 'hot_place_sheet.dart';

/// 홈 '검증된 동네 맛집' (analysis/verified_places/README.md, 시안 캔버스 V1·V2)
/// 2026-12-08 사용자 결정 '구 순위 1~5위 그대로' (시안 A안: 그림 + 순위 숫자):
/// 기준 위치(홈 위쪽 '어디에서 만날까요?')가 있는 구의 현지인 순위 1~5위를 프랜차이즈까지 넣어 그대로 보여 준다.
/// 가게마다 순위 숫자 · 그림 · 두 줄(이름 + 프랜차이즈 표시 / 업종 · 거리). 아래 '근처 N곳 보기'는 걸어서 20분 안 목록.
/// (전에는 걸어서 20분 안 가게만 골라서 순위가 1·5·10위처럼 띄엄띄엄 나왔다)
/// - 기준 위치가 없으면(GPS를 안 켰고 직접 고르지도 않음): 위치를 고르게 하는 안내
/// - 구를 못 찾으면: 예전처럼 걸어서 20분 안 가게를 순위대로, 그것도 없으면 3km 안에서 가까운 곳, 그것도 없으면 '이 근처엔 아직 없어요'
/// - 데이터는 기준 위치의 시도 파일을 읽는다 (2026-12-09 전국으로 넓힘). 준비 안 된 지역이면 '아직 준비 중'
class VerifiedPlacesSection extends StatefulWidget {
  /// 위치 고르기 (홈 위쪽 위치를 누른 것과 같다)
  final VoidCallback onSelectLocation;

  /// 테스트용: 데이터 읽기(시도 파일 이름을 받는다)와 동네 이름 찾기를 바꿔 끼운다.
  final Future<VerifiedPlaceData> Function(String sido)? loadData;
  final VerifiedAreaResolver? resolveArea;

  const VerifiedPlacesSection({super.key, required this.onSelectLocation, this.loadData, this.resolveArea});

  @override
  State<VerifiedPlacesSection> createState() => _VerifiedPlacesSectionState();
}

class _VerifiedPlacesSectionState extends State<VerifiedPlacesSection> {
  /// 홈에는 이만큼만 (구 순위 1~5위)
  static const int _homeCount = 5;

  /// 기준 위치 시도의 데이터 (동네를 찾기 전이거나 준비 안 된 지역이면 null)
  Future<VerifiedPlaceData>? _data;

  /// 읽은 시도 파일 이름 ('seoul', 'busan' …)
  String _sido = '';
  SelectedLocation? _location;

  /// 기준 위치의 동네 (찾는 중이거나 못 찾으면 null)
  VerifiedArea? _area;

  /// 동네 찾기가 끝났는지 (찾았든 못 찾았든). 끝나기 전에는 구를 몰라서 회색 줄을 보여 준다.
  bool _areaDone = false;
  int _areaRun = 0;

  @override
  void initState() {
    super.initState();
    _location = CourseApiServiceLocation.selectedLocation;
    CourseApiServiceLocation.changes.addListener(_onLocationChanged);
    _resolveArea();
  }

  @override
  void dispose() {
    CourseApiServiceLocation.changes.removeListener(_onLocationChanged);
    super.dispose();
  }

  void _onLocationChanged() {
    if (!mounted) return;
    setState(() {
      _location = CourseApiServiceLocation.selectedLocation;
      _area = null;
      _areaDone = false;
    });
    _resolveArea();
  }

  Future<void> _resolveArea() async {
    final location = _location;
    final run = ++_areaRun;
    if (location == null) return;
    try {
      final area = await (widget.resolveArea ?? VerifiedPlaceService.resolveArea)(location.y, location.x);
      if (!mounted || run != _areaRun) return;
      setState(() {
        _area = area;
        _areaDone = true;
        _useSido(area?.sido ?? '');
      });
    } catch (e) {
      // 동네 이름을 못 찾아도 목록은 위치 이름으로 보여 준다 (서울 데이터에서 걸어서 20분 안 목록).
      debugPrint('검증된 동네 맛집: 동네 이름 찾기 실패 $e');
      if (mounted && run == _areaRun) {
        setState(() {
          _areaDone = true;
          _useSido('seoul');
        });
      }
    }
  }

  /// [sido] 데이터를 읽기 시작한다 (준비 안 된 지역이면 [_data]는 null)
  void _useSido(String sido) {
    _sido = sido;
    _data = VerifiedPlaceService.sidos.contains(sido) ? _load(sido) : null;
  }

  Future<VerifiedPlaceData> _load(String sido) =>
      widget.loadData != null ? widget.loadData!(sido) : VerifiedPlaceService.load(sido: sido);

  void _retry() {
    setState(() => _useSido(_sido));
  }

  /// '남가좌동' (동네를 아직 모르면 위치 이름)
  String _where(SelectedLocation location) {
    final dong = _area?.dong ?? '';
    return dong.isNotEmpty ? dong : location.displayName;
  }

  @override
  Widget build(BuildContext context) {
    final location = _location;
    final data = _data;
    // 시도를 알기 전(동네 찾는 중)이나 준비 안 된 지역이면 데이터를 기다리지 않는다
    if (location == null || !_areaDone || data == null) {
      return _frame(location == null
          ? _pickLocationBody()
          : !_areaDone
              ? [const _Placeholder()]
              : [
                  const SizedBox(height: 6),
                  VerifiedNoticeCard(
                    title: '이 지역은 아직 준비 중이에요',
                    subtitle: '다른 위치를 골라 주세요',
                    actionIcon: Icons.place_outlined,
                    actionLabel: '다른 위치 고르기',
                    onAction: widget.onSelectLocation,
                  ),
                ]);
    }
    return FutureBuilder<VerifiedPlaceData>(
      future: data,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final List<Widget> body;
        if (snapshot.hasError) {
          body = [
            VerifiedNoticeCard(
              title: '불러오지 못했어요',
              subtitle: '잠시 뒤 다시 시도해 주세요',
              actionIcon: Icons.refresh_rounded,
              actionLabel: '다시 시도',
              onAction: _retry,
            ),
          ];
        } else if (data == null) {
          body = [const _Placeholder()];
        } else {
          body = _listBody(context, data, location);
        }
        return _frame(body);
      },
    );
  }

  /// 기준 위치가 없을 때: 위치를 고르게 하는 안내
  List<Widget> _pickLocationBody() => [
        const _Caption('한국관광공사 맛집차트에서 현지인이 많이 찾은 순위예요'),
        const SizedBox(height: 14),
        VerifiedNoticeCard(
          title: '어디서 만날지 정해 주세요',
          subtitle: '그 구의 현지인 맛집 1~5위를 보여 드려요',
          actionIcon: Icons.place_outlined,
          actionLabel: '위치 고르기',
          onAction: widget.onSelectLocation,
        ),
      ];

  /// 제목 + 본문
  Widget _frame(List<Widget> body) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              height: 36,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('검증된 동네 맛집', style: AppText.title3),
              ),
            ),
          ),
          ...body,
        ],
      );

  List<Widget> _listBody(BuildContext context, VerifiedPlaceData data, SelectedLocation location) {
    // 구를 알아야 구 순위를 고른다. 찾는 동안은 회색 줄 (구를 못 찾으면 아래 걸어서 20분 안 목록)
    if (!_areaDone) return [const _Placeholder()];

    final where = _where(location);
    final near = VerifiedPlaceService.near(data.places, lat: location.y, lng: location.x);
    final source = _Source('${data.monthLabel} 기준 · ${VerifiedPlaceService.attribution}');
    void openNear() => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VerifiedPlacesScreen(where: where, items: near, data: data),
          ),
        );

    final area = _area;
    // 구 순위는 읽은 시도 데이터와 같은 시도일 때만 (세종은 시군구가 없어서 gu가 '')
    final hasGu = area != null && area.sido == _sido && (area.gu.isNotEmpty || area.sido == 'sejong');
    final top = hasGu
        ? VerifiedPlaceService.guTop(data.places, area.gu, lat: location.y, lng: location.x, count: _homeCount)
        : const <RankedVerified>[];
    if (top.isNotEmpty) {
      return [
        _Caption('${VerifiedPlaceService.areaTitle(area!)} 현지인이 많이 찾은 곳 1~${top.length}위'),
        const SizedBox(height: 6),
        for (final item in top)
          VerifiedRankRow(
            item: item,
            onTap: () => showVerifiedPlaceSheet(context, item: item, data: data),
          ),
        if (near.isNotEmpty) ...[
          const SizedBox(height: 8),
          _SeeAllButton(label: '$where 근처 ${near.length}곳 보기', onTap: openNear),
        ],
        const SizedBox(height: 12),
        source,
      ];
    }

    if (near.isNotEmpty) {
      return [
        _Caption('$where 근처 · 걸어서 20분 안'),
        const SizedBox(height: 6),
        for (final item in near.take(_homeCount))
          VerifiedPlaceRow(
            item: item,
            onTap: () => showVerifiedPlaceSheet(context, item: item, data: data),
          ),
        if (near.length > _homeCount) ...[
          const SizedBox(height: 8),
          _SeeAllButton(label: '$where 근처 ${near.length}곳 모두 보기', onTap: openNear),
        ],
        const SizedBox(height: 12),
        source,
      ];
    }

    final closest = VerifiedPlaceService.closest(data.places, lat: location.y, lng: location.x);
    if (closest.isEmpty) {
      return [
        const SizedBox(height: 6),
        VerifiedNoticeCard(
          title: '이 근처엔 아직 없어요',
          subtitle: '다른 위치를 골라 주세요',
          actionIcon: Icons.place_outlined,
          actionLabel: '다른 위치 고르기',
          onAction: widget.onSelectLocation,
        ),
      ];
    }
    return [
      _Caption('$where에서 걸어서 20분 안에는 없어서, 가까운 곳을 보여 드려요'),
      const SizedBox(height: 6),
      for (final item in closest)
        VerifiedPlaceRow(
          item: item,
          onTap: () => showVerifiedPlaceSheet(context, item: item, data: data),
        ),
      const SizedBox(height: 12),
      source,
    ];
  }
}

/// 홈 구 순위 한 줄 (시안 A안): 순위 숫자 · 작은 그림 · 이름(+프랜차이즈) / 업종 · 거리.
/// 1~3위 숫자는 주황, 4~5위는 회색.
class VerifiedRankRow extends StatelessWidget {
  final RankedVerified item;
  final VoidCallback onTap;

  const VerifiedRankRow({super.key, required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final place = item.place;
    final rank = item.rank.rank;
    return Semantics(
      label: '$rank위',
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 20, 8),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: AppText.title3.copyWith(color: rank <= 3 ? AppColors.primary : AppColors.textSecondary),
                ),
              ),
              const SizedBox(width: 10),
              VerifiedThumb(place: place, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    VerifiedName(place: place),
                    const SizedBox(height: 2),
                    Text(
                      '${place.categoryLabel} · ${item.distanceLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 가게 이름 한 줄. 프랜차이즈면 이름 뒤에 회색 '프랜차이즈' 표시 (이름이 길면 이름만 줄인다)
class VerifiedName extends StatelessWidget {
  final VerifiedPlace place;

  const VerifiedName({super.key, required this.place});

  static const String chainLabel = '프랜차이즈';

  @override
  Widget build(BuildContext context) {
    final name = Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline);
    if (!place.isChain) return name;
    return Row(
      children: [
        Flexible(child: name),
        const SizedBox(width: 6),
        const VerifiedTag(text: chainLabel, strong: false),
      ],
    );
  }
}

/// 가게 한 줄: 작은 그림 · 이름 / 업종 · 도보 N분 · 태그 하나 ('근처 N곳 보기'와 구를 모를 때의 홈이 같이 쓴다)
class VerifiedPlaceRow extends StatelessWidget {
  final NearbyVerified item;
  final VoidCallback onTap;

  const VerifiedPlaceRow({super.key, required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final place = item.place;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            VerifiedThumb(place: place),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VerifiedName(place: place),
                  const SizedBox(height: 2),
                  Text(
                    '${place.categoryLabel} · 도보 ${item.walkMinutes}분',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            VerifiedTag(text: place.tag, strong: place.strongTag),
          ],
        ),
      ),
    );
  }
}

/// 업종 그림 (사진 자리). 식사 · 카페 · 빵
class VerifiedThumb extends StatelessWidget {
  final VerifiedPlace place;
  final double size;

  const VerifiedThumb({super.key, required this.place, this.size = 56});

  @override
  Widget build(BuildContext context) {
    final icon = place.isBakery
        ? Icons.bakery_dining_outlined
        : place.isCafe
            ? Icons.local_cafe_outlined
            : Icons.restaurant_outlined;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Icon(icon, size: size * 0.4, color: AppColors.textSecondary),
    );
  }
}

/// 태그 하나: 구 전체 현지인 순위는 주황, 나머지는 회색
class VerifiedTag extends StatelessWidget {
  final String text;
  final bool strong;

  const VerifiedTag({super.key, required this.text, required this.strong});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: strong ? AppColors.primarySoft : AppColors.dividerSoft,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: AppText.small.copyWith(
          color: strong ? AppColors.primaryText : AppColors.textSecondary,
          fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
    );
  }
}

/// 안내 카드: 제목 · 한 줄 설명 · 아래 넓은 버튼 (글이 좁아져 낱말 중간에서 줄이 바뀌지 않게 버튼을 아래로)
class VerifiedNoticeCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData actionIcon;
  final String actionLabel;
  final VoidCallback onAction;

  const VerifiedNoticeCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.actionIcon,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: AppColors.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppText.headline),
            const SizedBox(height: 2),
            Text(subtitle, style: AppText.caption),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: TextButton.icon(
                onPressed: onAction,
                icon: Icon(actionIcon, size: 18),
                label: Text(actionLabel, style: const TextStyle(fontFamily: AppText.fontFamily, fontWeight: FontWeight.w700)),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.primaryText,
                  backgroundColor: AppColors.primarySoft,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  final String text;

  const _Caption(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(text, style: AppText.caption),
      );
}

class _Source extends StatelessWidget {
  final String text;

  const _Source(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(text, style: AppText.small.copyWith(color: AppColors.textSecondary)),
      );
}

/// '모두 보기' (회색 넓은 버튼)
class _SeeAllButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _SeeAllButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: SizedBox(
            height: 48,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 2),
                const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 불러오는 동안 회색 줄 세 개
class _Placeholder extends StatelessWidget {
  const _Placeholder();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        children: [
          for (var i = 0; i < 3; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Container(
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
