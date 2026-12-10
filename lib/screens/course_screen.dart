import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../data/seoul_areas.dart';
import '../models/models.dart';
import '../services/auth_stream.dart';
import '../services/course_api_service.dart';
import '../services/explore_taste.dart';
import '../services/kakao_local_service.dart';
import '../services/location_service.dart';
import '../services/place_info_service.dart';
import '../services/preference_service.dart';
import '../services/store_search.dart';
import '../widgets/area_picker.dart';
import '../widgets/course_mode_sheet.dart';
import 'ai_place_screen.dart';
import 'date_time_screen.dart';
import 'login_required.dart';
import 'place_detail_screen.dart';
import 'place_search_screen.dart';

/// 검색어를 동네로 보고 옮길 때 쓸 주소 검색 결과.
/// - 기준 위치가 없으면 첫 결과 (전과 같다)
/// - 기준 위치가 있으면 가장 가까운 결과. 그마저 [maxMeters]보다 멀면 null → 가게·음식 이름으로 검색한다.
// 2026-11-24 버그 점검 M13: '우동'이 '동'으로 끝나서 부산 해운대구 우동으로 기준 위치가 옮겨졌다.
@visibleForTesting
KakaoAddress? pickNearbyArea(
  List<KakaoAddress> addresses,
  SelectedLocation? here, {
  double maxMeters = 30000,
}) {
  if (addresses.isEmpty) return null;
  if (here == null) return addresses.first;
  double distance(KakaoAddress a) => Geolocator.distanceBetween(here.y, here.x, a.y, a.x);
  final nearest = addresses.reduce((a, b) => distance(b) < distance(a) ? b : a);
  return distance(nearest) <= maxMeters ? nearest : null;
}

/// 탐색 탭: 네이버·구글 지도처럼 동네 장소를 검색하고 둘러본 뒤,
/// 마음에 드는 장소에서 바로 코스 만들기로 이어진다.
/// 기준 위치는 홈 상단 위치와 같다. (현재 위치 → 없으면 인기 동네)
/// 2026-12-08 사용자 요청: '가까운 순 ⌄'을 누르면 '리뷰 많은 순'(Google 리뷰 수)으로도 볼 수 있고,
/// 동네 아래 '내 취향 맞춤 | 모든 가게'로 저장한 취향에 맞는 가게를 먼저 본다 (기본은 맞춤, [ExploreTaste]).
class CourseScreen extends StatefulWidget {
  const CourseScreen({super.key, this.watchTaste, this.searchKeyword, this.reviewCountsOf});

  /// 저장한 내 취향 (로그아웃·게스트·저장 안 함이면 null). 기본은 로그인한 회원의 취향을 실시간으로 본다. 시험에서 바꿔 넣는다.
  final Stream<UserPreferences?> Function()? watchTaste;

  /// 카카오 키워드 검색 (기준 위치 5km 안). 시험에서 바꿔 넣는다.
  final Future<List<KakaoPlace>> Function(String query, {required int size, required double x, required double y})?
      searchKeyword;

  /// 가게마다 Google 리뷰 수 (키: [PlaceInfoService.keyOf], 못 찾은 곳은 빠진다). '리뷰 많은 순'일 때만 묻는다. 시험에서 바꿔 넣는다.
  final Future<Map<String, int>> Function(List<KakaoPlace> places)? reviewCountsOf;

  /// 장소 정보 화면 아래 [이 장소로 코스 짜기] (탐색 탭에서 가게를 열었을 때).
  /// 웹에서 장소 정보 화면을 되살릴 때도 같은 버튼을 다시 단다 (screen_restorer.dart)
  /// [from]: 탐색의 기준 위치 (다른 동네 가게면 이곳에서 만난다. 없으면 홈 위치)
  static Widget placeStartBar(KakaoPlace place, {SelectedLocation? from}) => Builder(
        builder: (context) => _PlaceStartButton(onPressed: () => chooseCourseHere(context, place, from: from)),
      );

  /// '이 장소로 코스 짜기': 누구와 정할지 고르는 아래 창을 띄우고 고른 흐름을 시작한다 (2026-12-03).
  /// 로그인은 고른 뒤에 확인한다 (아래 두 흐름 앞의 ensureMemberLogin).
  static Future<void> chooseCourseHere(BuildContext context, KakaoPlace place, {SelectedLocation? from}) async {
    final mode = await showCourseModeSheet(context, placeName: place.name);
    if (mode == null || !context.mounted) return;
    switch (mode) {
      case CourseMode.solo:
        await _startCourseHere(context, place, from ?? CourseApiServiceLocation.selectedLocation);
      case CourseMode.group:
        await _startGroupHere(context, place);
    }
  }

  /// [place]가 [base]에서 '다른 동네'(5km 밖)인지 (2026-12-09)
  static bool isAway(KakaoPlace place, SelectedLocation? base) =>
      base != null && StoreSearch.meters(base.x, base.y, place.x, place.y) > StoreSearch.nearMeters;

  static SelectedLocation _toLocation(KakaoPlace place) => SelectedLocation(
        displayName: place.name,
        address: place.roadAddressName.isNotEmpty
            ? place.roadAddressName
            : place.addressName,
        x: place.x,
        y: place.y,
      );

  /// 이 장소를 만날 장소로 넣고 '상황에 맞는 코스 추천받기'를 시작한다. (회원 전용)
  /// 탐색 탭은 로그인 없이 둘러볼 수 있지만, 코스 만들기는 로그인하고 가입을 마쳐야 이어진다.
  /// 2026-12-09: 기준 위치([base])에서 5km 밖(다른 동네) 가게면 만나는 곳은 기준 위치 그대로 두고, 가게는 1번 장소로
  /// 탈것으로 간다 (시안 '이어지는 화면': 배화여대에서 만나 마시또에서 밥 먹고 그 근처 카페·활동)
  static Future<void> _startCourseHere(BuildContext context, KakaoPlace place, SelectedLocation? base) async {
    final member = await ensureMemberLogin(context, feature: '코스 만들기는');
    if (!member || !context.mounted) return;
    final away = isAway(place, base);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DateTimeScreen(
          data: CourseFlowData(mode: FlowMode.solo)
            ..meetingLocation = away ? base : _toLocation(place)
            // 이 가게에서 시작하고 싶어서 누른 것이므로 1번 장소로 넣는다.
            ..startPlace = StartPlace(
              id: place.id,
              name: place.name,
              categoryName: place.categoryName,
              categoryGroupCode: place.categoryGroupCode,
              addressName: place.addressName,
              roadAddressName: place.roadAddressName,
              phone: place.phone,
              placeUrl: place.placeUrl,
              x: place.x,
              y: place.y,
              away: away,
            ),
          stepTotal: 6,
        ),
      ),
    );
  }

  /// 이 장소를 포함한 코스로 모임 만들기를 시작한다. (회원 전용)
  /// 2026-12-10 사용자 요청: 이 장소는 모임 코스의 1번 장소로 꼭 넣고, 만나는 곳은 방장이 만나는 곳 화면에서 정한다
  /// (전에는 이 장소가 만나는 곳이 될 뿐 코스에 들어간다는 보장이 없었다). 만나는 곳과 멀면 가는 길 카드가 나온다.
  static Future<void> _startGroupHere(BuildContext context, KakaoPlace place) async {
    final loggedIn = await ensureMemberLogin(context, feature: '모임 만들기는');
    if (!loggedIn || !context.mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DateTimeScreen(
          data: CourseFlowData(mode: FlowMode.friends)
            ..startPlace = StartPlace(
              id: place.id,
              name: place.name,
              categoryName: place.categoryName,
              categoryGroupCode: place.categoryGroupCode,
              addressName: place.addressName,
              roadAddressName: place.roadAddressName,
              phone: place.phone,
              placeUrl: place.placeUrl,
              x: place.x,
              y: place.y,
              // 만나는 곳과 떨어져 있어도 1번으로 둔다 (만나는 곳 화면이 가게 카드와 가는 길을 보여 준다)
              away: true,
            ),
          stepTotal: 3,
        ),
      ),
    );
  }

  @override
  State<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends State<CourseScreen> {
  final KakaoLocalService _kakao = KakaoLocalService();
  final TextEditingController _searchController = TextEditingController();

  /// 'AI에게 장소 물어보기' 입력칸
  final TextEditingController _aiController = TextEditingController();

  /// AI 카드의 예시 질문 (누르면 바로 물어본다): (말, 아이콘, 아이콘 색)
  /// 2026-12-09 사용자 요청으로 맨 앞 '캡처로 찾기'는 뺐다 (AI 답 화면의 사진 버튼도)
  static const List<(String, IconData, Color)> _aiExamples = [
    ('비 오는 날 실내', Icons.umbrella_outlined, AppColors.ai),
    ('콘센트 있는 카페', Icons.power_outlined, AppColors.primary),
    ('2만원대 저녁', Icons.account_balance_wallet_outlined, AppColors.ai),
    ('늦게까지 여는 술집', Icons.nightlight_outlined, AppColors.primary),
  ];

  /// (이름, 검색어, 아이콘) — '전체'는 여러 종류를 섞어서 보여준다.
  static const List<(String, String, IconData)> _categories = [
    ('전체', '', Icons.grid_view_rounded),
    ('맛집', '맛집', Icons.restaurant_rounded),
    ('카페', '카페', Icons.local_cafe_rounded),
    ('디저트', '디저트', Icons.cake_outlined),
    ('술집', '술집', Icons.local_bar_outlined),
    ('놀거리', '놀거리', Icons.sports_esports_outlined),
    ('공원', '공원', Icons.eco_outlined),
  ];

  String _selectedCategory = '전체';

  List<KakaoPlace> _places = [];
  bool _loading = false;
  String? _error;

  /// 찾은 곳 (가까운 순). [_places]는 이것을 고른 정렬로 늘어놓은 것
  List<KakaoPlace> _found = [];

  /// 저장한 내 취향 (없으면 null: 맞춤 스위치를 숨긴다)
  UserPreferences? _taste;
  StreamSubscription<UserPreferences?>? _tasteSub;

  /// 취향을 한 번이라도 들었는지 (처음 목록은 취향을 듣고 부른다. 늦으면 [_tasteWait] 뒤에 그냥 부른다)
  bool _tasteHeard = false;
  Timer? _tasteWait;

  /// '내 취향 맞춤'(기본) / '모든 가게'
  bool _personal = true;

  /// '가까운 순'(기본) / '리뷰 많은 순'
  bool _byReviews = false;

  /// Google 리뷰 수 (키: PlaceInfoService.keyOf, 못 찾은 곳은 null). 한 번 물은 곳은 다시 묻지 않는다.
  final Map<String, int?> _reviews = {};

  /// '리뷰 많은 순'일 때 리뷰 수를 묻는 곳 수 (가까운 곳부터. 한 곳마다 Google 조회 비용이 든다)
  static const int _reviewLookupLimit = 15;

  /// 목록 위 회색 한 줄 (맞춤 기준, 또는 모든 가게를 보여 주는 까닭). 없으면 null
  String? _basis;

  /// 맞춤 스위치를 보여 줄지: 저장한 취향이 있고, 공원이 아닐 때
  bool get _canPersonalize => _taste != null && _selectedCategory != '공원';

  /// 동네를 고른 뒤 '○○ 주변 ⌄'을 눌러 동네 칩을 펼쳤는지
  bool _areaOpen = false;

  /// '내 주변' 칩으로 GPS 위치를 받는 중
  bool _locating = false;

  /// 코스에 넣기 어려운 업종 (카카오 업종 코드)
  /// 대형마트, 편의점, 어린이집, 학교, 학원, 주차장, 주유소, 지하철역, 은행, 중개업소, 공공기관, 숙박, 병원, 약국
  static const _hiddenGroupCodes = {
    'MT1', 'CS2', 'PS3', 'SC4', 'AC5', 'PK6', 'OL7',
    'SW8', 'BK9', 'AG2', 'PO3', 'AD5', 'HP8', 'PM9',
  };

  /// 업종 코드가 없는 장소는 업종 이름의 첫 단계로 거른다.
  static const _hiddenTopCategories = {
    '부동산', '의료,건강', '교육,학문', '금융', '사회,공공기관',
    '교통,수송', '숙박', '기업', '회사',
  };

  /// 업종 분류와 상관없이 보여 주는 곳 (박물관·미술관·공원 등)
  static const _alwaysShown = [
    '박물관', '미술관', '전시관', '기념관', '과학관', '공원', '수목원',
  ];

  /// 탐색에 보여 줄 장소인지: 음식점·카페·문화·관광·공원·놀거리만
  static bool _isExplorable(KakaoPlace place) {
    final name = place.categoryName;

    // 국공립 시설로 분류된 곳이라도 둘러볼 만한 곳은 항상 보여 준다.
    if (_alwaysShown.any(name.contains)) return true;
    if (_hiddenGroupCodes.contains(place.categoryGroupCode)) return false;

    final top = name.split('>').first.trim();
    if (_hiddenTopCategories.contains(top)) return false;

    return switch (top) {
      // 생활 업종은 방탈출·노래방 같은 여가시설과 둘러볼 만한 쇼핑 장소(백화점·복합쇼핑몰·아울렛·소품샵)만
      '가정,생활' => name.contains('여가시설') || CourseApiService.isShoppingSpot(name),
      // 쇼핑은 둘러볼 만한 곳만 (마트·편의점·생활용품은 제외)
      '쇼핑' => ['백화점', '쇼핑몰', '복합쇼핑', '아울렛', '서점'].any(name.contains),
      // 서비스업은 셀프사진관(인생네컷 등)만
      '서비스,산업' => name.contains('사진'),
      _ => true,
    };
  }

  static final _areaPattern = RegExp(r'(동|읍|면|가|구|군|역)$');

  /// 검색어가 동네·역 이름이면 그 위치를 돌려준다. 가게 이름이면 null.
  Future<SelectedLocation?> _findArea(String keyword) async {
    final query = keyword.replaceAll(' ', '');
    if (!_areaPattern.hasMatch(query)) return null;

    try {
      if (query.endsWith('역')) {
        final stations = await _kakao.searchKeyword(query, size: 3);
        final station = stations
            .where((p) => p.categoryGroupCode == 'SW8' && p.name.startsWith(query))
            .firstOrNull;
        if (station == null) return null;
        return SelectedLocation(
          displayName: station.name.split(' ').first,
          address: station.roadAddressName.isNotEmpty
              ? station.roadAddressName
              : station.addressName,
          x: station.x,
          y: station.y,
        );
      }

      final addresses = await _kakao.searchAddress(query);
      final area = pickNearbyArea(addresses, _location);
      if (area == null) return null;
      return SelectedLocation(
        displayName: query,
        address: area.addressName,
        x: area.x,
        y: area.y,
      );
    } catch (e) {
      debugPrint('동네 검색 실패, 장소 검색으로 진행: $e');
      return null;
    }
  }

  /// GPS 현재 위치나 사용자가 직접 고른 위치. 둘 다 없으면 null (임의 동네로 채우지 않는다)
  SelectedLocation? get _location => CourseApiServiceLocation.selectedLocation;

  @override
  void initState() {
    super.initState();
    // 홈 상단(또는 이 화면)에서 기준 위치가 바뀌면 다시 불러온다.
    CourseApiServiceLocation.changes.addListener(_onLocationChanged);
    // 2026-12-08 '내 취향 맞춤': 저장한 취향을 먼저 듣고 목록을 부른다 (2초 안에 못 들으면 그냥 부른다)
    _tasteSub = (widget.watchTaste ?? _watchSavedTaste)().listen(
      _onTaste,
      onError: (Object e) {
        debugPrint('탐색: 내 취향을 불러오지 못함 $e');
        _onTaste(null);
      },
    );
    _tasteWait = Timer(const Duration(seconds: 2), () {
      if (_tasteHeard || !mounted) return;
      _tasteHeard = true;
      _loadPlaces();
    });
  }

  /// 로그인한 회원의 저장한 취향 (로그아웃·게스트면 null). Firebase가 없는 시험 환경에서는 null 하나
  static Stream<UserPreferences?> _watchSavedTaste() {
    try {
      FirebaseAuth.instance;
    } catch (_) {
      return Stream.value(null);
    }
    return switchOnAuthChanges(
      (user) => user == null || user.isAnonymous ? Stream.value(null) : PreferenceService().watch(),
    );
  }

  void _onTaste(UserPreferences? taste) {
    if (!mounted) return;
    final first = !_tasteHeard;
    final changed = taste?.toMap().toString() != _taste?.toMap().toString();
    _tasteHeard = true;
    _tasteWait?.cancel();
    setState(() => _taste = taste);
    // 처음 들었거나, 맞춤으로 보는 중에 취향이 바뀌면(마이페이지에서 고침 등) 다시 찾는다
    if (first || (changed && _personal)) _loadPlaces();
  }

  @override
  void dispose() {
    _tasteSub?.cancel();
    _tasteWait?.cancel();
    CourseApiServiceLocation.changes.removeListener(_onLocationChanged);
    _searchController.dispose();
    _aiController.dispose();
    super.dispose();
  }

  void _onLocationChanged() {
    if (!mounted) return;
    _searchController.clear();
    _areaOpen = false;
    _loadPlaces();
  }

  /// 둘러보기 목록을 부를 때마다 하나씩 올린다. 늦게 끝난 이전 요청 결과는 버린다.
  // 2026-11-24 버그 점검 M30: '전체'를 누르고 바로 '카페'를 누르면 칩은 '카페'인데 목록은 '전체' 결과가 됐다.
  int _loadRun = 0;

  /// 둘러보기 목록 (검색은 검색 결과 화면에서 한다)
  Future<void> _loadPlaces() async {
    final run = ++_loadRun;
    final location = _location;

    // 위치가 없으면 불러올 게 없다. (화면에 동네 고르기 안내를 띄운다)
    if (location == null) {
      setState(() {
        _places = [];
        _found = [];
        _basis = null;
        _loading = false;
        _error = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      Future<List<KakaoPlace>> search(String query, int size) =>
          widget.searchKeyword?.call(query, size: size, x: location.x, y: location.y) ??
          _kakao.searchKeyword(
            query,
            size: size,
            x: location.x,
            y: location.y,
            radius: 5000,
          );

      // 검색어마다 찾아 합치고(같은 곳은 한 번), 마트·병원처럼 코스에 넣기 어려운 곳은 뺀다.
      Future<List<KakaoPlace>> searchAll(List<(String, int)> queries) async {
        final groups = await Future.wait([for (final (query, size) in queries) search(query, size)]);
        final unique = <String, KakaoPlace>{};
        for (final group in groups) {
          for (final place in group) {
            unique.putIfAbsent(place.id, () => place);
          }
        }
        return unique.values.where(_isExplorable).toList();
      }

      // 모든 가게: '전체'는 여러 종류를 섞고, 나머지는 그 종류 검색어 하나
      List<(String, int)> plain() => _selectedCategory == '전체'
          ? const [('맛집', 5), ('카페', 5), ('디저트', 5), ('놀거리', 5)]
          : [(_categories.firstWhere((c) => c.$1 == _selectedCategory).$2, 15)];

      List<KakaoPlace> results;
      String? basis;
      final taste = _taste;
      if (_personal && _canPersonalize && taste != null) {
        final mine = ExploreTaste.searchFor(_selectedCategory, taste);
        if (mine == null) {
          // 이 종류에 쓸 취향 답이 없다 (예: 디저트) → 모든 가게, 그 까닭을 한 줄로
          basis = ExploreTaste.noneLine(_selectedCategory);
          results = await searchAll(plain());
        } else {
          var found = (await searchAll(mine.queries)).where((p) => !ExploreTaste.clashesWithDiet(p, taste)).toList();
          // 검색어에 걸려 나온 다른 가게는 거른다 (맞는 곳이 3곳은 남을 때만)
          if (mine.fits case final fits?) {
            final fitting = found.where(fits).toList();
            if (fitting.length >= 3) found = fitting;
          }
          if (found.isEmpty) {
            basis = ExploreTaste.emptyLine;
            results = await searchAll(plain());
          } else {
            basis = mine.basis;
            results = found;
          }
        }
      } else {
        results = await searchAll(plain());
      }

      results.sort(_nearFirst);

      if (!mounted || run != _loadRun) return;
      _found = results;
      _basis = basis;
      await _arrange(run);
    } catch (e) {
      if (!mounted || run != _loadRun) return;
      setState(() {
        _places = [];
        _found = [];
        _loading = false;
        _error = '장소를 불러오지 못했어요.\n네트워크와 카카오 API 키를 확인해 주세요.';
      });
    }
  }

  /// 가까운 순 (거리를 모르는 곳은 뒤)
  static int _nearFirst(KakaoPlace a, KakaoPlace b) {
    if (a.distance == 0 && b.distance != 0) return 1;
    if (b.distance == 0 && a.distance != 0) return -1;
    return a.distance.compareTo(b.distance);
  }

  /// [_found]를 고른 정렬로 늘어놓는다. '리뷰 많은 순'이면 가까운 [_reviewLookupLimit]곳의 Google 리뷰 수를 물어
  /// 많은 순으로 (리뷰 수를 모르는 곳은 뒤, 같으면 가까운 순). 한 번 물은 곳은 앱을 다시 켤 때까지 다시 묻지 않는다.
  Future<void> _arrange(int run) async {
    final list = List.of(_found);
    if (_byReviews && list.isNotEmpty) {
      final ask = list
          .take(_reviewLookupLimit)
          .where((p) => !_reviews.containsKey(PlaceInfoService.keyOf(p)))
          .toList();
      if (ask.isNotEmpty) {
        try {
          final counts = await (widget.reviewCountsOf ?? _googleReviewCounts)(ask);
          for (final p in ask) {
            _reviews[PlaceInfoService.keyOf(p)] = counts[PlaceInfoService.keyOf(p)];
          }
        } catch (e) {
          debugPrint('탐색: 리뷰 수를 불러오지 못함 $e');
        }
      }
      int count(KakaoPlace p) => _reviews[PlaceInfoService.keyOf(p)] ?? -1;
      list.sort((a, b) {
        final byCount = count(b).compareTo(count(a));
        return byCount != 0 ? byCount : _nearFirst(a, b);
      });
    }
    if (!mounted || run != _loadRun) return;
    setState(() {
      _places = list;
      _loading = false;
    });
  }

  static Future<Map<String, int>> _googleReviewCounts(List<KakaoPlace> places) async {
    final infos = await PlaceInfoService().lookupAll(places);
    return {
      for (final e in infos.entries)
        if (e.value case final info?) e.key: info.userRatingCount,
    };
  }

  /// 정렬 단추를 누르면: 가까운 순 / 리뷰 많은 순을 고르는 아래 창
  Future<void> _pickSort() async {
    final reviews = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppColors.background,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('정렬', style: AppText.title3),
            ),
            for (final (value, label, hint) in const [
              (false, '가까운 순', '기준 위치에서 가까운 곳부터'),
              (true, '리뷰 많은 순', '카카오맵 리뷰가 많은 곳부터'),
            ])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(label, style: AppText.bodyStrong),
                subtitle: Text(hint, style: AppText.caption),
                trailing: value == _byReviews ? const Icon(Icons.check_rounded, color: AppColors.primary) : null,
                onTap: () => Navigator.of(context).pop(value),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (reviews == null || reviews == _byReviews || !mounted) return;
    final run = ++_loadRun;
    setState(() {
      _byReviews = reviews;
      // 리뷰 수를 묻는 동안은 목록 대신 도는 표시
      if (reviews) _loading = true;
    });
    await _arrange(run);
  }

  void _setPersonal(bool personal) {
    if (personal == _personal) return;
    setState(() => _personal = personal);
    _loadPlaces();
  }

  /// '동네 고르기' 창(권역별 동네 + 검색)을 띄워 둘러볼 동네를 바꾼다.
  Future<void> _selectArea() async {
    final result = await showAreaPickerSheet(context, current: _location);
    if (result == null || !mounted) return;
    _applyArea(result);
  }

  /// 둘러볼 동네를 정한다. (홈 상단 위치도 같이 바뀐다)
  void _applyArea(SelectedLocation location) {
    setState(() => _areaOpen = false);
    // 2026-11-24 버그 점검 M29: 직접 고른 위치라고 표시해서, 앱 시작 직후 늦게 온 GPS 위치가 덮지 않게 한다.
    LocationService.userPickedLocation = true;
    CourseApiServiceLocation.setLocation(location);
    // 로그인 안 된 상태의 위치는 다음 실행 때까지 남기지 않는다.
    if (isMemberLoggedIn) LocationService().saveLocation(location);
  }

  /// '내 주변' 칩: GPS로 지금 위치를 받아 그 주변을 본다.
  Future<void> _useCurrentLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    final location = await pickCurrentLocation(context);
    if (!mounted) return;
    setState(() => _locating = false);
    if (location != null) _applyArea(location);
  }

  void _onCategorySelected(String category) {
    setState(() {
      _selectedCategory = category;
    });
    _loadPlaces();
  }

  /// 검색: "성수동", "강남역"처럼 동네·역 이름이면 그 동네로 옮기고,
  /// 가게·종류 이름이면 검색 결과 화면(정렬·필터·AI에게 조건 더 말하기)을 연다.
  Future<void> _onSearchSubmitted(String value) async {
    final keyword = value.trim();
    if (keyword.isEmpty) return;
    FocusScope.of(context).unfocus();

    final area = await _findArea(keyword);
    if (!mounted) return;
    if (area != null) {
      _searchController.clear();
      _applyArea(area);
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlaceSearchScreen(
          query: keyword,
          here: _location,
          keep: _isExplorable,
          onStartCourse: _chooseCourseHere,
          onShowPlace: _showPlace,
          onOpenMap: _openKakaoMap,
        ),
      ),
    );
  }

  /// AI에게 장소를 물어본다. 답 화면에서 '이 장소로 코스 짜기'를 누르면 이 화면의 코스 흐름으로 이어진다.
  void _askAi(String text) {
    final request = text.trim();
    if (request.isEmpty) return;
    FocusScope.of(context).unfocus();
    _aiController.clear();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiPlaceScreen(
          request: request,
          here: _location,
          keep: _isExplorable,
          onStartCourse: _chooseCourseHere,
          onShowPlace: _showPlace,
          onOpenMap: _openKakaoMap,
        ),
      ),
    );
  }

  /// 예시 칩을 눌렀을 때. 예시에는 동네가 없어서, 기준 위치가 없으면 동네부터 고르게 한다.
  /// (그냥 물어보면 AI 답 화면에서 "어느 동네에서 찾을지 말해 주세요"로 끝난다)
  Future<void> _askExample(String text) async {
    if (_location == null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(const SnackBar(content: Text('어느 동네에서 찾을지 먼저 골라 주세요')));
      await _selectArea();
      messenger.hideCurrentSnackBar();
      if (!mounted || _location == null) return;
    }
    _askAi(text);
  }

  String _categoryLabel(KakaoPlace place) {
    if (place.categoryName.isEmpty) return '장소';
    return place.categoryName.split('>').last.trim();
  }

  String _distanceLabel(KakaoPlace place) {
    if (place.distance <= 0) return '';
    if (place.distance < 1000) return '${place.distance}m';
    return '${(place.distance / 1000).toStringAsFixed(1)}km';
  }

  IconData _iconFor(KakaoPlace place) {
    final category = place.categoryName;
    if (category.contains('카페')) return Icons.local_cafe_rounded;
    if (category.contains('술집')) return Icons.local_bar_outlined;
    if (category.contains('음식점')) return Icons.restaurant_rounded;
    if (category.contains('공원')) return Icons.eco_outlined;
    if (category.contains('관광') || category.contains('문화')) {
      return Icons.photo_camera_outlined;
    }
    return Icons.place_outlined;
  }

  /// '이 장소로 코스 짜기' ([CourseScreen.chooseCourseHere])
  Future<void> _chooseCourseHere(KakaoPlace place) => CourseScreen.chooseCourseHere(context, place, from: _location);

  Future<void> _openKakaoMap(KakaoPlace place) async {
    final uri = Uri.tryParse(place.placeUrl);
    if (uri == null || place.placeUrl.isEmpty) return;
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('카카오맵을 열지 못했어요')),
      );
    }
  }

  /// 가게를 누르면 코스 속 장소와 같은 장소 정보 화면을 연다 (사진·평점·영업시간·후기 요약).
  /// 코스 밖이라 번호·칸·시간 줄과 추천 이유는 없고, 아래에 [이 장소로 코스 짜기] 하나를 둔다.
  /// (전에는 이름·주소·전화번호만 있는 아래 창이었다)
  void _showPlace(KakaoPlace place) {
    // 칸은 '이 장소로 코스 짜기'와 같은 기준. 장소 정보 화면이 안내 문구('가게'/'장소')와 후기 요약 주제에 쓴다.
    final slot = CourseApiService.slotForPlace(place);
    final address =
        place.roadAddressName.isNotEmpty ? place.roadAddressName : place.addressName;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlaceDetailScreen(
          kakaoPlace: place,
          stop: CourseStop(
            category: slot,
            timeRange: '',
            name: place.name,
            // 장소 정보 화면이 읽는 "업종 · 주소" 모양
            info: '${place.categoryName.isEmpty ? slot : place.categoryName} · $address',
            icon: _iconFor(place),
            color: CourseApiService.stopKinds[slot]?.$3 ?? AppColors.primary,
            x: place.x,
            y: place.y,
            placeUrl: place.placeUrl,
          ),
          bottomBar: CourseScreen.placeStartBar(place, from: _location),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final location = _location;
    // 맞춤 스위치·종류·정렬을 바꿔 다시 부르는 동안은 지금 목록을 흐리게 그대로 둔다 (2026-12-09).
    // 전에는 목록이 도는 표시(40px)로 바뀌어 화면이 줄었다 늘며 위아래로 튀었다.
    final refreshing = _loading && _places.isNotEmpty && _error == null;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        // 탭 제목은 일정 탭처럼 왼쪽 위에 크게
        centerTitle: false,
        titleSpacing: 20,
        toolbarHeight: 64,
        title: const Text('탐색', style: AppText.tabTitle),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _loadPlaces,
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    _buildAiCard(location),
                    const SizedBox(height: 16),
                    _buildSearchBox(),
                    const SizedBox(height: 12),
                  ]),
                ),
              ),
              // 종류 칩은 화면 오른쪽 끝까지 넘겨 보게 바깥 여백 없이 둔다.
              SliverToBoxAdapter(child: _buildCategoryChips()),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    _buildAreaSection(location),
                    if (location != null) ...[
                      const SizedBox(height: 4),
                      if (_canPersonalize) _buildTasteSwitch(),
                      if (_basis != null && _error == null && (!_loading || refreshing))
                        _dimWhileRefreshing(refreshing, _buildBasisLine(_basis!)),
                      if (_loading && !refreshing)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 40),
                          child: Center(
                            child: CircularProgressIndicator(color: AppColors.primary),
                          ),
                        )
                      else if (_error != null)
                        _buildError()
                      else if (_places.isEmpty)
                        _buildEmpty()
                      else
                        for (final place in _places.take(10))
                          _dimWhileRefreshing(
                            refreshing,
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: _buildPlaceCard(place),
                            ),
                          ),
                    ],
                    const SizedBox(height: 18),
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 제목 아래 'AI에게 장소 물어보기' 카드: 조건을 말하면 맞는 곳을 찾아 준다.
  /// 흰 바탕 위에 왼쪽 위는 주황빛(앱 색), 오른쪽 아래는 민트빛(AI 색)이 은은하게 번진다.
  Widget _buildAiCard(SelectedLocation? location) {
    // 같은 색의 투명으로 번지게 해야 가운데가 회색으로 탁해지지 않는다.
    RadialGradient glow(Color color, Alignment center, double stop) => RadialGradient(
          center: center,
          radius: 1.3,
          colors: [color, color.withValues(alpha: 0)],
          stops: [0, stop],
        );
    final radius = BorderRadius.circular(AppRadius.xl);

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: AppColors.aiCardBase, borderRadius: radius),
      // 테두리는 빛 위에 그려야 보인다
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: AppColors.textPrimary.withValues(alpha: 0.05)),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: glow(AppColors.peachCardEnd, Alignment.topLeft, 0.6)),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: glow(AppColors.mintCardEnd, Alignment.bottomRight, 0.62)),
          child: Padding(
            // 예시 칩 줄은 카드 오른쪽 끝까지 이어지게 오른쪽 여백을 따로 준다
            padding: const EdgeInsets.fromLTRB(18, 20, 0, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildAiBadge(),
                      const SizedBox(height: 10),
                      const Text('어떤 곳을 찾고 있어요?', style: AppText.title2),
                      const SizedBox(height: 14),
                      _buildAiInput(location),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _buildAiExamples(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 'AI에게 물어보기' 작은 배지 (큰 별은 주황, 작은 별은 민트)
  Widget _buildAiBadge() {
    return Container(
      height: 26,
      padding: const EdgeInsets.fromLTRB(8, 0, 10, 0),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(13),
        boxShadow: [
          BoxShadow(color: AppColors.textPrimary.withValues(alpha: 0.06), blurRadius: 2, offset: const Offset(0, 1)),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CustomPaint(size: Size.square(14), painter: _TwoToneSparkle()),
          const SizedBox(width: 5),
          Text(
            'AI에게 물어보기',
            style: AppText.small.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
        ],
      ),
    );
  }

  /// 흰 입력창: 테두리 대신 그림자로 카드 위에 띄운다.
  Widget _buildAiInput(SelectedLocation? location) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: [
          BoxShadow(color: AppColors.textPrimary.withValues(alpha: 0.05), blurRadius: 2, offset: const Offset(0, 1)),
          BoxShadow(color: AppColors.primaryDark.withValues(alpha: 0.10), blurRadius: 18, offset: const Offset(0, 6)),
        ],
      ),
      child: TextField(
        controller: _aiController,
        textInputAction: TextInputAction.send,
        onSubmitted: _askAi,
        style: AppText.body.copyWith(fontSize: 14),
        decoration: InputDecoration(
          // 동네를 아직 안 골랐으면 동네까지 같이 말하도록 예시에 넣는다
          hintText: location == null ? '예: 성수동 둘이 가기 좋은 와인바' : '예: 둘이 가기 좋은 조용한 와인바',
          hintStyle: AppText.body.copyWith(color: AppColors.textSecondary, fontSize: 14),
          filled: true,
          fillColor: AppColors.background,
          isDense: true,
          contentPadding: const EdgeInsets.fromLTRB(16, 17, 8, 17),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            borderSide: BorderSide.none,
          ),
          suffixIcon: Padding(
            padding: const EdgeInsets.all(8),
            child: IconButton.filled(
              tooltip: 'AI에게 물어보기',
              onPressed: () => _askAi(_aiController.text),
              style: IconButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                fixedSize: const Size.square(40),
                minimumSize: const Size.square(40),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.arrow_upward_rounded, size: 20),
            ),
          ),
        ),
      ),
    );
  }

  /// 예시 질문 한 줄 (옆으로 넘긴다). 오른쪽 끝을 흐리게 해서 더 있다는 걸 보여 준다.
  Widget _buildAiExamples() {
    return SizedBox(
      height: 40,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          colors: [Colors.white, Colors.white, Color(0x00FFFFFF)],
          stops: [0, 0.8, 1],
        ).createShader(rect),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          // 칩 그림자가 잘리지 않게 위아래를 조금 띄우고, 마지막 칩이 흐린 끝에 묻히지 않게 오른쪽을 비운다
          padding: const EdgeInsets.fromLTRB(0, 2, 40, 4),
          itemCount: _aiExamples.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            final (label, icon, color) = _aiExamples[index];
            final shape = BorderRadius.circular(17);
            return DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: shape,
                boxShadow: [
                  BoxShadow(color: AppColors.textPrimary.withValues(alpha: 0.06), blurRadius: 2, offset: const Offset(0, 1)),
                ],
              ),
              child: Material(
                color: AppColors.background,
                borderRadius: shape,
                child: InkWell(
                  onTap: () => _askExample(label),
                  borderRadius: shape,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 15, color: color),
                        const SizedBox(width: 5),
                        Text(
                          label,
                          style: AppText.caption.copyWith(fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSearchBox() {
    return TextField(
      controller: _searchController,
      textInputAction: TextInputAction.search,
      onSubmitted: _onSearchSubmitted,
      decoration: InputDecoration(
        hintText: '가게, 동네, 역 이름으로 검색',
        hintStyle: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        prefixIcon: const Icon(Icons.search_rounded, color: AppColors.textSecondary),
        suffixIcon: IconButton(
          icon: const Icon(Icons.arrow_forward_rounded),
          onPressed: () => _onSearchSubmitted(_searchController.text),
        ),
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  /// 둘러볼 동네.
  /// - 위치가 없으면 '어디 근처를 볼까요?' 아래 동네 칩을 펼쳐 둔다.
  /// - 고른 뒤엔 '○○ 주변 ⌄ · 가까운 순' 한 줄로 접고, 누르면 그 자리에서 다시 펼친다.
  Widget _buildAreaSection(SelectedLocation? location) {
    final open = location == null || _areaOpen;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (location == null)
          const SizedBox(
            height: 44,
            child: Row(
              children: [
                Icon(Icons.location_on_rounded, size: 20, color: AppColors.primary),
                SizedBox(width: 4),
                Text('어디 근처를 볼까요?', style: AppText.title3),
              ],
            ),
          )
        else
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    button: true,
                    hint: _areaOpen ? '동네 칩 접기' : '다른 동네 고르기',
                    child: InkWell(
                      onTap: () => setState(() => _areaOpen = !_areaOpen),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.location_on_rounded, size: 20, color: AppColors.primary),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '${location.displayName} 주변',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.title3,
                              ),
                            ),
                            Icon(
                              _areaOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                              color: AppColors.textPrimary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // 2026-12-08: 누르면 가까운 순 / 리뷰 많은 순을 고른다 (_pickSort)
              _buildSortButton(),
            ],
          ),
        if (open) ...[
          const SizedBox(height: 4),
          _buildAreaChips(location),
        ],
        if (location == null) ...[
          const SizedBox(height: 14),
          const Text('고르면 이 아래에 가까운 곳부터 보여 드려요', style: AppText.caption),
        ] else if (_areaOpen) ...[
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppColors.divider),
        ],
      ],
    );
  }

  /// 정렬 단추: '가까운 순 ⌄' / '리뷰 많은 순 ⌄' (알약 모양)
  Widget _buildSortButton() {
    return Semantics(
      button: true,
      hint: '정렬 바꾸기',
      child: InkWell(
        onTap: _pickSort,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _byReviews ? '리뷰 많은 순' : '가까운 순',
                style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }

  /// '내 취향 맞춤 | 모든 가게' (저장한 취향이 있을 때만, 공원 빼고)
  /// 다시 부르는 동안 흐리게, 누르지 못하게
  static Widget _dimWhileRefreshing(bool refreshing, Widget child) => IgnorePointer(
        ignoring: refreshing,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: refreshing ? 0.35 : 1,
          child: child,
        ),
      );

  /// 2026-12-09 누를 때 반응이 이상하다는 지적: 물결(InkWell)이 회색 바탕 아래에 그려져 누른 표시가 안 보이고
  /// 흰 칸이 갑자기 건너뛰었다 → 흰 칸이 미끄러져 옮겨 가는 iOS식 스위치 (물결 없이)
  Widget _buildTasteSwitch() {
    const duration = Duration(milliseconds: 220);
    Widget half(String label, bool personal) {
      final selected = _personal == personal;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _setPersonal(personal),
            child: SizedBox(
              height: 34,
              child: Center(
                child: AnimatedDefaultTextStyle(
                  duration: duration,
                  style: AppText.label.copyWith(
                    color: selected ? AppColors.textPrimary : AppColors.textSecondary,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  child: Text(label),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 6),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Stack(
        children: [
          // 고른 쪽의 흰 칸: 왼쪽 ↔ 오른쪽으로 미끄러진다
          Positioned.fill(
            child: AnimatedAlign(
              duration: duration,
              curve: Curves.easeOutCubic,
              alignment: _personal ? Alignment.centerLeft : Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 4, offset: Offset(0, 1))],
                  ),
                ),
              ),
            ),
          ),
          Row(children: [half('내 취향 맞춤', true), half('모든 가게', false)]),
        ],
      ),
    );
  }

  /// 목록 위 회색 한 줄: '한식(국물요리) · 일식 기준', 또는 모든 가게를 보여 주는 까닭
  Widget _buildBasisLine(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.tune_rounded, size: 14, color: AppColors.textTertiary),
          ),
          const SizedBox(width: 4),
          Expanded(child: Text(text, style: AppText.small.copyWith(color: AppColors.textSecondary))),
        ],
      ),
    );
  }

  /// 동네 칩: 내 주변 + (목록에 없는 지금 동네) + 대표 동네 + 다른 동네(동네 고르기 창)
  Widget _buildAreaChips(SelectedLocation? location) {
    final currentName = location?.displayName;
    // 서울 밖에 있으면 그 지역 주요 동네를, 아니면 서울 대표 동네를 보여 준다 (2026-12-09 전국으로 넓힘)
    final province = provinceNear(location?.y, location?.x);
    final featured = province == Province.seoul
        ? featuredAreaNames.map(seoulAreaNamed).whereType<TownArea>().toList()
        : nearestAreas(location!.y, location.x, featuredAreaNames.length);
    final showCurrent = currentName != null && !featured.any((a) => a.name == currentName);

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        AreaChip(
          label: _locating ? '찾는 중…' : '내 주변',
          leading: _locating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                )
              : const Icon(Icons.near_me_rounded, size: 16, color: AppColors.primary),
          onTap: _locating ? null : _useCurrentLocation,
        ),
        if (showCurrent)
          AreaChip(
            label: currentName,
            selected: true,
            onTap: () => setState(() => _areaOpen = false),
          ),
        for (final area in featured)
          AreaChip(
            label: area.name,
            selected: area.name == currentName,
            onTap: area.name == currentName
                ? () => setState(() => _areaOpen = false)
                : () => _applyArea(area.toLocation()),
          ),
        AreaChip(
          label: '다른 동네',
          leading: const Icon(Icons.search_rounded, size: 16, color: AppColors.textSecondary),
          onTap: _selectArea,
        ),
      ],
    );
  }

  /// 종류 칩 한 줄 (옆으로 넘긴다). 고른 칩은 연한 주황, 오른쪽 끝은 흐리게 해서 더 있다는 걸 보여 준다.
  Widget _buildCategoryChips() {
    return SizedBox(
      height: 44,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          colors: [Colors.white, Colors.white, Color(0x00FFFFFF)],
          stops: [0, 0.86, 1],
        ).createShader(rect),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          // 마지막 칩이 흐린 끝에 묻히지 않게 오른쪽을 비운다
          padding: const EdgeInsets.fromLTRB(20, 0, 48, 0),
          itemCount: _categories.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final (label, _, icon) = _categories[index];
            final selected = _selectedCategory == label;

            return Semantics(
              button: true,
              selected: selected,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: InkWell(
                  onTap: () => _onCategorySelected(label),
                  borderRadius: BorderRadius.circular(19),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.primarySoft : AppColors.background,
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(color: selected ? AppColors.primarySoftBorder : AppColors.divider),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          icon,
                          size: 17,
                          color: selected ? AppColors.primary : AppColors.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          label,
                          style: TextStyle(
                            fontFamily: AppText.fontFamily,
                            fontSize: 14,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                            color: selected ? AppColors.primaryText : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 1234 → '1,234'
  static String _comma(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  Widget _buildPlaceCard(KakaoPlace place) {
    final distance = _distanceLabel(place);
    // '리뷰 많은 순'일 때만 Google 리뷰 수를 붙인다
    final reviews = _byReviews ? _reviews[PlaceInfoService.keyOf(place)] : null;

    // 카드 상자 없이 한 줄 (토스 목록처럼)
    return InkWell(
      onTap: () => _showPlace(place),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_iconFor(place), color: AppColors.textSecondary, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    place.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.headline,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      _categoryLabel(place),
                      if (distance.isNotEmpty) distance,
                      if (reviews != null && reviews > 0) '리뷰 ${_comma(reviews)}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.textTertiary),
          ],
        ),
      ),
    );
  }

  Widget _buildError() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          const Icon(Icons.wifi_off_rounded, color: AppColors.primary, size: 30),
          const SizedBox(height: 8),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: _loadPlaces, child: const Text('다시 시도')),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Column(
        children: [
          Icon(Icons.search_off_rounded, size: 30, color: AppColors.textTertiary),
          SizedBox(height: 8),
          Text('장소를 찾지 못했어요.', style: TextStyle(fontWeight: FontWeight.w600)),
          SizedBox(height: 4),
          Text(
            '다른 카테고리를 골라 보세요.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// AI 카드 배지의 별: Icons.auto_awesome과 같은 모양인데, 큰 별은 주황(앱 색)·작은 별 둘은 민트(AI 색).
/// 아이콘 글꼴은 한 가지 색만 칠할 수 있어서 직접 그린다.
class _TwoToneSparkle extends CustomPainter {
  const _TwoToneSparkle();

  // 24×24 칸 기준 꼭짓점
  static const _big = [
    Offset(11.5, 9.5), Offset(9, 4), Offset(6.5, 9.5), Offset(1, 12),
    Offset(6.5, 14.5), Offset(9, 20), Offset(11.5, 14.5), Offset(17, 12),
  ];
  static const _top = [
    Offset(19, 9), Offset(20.25, 6.25), Offset(23, 5), Offset(20.25, 3.75),
    Offset(19, 1), Offset(17.75, 3.75), Offset(15, 5), Offset(17.75, 6.25),
  ];
  static const _bottom = [
    Offset(19, 15), Offset(17.75, 17.75), Offset(15, 19), Offset(17.75, 20.25),
    Offset(19, 23), Offset(20.25, 20.25), Offset(23, 19), Offset(20.25, 17.75),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final mint = Paint()..color = AppColors.ai;
    canvas.drawPath(Path()..addPolygon(_big, true), Paint()..color = AppColors.primary);
    canvas.drawPath(Path()..addPolygon(_top, true), mint);
    canvas.drawPath(Path()..addPolygon(_bottom, true), mint);
  }

  @override
  bool shouldRepaint(_TwoToneSparkle oldDelegate) => false;
}

/// 탐색 탭 장소 정보 화면 아래에 고정하는 버튼 하나 (2026-12-03).
/// 전에는 [여기서 코스 만들기] [친구들과 여기서 만나기] 두 개였다. 누구와 정할지는 누른 뒤 아래 창에서 고른다.
class _PlaceStartButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _PlaceStartButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text(startCourseHereLabel),
          ),
        ),
      ),
    );
  }
}
