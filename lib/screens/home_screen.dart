import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../models/visit.dart';
import '../services/auth_stream.dart';
import '../services/course_api_service.dart';
import '../services/firestore_service.dart';
import '../services/invite_link_service.dart';
import '../services/location_service.dart';
import '../services/member_profile.dart';
import '../services/notification_service.dart';
import '../services/push_service.dart';
import '../services/screen_restore.dart';
import '../services/visit_service.dart';
import '../utils/kst.dart';
import '../widgets/home_back_guard.dart';
import '../widgets/location_blocked_help.dart';
import '../widgets/verified_places_section.dart';
import '../widgets/primary_button.dart';
import '../widgets/visit_widgets.dart';
import 'course_reuse_screen.dart';
import 'course_screen.dart';
import 'date_time_screen.dart';
import 'group_entry_sheet.dart';
import 'location_search_screen.dart';
import 'login_required.dart';
import 'mypage_screen.dart';
import 'notification_screen.dart';
import 'schedule_screen.dart';
import 'sign_up_flow.dart';
import 'visited_places_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.initialTab = 0});

  /// 처음 보여 줄 아래 탭 (웹에서 보던 화면을 되살릴 때, services/screen_restore.dart)
  final int initialTab;

  static const int scheduleTab = 2;

  /// 다른 화면에서 하단 탭을 바꿀 때 사용 (예: 일정 저장 후 일정 탭으로 이동)
  static final ValueNotifier<int?> tabRequest = ValueNotifier<int?>(null);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _navIndex = 0;

  static const String _locationPlaceholder = '어디에서 만날까요?';
  String _selectedLocation = _locationPlaceholder;

  /// 웹: 위치를 아직 허락받지 않았으면 위쪽에 '현재 위치 쓰기' 카드를 둔다 (2026-12-10).
  /// 켜자마자 브라우저 팝업을 띄우지 않고, 사용자가 이 카드를 눌렀을 때 묻는다.
  bool _askLocation = false;

  /// '현재 위치 쓰기'를 누르고 위치를 기다리는 중
  bool _askingLocation = false;

  final LocationService _locationService = LocationService();
  final FirestoreService _firestoreService = FirestoreService();

  /// 로그인 상태가 바뀌면 기준 위치를 다시 정한다.
  StreamSubscription<User?>? _authSubscription;

  /// 회원으로 로그인되어 있었는지 (null = 아직 첫 확인 전)
  bool? _wasMember;

  /// 앱을 켰을 때 가입을 마쳤는지(실명·취향) 한 번 확인했는지
  bool _signUpChecked = false;

  /// 위치를 정하는 중에 로그인 상태가 바뀌면 늦게 온 GPS 결과를 버리기 위한 번호
  int _locationRun = 0;

  /// 인사말에 쓰는 내 닉네임 (회원만. 없으면 null)
  String? _nickname;
  String? _nicknameUid;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _nicknameSubscription;

  /// 다가오는 일정 (가까운 순). 홈에는 맨 앞 하나를 보여 준다.
  List<SavedScheduleRecord> _upcoming = const [];
  bool _schedulesLoaded = false;
  StreamSubscription<List<SavedScheduleRecord>>? _scheduleSubscription;

  /// 받은 일정 전체. 시간이 지나면 [_upcoming]을 여기서 다시 거른다.
  // 2026-11-24 버그 점검 M24: 일정 목록이 바뀔 때만 걸러서, 앱을 켜 둔 채 시간이 지나면 끝난 일정이 남았다.
  // 앱으로 돌아올 때와 1분마다 다시 거른다.
  List<SavedScheduleRecord> _allSchedules = const [];
  Timer? _upcomingTimer;

  // ── 다녀온 코스 기억하기 (2026-12-03, models/visit.dart) ──

  /// 이번 실행에서 남긴 후기 (일정 id → 후기). 일정 목록이 다시 오기 전에도 카드가 바로 바뀌게 먼저 쓴다.
  /// 받은 일정의 후기가 같아지면 지운다.
  final Map<String, VisitRecord> _localVisits = {};

  /// 이번 실행에서 좋았어요·안 갔어요를 누른 일정: 답한 모습([되돌리기])으로 카드에 남긴다
  String? _stickyVisitId;

  @override
  void initState() {
    super.initState();
    _navIndex = widget.initialTab.clamp(0, 3);
    ScreenRestore.instance.setTab(_navIndex);
    WidgetsBinding.instance.addObserver(this);
    _upcomingTimer = Timer.periodic(const Duration(minutes: 1), (_) => _refreshUpcoming());
    HomeScreen.tabRequest.addListener(_handleTabRequest);
    CourseApiServiceLocation.changes.addListener(_onBaseLocationChanged);
    NotificationService.instance.start();
    PushService.instance.start();
    InviteLinkService.instance.start();
    // 다시 안 넣는 곳·기록하기 켜짐을 회원 문서에서 따라간다 (추천 엔진도 이 값을 바로 쓴다)
    VisitService.instance.start();
    VisitService.instance.prefs.addListener(_onVisitPrefs);
    VisitService.instance.clearedCount.addListener(_onVisitsCleared);
    // 2026-11-24 버그 점검 H9: 게스트 → 회원 연결(uid 그대로)도 알아채도록 accountChanges를 쓴다.
    _authSubscription = accountChanges().listen((user) {
      _watchNickname(user);
      _onAuthChanged();
      _checkSignUpOnStart();
    });
    // 로그인·로그아웃을 따라 알아서 다시 구독한다 (FirestoreService.watchSchedules)
    _scheduleSubscription = _firestoreService.watchSchedules().listen(
      _onSchedules,
      onError: (Object e) => debugPrint('다가오는 일정 불러오기 실패: $e'),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _upcomingTimer?.cancel();
    _authSubscription?.cancel();
    _nicknameSubscription?.cancel();
    _scheduleSubscription?.cancel();
    HomeScreen.tabRequest.removeListener(_handleTabRequest);
    CourseApiServiceLocation.changes.removeListener(_onBaseLocationChanged);
    VisitService.instance.prefs.removeListener(_onVisitPrefs);
    VisitService.instance.clearedCount.removeListener(_onVisitsCleared);
    super.dispose();
  }

  void _onVisitPrefs() {
    if (mounted) setState(() {});
  }

  void _onVisitsCleared() {
    if (!mounted) return;
    setState(() {
      _localVisits.clear();
      _stickyVisitId = null;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 앱으로 돌아오면 그사이 끝난 일정을 뺀다. (M24)
    if (state == AppLifecycleState.resumed) {
      _refreshUpcoming();
      // [위치 켜기]로 설정에 갔다 돌아오면 현재 위치를 다시 잡는다.
      if (_retryLocationOnResume) {
        _retryLocationOnResume = false;
        if (!_userPickedLocation) _initLocation();
      }
    }
  }

  /// 홈 안내의 [위치 켜기]를 눌러 설정에 갔는지
  bool _retryLocationOnResume = false;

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

  /// 앱을 켰을 때 로그인은 돼 있는데 가입을 마치지 않았으면(실명·취향이 없는 예전 계정,
  /// 가입 도중 앱을 끈 경우) 가입 마무리를 띄운다. 그만두면 로그아웃된다 (sign_up_flow.dart).
  /// 앱을 켠 뒤의 로그인은 로그인 화면(AuthScreen)이 확인하므로 처음 한 번만 본다.
  void _checkSignUpOnStart() {
    if (_signUpChecked) return;
    _signUpChecked = true;
    if (!isMemberLoggedIn || !mounted) return;
    completeSignUp(context);
  }

  /// 인사말의 이름: 회원이면 users/{uid}의 실명을 따라간다. (마이페이지와 같은 값)
  void _watchNickname(User? user) {
    final uid = (user == null || user.isAnonymous) ? null : user.uid;
    if (uid == _nicknameUid) return;
    _nicknameUid = uid;
    _nicknameSubscription?.cancel();
    _nicknameSubscription = null;

    if (uid == null) {
      if (mounted) setState(() => _nickname = null);
      return;
    }
    final fallback = user!.displayName;
    _nicknameSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen(
      (doc) {
        if (!mounted) return;
        // 가입할 때 적은 실명 (member_profile.dart)
        setState(() => _nickname = displayNameOf(doc.data()) ?? fallback);
      },
      onError: (Object e) => debugPrint('닉네임 불러오기 실패: $e'),
    );
  }

  void _onSchedules(List<SavedScheduleRecord> records) {
    // 다녀온 곳은 다음 혼자 코스에서 뒤로 미룬다 (VisitService.visitedKeys, 일정을 따로 다시 읽지 않는다)
    VisitService.instance.noteSchedules(records);
    if (!mounted) return;
    _allSchedules = records;
    _schedulesLoaded = true;
    // 저장한 후기가 목록에 들어왔으면 먼저 써 둔 것을 지운다 (그 뒤에 다른 화면에서 고친 후기를 따라가게)
    final byId = {for (final r in records) r.id: r};
    _localVisits.removeWhere((id, visit) => byId[id]?.visit.sameAnswer(visit) ?? true);
    _refreshUpcoming();
  }

  /// 이번 실행에서 남긴 후기를 먼저 본 일정 목록
  List<SavedScheduleRecord> get _visitSchedules => [
        for (final r in _allSchedules)
          if (_localVisits[r.id] case final visit?) r.withVisit(visit) else r,
      ];

  void _setLocalVisit(String scheduleId, VisitRecord visit) {
    if (mounted) setState(() => _localVisits[scheduleId] = visit);
  }

  /// 홈 카드의 [좋았어요]·[아쉬웠어요]·[안 갔어요]
  Future<void> _answerVisit(SavedScheduleRecord record, CourseVerdict verdict) async {
    // 아쉬웠어요는 장소마다 묻는다. 창을 닫으면 아무것도 남기지 않는다.
    if (verdict == CourseVerdict.disliked) {
      await _editVisitPlaces(record);
      return;
    }
    setState(() => _stickyVisitId = record.id);
    await _saveVisit(record, record.visit.copyWith(course: verdict, places: const {}));
  }

  /// 카드의 [되돌리기]: 아직 답하지 않은 모습으로 (도착 기록은 그대로)
  Future<void> _undoVisit(SavedScheduleRecord record) =>
      _saveVisit(record, record.visit.copyWith(clearCourse: true, places: const {}));

  Future<void> _saveVisit(SavedScheduleRecord record, VisitRecord next) async {
    final messenger = ScaffoldMessenger.of(context);
    _setLocalVisit(record.id, next);
    try {
      await VisitService.instance.saveVisit(
        scheduleId: record.id,
        date: record.date,
        stops: VisitRules.stopsOf(record),
        course: next.course,
        places: next.places,
      );
    } catch (e) {
      debugPrint('다녀온 코스 후기 저장 실패: $e');
      if (!mounted) return;
      setState(() => _localVisits.remove(record.id));
      messenger.showSnackBar(const SnackBar(content: Text('저장하지 못했어요. 잠시 후 다시 시도해 주세요.')));
    }
  }

  /// 장소마다 남기기 창 (아쉬웠어요, 장소별로 남기기·고치기). 저장하면 아래 안내 + [되돌리기]
  Future<void> _editVisitPlaces(SavedScheduleRecord record) async {
    final days = VisitRules.daysBetween(record.date, Kst.now());
    await editVisitPlaces(
      context,
      record: record,
      visit: record.visit,
      heading: '${VisitRules.daysAgoLabel(days)} · ${record.title}',
      onChanged: (visit) => _setLocalVisit(record.id, visit),
    );
  }

  /// '어제 다녀온 코스' 구역 (물어볼 일정이 없으면 null)
  ({String title, Widget card})? _buildVisitSection(List<SavedScheduleRecord> schedules, DateTime now) {
    final record = VisitRules.toAsk(
      schedules,
      now,
      recording: VisitService.instance.prefs.value.recording,
      keepId: _stickyVisitId,
    );
    if (record == null) return null;
    final days = VisitRules.daysBetween(record.date, now);
    return (
      title: '${VisitRules.daysAgoLabel(days)} 다녀온 코스',
      card: VisitAskCard(
        key: ValueKey('visit-${record.id}'),
        record: record,
        verdict: record.visit.course,
        daysAgo: days,
        onOpen: () => _openSchedule(record),
        onAnswer: (verdict) => _answerVisit(record, verdict),
        onPlaces: () => _editVisitPlaces(record),
        onUndo: () => _undoVisit(record),
      ),
    );
  }

  /// 다가오는 일정이 없을 때 좋았던 코스로 다시 가기 카드 (좋았던 코스가 없으면 null)
  Widget? _buildReuseCard(List<SavedScheduleRecord> schedules, DateTime now) {
    final liked = VisitRules.likedCourses(schedules, now);
    if (liked.isEmpty) return null;
    final record = liked.first;
    return ReuseSuggestionCard(
      record: record,
      onReuse: () => startCourseReuse(context, record),
      onMore: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const VisitedPlacesScreen()),
      ),
    );
  }

  /// 받은 일정에서 아직 안 지난 것만 가까운 순으로 고른다. ('오늘·내일' 글자도 지금 시각으로 다시 그린다)
  void _refreshUpcoming() {
    if (!mounted) return;
    final upcoming = _allSchedules.where((r) => !r.isPast).toList()
      ..sort((a, b) => _startOf(a).compareTo(_startOf(b)));
    setState(() => _upcoming = upcoming);
  }

  static DateTime _startOf(SavedScheduleRecord r) {
    final parts = r.startTime.split(':');
    return DateTime(
      r.date.year,
      r.date.month,
      r.date.day,
      int.tryParse(parts.first) ?? 0,
      int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    );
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
  // 2026-11-24 버그 점검 M29: 탐색·만날 곳 화면에서 고른 것도 보도록 공용 값([LocationService.userPickedLocation])을 쓴다.
  bool get _userPickedLocation => LocationService.userPickedLocation;
  set _userPickedLocation(bool value) => LocationService.userPickedLocation = value;

  /// 기준 위치: 앱을 실행할 때마다 GPS 현재 위치를 쓴다.
  /// - GPS 권한이 없으면 매번 "어디에서 만날까요?" (직접 고르게)
  /// - 권한은 있는데 신호를 못 받으면 회원은 마지막으로 정한 위치를 쓴다.
  Future<void> _initLocation() async {
    final run = ++_locationRun;
    try {
      // GPS를 허용하지 않았으면 로그인 여부와 상관없이 매번 처음 상태("어디에서 만날까요?")로 둔다.
      final granted =
          await _locationService.requestPermissionOnLaunch();
      if (run != _locationRun) return;
      if (!granted) {
        if (kIsWeb && mounted) setState(() => _askLocation = true);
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
    } on LocationException catch (e) {
      debugPrint('기준 위치 설정 실패: $e');
      // 2026-12-08: 권한은 있는데 폰의 위치(GPS)가 꺼져 있으면 말없이 넘어가 '현재 위치를 못 가져온다'고 보였다.
      if (e.reason == LocationFailure.serviceDisabled && mounted && run == _locationRun) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('폰의 위치가 꺼져 있어서 현재 위치를 못 가져왔어요'),
          persist: false,
          action: SnackBarAction(
            label: '위치 켜기',
            onPressed: () {
              _retryLocationOnResume = true;
              _locationService.openSettingsFor(LocationFailure.serviceDisabled);
            },
          ),
        ));
      }
    } catch (e) {
      // 위치를 못 정해도 홈은 그대로 쓸 수 있어야 하므로 기록만 남긴다.
      debugPrint('기준 위치 설정 실패: $e');
    }
  }

  /// 웹 홈 카드의 [현재 위치 쓰기]: 이 순간 브라우저가 위치를 묻는다. 막혀 있으면 열린 곳에 맞춘 안내 창.
  Future<void> _useCurrentLocation() async {
    if (_askingLocation) return;
    setState(() => _askingLocation = true);
    final run = ++_locationRun;
    try {
      final current = await _locationService.getCurrentLocation();
      if (!mounted || run != _locationRun) return;
      // 홈을 켤 때 받은 GPS 위치처럼 저장하지 않는다 (저장은 직접 고른 위치만)
      _applyLocation(current, persist: false);
      setState(() => _askLocation = false);
    } on LocationException catch (e) {
      if (!mounted) return;
      if (e.reason == LocationFailure.deniedForever) {
        await showLocationBlockedHelp(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      debugPrint('홈 현재 위치 쓰기 실패: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('현재 위치를 가져오지 못했어요.\n잠시 후 다시 시도하거나 동네를 골라 주세요.'),
      ));
    } finally {
      if (mounted) setState(() => _askingLocation = false);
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

  /// 상황에 맞는 코스 추천받기 (회원 전용: 로그인하고 가입을 마치면 이어서 시작한다)
  /// 날짜·시간 → 장소 → 누구와 → 상황 → 취향 → 피할 요소
  Future<void> _startCourse() async {
    final member = await ensureMemberLogin(context, feature: '코스 만들기는');
    if (!member || !mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DateTimeScreen(
          data: CourseFlowData(mode: FlowMode.solo),
          stepTotal: 6,
        ),
      ),
    );
  }

  /// 친구들과 함께 코스 만들기: 모임 만들기 / 초대 코드로 참여 / 참여 중인 모임 (회원 전용)
  Future<void> _startFriendsCourse() async {
    final member = await ensureMemberLogin(context, feature: '친구들과 코스 만들기는');
    if (!member || !mounted) return;

    showGroupEntrySheet(context);
  }

  /// 다가오는 일정 카드: 일정 탭으로 가서 그 일정의 상세를 연다. (ScheduleScreen.openRequest)
  void _openSchedule(SavedScheduleRecord record) {
    ScheduleScreen.openRequest.value = record.id;
    _onNavigationTap(HomeScreen.scheduleTab);
  }

  /// 하단 네비게이션으로 메인 화면 전환
  void _onNavigationTap(int index) {
    if (_navIndex == index) return;

    setState(() {
      _navIndex = index;
    });
    // 웹: 사파리가 페이지를 다시 열어도 이 탭으로 (services/screen_restore.dart)
    ScreenRestore.instance.setTab(index);
  }

  @override
  Widget build(BuildContext context) {
    final member = isMemberLoggedIn;

    // 2026-11-24 버그 점검 M31: 안드로이드 뒤로 버튼이 어느 탭에서든 앱을 꺼 버렸다.
    // 홈 탭이 아니면 홈 탭으로 간다.
    // 2026-12-07 피드백: 홈 탭에서도 한 번에 꺼지지 않고, 2초 안에 한 번 더 눌러야 꺼진다.
    // 웹은 닫을 앱이 없어서 그대로 머문다 (HomeBackGuard.canExit, 브라우저 뒤로는 main.dart _WebBackObserver)
    return HomeBackGuard(
      atHome: _navIndex == 0,
      onGoHome: () => _onNavigationTap(0),
      child: _buildScaffold(member),
    );
  }

  Widget _buildScaffold(bool member) {
    final now = Kst.now();
    // 회원이고 일정을 한 번 받아 온 뒤에만 '다가오는 일정'을 보여 준다 (불러오는 동안 '없어요'가 깜빡이지 않게)
    final showSchedules = member && _schedulesLoaded;
    final schedules = showSchedules ? _visitSchedules : const <SavedScheduleRecord>[];
    final visit = showSchedules ? _buildVisitSection(schedules, now) : null;
    final reuse = showSchedules && _upcoming.isEmpty ? _buildReuseCard(schedules, now) : null;

    return Scaffold(
      backgroundColor: AppColors.background,

      // IndexedStack을 사용해 탭을 바꿔도 기존 화면 상태 유지
      body: IndexedStack(
        index: _navIndex,
        children: [
          _HomeBody(
            location: _selectedLocation,
            locationAsk: _askLocation && _selectedLocation == _locationPlaceholder
                ? _LocationAskCard(
                    busy: _askingLocation,
                    onUse: _useCurrentLocation,
                    onClose: () => setState(() => _askLocation = false),
                  )
                : null,
            greeting: _HomeBody.greetingFor(now),
            nickname: member ? _nickname : null,
            showSchedules: showSchedules,
            visitTitle: visit?.title,
            visitCard: visit?.card,
            reuseCard: reuse,
            nextSchedule: _upcoming.isEmpty ? null : _upcoming.first,
            bell: const _BellButton(),
            onSelectLocation: _selectLocation,
            onStartCourse: _startCourse,
            onStartFriendsCourse: _startFriendsCourse,
            onOpenSchedule: _openSchedule,
            onSeeAllSchedules: () => _onNavigationTap(HomeScreen.scheduleTab),
          ),
          const CourseScreen(),
          const ScheduleScreen(),
          const MyPageScreen(),
        ],
      ),

      // 공통 하단 메뉴: 아이콘만, 고른 탭은 주황 아이콘 + 위 가장자리의 주황 표시
      bottomNavigationBar: _HomeNavBar(
        index: _navIndex,
        onTap: _onNavigationTap,
      ),
    );
  }
}

/// 알림 버튼 (흰 네모 + 테두리). 안 읽은 알림 수는 오른쪽 위 빨간 표시.
class _BellButton extends StatelessWidget {
  const _BellButton();

  @override
  Widget build(BuildContext context) {
    final service = NotificationService.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([service.items, service.readIds]),
      builder: (context, _) {
        final unread = service.unreadCount;
        return Badge(
          isLabelVisible: unread > 0,
          label: Text(unread > 9 ? '9+' : '$unread'),
          backgroundColor: AppColors.danger,
          // 테두리 상자 없이 아이콘 오른쪽 위에 붙도록 (누르는 칸 46, 아이콘 24)
          offset: const Offset(-8, 8),
          child: _PlainButton(
            tooltip: '알림',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const NotificationScreen()),
            ),
            child: Icon(
              unread > 0 ? Icons.notifications_rounded : Icons.notifications_none_rounded,
              size: 24,
              color: AppColors.textPrimary,
            ),
          ),
        );
      },
    );
  }
}

// ── 홈 화면 조각들 (화면 모양만 그린다. 데이터와 동작은 위의 _HomeScreenState가 넘겨준다) ──

/// 홈 탭 내용: 위치·알림 → 인사말 → 큰 코스 카드 2개 → 다가오는 일정 → 이번 주 근처 행사
class _HomeBody extends StatelessWidget {
  final String location;
  final String greeting;

  /// 회원 닉네임. 있으면 인사말 첫 줄 끝에 '○○님'을 붙인다 (없으면 게스트).
  final String? nickname;
  final bool showSchedules;

  /// '어제 다녀온 코스' 구역 제목과 카드 (물어볼 일정이 없으면 null)
  final String? visitTitle;
  final Widget? visitCard;

  /// 다가오는 일정이 없을 때 '예정된 일정이 없어요' 대신 보여 줄 좋았던 코스 다시 가기 카드 (없으면 null)
  final Widget? reuseCard;
  final SavedScheduleRecord? nextSchedule;
  final Widget bell;
  final VoidCallback onSelectLocation;

  /// 웹: 위치를 묻기 전 '현재 위치 쓰기' 카드 (없으면 null)
  final Widget? locationAsk;
  final VoidCallback onStartCourse;
  final VoidCallback onStartFriendsCourse;
  final ValueChanged<SavedScheduleRecord> onOpenSchedule;
  final VoidCallback onSeeAllSchedules;

  const _HomeBody({
    required this.location,
    required this.greeting,
    required this.nickname,
    required this.showSchedules,
    this.visitTitle,
    this.visitCard,
    this.reuseCard,
    required this.nextSchedule,
    required this.bell,
    required this.onSelectLocation,
    this.locationAsk,
    required this.onStartCourse,
    required this.onStartFriendsCourse,
    required this.onOpenSchedule,
    required this.onSeeAllSchedules,
  });

  /// 한국 시각 기준 인사말
  static String greetingFor(DateTime now) {
    final hour = now.hour;
    if (hour >= 5 && hour < 11) return '좋은 아침이에요';
    if (hour >= 11 && hour < 17) return '좋은 오후예요';
    if (hour >= 17 && hour < 22) return '좋은 저녁이에요';
    return '편안한 밤이에요';
  }

  @override
  Widget build(BuildContext context) {
    final name = nickname;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── 기준 위치 + 알림 ──
            // 테두리가 없으니 핀은 인사말과 같은 줄(왼쪽 20)에, 알림 아이콘은 오른쪽 20에 맞춘다.
            // (알림 버튼은 누르는 칸 46 안에 아이콘 24가 가운데라 오른쪽 여백을 11만큼 덜 둔다)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 9, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _PlainButton(
                        tooltip: '기준 위치 바꾸기',
                        onTap: onSelectLocation,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.location_on_rounded, size: 20, color: AppColors.primary),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  location,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.bodyStrong,
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(Icons.keyboard_arrow_down_rounded, size: 22, color: AppColors.textSecondary),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  bell,
                ],
              ),
            ),

            if (locationAsk != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: locationAsk,
              ),

            // ── 인사말: 얇은 인사(로그인했으면 '좋은 저녁이에요, ○○님') + 굵은 질문 ──
            // (2026-12-03 굵기 바꿈, 2026-12-07 로그인 후에도 굵은 질문을 두고 이름은 첫 줄로)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name == null ? greeting : '$greeting, $name님',
                    style: AppText.tabTitle.copyWith(fontWeight: FontWeight.w400),
                  ),
                  const Text(
                    '어떤 코스를 만들까요?',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.tabTitle,
                  ),
                  const SizedBox(height: 10),
                  const Text('상황과 취향에 맞는 코스를 추천해 드려요', style: AppText.label),
                ],
              ),
            ),

            // ── 큰 코스 카드 2개 (기존 홈 타일 색 계열을 한 단계 진하게: AI 민트, 친구 주황) ──
            // 2026-12-10 작은 글씨: '내 상황에 맞춰' / '모두의 취향 모아' (모임은 투표 대신 모두의 취향으로 코스 1개 + 의견)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _FeatureCard(
                      label: '내 상황에 맞춰',
                      title: '상황에 맞는\n코스 추천받기',
                      icon: Icons.map_rounded,
                      colors: const [Color(0xFF9DE5D3), Color(0xFF6BD3BB)],
                      toneColor: const Color(0xFF1F5E52),
                      onTap: onStartCourse,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _FeatureCard(
                      label: '모두의 취향 모아',
                      title: '친구들과 함께\n코스 만들기',
                      icon: Icons.groups_rounded,
                      colors: const [Color(0xFFFFC199), Color(0xFFFF9F60)],
                      toneColor: const Color(0xFF7A4321),
                      onTap: onStartFriendsCourse,
                    ),
                  ),
                ],
              ),
            ),

            // ── 어제 다녀온 코스 (회원만, 일정 다음 날부터 3일 동안 한 번 묻는다) ──
            if (showSchedules && visitCard != null) ...[
              const SizedBox(height: 36),
              _SectionHeader(title: visitTitle ?? '다녀온 코스'),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: visitCard,
              ),
            ],

            // ── 다가오는 일정 (회원만). 없으면 좋았던 코스로 다시 가기 ──
            if (showSchedules) ...[
              const SizedBox(height: 36),
              _SectionHeader(title: '다가오는 일정', onSeeAll: onSeeAllSchedules),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: nextSchedule == null
                    ? reuseCard ?? const _NoUpcomingCard()
                    : _UpcomingCard(
                        record: nextSchedule!,
                        onTap: () => onOpenSchedule(nextSchedule!),
                      ),
              ),
            ],

            // ── 검증된 동네 맛집 (analysis/verified_places): 위쪽 기준 위치에서 걸어서 20분 안,
            // 한국관광공사 맛집차트에 오른 체인 아닌 가게. 예전 '요즘 뜨는 곳'(HotPlacesSection) 자리 ──
            const SizedBox(height: 36),
            VerifiedPlacesSection(onSelectLocation: onSelectLocation),
          ],
        ),
      ),
    );
  }
}

/// 웹 홈 위쪽: 위치를 묻기 전에 왜 필요한지 먼저 알리고, 누르면 그때 브라우저가 묻는다 (2026-12-10)
class _LocationAskCard extends StatelessWidget {
  final bool busy;
  final VoidCallback onUse;
  final VoidCallback onClose;

  const _LocationAskCard({required this.busy, required this.onUse, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          const Icon(Icons.my_location_rounded, size: 20, color: AppColors.primary),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('현재 위치로 시작할까요?', style: AppText.bodyStrong),
                SizedBox(height: 2),
                Text('브라우저가 물으면\n\'허용\'을 눌러 주세요', style: AppText.caption),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: busy ? null : onUse,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              // 기다리는 동안(눌림 막힘)에도 주황 바탕에 흰 돌림표가 보이게
              disabledBackgroundColor: AppColors.primary,
              disabledForegroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 36),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
              textStyle: AppText.label.copyWith(fontWeight: FontWeight.w700),
            ),
            child: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('현재 위치 쓰기'),
          ),
          IconButton(
            tooltip: '닫기',
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// 테두리·바탕 없는 버튼 (위치·알림). 누를 때만 둥근 물결이 보인다.
class _PlainButton extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;
  final String tooltip;

  const _PlainButton({required this.child, required this.onTap, required this.tooltip});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 46, minHeight: 46, maxHeight: 46),
            child: Center(widthFactor: 1, child: child),
          ),
        ),
      ),
    );
  }
}

/// 큰 코스 카드: 위에 작은 이름표와 화살표, 가운데 제목, 오른쪽 아래 기울어진 흰 타일 그림.
/// 카드 아래 그림자는 두지 않는다 (아래 구역과 또렷하게 나뉘도록).
class _FeatureCard extends StatelessWidget {
  final String label;
  final String title;
  final IconData icon;

  /// 왼쪽 위 → 오른쪽 아래 색 (뒤쪽이 기본 타일 색)
  final List<Color> colors;

  /// 이름표·그림에 쓰는 타일 색의 진한 톤
  final Color toneColor;
  final VoidCallback onTap;

  const _FeatureCard({
    required this.label,
    required this.title,
    required this.icon,
    required this.colors,
    required this.toneColor,
    required this.onTap,
  });

  static const double height = 196;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.xl);

    return PressScale(
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: height,
              child: Stack(
                children: [
                  // 오른쪽 아래 그림: 반투명 원 위에 살짝 기울어진 흰 타일 (입체감)
                  Positioned(
                    right: -30,
                    bottom: -30,
                    child: Container(
                      width: 124,
                      height: 124,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.3),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    bottom: 18,
                    child: Transform.rotate(
                      angle: -0.2,
                      child: Container(
                        width: 62,
                        height: 62,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: [
                            BoxShadow(
                              color: toneColor.withValues(alpha: 0.22),
                              blurRadius: 14,
                              offset: const Offset(4, 8),
                            ),
                          ],
                        ),
                        child: Icon(icon, size: 32, color: toneColor),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: toneColor,
                                ),
                              ),
                            ),
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.6),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.arrow_outward_rounded, size: 16, color: AppColors.textPrimary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(title, style: AppText.title3.copyWith(height: 1.3)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 구역 제목 + 오른쪽 '전체 보기' ([onSeeAll]이 없으면 제목만)
class _SectionHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onSeeAll;

  const _SectionHeader({required this.title, this.onSeeAll});

  @override
  Widget build(BuildContext context) {
    if (onSeeAll == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(title, style: AppText.title3),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
      child: Row(
        children: [
          Expanded(child: Text(title, style: AppText.title3)),
          TextButton(
            onPressed: onSeeAll,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('전체 보기', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }
}

/// 다가오는 일정 하나: 아이콘 상자 · 제목 · 언제 / 시간·장소 알약
class _UpcomingCard extends StatelessWidget {
  final SavedScheduleRecord record;
  final VoidCallback onTap;

  const _UpcomingCard({required this.record, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final now = Kst.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(record.date.year, record.date.month, record.date.day);
    final diff = day.difference(today).inDays;
    final when = switch (diff) {
      0 => '오늘',
      1 => '내일',
      2 => '모레',
      _ => '$diff일 후',
    };
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final dateText = '${day.month}월 ${day.day}일 (${weekdays[day.weekday - 1]})';
    final meeting = record.meetingLocation?.displayName;
    final radius = BorderRadius.circular(AppRadius.xl);

    return Material(
      color: Colors.white,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: AppColors.divider),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadius.md + 2),
                    ),
                    child: const Icon(Icons.route_rounded, size: 24, color: AppColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          record.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.headline,
                        ),
                        const SizedBox(height: 2),
                        Text('$when · $dateText', style: AppText.caption),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Pill(text: '${record.startTime} – ${record.endTime}', highlighted: true),
                  if (meeting != null && meeting.isNotEmpty) _Pill(text: meeting),
                  if (record.stops.isNotEmpty) _Pill(text: '장소 ${record.stops.length}곳'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 다가오는 일정이 없을 때
class _NoUpcomingCard extends StatelessWidget {
  const _NoUpcomingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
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
            child: const Icon(Icons.event_available_rounded, size: 24, color: AppColors.textTertiary),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('예정된 일정이 없어요', style: AppText.headline),
                SizedBox(height: 2),
                Text('코스를 만들어 일정에 저장해 보세요', style: AppText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 둥근 알약 (시간은 주황, 나머지는 회색)
class _Pill extends StatelessWidget {
  final String text;
  final bool highlighted;

  const _Pill({required this.text, this.highlighted = false});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: highlighted ? AppColors.primarySoft : AppColors.surface,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: highlighted ? AppColors.primary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// 하단 메뉴: 아이콘만. 고른 탭은 주황 아이콘 + 위 가장자리에 매달린 작은 주황 표시.
class _HomeNavBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;

  const _HomeNavBar({required this.index, required this.onTap});

  static const List<_NavSpec> _items = [
    _NavSpec(Icons.home_outlined, Icons.home_rounded, '홈'),
    _NavSpec(Icons.explore_outlined, Icons.explore_rounded, '탐색'),
    _NavSpec(Icons.calendar_today_outlined, Icons.calendar_today_rounded, '일정'),
    _NavSpec(Icons.person_outline_rounded, Icons.person_rounded, '마이'),
  ];

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(color: Color(0x12000000), blurRadius: 20, offset: Offset(0, -4)),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: _NavItem(
                    spec: _items[i],
                    selected: i == index,
                    onTap: () => onTap(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavSpec {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const _NavSpec(this.icon, this.activeIcon, this.label);
}

class _NavItem extends StatelessWidget {
  final _NavSpec spec;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({required this.spec, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      excludeSemantics: true,
      child: Tooltip(
        message: spec.label,
        child: InkResponse(
          onTap: onTap,
          radius: 28,
          child: SizedBox.expand(
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 위 가장자리에 매달린 주황 표시
                Positioned(
                  top: 0,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    width: selected ? 22 : 0,
                    height: 5,
                    decoration: const BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.vertical(bottom: Radius.circular(4)),
                    ),
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    selected ? spec.activeIcon : spec.icon,
                    key: ValueKey(selected),
                    size: 26,
                    color: selected ? AppColors.primary : AppColors.textTertiary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
