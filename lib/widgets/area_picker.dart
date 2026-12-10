import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/seoul_areas.dart';
import '../models/models.dart';
import '../services/kakao_local_service.dart';
import '../services/location_service.dart';
import 'location_blocked_help.dart';

/// 동네 칩: 탐색의 동네 줄과 '동네 고르기' 창에서 같이 쓴다.
/// 보이는 높이 40, 누르는 영역 44. 고른 칩은 연한 주황 + 체크.
class AreaChip extends StatelessWidget {
  final String label;
  final bool selected;

  /// 이름 앞 아이콘 (내 주변·다른 동네). 고른 칩은 체크가 대신 들어간다.
  final Widget? leading;
  final VoidCallback? onTap;

  const AreaChip({
    super.key,
    required this.label,
    this.selected = false,
    this.leading,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final icon = selected
        ? const Icon(Icons.check_rounded, size: 16, color: AppColors.primaryText)
        : leading;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Ink(
              height: 40,
              decoration: BoxDecoration(
                color: selected ? AppColors.primarySoft : AppColors.background,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: selected ? AppColors.primarySoftBorder : AppColors.divider),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(icon == null ? 14 : 12, 0, 14, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[icon, const SizedBox(width: 4)],
                    Text(
                      label,
                      style: TextStyle(
                        fontFamily: AppText.fontFamily,
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected ? AppColors.primaryText : AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// '동네 고르기' 창 검색 결과 한 줄
class AreaSearchResult {
  final String name;

  /// 이름 밑 한 줄 (예: 동네 · 서울 마포구)
  final String detail;
  final IconData icon;
  final SelectedLocation location;

  const AreaSearchResult({
    required this.name,
    required this.detail,
    required this.icon,
    required this.location,
  });
}

typedef AreaSearch = Future<List<AreaSearchResult>> Function(String query);
typedef CurrentLocationPicker = Future<SelectedLocation?> Function(BuildContext context);

/// '동네 고르기' 창을 띄운다. 고른 곳을 돌려주고, 그냥 닫으면 null.
Future<SelectedLocation?> showAreaPickerSheet(BuildContext context, {SelectedLocation? current}) {
  return showModalBottomSheet<SelectedLocation>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => AreaPickerSheet(current: current),
  );
}

/// GPS로 지금 위치를 받는다. 못 받으면 이유를 팝업으로 알리고 null.
Future<SelectedLocation?> pickCurrentLocation(BuildContext context) async {
  final service = LocationService();
  try {
    return await service.getCurrentLocation();
  } on LocationException catch (e) {
    // 2026-12-10 웹에서 막혔으면 열린 곳(사파리·카카오톡·네이버 앱 등)에 맞춰 푸는 방법을 보여 준다
    if (kIsWeb && e.reason == LocationFailure.deniedForever) {
      if (context.mounted) await showLocationBlockedHelp(context);
      return null;
    }
    if (context.mounted) {
      await _showLocationProblem(
        context,
        e.message,
        // 권한을 막 거절한 경우가 아니면 설정에서 켜야 한다.
        // (웹은 기기 설정을 열 수 없어서 버튼을 두지 않는다)
        onOpenSettings: e.reason == LocationFailure.denied || !LocationService.canOpenSettings
            ? null
            : () => service.openSettingsFor(e.reason),
      );
    }
  } catch (e) {
    // 2026-11-24 버그 점검 L17: 오류 원문(영어, 좌표가 든 요청 주소)이 팝업에 그대로 나왔다. 원문은 기록만 남긴다.
    debugPrint('내 주변 위치 받기 실패: $e');
    if (context.mounted) {
      await _showLocationProblem(context, '현재 위치를 가져오지 못했어요.\n잠시 후 다시 시도하거나 동네를 직접 골라 주세요.');
    }
  }
  return null;
}

Future<void> _showLocationProblem(BuildContext context, String message, {VoidCallback? onOpenSettings}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('닫기'),
        ),
        if (onOpenSettings != null)
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              onOpenSettings();
            },
            child: const Text('설정 열기'),
          ),
      ],
    ),
  );
}

/// '망원'처럼 '동'을 안 붙인 검색어는 주소 검색에 '망원동'도 같이 넣어 본다.
final _addressEnding = RegExp(r'(동|가|읍|면|리|로|길|구)$');

/// 동 이름으로 끝나는 주소만 '동네'로 쓴다. (도로명·번지 주소는 장소 결과로 충분하다)
final _neighborhoodEnding = RegExp(r'(동|가|읍|면|리)$');

/// 검색: 목록의 동네 → 카카오 주소(동 이름) → 카카오 장소 순, 이름이 같으면 하나만.
/// 카카오가 안 되면 목록 결과만 돌려주고, 그마저 없으면 오류를 그대로 던진다.
Future<List<AreaSearchResult>> searchAreas(String query) async {
  final q = query.trim();
  if (q.isEmpty) return const [];

  final results = <AreaSearchResult>[
    for (final area in allAreas.where((area) => area.matches(q)))
      AreaSearchResult(
        name: area.name,
        detail: '동네 · ${area.areaLabel}',
        icon: Icons.location_on_outlined,
        location: area.toLocation(),
      ),
  ];
  final seen = results.map((r) => r.name).toSet();

  final kakao = KakaoLocalService();
  Object? error;
  Future<List<T>> safe<T>(Future<List<T>> future) => future.catchError((Object e) {
        error ??= e;
        return <T>[];
      });

  final addressSearches = [
    safe(kakao.searchAddress(q)),
    if (!_addressEnding.hasMatch(q)) safe(kakao.searchAddress('$q동')),
  ];
  final placeSearch = safe(kakao.searchKeyword(q, size: 10));
  final addresses = (await Future.wait(addressSearches)).expand((list) => list);
  final places = await placeSearch;

  for (final address in addresses) {
    final parts = address.addressName.trim().split(' ');
    final name = parts.isEmpty ? '' : parts.last;
    if (!_neighborhoodEnding.hasMatch(name) || !seen.add(name)) continue;
    results.add(AreaSearchResult(
      name: name,
      detail: ['동네', parts.take(parts.length - 1).join(' ')].where((s) => s.isNotEmpty).join(' · '),
      icon: Icons.location_on_outlined,
      location: SelectedLocation(displayName: name, address: address.addressName, x: address.x, y: address.y),
    ));
  }

  for (final place in places) {
    if (place.name.isEmpty || !seen.add(place.name)) continue;
    final address = place.roadAddressName.isNotEmpty ? place.roadAddressName : place.addressName;
    final category = place.categoryName.split('>').last.trim();
    final area = address.split(' ').take(2).join(' ');
    results.add(AreaSearchResult(
      name: place.name,
      detail: [category, area].where((s) => s.isNotEmpty).join(' · '),
      icon: _iconForPlace(place),
      location: SelectedLocation(displayName: place.name, address: address, x: place.x, y: place.y),
    ));
  }

  final failure = error;
  if (results.isEmpty && failure != null) throw failure;
  return results.take(20).toList();
}

IconData _iconForPlace(KakaoPlace place) {
  final category = place.categoryName;
  if (place.categoryGroupCode == 'SW8' || category.contains('지하철')) return Icons.directions_subway_outlined;
  if (category.contains('공원')) return Icons.park_outlined;
  if (category.contains('시장') || category.contains('쇼핑')) return Icons.storefront_outlined;
  if (category.contains('카페')) return Icons.local_cafe_outlined;
  if (category.contains('음식점')) return Icons.restaurant_outlined;
  return Icons.place_outlined;
}

/// '동네 고르기' 창 (docs: 탐색 E 시안)
/// 위: 검색칸 + 내 주변 / 지역 칩(서울·경기·인천 …) / 서울이면 5개 권역 탭 + 권역별 동네 칩, 서울 밖이면 도시별 동네 칩.
/// 탭을 누르면 그 권역으로 내려가고, 내리면 지금 보이는 권역 탭이 켜진다.
class AreaPickerSheet extends StatefulWidget {
  /// 지금 보고 있는 동네. 목록에 있으면 그 권역부터 열고 체크해 둔다.
  final SelectedLocation? current;

  /// 검색 (테스트에서 바꿔 끼운다)
  final AreaSearch search;

  /// '내 주변으로 보기' (테스트에서 바꿔 끼운다)
  final CurrentLocationPicker locate;

  const AreaPickerSheet({
    super.key,
    this.current,
    this.search = searchAreas,
    this.locate = pickCurrentLocation,
  });

  @override
  State<AreaPickerSheet> createState() => _AreaPickerSheetState();
}

class _AreaPickerSheetState extends State<AreaPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _listKey = GlobalKey();
  final Map<SeoulRegion, GlobalKey> _sectionKeys = {
    for (final region in SeoulRegion.values) region: GlobalKey(),
  };

  late SeoulRegion _activeRegion = _currentArea?.region ?? SeoulRegion.values.first;

  /// 지금 보는 큰 지역: 지금 동네가 목록에 있으면 그 지역, 아니면 지금 위치에서 가까운 지역
  late Province _province = _currentArea?.province ?? provinceNear(widget.current?.y, widget.current?.x);

  /// 탭을 눌러 내려가는 동안에는 스크롤 위치로 탭을 바꾸지 않는다.
  bool _jumping = false;

  String _query = '';
  Timer? _debounce;
  int _searchRun = 0;
  bool _searching = false;
  bool _searchFailed = false;
  List<AreaSearchResult> _results = const [];

  bool _locating = false;

  TownArea? get _currentArea {
    final current = widget.current;
    return current == null ? null : seoulAreaNamed(current.displayName);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    if (_currentArea?.region != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpTo(_activeRegion, animate: false);
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _pick(SelectedLocation location) => Navigator.of(context).pop(location);

  Future<void> _jumpTo(SeoulRegion region, {bool animate = true}) async {
    setState(() => _activeRegion = region);
    final target = _sectionKeys[region]!.currentContext;
    if (target == null) return;
    _jumping = true;
    await Scrollable.ensureVisible(
      target,
      duration: animate ? const Duration(milliseconds: 250) : Duration.zero,
      curve: Curves.easeOutCubic,
    );
    _jumping = false;
  }

  /// 목록 맨 위에 걸친 권역을 탭에 켠다. 끝까지 내리면 마지막 권역.
  void _onScroll() {
    if (_jumping || !_scrollController.hasClients) return;
    final list = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (list == null || !list.attached) return;
    final top = list.localToGlobal(Offset.zero).dy;

    var active = SeoulRegion.values.first;
    for (final region in SeoulRegion.values) {
      final box = _sectionKeys[region]!.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.localToGlobal(Offset.zero).dy - top <= 40) active = region;
    }
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 8) active = SeoulRegion.values.last;

    if (active != _activeRegion) setState(() => _activeRegion = active);
  }

  void _onQueryChanged(String text) {
    _debounce?.cancel();
    final q = text.trim();
    setState(() {
      _query = q;
      if (q.isEmpty) {
        _searchRun++;
        _results = const [];
        _searching = false;
        _searchFailed = false;
      }
    });
    if (q.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 300), () => _runSearch(q));
  }

  Future<void> _runSearch(String q) async {
    final run = ++_searchRun;
    setState(() {
      _searching = true;
      _searchFailed = false;
    });
    try {
      final results = await widget.search(q);
      if (!mounted || run != _searchRun) return;
      setState(() {
        _results = results;
        _searching = false;
      });
    } catch (e) {
      debugPrint('동네 검색 실패: $e');
      if (!mounted || run != _searchRun) return;
      setState(() {
        _results = const [];
        _searching = false;
        _searchFailed = true;
      });
    }
  }

  void _clearQuery() {
    _searchController.clear();
    _onQueryChanged('');
  }

  Future<void> _useCurrentLocation() async {
    if (_locating) return;
    FocusScope.of(context).unfocus();
    setState(() => _locating = true);
    final location = await widget.locate(context);
    if (!mounted) return;
    setState(() => _locating = false);
    if (location != null) _pick(location);
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.of(context).viewInsets.bottom;

    // 위쪽 손잡이는 앱 테마(bottomSheetTheme.showDragHandle)가 그린다.
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
              child: Row(
                children: [
                  const Expanded(child: Text('동네 고르기', style: AppText.title2)),
                  IconButton(
                    tooltip: '닫기',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: AppColors.textPrimary),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: _buildSearchField(),
            ),
            if (_query.isEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 20, 0),
                child: Align(alignment: Alignment.centerLeft, child: _buildNearbyButton()),
              ),
              _buildProvinceChips(),
              if (_province == Province.seoul) ...[
                _buildTabs(),
                Expanded(child: _buildRegionList()),
              ] else
                Expanded(child: _buildCityList()),
            ] else
              Expanded(child: _buildResults()),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      textInputAction: TextInputAction.search,
      onChanged: _onQueryChanged,
      onSubmitted: (text) {
        _debounce?.cancel();
        if (text.trim().isNotEmpty) _runSearch(text.trim());
      },
      style: AppText.body,
      decoration: InputDecoration(
        hintText: '동네·역 이름으로 찾기',
        hintStyle: AppText.body.copyWith(color: AppColors.textSecondary),
        prefixIcon: const Icon(Icons.search_rounded, color: AppColors.textSecondary),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: '검색어 지우기',
                onPressed: _clearQuery,
                icon: const Icon(Icons.cancel_rounded, size: 20, color: AppColors.textTertiary),
              ),
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildNearbyButton() {
    return TextButton.icon(
      onPressed: _locating ? null : _useCurrentLocation,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.textPrimary,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      icon: _locating
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
            )
          : const Icon(Icons.near_me_rounded, size: 18, color: AppColors.primary),
      label: Text(_locating ? '현재 위치 확인 중…' : '내 주변으로 보기', style: AppText.bodyStrong),
    );
  }

  /// 큰 지역 칩 (가로로 밀어서 봄)
  Widget _buildProvinceChips() {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          for (final province in Province.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Center(
                child: _ProvinceChip(
                  label: province.label,
                  selected: province == _province,
                  onTap: () => setState(() => _province = province),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 서울 밖: 도시별 동네 칩
  Widget _buildCityList() {
    final currentName = widget.current?.displayName;
    return SingleChildScrollView(
      key: ValueKey(_province),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(bottom: 24 + MediaQuery.of(context).padding.bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in areasByCity(_province).entries)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.key, style: AppText.headline.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final area in entry.value)
                        AreaChip(
                          label: area.name,
                          selected: area.name == currentName,
                          onTap: () => _pick(area.toLocation()),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Text('여기 없는 동네는 위 검색칸에서 찾아 주세요', style: AppText.caption),
          ),
        ],
      ),
    );
  }

  Widget _buildTabs() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.divider)),
      ),
      child: Row(
        children: [
          for (final region in SeoulRegion.values) Expanded(child: _buildTab(region)),
        ],
      ),
    );
  }

  Widget _buildTab(SeoulRegion region) {
    final selected = region == _activeRegion;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: () => _jumpTo(region),
        child: SizedBox(
          height: 46,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                region.label,
                style: TextStyle(
                  fontFamily: AppText.fontFamily,
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.textPrimary : AppColors.textSecondary,
                ),
              ),
              if (selected)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 0,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRegionList() {
    return SingleChildScrollView(
      key: _listKey,
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(bottom: 24 + MediaQuery.of(context).padding.bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final region in SeoulRegion.values) _buildSection(region),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Text('여기 없는 동네는 위 검색칸에서 찾아 주세요', style: AppText.caption),
          ),
        ],
      ),
    );
  }

  Widget _buildSection(SeoulRegion region) {
    final currentName = widget.current?.displayName;
    return Padding(
      key: _sectionKeys[region],
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(region.label, style: AppText.headline.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  region.districts,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final area in seoulAreasIn(region))
                AreaChip(
                  label: area.name,
                  selected: area.name == currentName,
                  onTap: () => _pick(area.toLocation()),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildResults() {
    if (_searching && _results.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    if (_results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
        child: Text(
          _searchFailed
              ? '검색하지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.'
              : "'$_query'에 맞는 곳을 찾지 못했어요.\n동네·역 이름이나 주소로 찾아보세요.",
          style: AppText.label,
        ),
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(top: 8, bottom: 24 + MediaQuery.of(context).padding.bottom),
      children: [
        for (final result in _results)
          _SearchResultRow(result: result, query: _query, onTap: () => _pick(result.location)),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text('찾는 곳이 없으면 가게 이름이나 주소로도 찾아보세요.', style: AppText.caption),
        ),
      ],
    );
  }
}

class _SearchResultRow extends StatelessWidget {
  final AreaSearchResult result;
  final String query;
  final VoidCallback onTap;

  const _SearchResultRow({required this.result, required this.query, required this.onTap});

  /// 이름 속 검색어를 주황으로
  TextSpan _highlighted() {
    final text = result.name;
    final at = query.isEmpty ? -1 : text.toLowerCase().indexOf(query.toLowerCase());
    if (at < 0) return TextSpan(text: text);
    return TextSpan(children: [
      TextSpan(text: text.substring(0, at)),
      TextSpan(text: text.substring(at, at + query.length), style: const TextStyle(color: AppColors.primaryText)),
      TextSpan(text: text.substring(at + query.length)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(result.icon, size: 20, color: AppColors.textSecondary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    _highlighted(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.headline,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    result.detail,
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
    );
  }
}

/// 큰 지역 칩: 고른 칩은 진한 바탕 (동네 칩의 체크와 헷갈리지 않게 체크는 안 붙인다)
class _ProvinceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ProvinceChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Ink(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: selected ? AppColors.textPrimary : AppColors.surface,
              borderRadius: BorderRadius.circular(17),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: AppText.fontFamily,
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
