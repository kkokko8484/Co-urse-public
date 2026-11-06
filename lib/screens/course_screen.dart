import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/kakao_local_service.dart';
import '../services/location_service.dart';
import 'date_time_screen.dart';
import 'location_search_screen.dart';
import 'login_required.dart';

/// 탐색 탭: 네이버·구글 지도처럼 동네 장소를 검색하고 둘러본 뒤,
/// 마음에 드는 장소에서 바로 코스 만들기로 이어진다.
/// 기준 위치는 홈 상단 위치와 같다. (현재 위치 → 없으면 인기 동네)
class CourseScreen extends StatefulWidget {
  const CourseScreen({super.key});

  @override
  State<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends State<CourseScreen> {
  final KakaoLocalService _kakao = KakaoLocalService();
  final TextEditingController _searchController = TextEditingController();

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

  static const List<_ThemeItem> _themes = [
    _ThemeItem(
      label: '데이트 코스',
      subtitle: '식사부터 카페, 산책까지',
      icon: Icons.favorite_rounded,
      color: AppColors.dangerSoft,
      steps: [
        _ThemeStep(label: '식사하기', query: '맛집'),
        _ThemeStep(label: '분위기 좋은 카페', query: '카페'),
        _ThemeStep(label: '함께 산책하기', query: '공원'),
      ],
    ),
    _ThemeItem(
      label: '친구와 놀기',
      subtitle: '맛집과 주변 놀거리',
      icon: Icons.groups_rounded,
      color: Color(0xFFFFE9D7),
      steps: [
        _ThemeStep(label: '같이 식사하기', query: '맛집'),
        _ThemeStep(label: '가볼 만한 곳', query: '관광지'),
        _ThemeStep(label: '카페에서 쉬기', query: '카페'),
      ],
    ),
    _ThemeItem(
      label: '가족 나들이',
      subtitle: '식사와 볼거리 중심',
      icon: Icons.family_restroom_rounded,
      color: Color(0xFFE1EAF8),
      steps: [
        _ThemeStep(label: '가족 식사', query: '맛집'),
        _ThemeStep(label: '주변 명소', query: '관광지'),
        _ThemeStep(label: '공원·자연', query: '공원'),
      ],
    ),
    _ThemeItem(
      label: '힐링 코스',
      subtitle: '자연 속에서 여유롭게',
      icon: Icons.spa_rounded,
      color: Color(0xFFDDF0E6),
      steps: [
        _ThemeStep(label: '자연·공원', query: '공원'),
        _ThemeStep(label: '조용한 카페', query: '카페'),
      ],
    ),
  ];

  String _selectedCategory = '전체';
  String _searchText = '';

  List<KakaoPlace> _places = [];
  bool _loading = false;
  String? _error;

  /// 검색 결과가 있었지만 전부 코스에 넣기 어려운 곳(마트 등)이라 걸러졌는지
  bool _hiddenOnly = false;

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
      final area = addresses.firstOrNull;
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
    _loadPlaces();
  }

  @override
  void dispose() {
    CourseApiServiceLocation.changes.removeListener(_onLocationChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onLocationChanged() {
    if (!mounted) return;
    setState(() {
      _searchText = '';
      _searchController.clear();
    });
    _loadPlaces();
  }

  Future<void> _loadPlaces() async {
    final location = _location;
    final keyword = _searchText.trim();

    // 위치도 없고 검색어도 없으면 불러올 게 없다. (화면에 동네 고르기 안내를 띄운다)
    if (location == null && keyword.isEmpty) {
      setState(() {
        _places = [];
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
      List<KakaoPlace> results;

      // "성수동", "강남역"처럼 동네·역 이름이면 그 동네로 옮겨서 주변 장소를 보여 준다.
      // (기준 위치가 바뀌면 _onLocationChanged가 검색어를 비우고 다시 불러온다)
      if (keyword.isNotEmpty) {
        final area = await _findArea(keyword);
        if (area != null) {
          if (!mounted) return;
          CourseApiServiceLocation.setLocation(area);
          if (isMemberLoggedIn) LocationService().saveLocation(area);
          return;
        }
      }

      // 기준 동네가 없으면 가게 이름을 전국에서 찾는다. (예전에는 아무것도 안 보여서 검색이 안 되는 것처럼 보였다)
      // 둘러보기(검색어 없음)는 위에서 이미 동네 고르기 안내를 띄웠다.
      Future<List<KakaoPlace>> search(String query, int size) => location == null
          ? _kakao.searchKeyword(query, size: size)
          : _kakao.searchKeyword(
              query,
              size: size,
              x: location.x,
              y: location.y,
              radius: 5000,
            );

      if (keyword.isNotEmpty) {
        results = await search(keyword, 15);
      } else if (_selectedCategory == '전체') {
        final groups = await Future.wait([
          for (final query in const ['맛집', '카페', '디저트', '놀거리'])
            search(query, 5),
        ]);
        final unique = <String, KakaoPlace>{};
        for (final group in groups) {
          for (final place in group) {
            unique.putIfAbsent(place.id, () => place);
          }
        }
        results = unique.values.toList();
      } else {
        final query =
            _categories.firstWhere((c) => c.$1 == _selectedCategory).$2;
        results = await search(query, 15);
      }

      // 마트·병원처럼 코스에 넣기 어려운 곳은 빼고 보여 준다.
      final searched = results.length;
      results = results.where(_isExplorable).toList();
      _hiddenOnly = keyword.isNotEmpty && searched > 0 && results.isEmpty;

      // 검색어로 찾을 때는 관련도 순서 그대로, 둘러볼 때는 가까운 순서로
      if (keyword.isEmpty) {
        results.sort((a, b) {
          if (a.distance == 0 && b.distance != 0) return 1;
          if (b.distance == 0 && a.distance != 0) return -1;
          return a.distance.compareTo(b.distance);
        });
      }

      if (!mounted) return;
      setState(() {
        _places = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _places = [];
        _loading = false;
        _error = '장소를 불러오지 못했어요.\n네트워크와 카카오 API 키를 확인해 주세요.';
      });
    }
  }

  /// 둘러볼 동네 바꾸기 (홈 상단 위치도 같이 바뀐다)
  Future<void> _selectArea() async {
    final result = await Navigator.of(context).push<SelectedLocation>(
      MaterialPageRoute(
        builder: (_) => const LocationSearchScreen(),
      ),
    );
    if (result == null || !mounted) return;

    CourseApiServiceLocation.setLocation(result);
    // 로그인 안 된 상태의 위치는 다음 실행 때까지 남기지 않는다.
    if (isMemberLoggedIn) LocationService().saveLocation(result);
  }

  void _onCategorySelected(String category) {
    setState(() {
      _selectedCategory = category;
      _searchText = '';
      _searchController.clear();
    });
    _loadPlaces();
  }

  void _onSearchSubmitted(String value) {
    FocusScope.of(context).unfocus();
    setState(() => _searchText = value.trim());
    _loadPlaces();
  }

  Future<void> _onThemeSelected(_ThemeItem item) async {
    final location = _location;
    if (location == null) {
      await _selectArea();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _ThemeCourseScreen(
          theme: item,
          location: location,
          kakao: _kakao,
          distanceLabel: _distanceLabel,
        ),
      ),
    );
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

  SelectedLocation _toLocation(KakaoPlace place) => SelectedLocation(
        displayName: place.name,
        address: place.roadAddressName.isNotEmpty
            ? place.roadAddressName
            : place.addressName,
        x: place.x,
        y: place.y,
      );

  /// 이 장소를 만날 장소로 넣고 '상황에 맞는 코스 추천받기'를 시작한다.
  void _startCourseHere(KakaoPlace place) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DateTimeScreen(
          data: CourseFlowData(mode: FlowMode.solo)
            ..meetingLocation = _toLocation(place)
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
            ),
          stepTotal: 6,
        ),
      ),
    );
  }

  /// 이 장소를 만날 장소로 넣고 모임 만들기를 시작한다. (회원 전용)
  Future<void> _startGroupHere(KakaoPlace place) async {
    final loggedIn = await ensureMemberLogin(context, feature: '모임 만들기는');
    if (!loggedIn || !mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DateTimeScreen(
          data: CourseFlowData(mode: FlowMode.friends)
            ..meetingLocation = _toLocation(place),
          stepTotal: 3,
        ),
      ),
    );
  }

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

  void _showPlace(KakaoPlace place) {
    final distance = _distanceLabel(place);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) {
        void run(void Function() action) {
          Navigator.of(sheetContext).pop();
          action();
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  place.name,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  [_categoryLabel(place), if (distance.isNotEmpty) distance]
                      .join(' · '),
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 12),
                _InfoRow(
                  icon: Icons.location_on_outlined,
                  text: place.roadAddressName.isNotEmpty
                      ? place.roadAddressName
                      : place.addressName,
                ),
                if (place.phone.isNotEmpty)
                  _InfoRow(icon: Icons.call_outlined, text: place.phone),
                if (place.placeUrl.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _openKakaoMap(place),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text('카카오맵에서 사진·리뷰 보기'),
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    ),
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed: () => run(() => _startCourseHere(place)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      elevation: 0,
                    ),
                    child: const Text('여기서 코스 만들기'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: OutlinedButton(
                    onPressed: () => run(() => _startGroupHere(place)),
                    child: const Text('친구들과 여기서 만나기'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final location = _location;
    final searching = _searchText.isNotEmpty;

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
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    _buildSearchBox(),
                    const SizedBox(height: 10),
                    _buildAreaRow(location),
                    const SizedBox(height: 10),
                    _buildCategoryChips(),
                    const SizedBox(height: 20),
                    // 동네를 안 골랐어도 검색했으면 결과를 보여 준다.
                    if (location == null && !searching)
                      _buildNoLocation()
                    else ...[
                    Text(
                      searching
                          ? '"$_searchText" 검색 결과'
                          : _selectedCategory == '전체'
                              ? '지금 이 근처 인기 장소'
                              : '근처 $_selectedCategory',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_loading)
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
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: _buildPlaceCard(place),
                        ),
                    ],
                    const SizedBox(height: 18),
                    const Text(
                      '테마로 둘러보기',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    const Text(
                      '어디로 갈지 감이 안 온다면 테마로 골라 보세요.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 112,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _themes.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (context, index) =>
                            _buildThemeCard(_themes[index]),
                      ),
                    ),
                  ]),
                ),
              ),
            ],
          ),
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

  /// "성수동2가 주변 ⌄" — 눌러서 둘러볼 동네를 바꾼다.
  Widget _buildAreaRow(SelectedLocation? location) {
    return GestureDetector(
      onTap: _selectArea,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            const Icon(Icons.location_on, size: 17, color: AppColors.textPrimary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                location == null ? '어디에서 만날까요?' : '${location.displayName} 주변',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            const Icon(Icons.keyboard_arrow_down, color: AppColors.textPrimary),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryChips() {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (label, _, icon) = _categories[index];
          final selected = _selectedCategory == label && _searchText.isEmpty;

          return InkWell(
            onTap: () => _onCategorySelected(label),
            borderRadius: BorderRadius.circular(20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: selected ? AppColors.primary : AppColors.background,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: selected ? AppColors.primary : AppColors.divider),
              ),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 17,
                    color: selected ? Colors.white : AppColors.textSecondary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? Colors.white : AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPlaceCard(KakaoPlace place) {
    final distance = _distanceLabel(place);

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

  Widget _buildThemeCard(_ThemeItem item) {
    return InkWell(
      onTap: () => _onThemeSelected(item),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 148,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: item.color,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(item.icon, size: 24, color: AppColors.textSecondary),
            const SizedBox(height: 7),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
            ),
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

  /// 위치가 없을 때: 동네를 먼저 고르게 한다.
  Widget _buildNoLocation() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          const Icon(Icons.location_on_outlined, size: 30, color: AppColors.textTertiary),
          const SizedBox(height: 8),
          const Text('어디에서 만날까요?', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          const Text(
            '동네를 고르면 주변 장소를 보여 드려요.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _selectArea,
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
            child: const Text('동네 고르기'),
          ),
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
      child: Column(
        children: [
          const Icon(Icons.search_off_rounded, size: 30, color: AppColors.textTertiary),
          const SizedBox(height: 8),
          const Text('장소를 찾지 못했어요.', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            _hiddenOnly
                ? '마트·병원처럼 코스에 넣기 어려운 곳은 보여 주지 않아요.'
                : '다른 카테고리를 고르거나 검색어를 바꿔 보세요.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _InfoRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14))),
        ],
      ),
    );
  }
}

class _ThemeItem {
  final String label;
  final String subtitle;
  final IconData icon;
  final Color color;
  final List<_ThemeStep> steps;

  const _ThemeItem({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.steps,
  });
}

class _ThemeStep {
  final String label;
  final String query;

  const _ThemeStep({
    required this.label,
    required this.query,
  });
}

class _ThemeCourseScreen extends StatefulWidget {
  final _ThemeItem theme;
  final SelectedLocation location;
  final KakaoLocalService kakao;
  final String Function(KakaoPlace) distanceLabel;

  const _ThemeCourseScreen({
    required this.theme,
    required this.location,
    required this.kakao,
    required this.distanceLabel,
  });

  @override
  State<_ThemeCourseScreen> createState() => _ThemeCourseScreenState();
}

class _ThemeCourseScreenState extends State<_ThemeCourseScreen> {
  late Future<List<List<KakaoPlace>>> _resultsFuture;

  @override
  void initState() {
    super.initState();
    _resultsFuture = _loadThemePlaces();
  }

  Future<List<List<KakaoPlace>>> _loadThemePlaces() async {
    final location = widget.location;

    final futures = widget.theme.steps.map((step) {
      return widget.kakao.searchKeyword(
        step.query,
        size: 5,
        x: location.x,
        y: location.y,
        radius: 5000,
      );
    }).toList();

    return Future.wait(futures);
  }

  String _addressLabel(KakaoPlace place) {
    final address = place.roadAddressName.isNotEmpty
        ? place.roadAddressName
        : place.addressName;

    final parts = address.split(' ');

    return parts.length >= 3
        ? '${parts[0]} ${parts[1]} ${parts[2]}'
        : address;
  }

  String _categoryLabel(KakaoPlace place) {
    if (place.categoryName.isEmpty) return '주변 장소';

    return place.categoryName.split('>').last.trim();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          theme.label,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: FutureBuilder<List<List<KakaoPlace>>>(
        future: _resultsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(
                color: AppColors.primary,
              ),
            );
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.wifi_off_rounded, size: 36),
                    const SizedBox(height: 12),
                    const Text('추천 장소를 불러오지 못했어요.'),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: () {
                        setState(() {
                          _resultsFuture = _loadThemePlaces();
                        });
                      },
                      child: const Text('다시 시도'),
                    ),
                  ],
                ),
              ),
            );
          }

          final groups = snapshot.data ?? [];

          return RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () async {
              final future = _loadThemePlaces();
              setState(() {
                _resultsFuture = future;
              });
              await future;
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: theme.color,
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.75),
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                        ),
                        child: Icon(
                          theme.icon,
                          size: 29,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              theme.label,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              theme.subtitle,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${widget.location.displayName} 주변 장소',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                const Text(
                  '이렇게 둘러보세요',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '각 단계에서 마음에 드는 장소를 골라보세요.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                ...List.generate(theme.steps.length, (index) {
                  final step = theme.steps[index];

                  final places = index < groups.length
                      ? groups[index]
                      : <KakaoPlace>[];

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                borderRadius: BorderRadius.circular(AppRadius.sm),
                              ),
                              child: Text(
                                '${index + 1}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                step.label,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (places.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: const Text(
                              '주변에서 추천할 장소를 찾지 못했어요.',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          )
                        else
                          ...places.take(3).map((place) {
                            final distance =
                            widget.distanceLabel(place);

                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.surface,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 42,
                                    height: 42,
                                    decoration: BoxDecoration(
                                      color: theme.color,
                                      borderRadius: BorderRadius.circular(AppRadius.md),
                                    ),
                                    child: Icon(
                                      step.query == '맛집'
                                          ? Icons.restaurant_rounded
                                          : step.query == '카페'
                                          ? Icons.local_cafe_rounded
                                          : step.query == '공원'
                                          ? Icons.park_rounded
                                          : Icons.place_rounded,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          place.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${_categoryLabel(place)} · '
                                              '${_addressLabel(place)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        if (distance.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            '약속 장소에서 $distance',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppColors.primary,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    color: AppColors.textSecondary,
                                  ),
                                ],
                              ),
                            );
                          }),
                      ],
                    ),
                  );
                }),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF2F5FA),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lightbulb_outline_rounded,
                        color: AppColors.primary,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '이 화면은 약속 목적에 맞춰 장소 종류를 단계별로 추천해요. '
                              '각 장소를 실제 이동 경로로 연결하는 기능은 별도로 추가할 수 있어요.',
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}