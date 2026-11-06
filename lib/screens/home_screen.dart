import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../widgets/primary_button.dart';
import 'course_screen.dart';
import 'date_time_screen.dart';
import 'group_entry_sheet.dart';
import 'location_search_screen.dart';
import 'login_required.dart';
import 'mypage_screen.dart';
import 'notification_screen.dart';
import 'schedule_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  static const int scheduleTab = 2;

  /// 다른 화면에서 하단 탭을 바꿀 때 사용 (예: 일정 저장 후 일정 탭으로 이동)
  static final ValueNotifier<int?> tabRequest = ValueNotifier<int?>(null);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _navIndex = 0;

  static const String _locationPlaceholder = '어디에서 만날까요?';
  String _selectedLocation = _locationPlaceholder;

  static const List<_TodayPick> _todayPicks = [
    _TodayPick(
      title: '북촌 한옥마을에서 즐기는\n감성 데이트 코스',
      tag: '데이트 코스',
      location: '서울 종로구',
      imageUrl:
          'https://commons.wikimedia.org/wiki/Special:FilePath/Bukchon%20Hanok%20Village%2001.jpg?width=900',
    ),
    _TodayPick(
      title: '분위기 좋은 카페에서\n여유로운 하루',
      tag: '맛집 코스',
      location: '서울 마포구',
      imageUrl:
          'https://images.unsplash.com/photo-1501339847302-ac426a4a7cbb?auto=format&fit=crop&w=900&q=85',
    ),
    _TodayPick(
      title: '도심 속 풍경을 즐기는\n힐링 코스',
      tag: '힐링 코스',
      location: '서울 영등포구',
      imageUrl:
          'https://images.unsplash.com/photo-1477959858617-67f85cf4f1df?auto=format&fit=crop&w=900&q=85',
    ),
  ];

  final LocationService _locationService = LocationService();

  /// 로그인 상태가 바뀌면 기준 위치를 다시 정한다.
  StreamSubscription<User?>? _authSubscription;

  /// 회원으로 로그인되어 있었는지 (null = 아직 첫 확인 전)
  bool? _wasMember;

  /// 위치를 정하는 중에 로그인 상태가 바뀌면 늦게 온 GPS 결과를 버리기 위한 번호
  int _locationRun = 0;

  @override
  void initState() {
    super.initState();
    HomeScreen.tabRequest.addListener(_handleTabRequest);
    CourseApiServiceLocation.changes.addListener(_onBaseLocationChanged);
    NotificationService.instance.start();
    _authSubscription =
        FirebaseAuth.instance.authStateChanges().listen((_) => _onAuthChanged());
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    HomeScreen.tabRequest.removeListener(_handleTabRequest);
    CourseApiServiceLocation.changes.removeListener(_onBaseLocationChanged);
    super.dispose();
  }

  /// 로그인 안 된 상태(게스트 포함)면 위치를 앱을 처음 켰을 때 상태로 돌린다.
  /// - 저장된 위치와 직접 고른 위치를 지우고, GPS 현재 위치(권한이 있을 때)만 쓴다.
  /// - 로그인 안 된 상태에서 고른 위치는 저장하지 않는다.
  void _onAuthChanged() {
    final member = isMemberLoggedIn;
    if (_wasMember == member) return;
    final firstCheck = _wasMember == null;
    _wasMember = member;

    if (!member) {
      _userPickedLocation = false;
      CourseApiServiceLocation.clear();
      if (mounted) setState(() => _selectedLocation = _locationPlaceholder);
      // 앱 시작 때 이미 로그아웃 상태였으면 지울 것이 없다.
      if (!firstCheck) _locationService.clearSavedLocation();
    }
    _initLocation();
  }

  /// 기준 위치는 탐색 탭에서도 바뀔 수 있으므로 상단 표시를 따라간다.
  void _onBaseLocationChanged() {
    final location = CourseApiServiceLocation.selectedLocation;
    if (location == null || !mounted) return;
    setState(() => _selectedLocation = location.displayName);
  }

  void _handleTabRequest() {
    final index = HomeScreen.tabRequest.value;
    if (index == null) return;

    HomeScreen.tabRequest.value = null;
    _onNavigationTap(index);
  }

  /// 사용자가 이번 실행에서 직접 위치를 골랐는지 (GPS 결과가 덮어쓰지 않도록)
  bool _userPickedLocation = false;

  /// 기준 위치: 앱을 실행할 때마다 GPS 현재 위치를 쓴다.
  /// - GPS 권한이 없으면 매번 "어디에서 만날까요?" (직접 고르게)
  /// - 권한은 있는데 신호를 못 받으면 회원은 마지막으로 정한 위치를 쓴다.
  Future<void> _initLocation() async {
    final run = ++_locationRun;
    try {
      // GPS를 허용하지 않았으면 로그인 여부와 상관없이 매번 처음 상태("어디에서 만날까요?")로 둔다.
      final granted =
          await _locationService.requestPermissionOnFirstLaunch();
      if (run != _locationRun) return;
      if (!granted) {
        if (!_userPickedLocation) {
          CourseApiServiceLocation.clear();
          if (mounted) setState(() => _selectedLocation = _locationPlaceholder);
        }
        return;
      }

      // GPS를 기다리는 동안 빈칸 대신 마지막으로 직접 고른 위치를 먼저 보여준다. (회원만)
      // GPS를 끝내 못 받으면(실내 등) 이 위치를 그대로 쓰고, 고른 적이 없으면 "어디에서 만날까요?"
      if (isMemberLoggedIn) {
        final saved = await _locationService.loadSavedLocation();
        if (run != _locationRun) return;
        if (saved != null && !_userPickedLocation) {
          _applyLocation(saved, persist: false);
        }
      }

      final current = await _locationService.getCurrentLocation();
      if (run != _locationRun) return;
      // GPS로 받은 위치는 저장하지 않는다. (저장은 사용자가 직접 고른 위치만)
      if (!_userPickedLocation) {
        _applyLocation(current, persist: false);
      }
    } catch (e) {
      // 위치를 못 정해도 홈은 그대로 쓸 수 있어야 하므로 기록만 남긴다.
      debugPrint('기준 위치 설정 실패: $e');
    }
  }

  void _applyLocation(SelectedLocation location, {bool persist = true}) {
    if (!mounted) return;

    // 상단 표시는 _onBaseLocationChanged 가 갱신한다.
    CourseApiServiceLocation.setLocation(location);

    // 로그인 안 된 상태의 위치는 다음 실행 때까지 남기지 않는다.
    if (persist && isMemberLoggedIn) {
      _locationService.saveLocation(location);
    }
  }

  /// 장소 검색 화면을 열고, 장소를 선택하면 기준 위치로 설정
  Future<void> _selectLocation() async {
    final result = await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const LocationSearchScreen(),
      ),
    );

    if (result is SelectedLocation) {
      _userPickedLocation = true;
      _applyLocation(result);
    }
  }

  /// 상황에 맞는 코스 추천받기
  /// 날짜·시간 → 장소 → 누구와 → 상황 → 취향 → 피할 요소
  void _startCourse() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DateTimeScreen(
          data: CourseFlowData(mode: FlowMode.solo),
          stepTotal: 6,
        ),
      ),
    );
  }

  /// 친구들과 함께 코스 만들기: 모임 만들기 / 초대 코드로 참여 / 참여 중인 모임
  void _startFriendsCourse() {
    showGroupEntrySheet(context);
  }

  /// 홈 화면 콘텐츠
  Widget _buildHomeBody() {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),

// 위치 선택 + 알림
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: _selectLocation,
                    behavior: HitTestBehavior.opaque,
                    // 화살표를 오른쪽 끝이 아니라 주소 바로 옆에 둔다.
                    child: Row(
                      children: [
                        // 오른쪽 종 동그라미(48)와 어울리게 조금 크게
                        const Icon(
                          Icons.location_on,
                          size: 24,
                          color: AppColors.textPrimary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _selectedLocation,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.title3,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.keyboard_arrow_down,
                          size: 26,
                          color: AppColors.textPrimary,
                        ),
                      ],
                    ),
                  ),
                ),
                const NotificationBell(),
              ],
            ),

            const SizedBox(height: 20),

            const Text('어떤 코스를 만들까요?', style: AppText.title1),

            const SizedBox(height: 6),

            const Text(
              '상황과 취향에 맞는 코스를 추천해 드려요',
              style: AppText.label,
            ),

            const SizedBox(height: 24),

// 메인 메뉴 2개: 나란히 큰 타일 (AI 추천은 민트, 친구들과는 주황)
            Row(
              children: [
                Expanded(
                  child: _EntryCard(
                    title: '상황에 맞는\n코스 추천받기',
                    subtitle: 'AI가 짜 주는 코스',
                    icon: Icons.map_rounded,
                    color: const Color(0xFF8EDDCB),
                    subtitleColor: const Color(0xFF1F5E52),
                    onTap: _startCourse,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _EntryCard(
                    title: '친구들과 함께\n코스 만들기',
                    subtitle: '투표로 함께 정해요',
                    icon: Icons.groups_rounded,
                    color: const Color(0xFFFFB685),
                    subtitleColor: const Color(0xFF7A4321),
                    onTap: _startFriendsCourse,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 32),

// 오늘의 추천 제목
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('오늘의 추천', style: AppText.title3),
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _navIndex = 1;
                    });
                  },
                  child: const Text('더보기', style: AppText.caption),
                ),
              ],
            ),

            const SizedBox(height: 14),

// 가로형 사진 추천 카드
            SizedBox(
              height: 290,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _todayPicks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final pick = _todayPicks[index];

                  return SizedBox(
                    width: 230,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.xl),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
// 추천 장소 사진
                          Image.network(
                            pick.imageUrl,
                            fit: BoxFit.cover,
                            loadingBuilder: (context, child, loadingProgress) {
                              if (loadingProgress == null) {
                                return child;
                              }

                              return Container(
                                color: AppColors.divider,
                                alignment: Alignment.center,
                                child: const CircularProgressIndicator(
                                  color: AppColors.primary,
                                ),
                              );
                            },
                            errorBuilder: (context, error, stackTrace) {
                              return Container(
                                color: AppColors.divider,
                                alignment: Alignment.center,
                                child: const Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.image_not_supported_outlined,
                                      size: 36,
                                      color: AppColors.textTertiary,
                                    ),
                                    SizedBox(height: 8),
                                    Text(
                                      '이미지를 불러올 수 없어요',
                                      style: TextStyle(
                                        color: AppColors.textTertiary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),

// 사진 위쪽은 밝고 아래쪽은 어둡게 처리
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x11000000),
                                  Color(0x00000000),
                                  Color(0xDD000000),
                                ],
                                stops: [0.0, 0.35, 1.0],
                              ),
                            ),
                          ),

// 왼쪽 위 테마 태그
                          Positioned(
                            top: 16,
                            left: 16,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.95),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                pick.tag,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ),

// 아래쪽 제목과 위치
                          Positioned(
                            left: 18,
                            right: 18,
                            bottom: 20,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  pick.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  // 카드 폭(230)에 한 줄씩 맞게 (20이면 '즐기/는'처럼 끊긴다)
                                  style: const TextStyle(
                                    fontSize: 16,
                                    height: 1.4,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.location_on,
                                      size: 15,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      pick.location,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white,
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
                },
              ),
            ),

            const SizedBox(height: 14),

// 페이지 표시 점
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                _todayPicks.length,
                (index) {
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: index == 0 ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: index == 0
                          ? AppColors.primary
                          : AppColors.primary.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  /// 하단 네비게이션으로 메인 화면 전환
  void _onNavigationTap(int index) {
    if (_navIndex == index) return;

    setState(() {
      _navIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,

// IndexedStack을 사용해 탭을 바꿔도 기존 화면 상태 유지
      body: IndexedStack(
        index: _navIndex,
        children: [
          DecoratedBox(
            // 홈 배경: 연한 회색 (오른쪽 위 흰 종 동그라미가 또렷하게 보이게)
            decoration: const BoxDecoration(color: Color(0xFFF3F4F6)),
            child: _buildHomeBody(),
          ),
          const CourseScreen(),
          const ScheduleScreen(),
          const MyPageScreen(),
        ],
      ),

// 공통 하단 메뉴
      // 토스처럼: 위에 얇은 선, 고른 탭은 진한 글자 + 채운 아이콘
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.divider)),
        ),
        child: BottomNavigationBar(
          currentIndex: _navIndex,
          backgroundColor: AppColors.background,
          elevation: 0,
          selectedItemColor: AppColors.textPrimary,
          unselectedItemColor: AppColors.textTertiary,
          selectedFontSize: 11,
          unselectedFontSize: 11,
          selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600),
          showUnselectedLabels: true,
          type: BottomNavigationBarType.fixed,
          onTap: _onNavigationTap,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.home_outlined),
              activeIcon: Icon(Icons.home_rounded),
              label: '홈',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.explore_outlined),
              activeIcon: Icon(Icons.explore),
              label: '탐색',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.calendar_today_outlined),
              activeIcon: Icon(Icons.calendar_today_rounded),
              label: '일정',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.person_outline_rounded),
              activeIcon: Icon(Icons.person_rounded),
              label: '마이',
            ),
          ],
        ),
      ),
    );
  }
}

/// 오늘의 추천 카드 데이터
class _TodayPick {
  final String title;
  final String tag;
  final String location;
  final String imageUrl;

  const _TodayPick({
    required this.title,
    required this.tag,
    required this.location,
    required this.imageUrl,
  });
}

/// 홈 화면의 코스 시작 타일
class _EntryCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color; // 타일 색
  final Color subtitleColor; // 설명 글자: 타일 색의 진한 톤
  final VoidCallback onTap;

  const _EntryCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.subtitleColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return PressScale(
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          child: SizedBox(
            height: 184,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        // 아이콘은 검은 동그라미 + 흰 아이콘 (색 타일 위에서 또렷하게)
                        decoration: const BoxDecoration(
                          color: AppColors.textPrimary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, size: 22, color: Colors.white),
                      ),
                      const Spacer(),
                      const Icon(Icons.arrow_outward_rounded, size: 20, color: AppColors.textPrimary),
                    ],
                  ),
                  const Spacer(),
                  Text(title, style: AppText.title3.copyWith(height: 1.3)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: AppText.caption.copyWith(
                    color: subtitleColor,
                  )),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
