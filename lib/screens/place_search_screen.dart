import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/blog_activity_service.dart';
import '../services/google_places_service.dart';
import '../services/kakao_local_service.dart';
import '../services/place_filter.dart';
import '../services/place_info_service.dart';
import '../services/store_search.dart';
import '../widgets/manual_place_sheet.dart';
import '../widgets/wheel_time_picker.dart';
import 'ai_place_screen.dart';
import '../utils/kst.dart';

/// 탐색 검색 결과 화면 (docs/specs/explore_search.md)
/// 검색어와 상관없이 같은 칩(정렬·영업 중·평점·걸어서)으로 고르고,
/// 필터로 안 되는 조건은 목록 아래 'AI에게 조건 더 말하기'로 AI 장소 찾기에 넘긴다.
/// 2026-12-09 시안 '펼친 A안': 근처(5km 안) 결과 바로 아래에 '다른 동네'(5~30km, 가까운 순)를 버튼 없이 펼친다.
/// 카카오에서 하나도 못 찾으면 구글 지도에서 한 번 더 찾고, 그래도 없으면 지도 링크·주소로 직접 넣는다 ([StoreSearch]).
class PlaceSearchScreen extends StatefulWidget {
  final String query;

  /// 기준 위치 (없으면 전국에서 찾는다)
  final SelectedLocation? here;

  /// 탐색에 보여 줄 장소인지 (마트·병원 등 제외)
  final bool Function(KakaoPlace place) keep;

  final void Function(KakaoPlace place) onStartCourse;
  final void Function(KakaoPlace place) onShowPlace;
  final void Function(KakaoPlace place) onOpenMap;

  /// 테스트에서 바꿔 끼우는 검색·조회
  final Future<List<KakaoPlace>> Function(String query, SelectedLocation? here)? search;

  /// '다른 동네' 검색 (기준 위치에서 5~30km). 테스트에서 [search]만 넣으면 다른 동네는 찾지 않는다
  final Future<List<KakaoPlace>> Function(String query, SelectedLocation here)? searchFar;

  /// 구글 지도에서 찾기 (앱 장소 모양으로 바꾼 것)
  final Future<List<KakaoPlace>> Function(String query, SelectedLocation? here)? searchGoogle;
  final Future<GooglePlace?> Function(KakaoPlace place)? lookup;
  final Future<int?> Function(KakaoPlace place)? recentPosts;
  final DateTime Function()? clock;

  const PlaceSearchScreen({
    super.key,
    required this.query,
    required this.here,
    required this.keep,
    required this.onStartCourse,
    required this.onShowPlace,
    required this.onOpenMap,
    this.search,
    this.searchFar,
    this.searchGoogle,
    this.lookup,
    this.recentPosts,
    this.clock,
  });

  @override
  State<PlaceSearchScreen> createState() => _PlaceSearchScreenState();
}

class _PlaceSearchScreenState extends State<PlaceSearchScreen> {
  static const int _size = 15;

  final KakaoLocalService _kakao = KakaoLocalService();
  final PlaceInfoService _placeInfo = PlaceInfoService();
  final BlogActivityService _blog = BlogActivityService();
  late final TextEditingController _input = TextEditingController(text: widget.query);

  late String _query = widget.query;

  /// 근처(기준 위치 5km 안) / 다른 동네(5~30km) 결과
  List<PlaceRow> _rows = [];
  List<PlaceRow> _farRows = [];
  bool _loading = true;

  /// 구글 지도에서 더 찾기: 아직 안 함 / 찾는 중 / 찾음
  _GoogleSearch _google = _GoogleSearch.idle;

  /// 카카오에서 하나도 못 찾아서 구글에서 저절로 찾았는지 (안내 문구가 다르다)
  bool _googleAuto = false;

  /// 구글에서 찾아 목록에 넣은 곳 (place.id)
  final Set<String> _googleIds = {};
  String? _error;
  PlaceFilter _filter = PlaceFilter.none;

  /// 늦게 끝난 예전 검색 결과를 버리려고
  int _generation = 0;

  /// 이번 검색에서 Google 조회를 시작한 곳 / 아직 답을 기다리는 곳 (place.id)
  final Set<String> _googleAsked = {};
  final Set<String> _googleWaiting = {};

  /// 블로그 글 수를 아직 기다리는 곳 수
  int _blogLeft = 0;

  /// 2026-11-24 버그 점검 L6: 목록 정보(평점·영업시간)가 바뀔 때마다 오른다. 필터 시트는 따로 그려지는 화면이라
  /// 이 화면의 setState로는 '결과 보기 N곳'이 다시 계산되지 않아서, 이것을 듣고 다시 그린다.
  final ValueNotifier<int> _rowsVersion = ValueNotifier(0);

  DateTime get _now => widget.clock?.call() ?? Kst.now();
  String get _areaName => widget.here?.displayName ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    _rowsVersion.dispose();
    super.dispose();
  }

  Future<List<KakaoPlace>> _search(String query) {
    final custom = widget.search;
    if (custom != null) return custom(query, widget.here);
    final here = widget.here;
    return here == null
        ? _kakao.searchKeyword(query, size: _size)
        : _kakao.searchKeyword(query, size: _size, x: here.x, y: here.y, radius: 5000);
  }

  /// '다른 동네' (기준 위치가 없거나, 테스트에서 [PlaceSearchScreen.search]만 넣었으면 찾지 않는다)
  Future<List<KakaoPlace>> _searchFar(String query) {
    final here = widget.here;
    if (here == null) return Future.value(const []);
    final custom = widget.searchFar;
    if (custom != null) return custom(query, here);
    if (widget.search != null) return Future.value(const []);
    return _kakao.searchFarther(query, x: here.x, y: here.y, minMeters: StoreSearch.nearMeters, maxMeters: StoreSearch.farMeters);
  }

  /// 구글 지도에서 찾은 곳을 앱 장소 모양으로 (구·동은 카카오로 좌표를 주소로 바꿔서)
  /// 테스트에서 [PlaceSearchScreen.search]만 넣었으면 구글은 찾지 않는다 (진짜 요청이 나가지 않게)
  Future<List<KakaoPlace>> _searchGoogleStores(String query, SelectedLocation? here) async {
    if (widget.search != null) return const [];
    final hits = (await GooglePlacesService().findStores(
      query,
      lat: here?.y,
      lng: here?.x,
      radius: StoreSearch.farMeters.toDouble(),
    ))
        .where((h) => !h.closed)
        .toList();
    final addresses = await Future.wait([
      for (final h in hits)
        _kakao.coordToAddress(x: h.lng, y: h.lat).then<KakaoAddress?>((a) => a).catchError((Object _) => null),
    ]);
    return [
      for (var i = 0; i < hits.length; i++) StoreSearch.fromGoogle(hits[i], from: here, address: addresses[i]),
    ];
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _googleAsked.clear();
      _googleWaiting.clear();
      _googleIds.clear();
      _google = _GoogleSearch.idle;
      _googleAuto = false;
      _blogLeft = 0;
    });
    try {
      final found = await Future.wait([
        _search(_query),
        // 다른 동네를 못 찾아도 근처 결과는 보여 준다
        _searchFar(_query).catchError((Object e) {
          debugPrint('다른 동네 검색 실패: $e');
          return const <KakaoPlace>[];
        }),
      ]);
      if (!mounted || generation != _generation) return;
      final near = found[0].where(widget.keep).toList();
      final nearIds = {for (final p in near) p.id};
      final far = found[1].where((p) => widget.keep(p) && !nearIds.contains(p.id)).toList();
      _rows = [for (final p in near) PlaceRow(place: p)];
      _farRows = [for (final p in far) PlaceRow(place: p)];
      // 카카오에 하나도 없으면 구글 지도에서 한 번 더 찾는다 (찾는 동안은 계속 불러오는 중으로 둔다)
      if (_rows.isEmpty && _farRows.isEmpty) {
        await _searchGoogle(auto: true, generation: generation);
        if (!mounted || generation != _generation) return;
      }
      setState(() => _loading = false);
      _enrich(generation, [..._rows, ..._farRows]);
    } catch (e) {
      debugPrint('탐색 검색 실패: $e');
      if (!mounted || generation != _generation) return;
      setState(() {
        _rows = [];
        _farRows = [];
        _loading = false;
        _error = '장소를 불러오지 못했어요. 네트워크를 확인해 주세요.';
      });
    }
  }

  /// 구글 지도에서 더 찾는다. [auto]: 카카오에 하나도 없어서 저절로 찾는 것 (이때는 목록을 그리기 전에 끝낸다).
  /// 카카오 결과와 같은 가게는 빼고, 근처·다른 동네로 나눠 넣는다 (30km 밖은 뺀다).
  Future<void> _searchGoogle({required bool auto, int? generation}) async {
    final gen = generation ?? _generation;
    if (!auto) setState(() => _google = _GoogleSearch.searching);
    List<KakaoPlace> found;
    try {
      found = await (widget.searchGoogle ?? _searchGoogleStores)(_query, widget.here);
    } catch (e) {
      debugPrint('구글 지도 검색 실패: $e');
      if (!mounted || gen != _generation) return;
      if (auto) {
        _google = _GoogleSearch.done;
      } else {
        setState(() => _google = _GoogleSearch.idle);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('구글 지도에서 찾지 못했어요. 네트워크를 확인해 주세요.')),
        );
      }
      return;
    }
    if (!mounted || gen != _generation) return;
    final have = [for (final r in [..._rows, ..._farRows]) r.place];
    final here = widget.here;
    final fresh = [
      for (final p in found)
        if (widget.keep(p) &&
            (here == null || p.distance <= StoreSearch.farMeters) &&
            !have.any((k) => k.id == p.id || StoreSearch.sameStore(k, p)))
          p,
    ];
    final near = [for (final p in fresh) if (here == null || p.distance <= StoreSearch.nearMeters) PlaceRow(place: p)];
    final far = [for (final p in fresh) if (here != null && p.distance > StoreSearch.nearMeters) PlaceRow(place: p)];
    far.sort((a, b) => a.place.distance.compareTo(b.place.distance));
    void apply() {
      _rows = [..._rows, ...near];
      _farRows = [..._farRows, ...far];
      _googleIds.addAll(fresh.map((p) => p.id));
      _google = _GoogleSearch.done;
      _googleAuto = auto;
    }

    if (auto) {
      apply(); // 목록은 부르는 쪽이 그린다
      return;
    }
    setState(apply);
    _enrich(gen, [...near, ...far]);
    if (fresh.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('구글 지도에서도 더 찾지 못했어요')),
      );
    }
  }

  /// 지도 링크·주소로 직접 넣기 → 그 가게의 장소 정보 화면 (거기서 [이 장소로 코스 짜기])
  Future<void> _addManually() async {
    final place = await showManualPlaceSheet(context, name: _query, here: widget.here);
    if (place == null || !mounted) return;
    widget.onShowPlace(place);
  }

  /// 최근 블로그 글 수(카카오, 무료)는 전부 바로 붙인다. 평점·영업시간(Google, 유료)은
  /// 화면에 보이는 곳만 조회하고([_lookupGoogle]), 영업 중·평점 필터나 리뷰·평점 순일 때만 전부 조회한다.
  /// (전에는 검색마다 15곳을 다 조회해 Google 요금이 빨리 나갔다. 2026-11-12)
  void _enrich(int generation, List<PlaceRow> rows) {
    _blogLeft += rows.length;
    for (final row in rows) {
      final place = row.place;
      (widget.recentPosts ?? _blog.recentPostCount)(place).catchError((Object _) => null).then((posts) {
        if (!mounted || generation != _generation) return;
        _blogLeft--;
        _update(place, (r) => PlaceRow(place: r.place, info: r.info, recentPosts: posts, checked: r.checked));
      });
    }
  }

  /// Google에 이 곳의 평점·영업시간을 묻는다. (한 검색에서 한 곳당 한 번)
  void _lookupGoogle(KakaoPlace place) {
    if (!mounted || !_googleAsked.add(place.id)) return;
    final generation = _generation;
    setState(() => _googleWaiting.add(place.id));
    (widget.lookup ?? _placeInfo.lookup)(place).catchError((Object _) => null).then((info) {
      if (!mounted || generation != _generation) return;
      _googleWaiting.remove(place.id);
      _update(place, (r) => PlaceRow(place: r.place, info: info, recentPosts: r.recentPosts, checked: true));
    });
  }

  void _lookupAllGoogle() {
    for (final row in [..._rows, ..._farRows]) {
      _lookupGoogle(row.place);
    }
  }

  void _update(KakaoPlace place, PlaceRow Function(PlaceRow) change) {
    for (final list in [_rows, _farRows]) {
      final index = list.indexWhere((row) => row.place.id == place.id);
      if (index < 0) continue;
      setState(() => list[index] = change(list[index]));
      _rowsVersion.value++; // L6: 열려 있는 필터 시트의 개수도 다시 센다
      return;
    }
  }

  /// 영업 중·평점 필터나 리뷰·평점 순은 Google 정보가 있어야 맞게 걸러지므로 전부 조회한다.
  bool get _needsAllInfo =>
      _filter.openOnly ||
      _filter.minRating != null ||
      _filter.sort == PlaceSort.reviews ||
      _filter.sort == PlaceSort.rating;

  bool get _checking => _googleWaiting.isNotEmpty || _blogLeft > 0;

  void _submit(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    FocusScope.of(context).unfocus();
    _query = query;
    _load();
  }

  void _askAi({required bool empty}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiPlaceScreen(
          from: AiPlaceContext(
            query: _query,
            areaName: _areaName,
            filters: _filter.labels(),
            empty: empty,
          ),
          here: widget.here,
          keep: widget.keep,
          onStartCourse: widget.onStartCourse,
          onShowPlace: widget.onShowPlace,
          onOpenMap: widget.onOpenMap,
        ),
      ),
    );
  }

  // ── 칩 ──

  Future<void> _pickSort() async {
    final sort = await showModalBottomSheet<PlaceSort>(
      context: context,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final s in PlaceSort.values)
                ListTile(
                  title: Text('${s.label} 순', style: AppText.body),
                  trailing: s == _filter.sort ? const Icon(Icons.check, color: AppColors.primary) : null,
                  onTap: () => Navigator.of(sheet).pop(s),
                ),
            ],
          ),
        ),
      ),
    );
    if (sort != null) setState(() => _filter = _filter.copyWith(sort: sort));
  }

  Future<void> _openFilterSheet() async {
    // 시트에서 '남는 개수'를 보여 주려면 영업시간·평점이 다 있어야 한다.
    _lookupAllGoogle();
    final result = await showModalBottomSheet<PlaceFilter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (_) => _FilterSheet(
        initial: _filter,
        countFor: (f) => applyPlaceFilter(_rows, f, _now).length + applyPlaceFilter(_farRows, f, _now).length,
        now: _now,
        changes: _rowsVersion,
      ),
    );
    if (result != null) setState(() => _filter = result);
  }

  @override
  Widget build(BuildContext context) {
    final shown = applyPlaceFilter(_rows, _filter, _now);
    final farShown = applyPlaceFilter(_farRows, _filter, _now);
    final chosen = _filter.openAt != null;
    if (_needsAllInfo && _googleAsked.length < _rows.length + _farRows.length) {
      Future.microtask(_lookupAllGoogle); // 화면을 그리는 중에는 setState를 못 하므로 끝난 뒤에
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '뒤로',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      textInputAction: TextInputAction.search,
                      onSubmitted: _submit,
                      style: AppText.body,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppColors.surface,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          borderSide: BorderSide.none,
                        ),
                        suffixIcon: IconButton(
                          tooltip: '지우기',
                          icon: const Icon(Icons.close, size: 20, color: AppColors.textTertiary),
                          onPressed: _input.clear,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _Chip(icon: Icons.tune, tooltip: '필터', on: false, onTap: _openFilterSheet),
                  _Chip(label: '${_filter.sort.label} 순', on: true, dropdown: true, onTap: _pickSort),
                  _Chip(
                    label: chosen ? '${PlaceFilter.timeLabel(_filter.openAt!)} 영업' : '영업 중',
                    on: _filter.openOnly,
                    onTap: () => setState(() => _filter = _filter.openOnly
                        ? _filter.copyWith(openOnly: false, openAt: () => null)
                        : _filter.copyWith(openOnly: true)),
                  ),
                  _Chip(
                    label: '평점 ${(_filter.minRating ?? 4.0).toStringAsFixed(1)}+',
                    on: _filter.minRating != null,
                    onTap: () => setState(() => _filter =
                        _filter.copyWith(minRating: () => _filter.minRating == null ? 4.0 : null)),
                  ),
                  _Chip(
                    label: '걸어서 ${_filter.maxWalkMinutes ?? 10}분',
                    on: _filter.maxWalkMinutes != null,
                    onTap: () => setState(() => _filter =
                        _filter.copyWith(maxWalkMinutes: () => _filter.maxWalkMinutes == null ? 10 : null)),
                  ),
                ],
              ),
            ),
            if (!_loading && _error == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '${[_areaName.isEmpty ? '전국' : '$_areaName 주변', ..._filter.labels()].join(' · ')} ${shown.length}곳'
                        // 근처 아래에 다른 동네가 더 있다는 걸 맨 위에서도 알린다 (근처가 0곳이면 다른 동네가 바로 아래라 안 붙인다)
                        '${shown.isNotEmpty && farShown.isNotEmpty ? ' · 다른 동네 ${farShown.length}곳' : ''}',
                        style: AppText.caption,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_checking) ...[
                      const SizedBox(width: 8),
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.textTertiary),
                      ),
                      const SizedBox(width: 4),
                      const Text('평점 확인 중', style: AppText.small),
                    ],
                  ],
                ),
              ),
            Expanded(child: _body(shown, farShown, chosen)),
          ],
        ),
      ),
    );
  }

  Widget _body(List<PlaceRow> shown, List<PlaceRow> farShown, bool chosen) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    if (_error != null) {
      return Center(child: Text(_error!, style: AppText.caption, textAlign: TextAlign.center));
    }
    final nothing = _rows.isEmpty && _farRows.isEmpty;
    if (shown.isEmpty && farShown.isEmpty) {
      return _Empty(
        title: nothing ? '"$_query" 검색 결과가 없어요' : '조건에 맞는 곳이 없어요',
        body: nothing
            ? 'AI에게 원하는 걸 말하면 비슷한 곳을 찾아 줘요.'
            : '필터를 줄이거나, AI에게 원하는 걸 말해 보세요.\n조금 더 넓게 찾아 줘요.',
        onAskAi: () => _askAi(empty: true),
        onReset: _filter.isEmpty ? null : () => setState(() => _filter = PlaceFilter(sort: _filter.sort)),
        // 카카오·구글 어디에도 없으면 지도 링크·주소로 직접 넣는다
        onAddManually: nothing ? _addManually : null,
      );
    }

    final at = _filter.openAt ?? _now;
    final googleNote = _googleAuto ? '카카오 지도엔 없어서 구글 지도에서 찾았어요' : '구글 지도에서 찾은 곳도 넣었어요';
    final nearHasGoogle = shown.any((r) => _googleIds.contains(r.place.id));
    final farHasGoogle = farShown.any((r) => _googleIds.contains(r.place.id));
    Widget side(Widget child) => Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: child);
    // 화면에 그려지는 칸만 만든다 → 보이는 곳만 Google에 조회한다 (내리면 그때 조회).
    final items = <Widget Function()>[
      if (nearHasGoogle) () => side(Text(googleNote, style: AppText.caption)),
      for (var i = 0; i < shown.length; i++) () => side(_row(shown[i], at, chosen, divider: i > 0, far: false)),
      if (farShown.isNotEmpty) ...[
        // 근처 결과와 다른 동네 사이 회색 띠 (근처가 0곳이면 다른 동네가 바로 위에서 시작한다)
        if (shown.isNotEmpty)
          () => Container(
                margin: const EdgeInsets.only(top: 12),
                height: 8,
                color: AppColors.dividerSoft,
              ),
        () => side(_FarHeader(count: farShown.length, note: farHasGoogle && !nearHasGoogle ? googleNote : null)),
        for (var i = 0; i < farShown.length; i++) () => side(_row(farShown[i], at, chosen, divider: i > 0, far: true)),
      ],
      () => side(Padding(
            padding: const EdgeInsets.only(top: 14),
            child: _FindMoreLine(
              state: _google,
              onSearch: () => _searchGoogle(auto: false),
              onAdd: _addManually,
            ),
          )),
      () => side(Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _AskAiLine(onTap: () => _askAi(empty: false)),
          )),
    ];
    return ListView.builder(
      padding: const EdgeInsets.only(top: 4, bottom: 24),
      cacheExtent: 0,
      itemCount: items.length,
      itemBuilder: (context, i) => items[i](),
    );
  }

  Widget _row(PlaceRow row, DateTime at, bool chosen, {required bool divider, required bool far}) {
    if (!_googleAsked.contains(row.place.id)) {
      Future.microtask(() => _lookupGoogle(row.place));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (divider) const Divider(height: 1, color: AppColors.divider),
        _ResultTile(
          row: row,
          far: far,
          open: openStateAt(row.info, at),
          chosenTime: chosen,
          photoUrl: row.info == null ? '' : _placeInfo.photoUrlOf(row.info!),
          onTap: () => widget.onShowPlace(row.place),
        ),
      ],
    );
  }
}

/// 구글 지도에서 더 찾기: 아직 안 함 / 찾는 중 / 찾음
enum _GoogleSearch { idle, searching, done }

/// '다른 동네 · 5~30km · N곳' 칸 머리 (구글에서 찾은 곳이 있으면 아래에 안내 한 줄)
class _FarHeader extends StatelessWidget {
  final int count;
  final String? note;

  const _FarHeader({required this.count, this.note});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const Expanded(child: Text('다른 동네', style: AppText.headline)),
              const SizedBox(width: 8),
              Text('${StoreSearch.farRangeLabel} · $count곳', style: AppText.caption),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 2),
            Text(note!, style: AppText.caption),
          ],
        ],
      ),
    );
  }
}

/// 목록 아래 회색 줄: 찾는 가게가 없으면 구글 지도에서도 찾기 → 그래도 없으면 지도 링크·주소로 직접 넣기
class _FindMoreLine extends StatelessWidget {
  final _GoogleSearch state;
  final VoidCallback onSearch;
  final VoidCallback onAdd;

  const _FindMoreLine({required this.state, required this.onSearch, required this.onAdd});

  static const Color _ink = Color(0xFF4E5968);

  @override
  Widget build(BuildContext context) {
    final searching = state == _GoogleSearch.searching;
    final done = state == _GoogleSearch.done;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: searching ? null : (done ? onAdd : onSearch),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              if (searching)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: Padding(
                    padding: EdgeInsets.all(2),
                    child: CircularProgressIndicator(strokeWidth: 2, color: _ink),
                  ),
                )
              else if (done)
                Transform.rotate(angle: -0.785, child: const Icon(Icons.link_rounded, size: 20, color: _ink))
              else
                const Icon(Icons.search_rounded, size: 20, color: _ink),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(done ? '구글에도 없나요?' : '찾는 가게가 없나요?', style: AppText.caption.copyWith(color: _ink)),
                    Text(
                      searching
                          ? '구글 지도에서 찾는 중…'
                          : done
                              ? '지도 링크·주소로 직접 넣기'
                              : '구글 지도에서도 찾기',
                      style: AppText.bodyStrong,
                    ),
                  ],
                ),
              ),
              if (!searching) const Icon(Icons.chevron_right, color: _ink),
            ],
          ),
        ),
      ),
    );
  }
}

/// 칩: 켜면 검은 바탕
class _Chip extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final String? tooltip;
  final bool on;
  final bool dropdown;
  final VoidCallback onTap;

  const _Chip({this.label, this.icon, this.tooltip, required this.on, this.dropdown = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = on ? Colors.white : AppColors.textPrimary;
    final chip = Material(
      color: on ? AppColors.textPrimary : Colors.white,
      shape: StadiumBorder(side: BorderSide(color: on ? AppColors.textPrimary : AppColors.divider)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: label == null ? 10 : 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) Icon(icon, size: 18, color: fg),
              if (icon != null && label != null) const SizedBox(width: 4),
              if (label != null)
                Text(
                  label!,
                  style: AppText.label.copyWith(
                    fontSize: 13,
                    color: fg,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              if (dropdown) Icon(Icons.keyboard_arrow_down, size: 16, color: fg),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: tooltip == null ? chip : Tooltip(message: tooltip!, child: chip),
    );
  }
}

/// 검색 결과 한 줄: 사진(없으면 종류 아이콘) · 이름 · 요즘 뜨는 · 종류·동네·거리 · ★ 평점 · 영업
class _ResultTile extends StatelessWidget {
  final PlaceRow row;

  /// 다른 동네 칸이면 동네를 '구 동'으로 (예: 영등포구 대림동)
  final bool far;
  final (OpenState, int?) open;
  final bool chosenTime;
  final String photoUrl;
  final VoidCallback onTap;

  const _ResultTile({
    required this.row,
    this.far = false,
    required this.open,
    required this.chosenTime,
    required this.photoUrl,
    required this.onTap,
  });

  static (IconData, Color, Color) _look(String category) {
    if (category.contains('카페')) return (Icons.local_cafe_outlined, const Color(0xFFC98B4A), const Color(0xFFFFF1CC));
    if (category.contains('술집')) return (Icons.local_bar_outlined, const Color(0xFF5B63C9), const Color(0xFFE6E8FA));
    if (category.contains('음식점')) return (Icons.restaurant, const Color(0xFFE8734A), const Color(0xFFFFE3D6));
    if (category.contains('공원') || category.contains('자연')) {
      return (Icons.park_outlined, AppColors.ai, AppColors.mintCardStart);
    }
    return (Icons.place_outlined, AppColors.textSecondary, AppColors.surface);
  }

  @override
  Widget build(BuildContext context) {
    final place = row.place;
    final info = row.info;
    final (icon, iconColor, tile) = _look(place.categoryName);
    final kind = place.categoryName.isEmpty ? '장소' : place.categoryName.split('>').last.trim();
    final dong = StoreSearch.areaOf(place, far: far);
    final d = place.distance;
    final distance = d <= 0 ? '' : (d < 1000 ? '${d}m' : '${(d / 1000).toStringAsFixed(1)}km');
    final (state, closeAt) = open;
    final status = openLabel(state, closeAt, chosen: chosenTime);
    final statusColor = switch (state) {
      OpenState.open => AppColors.success,
      OpenState.closingSoon || OpenState.closed => AppColors.danger,
      OpenState.unknown => AppColors.textTertiary,
    };

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Container(
                width: 72,
                height: 72,
                color: tile,
                child: photoUrl.isEmpty
                    ? Icon(icon, color: iconColor, size: 28)
                    : Image.network(
                        photoUrl,
                        // 웹: 카카오 사진 서버는 CORS가 없어 <img>로 그린다 (2026-12-10)
                        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                        headers: GooglePlacesService.imageHeaders(photoUrl),
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stack) => Icon(icon, color: iconColor, size: 28),
                      ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(place.name, style: AppText.headline, overflow: TextOverflow.ellipsis)),
                      if ((row.recentPosts ?? 0) >= trendingPosts) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Text(
                            '요즘 뜨는',
                            style: AppText.small.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [kind, dong, distance].where((s) => s.isNotEmpty).join(' · '),
                    style: AppText.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  if (!row.checked)
                    const Text('평점 확인 중', style: AppText.small)
                  else
                    Row(
                      children: [
                        if (info?.rating != null) ...[
                          const Icon(Icons.star_rounded, size: 16, color: AppColors.star),
                          const SizedBox(width: 2),
                          Text(
                            info!.rating!.toStringAsFixed(1),
                            style: AppText.caption.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
                          ),
                          Text(' (${info.userRatingCount}) · ', style: AppText.caption),
                        ],
                        Flexible(
                          child: Text(
                            status,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.caption.copyWith(
                              color: statusColor,
                              fontWeight: state == OpenState.unknown ? FontWeight.w400 : FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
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

/// 목록 아래: 필터로 안 되는 조건은 AI에게
class _AskAiLine extends StatelessWidget {
  final VoidCallback onTap;

  const _AskAiLine({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.aiSoft,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              const Icon(Icons.auto_awesome, size: 20, color: AppColors.ai),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('원하는 곳이 없나요?', style: AppText.caption),
                    Text('AI에게 조건 더 말하기', style: AppText.bodyStrong.copyWith(color: AppColors.ai)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.ai),
            ],
          ),
        ),
      ),
    );
  }
}

/// 결과가 0곳일 때: AI에게 조건 말하기 + 필터 초기화
class _Empty extends StatelessWidget {
  final String title;
  final String body;
  final VoidCallback onAskAi;
  final VoidCallback? onReset;

  /// 카카오·구글 어디에도 없을 때: 지도 링크·주소로 직접 넣기
  final VoidCallback? onAddManually;

  const _Empty({
    required this.title,
    required this.body,
    required this.onAskAi,
    required this.onReset,
    this.onAddManually,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 60, 32, 24),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(color: AppColors.aiSoft, shape: BoxShape.circle),
            child: const Icon(Icons.auto_awesome, size: 30, color: AppColors.ai),
          ),
          const SizedBox(height: 16),
          Text(title, style: AppText.title3, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(body, textAlign: TextAlign.center, style: AppText.caption.copyWith(fontSize: 14)),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              onPressed: onAskAi,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
              ),
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: Text('AI에게 조건 말하기', style: AppText.bodyStrong.copyWith(color: Colors.white)),
            ),
          ),
          if (onReset != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: OutlinedButton.icon(
                onPressed: onReset,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.divider),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                ),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('필터 초기화', style: AppText.bodyStrong),
              ),
            ),
          ],
          if (onAddManually != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: OutlinedButton.icon(
                onPressed: onAddManually,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.divider),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                ),
                icon: Transform.rotate(angle: -0.785, child: const Icon(Icons.link_rounded, size: 18)),
                label: const Text('지도 링크·주소로 직접 넣기', style: AppText.bodyStrong),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// ⚙ 필터 시트: 정렬 · 영업시간(지금 / 시간 정하기) · 평점 · 거리. 아래에 남는 개수.
class _FilterSheet extends StatefulWidget {
  final PlaceFilter initial;
  final int Function(PlaceFilter filter) countFor;
  final DateTime now;

  /// 목록 정보가 바뀌면 알려 준다 (평점·영업시간 조회가 끝날 때). 그때 남는 개수를 다시 센다. (L6)
  final Listenable changes;

  const _FilterSheet({required this.initial, required this.countFor, required this.now, required this.changes});

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late PlaceFilter _draft = widget.initial;

  /// 약속 시간 고르기: 날짜 → 시각
  Future<void> _pickTime() async {
    final start = _draft.openAt ?? widget.now;
    final date = await showDatePicker(
      context: context,
      initialDate: start,
      firstDate: DateTime(widget.now.year, widget.now.month, widget.now.day),
      lastDate: widget.now.add(const Duration(days: 60)),
    );
    if (date == null || !mounted) return;
    final time = await showWheelTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
      title: '약속 시간',
      date: date,
    );
    if (time == null || !mounted) return;
    setState(() {
      _draft = _draft.copyWith(
        openOnly: true,
        openAt: () => DateTime(date.year, date.month, date.day, time.hour, time.minute),
      );
    });
  }

  Widget _option(String label, bool on, VoidCallback onTap, {IconData? icon, bool dropdown = false}) =>
      _Chip(label: label, icon: icon, on: on, dropdown: dropdown, onTap: onTap);

  Widget _section(String title, List<Widget> chips, {String? note}) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(title, style: AppText.headline),
                if (note != null) ...[
                  const SizedBox(width: 6),
                  Flexible(child: Text(note, style: AppText.small.copyWith(color: AppColors.textSecondary))),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Wrap(runSpacing: 8, children: [for (final c in chips) SizedBox(height: 38, child: c)]),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
            child: Row(
              children: [
                const Expanded(child: Text('필터', style: AppText.title3)),
                IconButton(
                  tooltip: '닫기',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.divider),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _section('정렬', [
                    for (final s in PlaceSort.values)
                      _option(s.label, d.sort == s, () => setState(() => _draft = d.copyWith(sort: s))),
                  ]),
                  _section(
                    '영업시간',
                    [
                      _option('전체', !d.openOnly,
                          () => setState(() => _draft = d.copyWith(openOnly: false, openAt: () => null))),
                      _option('지금 영업 중', d.openOnly && d.openAt == null,
                          () => setState(() => _draft = d.copyWith(openOnly: true, openAt: () => null))),
                      _option(
                        d.openAt == null ? '시간 정하기' : PlaceFilter.timeLabel(d.openAt!),
                        d.openAt != null,
                        _pickTime,
                        icon: Icons.schedule,
                        dropdown: true,
                      ),
                    ],
                    note: '약속 시간에 여는 곳만 볼 수 있어요',
                  ),
                  _section('평점', [
                    _option('전체', d.minRating == null, () => setState(() => _draft = d.copyWith(minRating: () => null))),
                    _option('4.0+', d.minRating == 4.0, () => setState(() => _draft = d.copyWith(minRating: () => 4.0))),
                    _option('4.5+', d.minRating == 4.5, () => setState(() => _draft = d.copyWith(minRating: () => 4.5))),
                  ]),
                  _section('거리', [
                    _option('전체', d.maxWalkMinutes == null,
                        () => setState(() => _draft = d.copyWith(maxWalkMinutes: () => null))),
                    _option('걸어서 10분', d.maxWalkMinutes == 10,
                        () => setState(() => _draft = d.copyWith(maxWalkMinutes: () => 10))),
                    _option('걸어서 20분', d.maxWalkMinutes == 20,
                        () => setState(() => _draft = d.copyWith(maxWalkMinutes: () => 20))),
                  ]),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 50,
                    child: OutlinedButton.icon(
                      onPressed: () => setState(() => _draft = PlaceFilter.none),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textPrimary,
                        side: const BorderSide(color: AppColors.divider),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                      ),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('초기화', style: AppText.bodyStrong),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(_draft),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                      ),
                      // L6: 시트를 연 뒤 평점·영업시간 조회가 끝나도 개수를 다시 센다.
                      child: ListenableBuilder(
                        listenable: widget.changes,
                        builder: (context, _) => Text(
                          '결과 보기 ${widget.countFor(_draft)}곳',
                          style: AppText.bodyStrong.copyWith(color: Colors.white),
                        ),
                      ),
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
