import 'dart:async';
import '../app_colors.dart';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/group.dart' show ScheduleEditRole;
import '../models/models.dart';
import '../models/transport.dart';
import '../models/visit.dart';
import '../services/auth_stream.dart';
import '../services/course_api_service.dart';
import '../services/course_share_service.dart';
import '../services/firestore_service.dart';
import '../services/google_places_service.dart';
import '../services/group_service.dart' show GroupService;
import '../services/kakao_local_service.dart';
import '../services/parking_service.dart';
import '../services/place_info_service.dart';
import '../services/reservation_hint.dart';
import '../services/ride_leg_service.dart';
import '../services/ride_legs.dart';
import '../services/screen_restore.dart';
import '../services/tmap_service.dart';
import '../services/visit_service.dart';
import '../widgets/course_timeline.dart' show RideLines, RideStyle;
import '../widgets/inline_title.dart';
import '../widgets/login_prompt.dart';
import '../widgets/tab_header.dart';
import '../widgets/tmap_route_map.dart';
import '../utils/kst.dart';
import '../web/web_bridge.dart' show AboveFrame, requestCompassPermission;
import '../widgets/collapsible_calendar.dart';
import '../widgets/visit_widgets.dart';
import '../widgets/reservation_sheet.dart';
import '../widgets/weather_chip.dart';
import '../widgets/wheel_time_picker.dart';
import 'course_reuse_screen.dart';
import 'group_course_edit.dart' show openHostCourseEditor;
import 'login_required.dart';
import 'mypage_screen.dart';
import 'api_course_recommend_screen.dart';
import 'place_detail_screen.dart';
import 'walk_navigation_screen.dart';
import '../widgets/transit_steps_sheet.dart';

/// Firestore에 실제 저장된 일정을 실시간으로 표시하는 일정 탭 화면입니다.
/// 기존 하단 네비게이션의 일정 탭에 ScheduleScreen을 연결해서 사용합니다.
class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});

  /// 열어야 할 일정 id (예: 일정 저장 직후). 목록에 나타나면 상세를 연다.
  /// 모임 코스는 일정 id 대신 [groupRequest]로 그 모임의 내 일정을 연다.
  static final ValueNotifier<String?> openRequest = ValueNotifier<String?>(null);

  /// 확정된 모임의 내 일정을 열어 달라는 [openRequest] 값
  /// (2026-12-09: 모임 '일정에서 보기'가 일정 탭만 열어서 그 일정을 일일이 찾아야 했다).
  /// 확정 직후에는 일정이 아직 안 만들어졌을 수 있어서, 목록에 나타나면 연다.
  static String groupRequest(String sessionId) => '$_groupPrefix$sessionId';
  static const String _groupPrefix = 'group:';

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  /// 달력에서 고른 날짜. 처음에는 오늘.
  DateTime _selectedDate = Kst.now();

  /// 전체 보기: 날짜와 상관없이 다가오는 일정 전부
  bool _showAll = false;

  final FirestoreService _firestoreService = FirestoreService();
  final List<_DemoSchedule> _schedules = [];
  StreamSubscription<List<SavedScheduleRecord>>? _scheduleSubscription;
  bool _loadingSchedules = true;
  Object? _scheduleError;

  /// 일정 탭은 회원 전용. 로그아웃·모임 게스트(익명)면 로그인 안내를 보여준다.
  StreamSubscription<User?>? _authSubscription;
  bool _isMember = isMemberLoggedIn;

  @override
  void initState() {
    super.initState();
    ScheduleScreen.openRequest.addListener(_openRequestedSchedule);
    // 2026-11-24 버그 점검 H9: 게스트 → 회원 연결(uid 그대로)도 알려 주는 스트림으로 바꿨다.
    _authSubscription = accountChanges().listen((user) {
      if (!mounted) return;
      setState(() => _isMember = user != null && !user.isAnonymous);
    });
    _listenToSchedules();
  }

  Future<void> _openLogin() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const AuthScreen(isSignUp: false),
      ),
    );
  }

  Future<void> _openSignUp() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const AuthScreen(isSignUp: true),
      ),
    );
  }

  /// 로그인 전: 흰 바탕 가운데 코스 그림 + 안내, 아래 [로그인] (마이페이지와 같은 모양)
  Widget _buildLoginRequired() {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          const TabHeader(title: '일정'),
          Expanded(
            child: LoginPrompt(
              kind: LoginPromptKind.schedule,
              onLogin: _openLogin,
              onSignUp: _openSignUp,
            ),
          ),
        ],
      ),
    );
  }

  /// 요청된 일정이 목록에 있으면 상세를 연다.
  /// 저장 직후에는 아직 목록에 없을 수 있어서, 다음 목록 갱신 때 다시 시도한다.
  void _openRequestedSchedule() {
    final id = ScheduleScreen.openRequest.value;
    if (id == null || !mounted) return;

    final groupId = id.startsWith(ScheduleScreen._groupPrefix) ? id.substring(ScheduleScreen._groupPrefix.length) : null;
    final index = _schedules.indexWhere(
      (schedule) => groupId != null ? groupId.isNotEmpty && schedule.groupSessionId == groupId : schedule.id == id,
    );
    if (index < 0) return;

    ScheduleScreen.openRequest.value = null;
    final schedule = _schedules[index];

    setState(() {
      _selectedDate = schedule.date;
      _showAll = false;
    });
    _openDetail(schedule);
  }

  void _listenToSchedules() {
    _scheduleSubscription?.cancel();
    _scheduleSubscription = _firestoreService.watchSchedules().listen(
          (records) {
        if (!mounted) return;
        setState(() {
          _schedules
            ..clear()
            ..addAll(records.map(_DemoSchedule.fromSavedRecord));
          _loadingSchedules = false;
          _scheduleError = null;
        });
        _openRequestedSchedule();
      },
      onError: (Object error) {
        debugPrint('일정 불러오기 실패: $error');
        if (!mounted) return;
        setState(() {
          _loadingSchedules = false;
          _scheduleError = error;
        });
      },
    );
  }

  void _retryLoadingSchedules() {
    setState(() {
      _loadingSchedules = true;
      _scheduleError = null;
    });
    _listenToSchedules();
  }

  @override
  void dispose() {
    ScheduleScreen.openRequest.removeListener(_openRequestedSchedule);
    _authSubscription?.cancel();
    _scheduleSubscription?.cancel();
    super.dispose();
  }

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime _startOf(_DemoSchedule s) {
    final parts = s.startTime.split(':');
    return DateTime(
      s.date.year,
      s.date.month,
      s.date.day,
      int.tryParse(parts.first) ?? 0,
      int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    );
  }

  /// 고른 날짜의 코스 (시작 시간 빠른 순)
  List<_DemoSchedule> get _schedulesOfSelectedDay {
    final day = _dayOf(_selectedDate);
    return _schedules.where((s) => _dayOf(s.date) == day).toList()
      ..sort((a, b) => _startOf(a).compareTo(_startOf(b)));
  }

  /// 전체 보기: 다가오는 일정 (가까운 약속이 위)
  List<_DemoSchedule> get _upcomingSchedules =>
      _schedules.where((s) => !s.isPast).toList()..sort((a, b) => _startOf(a).compareTo(_startOf(b)));

  /// 달력 숫자 아래 주황 점을 찍을 날: 일정이 있는 날 (지난 일정 포함, 2026-12-09 A안에서 동그라미 대신 점)
  Set<DateTime> get _scheduledDays => {for (final s in _schedules) _dayOf(s.date)};

  Future<void> _openDetail(_DemoSchedule schedule) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _ScheduleDetailScreen(
          schedule: schedule,
          onChanged: () {
            if (mounted) setState(() {});
          },
          onDelete: () async {
            final deleted = await _deleteSchedule(schedule);
            if (deleted && mounted && Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<bool> _deleteSchedule(_DemoSchedule schedule) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
        title: const Text(
          '일정을 삭제할까요?',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        content: Text(
          '“${schedule.title}” 일정이 목록에서 삭제돼요.\n삭제한 일정은 되돌릴 수 없어요.',
          style: const TextStyle(color: _SchedulePalette.secondaryText, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('취소', style: TextStyle(color: _SchedulePalette.secondaryText)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _SchedulePalette.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );

    if (shouldDelete != true || !mounted) return false;

    try {
      await _firestoreService.deleteSchedule(schedule.id);
      if (!mounted) return true;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('일정을 삭제했어요.')),
      );
      // 일정 목록은 Firestore 실시간 구독 결과로 자동 갱신됩니다.
      return true;
    } catch (e) {
      debugPrint('일정 삭제 실패: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('일정을 삭제하지 못했어요. 잠시 후 다시 시도해 주세요.')),
        );
      }
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isMember) {
      return _buildLoginRequired();
    }

    if (_loadingSchedules) {
      return Scaffold(
        backgroundColor: _SchedulePalette.background,
        body: const SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: _SchedulePalette.primary),
                SizedBox(height: 14),
                Text('저장된 일정을 불러오고 있어요.', style: TextStyle(color: _SchedulePalette.secondaryText)),
              ],
            ),
          ),
        ),
      );
    }

    if (_scheduleError != null) {
      return Scaffold(
        backgroundColor: _SchedulePalette.background,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_off_rounded, size: 44, color: _SchedulePalette.primary),
                  const SizedBox(height: 14),
                  const Text('일정을 불러오지 못했어요.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _SchedulePalette.text)),
                  const SizedBox(height: 8),
                  // 오류 원문은 화면에 보이지 않게 로그로만 남긴다 (_listenToSchedules의 onError)
                  const Text('인터넷 연결을 확인하고 다시 불러와 주세요.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.5, color: _SchedulePalette.secondaryText)),
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _SchedulePalette.primary),
                    onPressed: _retryLoadingSchedules,
                    child: const Text('다시 불러오기'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final today = _dayOf(Kst.now());
    final selected = _dayOf(_selectedDate);
    final items = _showAll ? _upcomingSchedules : _schedulesOfSelectedDay;
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final String dayTitle;
    // 2026-11-24 버그 점검 L12: Duration(days: 1)로 더하면 서머타임 날에 0시가 아니게 되어 날짜 성분으로 계산한다.
    if (selected == today) {
      dayTitle = '오늘';
    } else if (selected == DateTime(today.year, today.month, today.day + 1)) {
      dayTitle = '내일';
    } else if (selected == DateTime(today.year, today.month, today.day - 1)) {
      dayTitle = '어제';
    } else {
      dayTitle = '${selected.month}월 ${selected.day}일';
    }

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        top: false, // 상태 표시줄 뒤까지 흰 제목 바탕을 채운다
        bottom: false,
        child: Column(
          children: [
            // 다른 탭(탐색·마이페이지)과 같은 맨 위 제목
            const TabHeader(title: '일정'),
            CollapsibleCalendar(
              selectedDate: _selectedDate,
              today: today,
              scheduledDays: _scheduledDays,
              onSelected: (date) => setState(() {
                _selectedDate = date;
                _showAll = false;
              }),
            ),
            // ── 고른 날짜 + 코스 개수 + 전체 보기 ──
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 18, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (!_showAll) ...[
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${selected.day}',
                          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: _SchedulePalette.text, height: 1.1),
                        ),
                        Text(
                          weekdays[selected.weekday - 1],
                          style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                        ),
                      ],
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _showAll ? '다가오는 일정' : dayTitle,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _SchedulePalette.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          items.isEmpty ? '예정된 코스가 없어요' : '코스 ${items.length}개',
                          style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _showAll = !_showAll),
                    style: TextButton.styleFrom(
                      foregroundColor: _SchedulePalette.primary,
                      backgroundColor: _SchedulePalette.peach,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      _showAll ? '날짜별 보기' : '전체 보기',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
                  // 2026-11-25 사용 테스트 G15: 다른 날에 일정이 있으면 "아직 저장된 일정이 없어요" 대신 그 날만 비었다고 알려 준다.
                  ? _EmptyScheduleState(
                      message: scheduleEmptyMessage(
                        hasAnySchedule: _schedules.isNotEmpty,
                        showAll: _showAll,
                        pastDay: selected.isBefore(today),
                        hasUpcoming: _schedules.any((s) => !s.isPast),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 14),
                      itemBuilder: (context, index) {
                        final schedule = items[index];
                        return _DayCourseCard(
                          key: ValueKey(schedule.id),
                          schedule: schedule,
                          showDate: _showAll,
                          onTap: () => _openDetail(schedule),
                          onDelete: () => _deleteSchedule(schedule),
                          onEdit: () => _openDetail(schedule),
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

/// 날짜 아래 코스 카드. 왼쪽으로 밀면 삭제 버튼이 나온다.
class _DayCourseCard extends StatelessWidget {
  final _DemoSchedule schedule;
  final bool showDate;
  final VoidCallback onTap;
  final Future<bool> Function() onDelete;
  final VoidCallback onEdit;

  const _DayCourseCard({
    super.key,
    required this.schedule,
    required this.showDate,
    required this.onTap,
    required this.onDelete,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final stops = schedule.stops.take(4).toList();
    final more = schedule.stops.length - stops.length;
    // 내 일정이라 '나'는 빼고 누구와인지만 쓴다. ('혼자 · 나' → '혼자')
    final who = schedule.participants.where((p) => p != '나').join(' · ');
    final meta = [_durationOrEmpty(schedule.startTime, schedule.endTime), who].where((s) => s.isNotEmpty).join(' · ');

    return Dismissible(
      key: ValueKey('dismiss-${schedule.id}'),
      direction: DismissDirection.endToStart,
      // 실제 삭제는 Firestore 구독이 목록에서 빼 준다. 카드는 제자리로 돌아온다.
      confirmDismiss: (_) async {
        await onDelete();
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        decoration: BoxDecoration(
          color: _SchedulePalette.primary,
          borderRadius: BorderRadius.circular(AppRadius.xl),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 28),
      ),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        elevation: 2,
        shadowColor: const Color(0x14000000),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 10, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showDate)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      _formatDateWithWeekday(schedule.date),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _SchedulePalette.secondaryText),
                    ),
                  ),
                // 코스 이름은 한 줄을 다 쓴다 (길면 두 줄). AI 배지는 아래 시간 줄 끝으로.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          schedule.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.title3,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      height: 30,
                      child: PopupMenuButton<String>(
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.more_vert_rounded, color: _SchedulePalette.secondaryText, size: 20),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                        onSelected: (value) {
                          if (value == 'delete') onDelete();
                          if (value == 'edit') onEdit();
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('일정 편집')),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('일정 삭제', style: TextStyle(color: _SchedulePalette.danger)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                // 시간 · 걸리는 시간 · 누구와, 오른쪽 끝에 AI 배지
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Row(
                    children: [
                      Text(
                        '${schedule.startTime} – ${schedule.endTime}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: schedule.isPast ? _SchedulePalette.secondaryText : _SchedulePalette.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          meta.isEmpty ? '' : '· $meta',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // 2026-12-09 사용자: 시간부터 이름까지 한 줄을 다 굵게 (회색 '· 4시간 · 민소정'이 잘 안 보였다)
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: schedule.isPast ? _SchedulePalette.secondaryText : _SchedulePalette.text,
                          ),
                        ),
                      ),
                      if (!schedule.isPast) ...[
                        const SizedBox(width: 8),
                        const _AiBadge(),
                      ],
                    ],
                  ),
                ),
                if (stops.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  // 장소: 시작 시간 | 번호 + 연결선 | 이름·업종 (상세 화면 타임라인과 같은 모양)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Column(
                      children: [
                        for (var i = 0; i < stops.length; i++)
                          _CardStopRow(
                            stop: stops[i],
                            number: i + 1,
                            isLast: i == stops.length - 1,
                            isPast: schedule.isPast,
                          ),
                      ],
                    ),
                  ),
                  if (more > 0)
                    Padding(
                      padding: EdgeInsets.only(top: 10, left: _CardStopRow.nameInset(context)),
                      child: Text('외 $more곳', style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText)),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 코스 카드 안의 장소 한 줄: 시작 시간 | 번호(다음 장소까지 연결선) | 이름 + 업종·머무는 시간
class _CardStopRow extends StatelessWidget {
  final _DemoStop stop;
  final int number;
  final bool isLast;
  final bool isPast;

  const _CardStopRow({
    required this.stop,
    required this.number,
    required this.isLast,
    required this.isPast,
  });

  /// 시작 시간 칸 폭. 'HH:mm'이 한 줄에 들어가게, 휴대폰 글자 크기를 키우면 같이 넓어진다.
  static double timeWidth(BuildContext context) => 48 * MediaQuery.textScalerOf(context).scale(14) / 14;

  /// 카드 안쪽 왼쪽에서 장소 이름까지 (시간 칸 + 번호 칸과 간격)
  static double nameInset(BuildContext context) => timeWidth(context) + 42;

  @override
  Widget build(BuildContext context) {
    // timeRange 예: '18:00 ~ 19:30'
    final times = RegExp(r'\d{1,2}:\d{2}').allMatches(stop.timeRange).map((m) => m.group(0)!).toList();
    final stay = times.length >= 2 ? _durationOrEmpty(times[0], times[1]) : '';
    final detail = [stop.category, stay].where((s) => s.isNotEmpty).join(' · ');

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: timeWidth(context),
            child: Text(
              times.isEmpty ? '' : times.first,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: const TextStyle(
                fontSize: 14,
                height: 22 / 14,
                fontWeight: FontWeight.w600,
                color: _SchedulePalette.secondaryText,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 22,
            child: Column(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isPast ? AppColors.textTertiary : _SchedulePalette.primary,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$number',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: isPast ? _SchedulePalette.divider : _SchedulePalette.routeLine,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    stop.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w600, color: _SchedulePalette.text),
                  ),
                  if (detail.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiBadge extends StatelessWidget {
  const _AiBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: _SchedulePalette.mint,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: const Text(
        'AI 맞춤',
        style: TextStyle(fontSize: 12, color: _SchedulePalette.mintDark, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _ParticipantAvatars extends StatelessWidget {
  final List<String> names;
  const _ParticipantAvatars({required this.names});

  @override
  Widget build(BuildContext context) {
    final visible = names.take(3).toList();
    return SizedBox(
      width: visible.length == 1 ? 27 : 27 + (visible.length - 1) * 17,
      height: 29,
      child: Stack(
        children: [
          for (var i = 0; i < visible.length; i++)
            Positioned(
              left: i * 17,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: [const Color(0xFFFFD8C0), const Color(0xFFD8E7E2), const Color(0xFFE8DFFF)][i % 3],
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                alignment: Alignment.center,
                child: Text(
                  visible[i].isNotEmpty ? visible[i][0] : '?',
                  style: const TextStyle(fontSize: 11, color: _SchedulePalette.text, fontWeight: FontWeight.w700),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StopThumbnail extends StatefulWidget {
  final _DemoStop stop;

  /// 일정 상세용: 사진이 없으면 회색 바탕 + 업종 아이콘 (이모지 그림 대신)
  final bool quiet;
  const _StopThumbnail({super.key, required this.stop, this.quiet = false});

  @override
  State<_StopThumbnail> createState() => _StopThumbnailState();
}

/// 가게 사진(Google)이 있으면 사진, 없으면 업종 그림. 사진은 앱이 켜져 있는 동안만 기억한다.
class _StopThumbnailState extends State<_StopThumbnail> {
  static final PlaceInfoService _placeInfo = PlaceInfoService();

  _DemoStop get stop => widget.stop;

  late final Future<String> _photo = _loadPhoto();

  Future<String> _loadPhoto() async {
    // 좌표가 없는 예전 일정도 이름 + 주소로 위치를 찾아서 사진을 가져온다.
    final info = await _placeInfo.lookupStopResolving(
      CourseStop(
        category: stop.category,
        timeRange: stop.timeRange,
        name: stop.name,
        info: '',
        icon: Icons.place,
        color: _SchedulePalette.primary,
        x: stop.x,
        y: stop.y,
        googlePlaceId: stop.googlePlaceId,
      ),
      address: stop.location,
    );
    return info == null ? '' : _placeInfo.photoUrlOf(info);
  }

  @override
  Widget build(BuildContext context) {
    final quiet = widget.quiet;
    return Container(
      height: 88,
      decoration: BoxDecoration(
        color: quiet ? AppColors.surface : stop.tint,
        borderRadius: BorderRadius.circular(quiet ? AppRadius.lg : AppRadius.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<String>(
        future: _photo,
        builder: (context, snapshot) {
          final url = snapshot.data ?? '';
          if (url.isEmpty) return quiet ? _quietIllustration() : _illustration();
          // 가게 이름은 옆에 따로 보여 주므로 사진 위에는 쓰지 않는다.
          return Image.network(
            url,
            // 웹: 카카오 사진 서버는 CORS가 없어 <img>로 그린다 (2026-12-10)
            webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
            headers: GooglePlacesService.imageHeaders(url),
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => quiet ? _quietIllustration() : _illustration(),
          );
        },
      ),
    );
  }

  /// 사진이 없을 때 (일정 상세): 회색 바탕에 업종 아이콘 하나
  Widget _quietIllustration() {
    return Center(
      child: Icon(_iconForStop(stop.category), size: 26, color: AppColors.textTertiary),
    );
  }

  /// 사진이 없을 때의 업종 그림 (기존 디자인)
  Widget _illustration() {
    return Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -8,
            bottom: -12,
            child: Icon(
              _iconForStop(stop.category),
              size: 68,
              color: Colors.white.withOpacity(0.52),
            ),
          ),
          Center(child: Text(stop.emoji, style: const TextStyle(fontSize: 30))),
        ],
    );
  }

  IconData _iconForStop(String category) {
    if (category.contains('카페') || category.contains('베이커리')) return Icons.local_cafe_rounded;
    if (category.contains('공원') || category.contains('산책')) return Icons.park_rounded;
    if (category.contains('시장')) return Icons.storefront_rounded;
    if (category.contains('활동') || category.contains('체험') || category.contains('공방')) {
      return Icons.local_activity_rounded;
    }
    return Icons.restaurant_rounded;
  }
}

/// 일정 탭에 보여 줄 코스가 없을 때의 안내 (제목, 설명)
/// 2026-11-25 사용 테스트 G15: 다른 날에 일정이 있어도 빈 날을 누르면 "아직 저장된 일정이 없어요"가 나왔다.
/// 그 안내는 일정이 정말 하나도 없을 때만 쓰고, 그 날만 비었으면 그 날이 비었다고 알려 준다.
/// - [hasAnySchedule]: 저장된 일정이 하나라도 있는지 (지난 일정 포함)
/// - [showAll]: '전체 보기'(다가오는 일정 모아 보기)인지
/// - [pastDay]: 달력에서 고른 날이 오늘보다 앞인지
/// - [hasUpcoming]: 다가오는 일정이 있는지
@visibleForTesting
({String title, String body}) scheduleEmptyMessage({
  required bool hasAnySchedule,
  required bool showAll,
  required bool pastDay,
  required bool hasUpcoming,
}) {
  // 일정이 정말 하나도 없을 때: 예전 안내 그대로
  if (!hasAnySchedule) {
    return (
      title: !showAll && pastDay ? '지난 일정이 없어요' : '아직 저장된 일정이 없어요',
      body: '마음에 드는 코스를 저장하고\n약속을 한곳에서 관리해보세요.',
    );
  }
  // 전체 보기가 비었다 = 지난 일정만 있다
  if (showAll) {
    return (
      title: '다가오는 일정이 없어요',
      body: '지난 일정은 달력에서 그 날짜를 누르면 볼 수 있어요.',
    );
  }
  // 다른 날에는 일정이 있다
  return (
    title: pastDay ? '이 날은 저장된 코스가 없어요' : '이 날은 예정된 코스가 없어요',
    body: hasUpcoming
        ? "'전체 보기'를 누르면\n다가오는 일정을 모아 볼 수 있어요."
        // 2026-12-09 A안: 달력이 일정 있는 날을 숫자 아래 주황 점으로 보여 준다 (11/26~12/8에는 연한 주황 동그라미)
        : '달력에서 주황 점이 있는 날짜를 누르면\n저장한 코스를 볼 수 있어요.',
  );
}

class _EmptyScheduleState extends StatelessWidget {
  /// 보여 줄 안내 ([scheduleEmptyMessage])
  final ({String title, String body}) message;
  const _EmptyScheduleState({required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: const BoxDecoration(color: _SchedulePalette.peach, shape: BoxShape.circle),
              child: const Icon(Icons.calendar_month_rounded, size: 34, color: _SchedulePalette.primary),
            ),
            const SizedBox(height: 16),
            Text(
              message.title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _SchedulePalette.text),
            ),
            const SizedBox(height: 7),
            Text(
              message.body,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleDetailScreen extends StatefulWidget {
  final _DemoSchedule schedule;
  final VoidCallback onChanged;
  final Future<void> Function() onDelete;

  const _ScheduleDetailScreen({
    required this.schedule,
    required this.onChanged,
    required this.onDelete,
  });

  @override
  State<_ScheduleDetailScreen> createState() => _ScheduleDetailScreenState();
}

class _ScheduleDetailScreenState extends State<_ScheduleDetailScreen> with RestorableScreen<_ScheduleDetailScreen> {
  _DemoSchedule get schedule => widget.schedule;

  // 웹: 네이버 지도·카카오맵에 다녀오는 사이 사파리가 페이지를 다시 열어도 이 일정으로 돌아오게.
  // 되살릴 때는 일정 탭이 이 id로 다시 연다 (ScheduleScreen.openRequest, services/screen_restore.dart)
  @override
  String get restoreKind => 'schedule';

  @override
  Map<String, dynamic> restoreData() => {'id': schedule.id};

  /// 장소를 누르면 추천 코스 목록과 같은 장소 정보 화면을 연다.
  /// 예약하고 가야 할 곳이면 [예약 필수]·[예약 추천] 표시 (누르면 네이버 지도·카카오맵 예약 안내). 아니면 null
  Widget? _reservationNote(_DemoStop stop) {
    final hint = stop.reservation;
    if (hint == null) return null;
    return Align(
      alignment: Alignment.centerLeft,
      child: ReservationChip(
        hint: hint,
        onTap: () => showReservationSheet(
          context,
          hint: hint,
          name: stop.name,
          address: stop.location,
          placeUrl: stop.placeUrl,
          lat: stop.y,
          lng: stop.x,
        ),
      ),
    );
  }

  void _openPlace(int index) {
    final stop = schedule.stops[index];
    final kind = CourseApiService.stopKinds[stop.category];
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlaceDetailScreen(
          index: index,
          reviewContext: schedule.reviewContext,
          stop: CourseStop(
            category: stop.category,
            timeRange: stop.timeRange,
            name: stop.name,
            info: '${stop.category} · ${stop.location}',
            icon: kind?.$2 ?? Icons.place,
            color: kind?.$3 ?? _SchedulePalette.primary,
            x: stop.x,
            y: stop.y,
            placeUrl: stop.placeUrl,
            reason: stop.reason,
            googlePlaceId: stop.googlePlaceId,
            // 2026-12-07 예약 권장 표시: 장소 정보 화면의 [예약하고 가세요] 상자
            verified: stop.reservation?.label ?? '',
          ),
        ),
      ),
    );
  }

  // ── 일정 공유 (글로 보내기, 받는 사람은 앱 없이 읽기만) ──

  /// 어느 지도 링크로 보낼지 고른 뒤 휴대폰 공유 창을 띄운다.
  Future<void> _share() async {
    final map = await showModalBottomSheet<_ShareMap>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  '어떻게 보낼까요?',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 8),
              // 2026-12-07 카톡 코스 카드 (docs/specs/share.md): 받은 사람은 앱이나 웹에서 코스 전체를 본다
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded, color: _SchedulePalette.primary),
                title: const Text('카카오톡 코스 카드', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('장소 순서가 카드로 가요. 누르면 코스 전체가 열려요'),
                onTap: () => Navigator.of(context).pop(_ShareMap.card),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text('글로 보내기 (지도 링크)', style: TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText)),
              ),
              ListTile(
                leading: const Icon(Icons.map_outlined, color: _SchedulePalette.primary),
                title: const Text('카카오맵', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('가게 화면이 바로 열려요'),
                onTap: () => Navigator.of(context).pop(_ShareMap.kakao),
              ),
              ListTile(
                leading: const Icon(Icons.map_outlined, color: _SchedulePalette.mintDark),
                title: const Text('네이버 지도', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('가게 이름으로 검색해서 열려요'),
                onTap: () => Navigator.of(context).pop(_ShareMap.naver),
              ),
            ],
          ),
        ),
      ),
    );
    if (map == null || !mounted) return;

    if (map == _ShareMap.card) {
      // 카카오톡이 없으면 글(장소 링크 + 코스 보기 링크)로 보낸다
      await CourseShareService.share(_sharedCourse());
      return;
    }
    await SharePlus.instance.share(
      ShareParams(text: _shareText(map), subject: schedule.title),
    );
  }

  /// 카톡 코스 카드에 담을 코스 (사진·후기·참여자 이름은 담지 않는다)
  SharedCourse _sharedCourse() => SharedCourse(
        title: schedule.title,
        date: schedule.date,
        start: schedule.startTime,
        end: schedule.endTime,
        meeting: schedule.meetingLocation?.displayName ?? '',
        stops: [
          for (final stop in schedule.stops)
            SharedStop(
              name: stop.name,
              category: stop.category,
              time: stop.timeRange.replaceAll(' ', ''),
              placeId: SharedStop.placeIdOf(stop.placeUrl),
              area: SharedStop.areaFromAddress(stop.location),
              lat: stop.y,
              lng: stop.x,
            ),
        ],
      );

  /// 예:
  /// [Co:urse] 11/2(토) 18:00 ~ 22:00
  /// 만나는 곳: 경복궁역
  ///
  /// 1. 토속촌삼계탕 (식사) 18:00~19:30
  ///    https://place.map.kakao.com/...
  String _shareText(_ShareMap map) {
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final date = schedule.date;
    final buffer = StringBuffer(
      '[Co:urse] ${date.month}/${date.day}(${weekdays[date.weekday - 1]}) '
      '${schedule.startTime} ~ ${schedule.endTime}\n',
    );

    final meeting = schedule.meetingLocation;
    if (meeting != null) buffer.writeln('만나는 곳: ${meeting.displayName}');

    for (var i = 0; i < schedule.stops.length; i++) {
      final stop = schedule.stops[i];
      final time = stop.timeRange.replaceAll(' ', '');
      buffer
        ..writeln()
        ..writeln('${i + 1}. ${stop.name} (${stop.category}) $time')
        ..writeln('   ${map == _ShareMap.kakao ? _kakaoLink(stop) : _naverLink(stop)}');
    }
    return buffer.toString().trimRight();
  }

  /// 저장된 가게 링크 → 좌표로 핀 찍기 → 이름 검색 순서로 쓴다.
  String _kakaoLink(_DemoStop stop) {
    if (stop.placeUrl.isNotEmpty) return stop.placeUrl;
    final name = Uri.encodeComponent(stop.name.replaceAll(',', ' '));
    if (stop.x != null && stop.y != null) {
      return 'https://map.kakao.com/link/map/$name,${stop.y},${stop.x}';
    }
    return 'https://map.kakao.com/link/search/$name';
  }

  /// 네이버 지도는 가게 번호를 얻을 공식 방법이 없어서 '가게 이름 + 구'로 검색한다.
  String _naverLink(_DemoStop stop) {
    final words = stop.location.split(' ');
    // 주소 첫 단어(서울, 경기 등)를 뺀 첫 시·군·구 (예: 서울 종로구 → 종로구, 경기 성남시 → 성남시)
    final district = words.skip(1).firstWhere(
      (w) => w.endsWith('구') || w.endsWith('군') || w.endsWith('시'),
      orElse: () => '',
    );
    final query = district.isEmpty ? stop.name : '${stop.name} $district';
    return 'https://map.naver.com/p/search/${Uri.encodeComponent(query)}';
  }

  // ── 장소 사이 도보 거리/시간 ─────────────────────────────
  final KakaoLocalService _kakaoLocalService = KakaoLocalService();
  final TmapService _tmapService = TmapService();
  List<_WalkInfo?> _walkSegments = [];

  // ── 실제 지도(TMAP)에 쓰는 데이터 ─────────────────────────
  List<_LatLng?> _stopCoords = [];
  List<List<(double, double)>> _routePaths = []; // 구간별 경로 (경도, 위도)
  int _mapAttempt = 0; // 지도 '다시 시도' 횟수 (지도 위젯을 새로 만들 때 쓴다)
  bool _isLoadingWalk = true;

  /// 2026-11-24 버그 점검 L13: 경로 계산 실행 번호. 계산이 겹치면 마지막 계산 결과만 쓴다.
  int _walkRun = 0;

  // ── 탈것 구간 (2026-12-05 이동 수단: 대중교통·택시·자차, 시안 v17 '일정 상세') ──
  final RideLegService _rideService = RideLegService();

  /// 구간마다(i → i+1) 탈것 구간인지. 저장하지 않고 열 때마다 정한다 (코스를 만들 때와 같은 규칙, RideLegs.isRide)
  List<bool> _rideFlags = [];

  /// 탈것 구간의 시간·요금·노선·주차장 (잰 값, 못 재면 어림값). 걷는 구간은 null. 잰 값은 저장하지 않는다 (카카오 약관)
  List<RideLegInfo?> _rideLegs = [];

  /// 자차: 1번 근처에 처음 세울 주차장 (못 찾았으면 null)
  ParkingLot? _startLot;

  /// 만나는 곳 → 1번을 탈것으로 가는지 (탐색 '다른 동네'에서 고른 가게, RideLegs.rideToFirst, 2026-12-09)
  bool _startRide = false;

  /// 만나는 곳 → 1번 탈것 구간 (잰 값, 못 재면 어림값)
  RideLegInfo? _startLeg;

  bool get _car => schedule.transportMode == TransportMode.car;
  bool get _hasRide => _rideFlags.contains(true);

  @override
  void initState() {
    super.initState();
    // 혼자 코스는 바로 내 일정 편집. 모임 일정은 모임을 읽어 방장인지 본다 (2026-12-08 B안)
    if (schedule.groupSessionId.isEmpty) {
      _editRole = ScheduleEditRole.personal;
    } else {
      _loadEditRole();
    }
    _loadWalkingSegments();
  }

  // ── 모임 일정의 연필 (2026-12-08 B안: 확정 뒤에는 방장만 모두의 코스를 고친다) ──

  /// 이 일정의 코스를 누가 고치는지. 모임 일정이면 모임을 읽기 전까지 null (읽는 중이거나 못 읽음)
  ScheduleEditRole? _editRole;
  bool _roleLoading = false;

  /// 방장 이름 (친구 화면 안내 한 줄에 쓴다. 못 읽으면 빈 문자열)
  String _hostName = '';

  /// 예전 방식(후보 투표)으로 정한 모임: 확정 뒤에도 친구가 모임 화면에서 수정 요청을 올린다
  bool _voteFlowGroup = false;

  /// 연필(일정 편집)을 보여 줄지: 친구에게는 없다. 모임을 읽는 동안에는 잠깐 숨기고, 못 읽었으면 보여 줘서 누를 때 다시 읽는다.
  bool get _showEditButton => _editRole != ScheduleEditRole.friend && !(_editRole == null && _roleLoading);

  /// 친구 일정 화면에서 연필 대신 보이는 한 줄
  String get _friendEditHint => _voteFlowGroup
      ? '코스는 모임 화면에서 다 같이 고쳐요'
      : _hostName.isEmpty
          ? '코스는 방장이 고쳐요'
          : '코스는 방장 $_hostName님이 고쳐요';

  /// 모임을 읽어 방장인지 친구인지 정한다. 못 읽으면 null.
  /// initState에서도 부르므로 읽기 시작할 때는 setState 없이 표시만 한다.
  Future<ScheduleEditRole?> _loadEditRole() async {
    _roleLoading = true;
    try {
      final service = GroupService();
      final session = await service.loadSession(schedule.groupSessionId);
      final role = ScheduleEditRole.of(
        session: session,
        scheduleCourseId: schedule.courseId,
        userId: service.currentUserId,
      );
      var hostName = '';
      if (role == ScheduleEditRole.friend && session != null) {
        try {
          final members = await service.loadMembers(session.id);
          hostName = members.where((m) => m.userId == session.hostId).firstOrNull?.nickname ?? '';
        } catch (e) {
          debugPrint('일정 편집: 방장 이름 불러오기 실패 $e');
        }
      }
      if (mounted) {
        setState(() {
          _editRole = role;
          _hostName = hostName;
          _voteFlowGroup = session != null && !session.opinionFlow;
          _roleLoading = false;
        });
      }
      return role;
    } catch (e) {
      debugPrint('일정 편집: 모임 정보 불러오기 실패 $e');
      if (mounted) setState(() => _roleLoading = false);
      return null;
    }
  }

  /// 인접한 장소끼리 도보 거리/시간을 계산합니다.
  /// 1) Firestore 에 저장된 좌표를 사용하고, 없으면(예전 코스) 카카오 검색으로 좌표를 찾습니다.
  /// 2) TMAP 보행자 경로 API 로 실제 도보 거리/시간을 조회합니다.
  /// 3) TMAP 키가 없거나 실패하면 직선거리 기반 추정치로 대체합니다.
  Future<void> _loadWalkingSegments() async {
    final run = ++_walkRun;
    final stops = schedule.stops;
    if (stops.isEmpty) {
      if (mounted && run == _walkRun) setState(() => _isLoadingWalk = false);
      return;
    }

    final coords = await Future.wait(stops.map((stop) async {
      if (stop.x != null && stop.y != null) return _LatLng(stop.y!, stop.x!);
      return _resolveCoordinate(stop);
    }));

    // 탈것 구간: 이동 방법이 탈것이고 걸어서 기준(15분, 피하면 10분)이 넘는 구간. 걷는 길(TMAP)과 함께 잰다.
    final mode = schedule.transportMode;
    (double, double)? point(int i) => coords[i] == null ? null : (coords[i]!.lng, coords[i]!.lat);
    // 다른 동네 가게(1번)까지 탈것으로 가는 코스: 만나는 곳 → 1번이 탈것 구간이고, 장소 사이는 걷는다 (탈것은 한 코스에 한 번)
    final meeting = schedule.meetingLocation;
    final meetingPoint = meeting == null ? null : (meeting.x, meeting.y);
    final startRide = coords.isNotEmpty &&
        RideLegs.rideToFirst(ridesToStart: schedule.ridesToStart, meeting: meetingPoint, first: point(0));
    final flags = [
      for (var i = 0; i < coords.length - 1; i++)
        !startRide && RideLegs.isRide(mode, schedule.walkLimit, point(i), point(i + 1)),
    ];
    final carStart = mode == TransportMode.car && coords.isNotEmpty && !startRide ? point(0) : null;
    final meetAt = _meetAt;
    RideLegInfo? startLeg;
    final startMeasuring = !startRide
        ? Future<void>.value()
        : _rideService
            .measure(mode: mode, from: meetingPoint!, to: point(0)!, departAt: meetAt)
            .then((info) => startLeg = info);
    final legs = List<RideLegInfo?>.filled(flags.length, null);
    final measuring = Future.wait([
      for (var i = 0; i < flags.length; i++)
        if (flags[i])
          _rideService
              .measure(
                mode: mode,
                from: point(i)!,
                to: point(i + 1)!,
                departAt: RideLegService.departAt(schedule.date, stops[i].timeRange),
                carNear: carStart,
              )
              .then((info) => legs[i] = info),
    ]);
    final startLot = carStart == null ? Future<ParkingLot?>.value(null) : _rideService.startParking(carStart);

    final segments = <_WalkInfo?>[];
    final paths = <List<(double, double)>>[];
    // 탈것 구간 i → paths 안 자리 (좌표 없는 구간은 paths에 안 들어가서 i와 자리가 다를 수 있다)
    final ridePathAt = <int, int>{};
    // TMAP 은 동시 요청이 많으면 거절될 수 있어 순서대로 호출합니다.
    for (var i = 0; i < coords.length - 1; i++) {
      final from = coords[i];
      final to = coords[i + 1];
      if (from == null || to == null) {
        segments.add(null);
        continue;
      }

      final estimate = _WalkInfo.between(from, to);
      final straightLine = [(from.lng, from.lat), (to.lng, to.lat)];
      // 탈것 구간은 걷지 않으니 TMAP 을 부르지 않는다. 지도에는 대중교통으로 잰 실제 길을 그리고
      // (아래 measuring 뒤에 바꿔 넣음), 못 쟀거나 택시·자차면 두 장소를 직선으로 잇는다.
      if (flags[i]) {
        segments.add(null);
        ridePathAt[i] = paths.length;
        paths.add(straightLine);
        continue;
      }
      // 가까운 구간(직선 300m, 어림값 390m 미만)은 API 를 호출하지 않고 추정치를 사용합니다.
      // 추천·저장 화면(WalkInfo.routeAll)과 같은 기준이라 같은 구간이 화면마다 같은 숫자로 나옵니다.
      // (2026-11-25 발표회: TMAP 무료 한도를 아끼려고 50m → 추천 엔진 기준과 같게)
      // 2026-12-10: 지도에는 가까운 구간도 실제 걷는 길을 그린다 (직선이라 이상하다는 지적). 숫자는 위 기준대로 어림값을 쓰고,
      // 길은 TMAP에 묻는다 (같은 구간은 24시간 기억해서 다시 묻지 않는다). 못 받으면 직선.
      if (estimate.meters < CourseApiService.shortWalkMeters * 1.3) {
        segments.add(estimate);
        final near = await _tmapService.pedestrianRoute(
          startX: from.lng,
          startY: from.lat,
          endX: to.lng,
          endY: to.lat,
          startName: stops[i].name,
          endName: stops[i + 1].name,
        );
        paths.add(near != null && near.path.length >= 2 ? near.path : straightLine);
        continue;
      }

      final route = await _tmapService.pedestrianRoute(
        startX: from.lng,
        startY: from.lat,
        endX: to.lng,
        endY: to.lat,
        startName: stops[i].name,
        endName: stops[i + 1].name,
      );
      segments.add(route == null ? estimate : _WalkInfo.fromRoute(route));
      // 지도에는 실제 경로를 그리고, 경로가 없으면 두 장소를 직선으로 잇습니다.
      paths.add(route != null && route.path.length >= 2 ? route.path : straightLine);
    }

    ParkingLot? lot;
    try {
      await measuring;
      await startMeasuring;
      lot = await startLot;
    } catch (e) {
      debugPrint('탈것 구간 재기 실패: $e');
    }
    if (startRide && startLeg == null) {
      startLeg = _rideService.estimate(mode: mode, from: meetingPoint!, to: point(0)!, departAt: meetAt);
    }
    // 못 잰 구간은 어림값
    for (var i = 0; i < flags.length; i++) {
      if (flags[i] && legs[i] == null) {
        legs[i] = _rideService.estimate(
          mode: mode,
          from: point(i)!,
          to: point(i + 1)!,
          departAt: RideLegService.departAt(schedule.date, stops[i].timeRange),
        );
      }
    }
    // 대중교통 구간은 카카오 길찾기가 준 실제 길로 (2026-12-07: 직선이라 이상하다는 지적)
    for (final entry in ridePathAt.entries) {
      final path = legs[entry.key]?.path ?? const [];
      if (path.length >= 2) paths[entry.value] = path;
    }

    // 그사이 코스를 고쳐 다시 계산하기 시작했으면 옛 장소의 결과는 버린다.
    if (!mounted || run != _walkRun) return;
    setState(() {
      _walkSegments = segments;
      _stopCoords = coords;
      _routePaths = paths;
      _rideFlags = flags;
      _rideLegs = legs;
      _startLot = lot;
      _startRide = startRide;
      _startLeg = startLeg;
      _isLoadingWalk = false;
    });
  }

  /// 상단 지도 영역.
  /// 좌표 계산 중에는 로딩 화면, 좌표가 하나도 없으면 기존 그림 지도를 보여줍니다.
  Widget _buildRouteMap() {
    // 2026-12-10: 예전엔 그림 지도(_RouteMapPreview)를 대신 보여 줬는데, 진짜 지도처럼 보이지만 위치가 엉뚱해서 오류처럼 보였다.
    // 지도를 못 띄우면 '다시 시도' 상자를 보여 주고, 누르면 좌표·길을 처음부터 다시 구한다.
    final fallback = _MapRetryBox(
      height: _mapHeight,
      bottomInset: _sheetOverlap,
      onRetry: () {
        setState(() {
          _isLoadingWalk = true;
          _mapAttempt++;
        });
        _loadWalkingSegments();
      },
    );

    if (_isLoadingWalk) {
      return const SizedBox(
        height: _mapHeight,
        width: double.infinity,
        child: ColoredBox(
          color: AppColors.surface,
          child: Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: _SchedulePalette.primary),
            ),
          ),
        ),
      );
    }

    final mapStops = <TmapMapStop>[
      for (var i = 0; i < schedule.stops.length && i < _stopCoords.length; i++)
        if (_stopCoords[i] != null)
          TmapMapStop(
            number: i + 1,
            name: schedule.stops[i].name,
            lat: _stopCoords[i]!.lat,
            lng: _stopCoords[i]!.lng,
          ),
    ];
    if (mapStops.isEmpty) return fallback;

    return TmapRouteMap(
      // 다시 시도하면 지도를 새로 만든다
      key: ValueKey(_mapAttempt),
      stops: mapStops,
      routes: _routePaths,
      fallback: fallback,
      height: _mapHeight,
      // 아래쪽은 흰 시트가 덮으므로 지도는 그 위에서 끝낸다 (TMAP 로고·축척이 가려지지 않게)
      coveredBottom: _sheetOverlap,
      // 위쪽 떠 있는 버튼 아래로 핀이 오게 맞춘다 (멀리 떨어진 장소 핀이 뒤로 버튼에 가리지 않게)
      coveredTop: _floatingTop + _FloatingCircle.size,
    );
  }

  /// 장소 이름(키워드)으로 먼저 찾고, 주소가 일치하는 결과를 우선 사용합니다.
  /// 실패하면 저장된 주소로 다시 검색합니다.
  Future<_LatLng?> _resolveCoordinate(_DemoStop stop) async {
    final address = stop.location.trim();

    try {
      final places = await _kakaoLocalService.searchKeyword(stop.name, size: 5);
      if (places.isNotEmpty) {
        var best = places.first;
        for (final place in places) {
          final sameAddress = address.isNotEmpty &&
              (place.roadAddressName == address || place.addressName == address);
          if (sameAddress || place.name == stop.name) {
            best = place;
            if (sameAddress) break;
          }
        }
        if (best.x != 0 && best.y != 0) return _LatLng(best.y, best.x);
      }
    } catch (e) {
      debugPrint('도보 거리: 키워드 검색 실패 (${stop.name}) $e');
    }

    if (address.isEmpty) return null;
    try {
      final results = await _kakaoLocalService.searchAddress(address);
      if (results.isNotEmpty && results.first.x != 0 && results.first.y != 0) {
        return _LatLng(results.first.y, results.first.x);
      }
    } catch (e) {
      debugPrint('도보 거리: 주소 검색 실패 ($address) $e');
    }
    return null;
  }

  bool _openingEditor = false;

  /// 예정된 일정의 코스를 추천 코스 편집 화면에서 고친다. (다시 추천·직접 찾기·삭제·순서 바꾸기)
  /// 저장하면 이 일정이 고친 코스를 가리키게 되고, 화면도 바로 새 코스로 바뀐다.
  /// 모임 일정은 방장만 모두의 코스를 고친다 (2026-12-08 B안, [_editGroupCourse]). 친구는 연필이 없다.
  Future<void> _editCourse() async {
    if (_openingEditor) return;
    var role = _editRole;
    if (role == null) {
      // 화면을 열 때 모임을 못 읽었으면 지금 다시 읽는다
      setState(() => _openingEditor = true);
      role = await _loadEditRole();
      if (!mounted) return;
      setState(() => _openingEditor = false);
      if (role == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('모임 정보를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.')),
        );
        return;
      }
    }
    switch (role) {
      case ScheduleEditRole.friend:
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_friendEditHint)));
        return;
      case ScheduleEditRole.host:
        return _editGroupCourse();
      case ScheduleEditRole.personal:
        break;
    }
    setState(() => _openingEditor = true);

    CourseFlowData? data;
    RecommendedCourse? course;
    try {
      final flow = schedule.courseId.isEmpty
          ? CourseFlowData(mode: FlowMode.solo)
          : await FirestoreService().loadCourseFlowData(schedule.courseId);
      // 시간은 코스를 만들 때가 아니라 지금 일정 기준 (날짜·시간을 바꿨을 수 있다)
      final start = _parseTime(schedule.startTime);
      final end = _parseTime(schedule.endTime);
      var minutes = (end.hour * 60 + end.minute) - (start.hour * 60 + start.minute);
      if (minutes <= 0) minutes += 24 * 60;
      flow
        ..date = schedule.date
        ..startTime = start
        ..durationHours = (minutes / 60).round().clamp(1, 12);
      flow.meetingLocation ??= schedule.meetingLocation;
      data = flow;
      course = await _courseForEditing();
    } catch (e) {
      debugPrint('일정 편집: 코스 불러오기 실패 $e');
    }
    if (!mounted) return;
    setState(() => _openingEditor = false);
    if (data == null || course == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('코스를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.')),
      );
      return;
    }

    final edited = await Navigator.of(context).push<RecommendedCourse>(
      MaterialPageRoute(
        builder: (_) => ApiCourseRecommendScreen(
          data: data!,
          isAlternate: false,
          preloaded: Future.value(course),
          editScheduleId: schedule.id,
          // 직접 바꾼 제목은 장소를 고쳐도 그대로 둔다
          keepTitle: schedule.titleEdited,
        ),
      ),
    );
    if (edited == null || !mounted) return;

    _showNewCourse(
      title: edited.headerTitle.replaceAll('\n', ' '),
      stops: [for (final stop in edited.stops) _DemoStop.fromCourseStop(stop)],
    );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('일정을 수정했어요.')),
    );
  }

  /// 고친 코스로 화면을 바꾸고 길을 다시 잰다
  void _showNewCourse({required String title, bool? titleEdited, required List<_DemoStop> stops}) {
    setState(() {
      schedule.title = title;
      if (titleEdited != null) schedule.titleEdited = titleEdited;
      schedule.stops = stops;
      _walkSegments = [];
      _stopCoords = [];
      _routePaths = [];
      _rideFlags = [];
      _rideLegs = [];
      _startLot = null;
      _startRide = false;
      _startLeg = null;
      _isLoadingWalk = true;
    });
    widget.onChanged();
    _loadWalkingSegments();
  }

  /// 방장: 모두의 코스를 고친다 (2026-12-08 B안). 모임 화면의 [코스 고치기]와 같은 재료(모두의 취향·못 먹는 것·
  /// 가장 낮은 예산)로 다시 추천하고 같은 저장(방장은 바로 반영)을 써서, 친구 일정도 같이 바뀌고 알림이 간다.
  /// 저장하면 합쳐진 코스(새 번호 장소·다시 지은 이름)를 목록과 같은 방법으로 다시 읽어 이 화면을 바꾼다.
  Future<void> _editGroupCourse() async {
    setState(() => _openingEditor = true);
    var saved = false;
    try {
      final service = GroupService();
      // 화면을 연 때가 아니라 지금 모임을 읽는다 (그사이 바뀐 코스 위에서 고쳐야 겹치지 않는다)
      final session = await service.loadSession(schedule.groupSessionId);
      final me = service.currentUserId;
      final role = ScheduleEditRole.of(session: session, scheduleCourseId: schedule.courseId, userId: me);
      if (session == null || role != ScheduleEditRole.host) {
        // 그사이 방장이 바뀌었거나 모임이 지워졌다: 바뀐 대로 다시 정한다
        if (!mounted) return;
        setState(() {
          _editRole = role;
          _voteFlowGroup = session != null && !session.opinionFlow;
          _openingEditor = false;
        });
        if (role == ScheduleEditRole.friend) _loadEditRole(); // 새 방장 이름
        return _editCourse();
      }
      final members = await service.loadMembers(session.id);
      if (!mounted) return;
      saved = await openHostCourseEditor(
        context,
        session: session,
        friendNames: [
          for (final m in members)
            if (m.userId != me) m.nickname,
        ],
        onLoaded: () {
          if (mounted) setState(() => _openingEditor = false);
        },
      );
    } catch (e) {
      debugPrint('일정 편집: 모임 코스 불러오기 실패 $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('코스를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.')),
        );
      }
    }
    if (!mounted) return;
    setState(() => _openingEditor = false);
    if (!saved) return;

    SavedScheduleRecord? record;
    try {
      record = await FirestoreService().loadScheduleRecord(schedule.id);
    } catch (e) {
      debugPrint('일정 다시 불러오기 실패: $e');
    }
    if (!mounted) return;
    if (record != null) {
      final fresh = _DemoSchedule.fromSavedRecord(record);
      _showNewCourse(title: fresh.title, titleEdited: fresh.titleEdited, stops: fresh.stops);
    } else {
      // 다시 못 읽어도 일정 목록은 장소가 바뀌면 스스로 새로 읽는다
      widget.onChanged();
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('모두의 코스를 고쳤어요. 친구들 일정도 같이 바뀌어요.')),
    );
  }

  /// 저장된 장소들을 편집 화면에 넘길 코스로 바꾼다. 사진·평점은 일정 카드와 같은 곳(Google)에서 가져온다.
  Future<RecommendedCourse> _courseForEditing() async {
    final placeInfo = PlaceInfoService();
    final stops = await Future.wait(schedule.stops.map((stop) async {
      final kind = CourseApiService.stopKinds[stop.category];
      final base = CourseStop(
        category: stop.category,
        timeRange: stop.timeRange,
        name: stop.name,
        // 업종을 알면 업종으로 (장소를 고쳐 코스 이름을 다시 지을 때 "공원 → 산책"처럼 느낌 말을 고른다)
        info: [stop.kind.isNotEmpty ? stop.kind : stop.category, stop.location, stop.distance]
            .where((s) => s.isNotEmpty)
            .join(' · '),
        icon: kind?.$2 ?? Icons.place,
        color: kind?.$3 ?? _SchedulePalette.primary,
        x: stop.x,
        y: stop.y,
        placeUrl: stop.placeUrl,
        reason: stop.reason,
        googlePlaceId: stop.googlePlaceId,
      );
      try {
        final info = await placeInfo.lookupStopResolving(base, address: stop.location);
        if (info == null) return base;
        return CourseStop(
          category: base.category,
          timeRange: base.timeRange,
          name: base.name,
          info: base.info,
          icon: base.icon,
          color: base.color,
          x: base.x,
          y: base.y,
          placeUrl: base.placeUrl,
          reason: base.reason,
          photoUrl: placeInfo.photoUrlOf(info),
          rating: info.rating,
          ratingCount: info.userRatingCount,
          googlePlaceId: base.googlePlaceId.isEmpty ? info.id : base.googlePlaceId,
        );
      } catch (_) {
        return base;
      }
    }));

    return RecommendedCourse(
      headerTitle: schedule.title,
      estimatedDuration: _durationLabel(schedule.startTime, schedule.endTime),
      detail: const PlaceDetail(
        category: '',
        rating: 0,
        reviewCount: 0,
        description: '',
        hours: '',
        menu: '',
        priceRange: '',
        facility: '',
        icon: Icons.place,
        color: _SchedulePalette.primary,
      ),
      detailStopIndex: -1,
      stops: stops,
      aiGenerated: true,
    );
  }

  Future<void> _editSchedule() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: schedule.date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: '약속 날짜 선택',
      cancelText: '취소',
      confirmText: '선택',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(primary: _SchedulePalette.primary),
        ),
        child: child!,
      ),
    );
    if (pickedDate == null || !mounted) return;

    final start = _parseTime(schedule.startTime);
    final pickedStart = await showWheelTimePicker(
      context: context,
      initialTime: start,
      title: '시작 시간',
      date: pickedDate,
    );
    if (pickedStart == null || !mounted) return;

    final end = _parseTime(schedule.endTime);
    final pickedEnd = await showWheelTimePicker(
      context: context,
      initialTime: end,
      title: '종료 시간',
      date: pickedDate,
    );
    if (pickedEnd == null || !mounted) return;

    final newDate = DateTime(pickedDate.year, pickedDate.month, pickedDate.day);
    final newStartTime = _formatTime(pickedStart);
    final newEndTime = _formatTime(pickedEnd);

    try {
      await FirestoreService().updateSchedule(
        scheduleId: schedule.id,
        date: newDate,
        startTime: newStartTime,
        endTime: newEndTime,
      );
      if (!mounted) return;
      // 2026-11-24 버그 점검 M23: 장소별 시간도 시작 시각을 옮긴 만큼 같이 옮긴다 (공유 문구도 이 시간을 쓴다).
      // 지난 일정인지는 _DemoSchedule.isPast가 새 날짜·시간으로 다시 계산한다.
      final shift = SavedCoursePlace.minutesBetweenClocks(schedule.startTime, newStartTime);
      setState(() {
        schedule.date = newDate;
        schedule.startTime = newStartTime;
        schedule.endTime = newEndTime;
        schedule.stops = [for (final stop in schedule.stops) stop.shiftedBy(shift)];
      });
      widget.onChanged();
      // 탈것 구간은 출발 시각에 따라 차 막힘·택시 할증이 달라서 다시 잰다 (걷는 길은 TmapService가 기억해서 다시 부르지 않는다)
      if (_hasRide) _loadWalkingSegments();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('일정을 수정했어요.')),
      );
    } catch (e) {
      debugPrint('일정 수정 실패: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('일정을 수정하지 못했어요. 잠시 후 다시 시도해 주세요.')),
      );
    }
  }

  bool get _canStartNavigation => !_isLoadingWalk && _stopCoords.any((c) => c != null);

  /// 아래 [출발하기]: 자차는 처음 세울 주차장(없으면 1번)까지 운전 길찾기, 그 밖에는 도보 안내
  void _onStart() {
    // 다른 동네 가게(1번)까지 탈것으로 가면 그 길찾기를 연다 (2026-12-09)
    if (_startRide && _startLeg != null) {
      _openRide(-1);
      return;
    }
    if (_car && _driveToStart()) return;
    _startNavigation();
  }

  /// 만나는 곳에서 떠나는 시각 (일정 날짜 + 시작 시각)
  DateTime get _meetAt {
    final t = _parseTime(schedule.startTime);
    final d = schedule.date;
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  /// [index] → [index]+1 구간의 출발 장소. -1이면 만나는 곳 (만나는 곳 → 1번 탈것 구간)
  ({String name, double lat, double lng})? _legFrom(int index) {
    if (index >= 0) return _placeAt(index);
    final meeting = schedule.meetingLocation;
    return meeting == null ? null : (name: meeting.displayName, lat: meeting.y, lng: meeting.x);
  }

  /// [index] → [index]+1 탈것 구간 정보. -1이면 만나는 곳 → 1번
  RideLegInfo? _legInfo(int index) =>
      index < 0 ? _startLeg : (index < _rideLegs.length ? _rideLegs[index] : null);

  /// 좌표가 있는 장소만 모아 도보 안내 화면을 엽니다.
  /// 탈것 구간이 있으면 그 앞 장소까지만 걸어서 안내한다 (탈것 구간은 줄에 있는 길찾기 버튼으로).
  void _startNavigation() {
    final firstRide = _rideFlags.indexOf(true);
    final last = firstRide < 0 ? schedule.stops.length - 1 : firstRide;
    final stops = <WalkNavStop>[
      for (var i = 0; i <= last && i < schedule.stops.length && i < _stopCoords.length; i++)
        if (_stopCoords[i] != null)
          WalkNavStop(
            number: i + 1,
            name: schedule.stops[i].name,
            category: schedule.stops[i].category,
            lat: _stopCoords[i]!.lat,
            lng: _stopCoords[i]!.lng,
          ),
    ];
    if (stops.isEmpty) return;
    // 웹(아이폰 사파리): 내 방향(나침반) 권한은 누른 그 순간에 물어야 한다. 앱에서는 아무 일도 하지 않는다.
    requestCompassPermission();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WalkNavigationScreen(
          stops: stops,
          meetingLocation: schedule.meetingLocation,
          courseLines: firstRide < 0 || firstRide > _routePaths.length ? _routePaths : _routePaths.sublist(0, firstRide),
          onArrived: _recordArrival,
          onward: firstRide < 0 ? null : _onwardFrom(firstRide),
        ),
      ),
    );
  }

  /// [index]번 장소에서 떠나는 구간이 탈것 구간이면, 걸어서 [index]번에 도착했을 때 보여 줄 다음 이동.
  /// (2026-12-07: 카페에 도착하면 안내가 그냥 끝나서 다음은 대중교통이라는 걸 몰랐다)
  WalkNavOnward? _onwardFrom(int index) {
    if (index >= _rideFlags.length || !_rideFlags[index]) return null;
    final info = index < _rideLegs.length ? _rideLegs[index] : null;
    final next = index + 1 < _stopCoords.length ? _stopCoords[index + 1] : null;
    if (info == null || next == null || index + 1 >= schedule.stops.length) return null;
    final nextStop = schedule.stops[index + 1];
    final lines = [for (final r in info.rides) if (r.line.isNotEmpty) r.line];
    // 웹은 카카오 T 앱을 열 수 없어 카카오맵 길찾기를 연다 ([_openRoute])
    final buttonLabel = info.mode == TransportMode.taxi && !kIsWeb ? '카카오 T' : '카카오맵 길찾기';
    return WalkNavOnward(
      headline: info.headline,
      detail: [
        '${index + 2}번 ${schedule.stops[index + 1].name}까지',
        if (lines.isNotEmpty) lines.join(' → '),
      ].join(' · '),
      icon: RideStyle.iconOf(info),
      buttonLabel: buttonLabel,
      onOpen: () => _openRide(index),
      onShowSteps: info.steps.isEmpty ? null : (context) => _showSteps(context, index),
      stop: WalkNavStop(number: index + 2, name: nextStop.name, category: nextStop.category, lat: next.lat, lng: next.lng),
      path: info.path,
    );
  }

  // ── 탈것 구간 길 안내 (2026-12-05): 대중교통 카카오맵 · 택시 카카오 T · 자차 카카오맵·T맵, 걷는 구간 [걸어서 안내] ──

  /// [index]번 장소까지 걷는 길 안내 (탈것을 고른 코스의 걷는 구간마다). 출발 기본값은 앞 장소(1번이면 만나는 곳)이고,
  /// 안내 화면에서 [내 위치로]로 바꿀 수 있다.
  /// (2026-12-05 기기 확인: 출발을 넘기지 않아 1번 → 2번 안내가 홈 기준 위치에서 시작했다)
  void _walkTo(int index) {
    final c = index < _stopCoords.length ? _stopCoords[index] : null;
    if (c == null) return;
    final stop = schedule.stops[index];
    final previous = index > 0 ? _placeAt(index - 1) : null;
    final start = index == 0
        ? schedule.meetingLocation
        : previous == null
            ? null
            : SelectedLocation(
                displayName: previous.name,
                address: schedule.stops[index - 1].location,
                x: previous.lng,
                y: previous.lat,
              );
    requestCompassPermission(); // 웹(아이폰 사파리) 내 방향 권한 ([_startNavigation]과 같다)
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WalkNavigationScreen(
          stops: [WalkNavStop(number: index + 1, name: stop.name, category: stop.category, lat: c.lat, lng: c.lng)],
          meetingLocation: start,
          courseLines: index > 0 && index - 1 < _routePaths.length ? [_routePaths[index - 1]] : const [],
          onArrived: _recordArrival,
          onward: _onwardFrom(index),
        ),
      ),
    );
  }

  /// 앱 주소([app])를 열고, 앱이 없으면 웹 주소([web])를 연다. 둘 다 안 되면 [failMessage]
  /// 웹은 앱이 깔렸는지 알 수 없고 launchUrl이 늘 true라, 앱 주소(kakaomap:// 등)를 새 탭으로 열어
  /// '주소가 잘못됨'만 뜨고 웹 길찾기로 넘어가지 않았다 → 웹은 웹 주소만 연다 (2026-12-09 아이폰 사파리)
  Future<void> _openRoute(Uri app, {Uri? web, String failMessage = '길찾기를 열지 못했어요'}) async {
    for (final uri in [if (!kIsWeb) app, if (web != null) web]) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } catch (e) {
        debugPrint('길찾기 열기 실패 ($uri): $e');
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failMessage)));
  }

  /// 카카오맵 길찾기 앱 주소. [by]: CAR · PUBLICTRANSIT · FOOT. 출발을 비우면 지금 위치에서
  static Uri _kakaoMapApp(({double lat, double lng})? from, ({double lat, double lng}) to, String by) => Uri.parse(
        'kakaomap://route?${from == null ? '' : 'sp=${from.lat},${from.lng}&'}ep=${to.lat},${to.lng}&by=$by',
      );

  /// 카카오맵 길찾기 웹 주소. [by]: car · traffic · walk. 출발을 비우면 도착만 ('여기로 길찾기')
  static Uri _kakaoMapWeb(
    ({String name, double lat, double lng})? from,
    ({String name, double lat, double lng}) to,
    String by,
  ) {
    String place(({String name, double lat, double lng}) p) => '${Uri.encodeComponent(p.name)},${p.lat},${p.lng}';
    return Uri.parse(from == null
        ? 'https://map.kakao.com/link/to/${place(to)}'
        : 'https://map.kakao.com/link/by/$by/${place(from)}/${place(to)}');
  }

  /// 날씨를 볼 곳: 만나는 곳, 없으면(예전 코스) 좌표가 있는 첫 장소
  ({double lat, double lng})? get _weatherSpot {
    final meeting = schedule.meetingLocation;
    if (meeting != null) return (lat: meeting.y, lng: meeting.x);
    for (final stop in schedule.stops) {
      final x = stop.x;
      final y = stop.y;
      if (x != null && y != null) return (lat: y, lng: x);
    }
    return null;
  }

  /// 날씨를 볼 약속 시간 (한국 시각). 시작 시각을 모르면 null, 끝이 시작보다 이르면 자정을 넘긴 것
  (DateTime, DateTime)? get _weatherWindow {
    final start = SavedCoursePlace.clockMinutes(schedule.startTime);
    if (start == null) return null;
    final date = schedule.date;
    final from = DateTime(date.year, date.month, date.day, 0, start);
    var to = SavedScheduleRecord.endOf(date: date, startTime: schedule.startTime, endTime: schedule.endTime);
    if (!to.isAfter(from)) to = from.add(const Duration(hours: 1));
    return (from, to);
  }

  ({String name, double lat, double lng})? _placeAt(int index) {
    final c = index < _stopCoords.length ? _stopCoords[index] : null;
    return c == null ? null : (name: schedule.stops[index].name, lat: c.lat, lng: c.lng);
  }

  /// 자차: 처음 세울 주차장(못 찾았으면 1번)까지 운전 길찾기 (카카오맵). 열 곳이 없으면 false
  bool _driveToStart() {
    final lot = _startLot;
    final target = lot != null ? (name: lot.name, lat: lot.y, lng: lot.x) : _placeAt(0);
    if (target == null) return false;
    _openRoute(
      _kakaoMapApp(null, (lat: target.lat, lng: target.lng), 'CAR'),
      web: _kakaoMapWeb(null, target, 'car'),
    );
    return true;
  }

  /// [index] → [index]+1 탈것 구간 길찾기
  void _openRide(int index, {bool tmap = false}) {
    final from = _legFrom(index);
    final to = _placeAt(index + 1);
    final info = _legInfo(index);
    if (from == null || to == null || info == null) return;
    switch (info.mode) {
      case TransportMode.walk:
      case TransportMode.transit:
        final landing = info.kakaoMapUrl == null ? null : Uri.tryParse(info.kakaoMapUrl!);
        _openRoute(
          _kakaoMapApp((lat: from.lat, lng: from.lng), (lat: to.lat, lng: to.lng), 'PUBLICTRANSIT'),
          web: landing ?? _kakaoMapWeb(from, to, 'traffic'),
        );
      case TransportMode.taxi:
        // 카카오 T 앱이 없으면 카카오맵 자동차 길찾기 (택시 요금도 보인다)
        _openRoute(
          Uri.parse('kakaot://taxi?dest_lat=${to.lat}&dest_lng=${to.lng}&origin_lat=${from.lat}&origin_lng=${from.lng}'),
          web: _kakaoMapWeb(from, to, 'car'),
        );
      case TransportMode.car:
        // 세워 둔 차(처음 주차장)에서 도착 주차장까지. 못 찾은 곳은 장소 좌표로
        final start = info.carFrom == null ? from : (name: info.carFrom!.name, lat: info.carFrom!.y, lng: info.carFrom!.x);
        final end = info.carTo == null ? to : (name: info.carTo!.name, lat: info.carTo!.y, lng: info.carTo!.x);
        if (tmap) {
          final query = Uri(queryParameters: {'goalname': end.name, 'goalx': '${end.lng}', 'goaly': '${end.lat}'}).query;
          _openRoute(Uri.parse('tmap://route?$query'), failMessage: 'T맵 앱이 없어서 열지 못했어요');
        } else {
          _openRoute(
            _kakaoMapApp((lat: start.lat, lng: start.lng), (lat: end.lat, lng: end.lng), 'CAR'),
            web: _kakaoMapWeb(start, end, 'car'),
          );
        }
    }
  }

  /// [index] → [index]+1 대중교통 타는 법 아래 창 ([context]: 띄울 화면. 도보 안내 화면에서도 부른다)
  void _showSteps(BuildContext context, int index) {
    final info = _legInfo(index);
    if (info == null || index + 1 >= schedule.stops.length) return;
    showTransitSteps(
      context,
      info: info,
      fromName: index < 0 ? (_legFrom(index)?.name ?? '만나는 곳') : schedule.stops[index].name,
      toNumber: index + 2,
      toName: schedule.stops[index + 1].name,
      onOpenMap: () => _openRide(index),
    );
  }

  /// 탈것 구간 줄 아래 버튼
  List<Widget> _rideButtons(int index, RideLegInfo info) {
    switch (info.mode) {
      case TransportMode.walk:
      case TransportMode.transit:
        return [
          if (info.steps.isNotEmpty)
            _LegButton(icon: RideStyle.iconOf(info), label: '타는 법', onPressed: () => _showSteps(context, index)),
          _LegButton(icon: Icons.map_outlined, label: '카카오맵 길찾기', onPressed: () => _openRide(index)),
        ];
      case TransportMode.taxi:
        // 웹은 카카오 T 앱을 열 수 없어 카카오맵 자동차 길찾기(택시 요금도 보인다)를 연다 ([_openRoute])
        return [
          _LegButton(
            icon: Icons.local_taxi_outlined,
            label: kIsWeb ? '카카오맵 길찾기' : '카카오 T',
            onPressed: () => _openRide(index),
          ),
        ];
      case TransportMode.car:
        return [
          _LegButton(icon: Icons.directions_car_outlined, label: '카카오맵', onPressed: () => _openRide(index)),
          // T맵은 웹 길찾기가 없어 웹에서는 뺀다
          if (!kIsWeb) _LegButton(label: 'T맵', onPressed: () => _openRide(index, tmap: true)),
        ];
    }
  }

  /// 코스 제목 줄 오른쪽 요약: 탈것 구간이 있으면 '3곳 · 걷기 15분 · 차 28분', 아니면 '3곳 · 걷는 시간 15분'.
  /// 탈것 코스의 걷기는 출발점(자차는 처음 세울 주차장, 그 밖에는 만나는 곳)에서 1번까지 걷는 것도 더한다 (결과 화면 이동 요약과 같게)
  String _courseSummary(int walkMinutes) {
    final count = schedule.stops.length;
    final legs = [
      if (_startRide) _startLeg,
      for (var i = 0; i < _rideLegs.length; i++) if (i < _rideFlags.length && _rideFlags[i]) _rideLegs[i],
    ].whereType<RideLegInfo>().toList();
    if (legs.isEmpty) {
      return walkMinutes > 0 ? '$count곳 · 걷는 시간 ${_WalkInfo(meters: 0, minutes: walkMinutes).minutesLabel}' : '$count곳';
    }
    // 만나는 곳에서 1번까지 타고 가면 그 구간은 걷지 않는다 (자차 주차장에서 걷는 분은 탈것 줄의 도착 주차장에 있다)
    var walk = walkMinutes + (_startRide ? 0 : (_car ? (_startLot?.walkMinutes ?? 0) : _meetingWalkMinutes));
    for (final l in legs) {
      walk += l.walkToCarMinutes + (l.carTo?.walkMinutes ?? 0);
    }
    final rideMinutes = legs.fold<int>(0, (n, l) => n + l.minutes);
    final kinds = {for (final l in legs) l.kindLabel};
    final kind = kinds.length == 1 ? kinds.first : '대중교통';
    final ride = '$kind ${legs.any((l) => l.estimated) ? '약 ' : ''}${_WalkInfo(meters: 0, minutes: rideMinutes).minutesLabel}';
    return walk > 0 ? '$count곳 · 걷기 ${_WalkInfo(meters: 0, minutes: walk).minutesLabel} · $ride' : '$count곳 · $ride';
  }

  /// 만나는 곳에서 1번까지 걷는 분: 결과 화면이 이동 요약('걷기 18분')에 더하는 것과 같은 어림이라 두 화면 숫자가 같다.
  /// (2026-12-05 기기 확인: 결과 '걷기 18분'인 코스가 일정에서는 장소 사이만 세어 '걷기 12분'이었다)
  /// 만나는 곳이나 1번 좌표가 없거나, 1분 이하(만나는 곳 바로 그 가게)면 0
  int get _meetingWalkMinutes {
    final meeting = schedule.meetingLocation;
    final first = _stopCoords.isEmpty ? null : _stopCoords.first;
    if (meeting == null || first == null) return 0;
    final minutes = TransportRules.walkMinutesFor(RideLegs.metersBetween((meeting.x, meeting.y), (first.lng, first.lat)));
    return minutes <= 1 ? 0 : minutes;
  }

  // ── 다녀온 코스 기억하기 (2026-12-03, models/visit.dart) ──

  /// 길찾기로 장소에 도착하면 도착 시각만 적는다. 약속 시간 앞뒤 3시간 안일 때만 (미리 길을 보는 것은 빼려고).
  /// 다녀온 곳 기록하기를 껐으면 적지 않는다.
  void _recordArrival(WalkNavStop arrived) {
    final index = arrived.number - 1;
    if (index < 0 || index >= schedule.stops.length) return;
    if (!VisitService.instance.prefs.value.recording) return;
    final counts = VisitRules.arrivalCounts(
      date: schedule.date,
      startTime: schedule.startTime,
      endTime: schedule.endTime,
      now: Kst.now(),
    );
    if (!counts) return;
    final key = _DemoSchedule.visitKeyOf(schedule.stops[index]);
    if (mounted) {
      setState(() => schedule.visit = schedule.visit.copyWith(arrivals: {...schedule.visit.arrivals, key: Kst.now()}));
    }
    VisitService.instance.recordArrival(schedule.id, key).catchError((Object e) {
      debugPrint('길찾기 도착 기록 실패: $e');
    });
  }

  /// 지난 일정의 [후기 고치기]·[후기 남기기]: 장소마다 남기기 창
  Future<void> _editVisit() async {
    await editVisitPlaces(
      context,
      record: schedule.toRecord(),
      visit: schedule.visit,
      heading: '${VisitRules.dateLabel(schedule.date)} · ${schedule.title}',
      onChanged: (visit) {
        if (!mounted) return;
        setState(() => schedule.visit = visit);
        widget.onChanged();
      },
    );
  }

  /// 지난 일정의 [이 코스로 다시 가기]
  Future<void> _reuseCourse() => startCourseReuse(context, schedule.toRecord());

  TimeOfDay _parseTime(String text) {
    final parts = text.split(':');
    return TimeOfDay(hour: int.tryParse(parts[0]) ?? 12, minute: int.tryParse(parts[1]) ?? 0);
  }

  String _formatTime(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  /// 위쪽 지도 높이와, 그 아래를 덮으며 올라오는 흰 시트가 겹치는 높이
  static const double _mapHeight = 300;
  static const double _sheetOverlap = 24;

  /// 지도 위에 떠 있는 버튼(뒤로·공유·더보기)의 위쪽 간격
  static const double _floatingTop = 10;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _SchedulePalette.background,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.zero,
                    child: Stack(
                      children: [
                        // 지도는 맨 위부터. 그 아래쪽을 둥근 흰 시트가 덮으며 올라온다.
                        Positioned(top: 0, left: 0, right: 0, height: _mapHeight, child: _buildRouteMap()),
                        Padding(
                          padding: const EdgeInsets.only(top: _mapHeight - _sheetOverlap),
                          child: _buildSheet(),
                        ),
                      ],
                    ),
                  ),
                ),
                _buildBottomBar(),
              ],
            ),
            // 지도 위에 떠 있는 버튼 (스크롤해도 그 자리에 있다)
            Positioned(top: _floatingTop, left: 16, right: 16, child: _buildFloatingButtons()),
          ],
        ),
      ),
    );
  }

  /// 뒤로 · 공유 · 더보기(일정 편집 / 날짜·시간 변경 / 일정 삭제). 삭제는 이 메뉴에만 둔다.
  Widget _buildFloatingButtons() {
    return Row(
      children: [
        _FloatingCircle(
          child: IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: '뒤로',
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: _SchedulePalette.text),
          ),
        ),
        const Spacer(),
        _FloatingCircle(
          child: IconButton(
            onPressed: _share,
            tooltip: '공유',
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.ios_share_rounded, size: 20, color: _SchedulePalette.text),
          ),
        ),
        const SizedBox(width: 8),
        _FloatingCircle(
          child: PopupMenuButton<String>(
            tooltip: '더보기',
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.more_horiz_rounded, size: 22, color: _SchedulePalette.text),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
            color: Colors.white,
            onSelected: (value) {
              if (value == 'edit') _editCourse();
              if (value == 'time') _editSchedule();
              if (value == 'delete') widget.onDelete();
            },
            itemBuilder: (_) => [
              // 모임 일정의 친구에게는 없다 (2026-12-08 B안, 아래 연필과 같은 기준)
              if (!schedule.isPast && _showEditButton) const PopupMenuItem(value: 'edit', child: Text('일정 편집')),
              const PopupMenuItem(value: 'time', child: Text('날짜·시간 변경')),
              const PopupMenuItem(value: 'delete', child: Text('일정 삭제', style: TextStyle(color: _SchedulePalette.danger))),
            ],
          ),
        ),
      ],
    );
  }

  /// 지도 아래로 올라오는 흰 시트: 날짜 · 제목 · 시간과 함께하는 사람 · 코스
  /// 지난 일정은 '코스와 남긴 후기'로 장소마다 남긴 후기와 길찾기 도착 시각을 보여 준다 (시안 4번)
  Widget _buildSheet() {
    final walkMinutes = _walkSegments.whereType<_WalkInfo>().fold<int>(0, (sum, w) => sum + w.minutes);
    final stopCount = schedule.stops.length;
    final past = schedule.isPast;
    final visit = schedule.visit;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x12191F28), blurRadius: 24, offset: Offset(0, -8))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  past ? '${_formatDateWithWeekday(schedule.date)} · 지난 일정' : _formatDateWithWeekday(schedule.date),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primaryDark, letterSpacing: 0.2),
                ),
              ),
              const _AiBadge(),
            ],
          ),
          const SizedBox(height: 8),
          // 제목을 누르면 그 자리에서 바로 고친다 (내 일정에만 저장)
          InlineTitle(
            title: schedule.title,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: _SchedulePalette.text, letterSpacing: -0.8, height: 1.3),
            onSaved: (title) async {
              await FirestoreService().renameSchedule(scheduleId: schedule.id, title: title);
              if (!mounted) return;
              setState(() {
                schedule.title = title;
                schedule.titleEdited = true;
              });
              widget.onChanged();
            },
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${schedule.startTime} – ${schedule.endTime} · ${_durationLabel(schedule.startTime, schedule.endTime)}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: _SchedulePalette.text),
                ),
              ),
              if (schedule.participants.isNotEmpty) ...[
                _ParticipantAvatars(names: schedule.participants),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    schedule.participants.join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    // 2026-12-09 시안 A안: 회색 작은 글씨라 안 보여서 검정 굵게 (build/mockups/participants_names_1209.html)
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _SchedulePalette.text),
                  ),
                ),
              ],
            ],
          ),
          // 2026-12-07 약속 시간 날씨 (docs/specs/weather.md): 다가오는 일정만. 16일보다 멀거나 연결 문제면 보이지 않는다.
          if (!past)
            WeatherForWindow(
              lat: _weatherSpot?.lat,
              lng: _weatherSpot?.lng,
              window: _weatherWindow,
              padding: const EdgeInsets.only(top: 12),
            ),
          SizedBox(height: past ? 26 : 30),
          if (past)
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '코스와 남긴 후기',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _SchedulePalette.text, letterSpacing: -0.3),
                  ),
                ),
                if (stopCount > 0)
                  TextButton(
                    onPressed: _editVisit,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.primaryText,
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    child: Text(
                      visit.answered ? '후기 고치기' : '후기 남기기',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ),
              ],
            )
          else
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '코스',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _SchedulePalette.text, letterSpacing: -0.3),
                  ),
                ),
                Text(
                  _courseSummary(walkMinutes),
                  style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                ),
              ],
            ),
          SizedBox(height: past ? 12 : 16),
          // 자차 코스: 1번 근처에 처음 세울 주차장 + [카카오맵] 운전 길찾기 (시안 '일정 상세 · 자차 코스')
          // 다른 동네 가게(1번)까지 탈것으로 가는 코스: '○○에서 만나요 · 12:00' + 탈것 줄 + 길찾기 버튼 (2026-12-09)
          if (!past && _startRide && !_isLoadingWalk && stopCount > 0)
            _StartRideSegment(
              meeting: schedule.meetingLocation?.displayName ?? '',
              time: schedule.startTime,
              info: _startLeg,
              buttons: _startLeg == null ? const [] : _rideButtons(-1, _startLeg!),
            )
          else if (!past && _car && !_isLoadingWalk && stopCount > 0 && _placeAt(0) != null)
            _CarStartSegment(lot: _startLot, onDrive: _driveToStart),
          for (var i = 0; i < schedule.stops.length; i++)
            _TimelineStop(
              stop: schedule.stops[i],
              index: i,
              isLast: i == schedule.stops.length - 1,
              rideBelow: i < _rideFlags.length && _rideFlags[i],
              onTap: () => _openPlace(i),
              // 지난 일정: 남긴 후기 배지 + 길찾기 도착 시각
              note: past
                  ? ValueListenableBuilder<VisitPrefs>(
                      valueListenable: VisitService.instance.prefs,
                      builder: (context, prefs, _) {
                        final key = _DemoSchedule.visitKeyOf(schedule.stops[i]);
                        return VisitPlaceNote(
                          verdict: visit.placeVerdict(key),
                          arrival: visit.arrivals[key],
                          // 마이 › 다녀온 곳에서 [다시 넣기]를 했으면 '다음엔 빼요'를 붙이지 않는다
                          skipped: prefs.skipped.any((s) => s.key == key),
                        );
                      },
                    )
                  // 2026-12-07 다가오는 일정: 예약하고 가야 할 곳이면 [예약 필수]·[예약 추천] (누르면 예약 방법)
                  : _reservationNote(schedule.stops[i]),
              // 다음 장소까지의 도보 거리/시간 (번호 선 옆에 회색 글자로). 탈것 구간은 탈것 줄과 길찾기 버튼
              walk: i >= schedule.stops.length - 1
                  ? null
                  : i < _rideFlags.length && _rideFlags[i] && !_isLoadingWalk
                      ? _RideSegment(
                          info: i < _rideLegs.length ? _rideLegs[i] : null,
                          toNumber: i + 2,
                          buttons: past || i >= _rideLegs.length || _rideLegs[i] == null ? const [] : _rideButtons(i, _rideLegs[i]!),
                        )
                      : _WalkingSegment(
                          info: i < _walkSegments.length ? _walkSegments[i] : null,
                          isLoading: _isLoadingWalk,
                          // 탈것을 고른 코스는 걷는 구간마다 따로 안내 (출발하기는 탈것 구간 앞까지만 안내한다)
                          action: !past && schedule.transportMode.usesRide && !_isLoadingWalk && _placeAt(i + 1) != null
                              ? _LegButton(icon: Icons.directions_walk_rounded, label: '걸어서 안내', onPressed: () => _walkTo(i + 1))
                              : null,
                        ),
            ),
        ],
      ),
    );
  }

  /// 아래 버튼: [연필](일정 편집, 지난 일정은 날짜·시간 변경) + [출발하기]
  /// 모임 일정의 친구는 연필 대신 위에 '코스는 방장 ○○님이 고쳐요' 한 줄 (2026-12-08 B안). 지난 일정의 연필은 그대로.
  Widget _buildBottomBar() {
    final past = schedule.isPast;
    final showPen = past || _showEditButton;
    final friendHint = !past && _editRole == ScheduleEditRole.friend;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.divider, width: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (friendHint)
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 10),
              child: Row(
                children: [
                  const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.textSecondary),
                  const SizedBox(width: 6),
                  Expanded(child: Text(_friendEditHint, style: AppText.caption)),
                ],
              ),
            ),
          Row(
        children: [
          if (showPen) ...[
            SizedBox(
              width: 52,
              height: 52,
              child: IconButton(
                onPressed: past ? _editSchedule : (_openingEditor ? null : _editCourse),
                tooltip: past
                    ? '날짜·시간 변경'
                    : _editRole == ScheduleEditRole.host
                        ? '모임 코스 편집'
                        : '일정 편집',
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.surface,
                  foregroundColor: _SchedulePalette.text,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    side: const BorderSide(color: AppColors.divider),
                  ),
                ),
                icon: const Icon(Icons.edit_outlined, size: 21),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            // 지난 일정은 [출발하기] 대신 같은 코스로 새 날짜에 다시 가기 (시안 4번)
            child: schedule.isPast
                ? FilledButton.icon(
                    onPressed: schedule.stops.isEmpty ? null : _reuseCourse,
                    icon: const Icon(Icons.replay_rounded, size: 20),
                    label: const Text('이 코스로 다시 가기'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: AppColors.surface,
                      disabledForegroundColor: AppColors.textTertiary,
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                      textStyle: AppText.headline,
                    ),
                  )
                : FilledButton.icon(
              onPressed: _canStartNavigation ? _onStart : null,
              icon: const Icon(Icons.navigation_rounded, size: 20),
              // 자차는 처음 세울 주차장(못 찾았으면 1번)까지 운전 길찾기를 연다
              label: Text(_isLoadingWalk
                  ? '경로 준비 중...'
                  : _startRide && _startLeg != null
                      ? '출발하기 · 1번까지 ${_car ? '운전' : schedule.transportMode.label}'
                  : _car
                      ? (_startLot != null ? '출발하기 · 주차장까지 운전' : '출발하기 · 1번까지 운전')
                      : '출발하기'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppColors.surface,
                disabledForegroundColor: AppColors.textTertiary,
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                textStyle: AppText.headline,
              ),
            ),
          ),
        ],
          ),
        ],
      ),
    );
  }
}

/// 지도를 못 띄웠을 때 (2026-12-10): 가짜 그림 지도 대신 솔직하게 알리고 다시 시도하게 한다
class _MapRetryBox extends StatelessWidget {
  final double height;
  final double bottomInset;
  final VoidCallback onRetry;

  const _MapRetryBox({required this.height, required this.bottomInset, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ColoredBox(
        color: AppColors.surface,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.map_outlined, size: 28, color: AppColors.textTertiary),
                const SizedBox(height: 8),
                const Text('지도를 불러오지 못했어요', style: AppText.label),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('다시 시도'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textPrimary,
                    side: const BorderSide(color: AppColors.divider),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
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

/// 지도 위에 떠 있는 흰 동그라미 버튼 자리
class _FloatingCircle extends StatelessWidget {
  /// 지름
  static const double size = 44;

  final Widget child;
  const _FloatingCircle({required this.child});

  @override
  Widget build(BuildContext context) {
    // 웹에서는 지도(iframe)가 터치를 가져가서 이 버튼들이 안 눌렸다 (2026-12-09 아이폰 사파리)
    return AboveFrame(
      child: Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Color(0x24191F28), blurRadius: 10, offset: Offset(0, 2))],
        ),
        child: child,
      ),
    );
  }
}

/// 코스의 장소 한 곳: 왼쪽 주황 번호와 다음 장소까지 이어지는 선, 사진 · 이름 · 업종과 시간.
/// 다음 장소까지 걷는 정보([walk])는 선 옆에 회색 글자로 붙는다.
class _TimelineStop extends StatelessWidget {
  final _DemoStop stop;
  final int index;
  final bool isLast;
  final VoidCallback onTap;

  /// 다음 장소까지의 도보 거리/시간 (마지막 장소는 null)
  final Widget? walk;

  /// 지난 일정에서 이름·시간 아래 한 줄 (남긴 후기 배지·길찾기 도착 시각)
  final Widget? note;

  /// 다음 장소까지 탈것 구간이면 그 옆 선을 굵게 (시안 v17 '일정 상세')
  final bool rideBelow;

  const _TimelineStop({
    required this.stop,
    required this.index,
    required this.isLast,
    required this.onTap,
    this.walk,
    this.note,
    this.rideBelow = false,
  });

  @override
  Widget build(BuildContext context) {
    // 장소 줄과 다음 장소까지 가는 줄을 나눠 그린다 (탈것 구간 옆 선만 굵게 하려고). 선은 두 줄에 걸쳐 이어진다.
    final lineWidth = rideBelow ? 3.5 : 2.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 26,
                child: Column(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(color: _SchedulePalette.primary, shape: BoxShape.circle),
                      child: Text('${index + 1}', style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                    if (!isLast)
                      Expanded(
                        child: Container(
                          width: walk == null ? 2 : lineWidth,
                          color: _SchedulePalette.routeLine,
                          margin: EdgeInsets.only(top: 3, bottom: walk == null ? 3 : 0),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: _content()),
            ],
          ),
        ),
        if (walk != null)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 26,
                  child: Container(
                    margin: EdgeInsets.fromLTRB((26 - lineWidth) / 2, 0, (26 - lineWidth) / 2, 3),
                    color: _SchedulePalette.routeLine,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: walk!),
              ],
            ),
          ),
      ],
    );
  }

  /// 누르면 장소 정보 화면 (추천 코스 목록과 같은 화면)
  Widget _content() {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            height: 64,
            child: _StopThumbnail(key: ValueKey(stop.name), stop: stop, quiet: true),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stop.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _SchedulePalette.text, letterSpacing: -0.3),
                ),
                const SizedBox(height: 3),
                Text(
                  '${stop.category} · ${stop.timeRange.replaceAll('~', '–')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                ),
                if (note != null) ...[
                  const SizedBox(height: 6),
                  note!,
                ],
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
        ],
      ),
    );
  }
}

/// 탈것 구간 줄 아래·걷는 구간 옆 길 안내 버튼 (흰 알약, 시안 v17 '일정 상세')
class _LegButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback onPressed;
  const _LegButton({this.icon, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: _SchedulePalette.text,
          backgroundColor: Colors.white,
          side: const BorderSide(color: _SchedulePalette.divider),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 13, fontWeight: FontWeight.w600),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14),
              const SizedBox(width: 4),
            ],
            Text(label),
          ],
        ),
      ),
    );
  }
}

/// 탈것 구간 (일정 상세): 탈것 글줄 + 길찾기 버튼
class _RideSegment extends StatelessWidget {
  final RideLegInfo? info;

  /// 도착 장소 번호 (1부터)
  final int toNumber;
  final List<Widget> buttons;

  const _RideSegment({required this.info, required this.toNumber, this.buttons = const []});

  @override
  Widget build(BuildContext context) {
    final ride = info;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (ride == null)
            const Text('이동 정보를 불러오지 못했어요', style: TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText))
          else
            RideLines(info: ride, toNumber: toNumber, subIcons: false),
          if (buttons.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: buttons),
          ],
        ],
      ),
    );
  }
}

/// 다른 동네 가게(1번)까지 탈것으로 가는 코스 맨 위 (2026-12-09): 만나는 곳 줄 + 탈것 줄 + 길찾기 버튼.
/// 작은 점에서 1번까지 굵은 선이 이어진다 (탈것 구간 옆 선과 같은 굵기)
class _StartRideSegment extends StatelessWidget {
  final String meeting;

  /// 만나는 시각 ('12:00')
  final String time;
  final RideLegInfo? info;
  final List<Widget> buttons;

  const _StartRideSegment({required this.meeting, required this.time, required this.info, this.buttons = const []});

  @override
  Widget build(BuildContext context) {
    final where = meeting.trim().isEmpty ? '만나는 곳' : meeting.trim();
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 26,
            child: Column(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(top: 5),
                  decoration: const BoxDecoration(color: _SchedulePalette.routeLine, shape: BoxShape.circle),
                ),
                Expanded(
                  child: Container(width: 3.5, color: _SchedulePalette.routeLine, margin: const EdgeInsets.only(top: 3)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$where에서 만나요 · $time',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (info == null)
                        const Text('이동 정보를 불러오지 못했어요', style: TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText))
                      else
                        RideLines(info: info!, toNumber: 1, subIcons: false, startLeg: true),
                      if (buttons.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(spacing: 6, runSpacing: 6, children: buttons),
                      ],
                    ],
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

/// 자차 코스 맨 위: 1번 근처에 처음 세울 주차장 + [카카오맵] 운전 길찾기
class _CarStartSegment extends StatelessWidget {
  final ParkingLot? lot;
  final VoidCallback onDrive;
  const _CarStartSegment({required this.lot, required this.onDrive});

  @override
  Widget build(BuildContext context) {
    final found = lot;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 26,
            child: Column(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  margin: const EdgeInsets.only(top: 2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: _SchedulePalette.text, borderRadius: BorderRadius.circular(6)),
                  child: const Text('P', style: TextStyle(fontSize: 12, height: 1, fontWeight: FontWeight.w700, color: Colors.white)),
                ),
                Expanded(
                  child: Container(width: 2, color: _SchedulePalette.routeLine, margin: const EdgeInsets.only(top: 3)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          found?.name ?? '1번 근처 주차장',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _SchedulePalette.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          found == null ? '가서 찾아야 해요' : '주차하고 1번까지 도보 ${found.walkMinutes}분',
                          style: const TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _LegButton(icon: Icons.directions_car_outlined, label: '카카오맵', onPressed: onDrive),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 두 장소 사이의 도보 거리/시간 한 줄 (번호 선 옆에 회색 글자로, 상자 없이)
class _WalkingSegment extends StatelessWidget {
  final _WalkInfo? info;
  final bool isLoading;

  /// 오른쪽 버튼 (탈것을 고른 코스의 [걸어서 안내])
  final Widget? action;
  const _WalkingSegment({required this.info, required this.isLoading, this.action});

  static const _style = TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText);

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (isLoading) {
      content = const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(strokeWidth: 1.5, color: _SchedulePalette.primary),
          ),
          SizedBox(width: 6),
          Text('도보 거리 계산 중…', style: _style),
        ],
      );
    } else if (info == null) {
      content = const Text('도보 정보를 불러오지 못했어요', style: _style);
    } else {
      final walk = info!;
      content = Text.rich(
        TextSpan(
          text: '도보 ${walk.minutesLabel} · ${walk.distanceLabel}${walk.isEstimated ? ' · 추정' : ''}',
          children: [
            if (walk.isLong)
              const TextSpan(
                text: ' · 조금 멀어요',
                style: TextStyle(color: AppColors.primaryDark, fontWeight: FontWeight.w600),
              ),
          ],
        ),
        style: _style,
      );
    }

    final button = action;
    if (button == null) {
      return SizedBox(
        height: 40,
        child: Align(alignment: Alignment.centerLeft, child: content),
      );
    }
    return SizedBox(
      height: 50,
      child: Row(
        children: [
          Expanded(child: content),
          const SizedBox(width: 8),
          button,
        ],
      ),
    );
  }
}

class _LatLng {
  final double lat;
  final double lng;
  const _LatLng(this.lat, this.lng);
}

/// 두 장소 사이의 도보 거리/시간.
/// - fromRoute: TMAP 보행자 경로 API 의 실제 경로 값
/// - between: API 를 쓸 수 없을 때의 추정값
///   (직선거리 × 보정계수 1.3, 평균 보행 속도 4km/h)
class _WalkInfo {
  final int meters;
  final int minutes;
  final bool isEstimated;
  const _WalkInfo({required this.meters, required this.minutes, this.isEstimated = false});

  factory _WalkInfo.fromRoute(TmapWalkRoute route) {
    return _WalkInfo(
      meters: route.distanceMeters,
      minutes: math.max(1, (route.durationSeconds / 60).round()),
    );
  }

  static const double _routeFactor = 1.3;
  static const double _metersPerMinute = 4000 / 60;

  factory _WalkInfo.between(_LatLng a, _LatLng b) {
    const earthRadius = 6371000.0;
    double rad(double deg) => deg * math.pi / 180;
    final dLat = rad(b.lat - a.lat);
    final dLng = rad(b.lng - a.lng);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(a.lat)) * math.cos(rad(b.lat)) * math.pow(math.sin(dLng / 2), 2);
    final straight = 2 * earthRadius * math.asin(math.sqrt(h));
    final walkMeters = (straight * _routeFactor).round();
    final walkMinutes = math.max(1, (walkMeters / _metersPerMinute).ceil());
    return _WalkInfo(meters: walkMeters, minutes: walkMinutes, isEstimated: true);
  }

  /// 걸어서 도는 코스 기준으로 20분이 넘으면 "조금 멀어요" 로 알려줍니다.
  bool get isLong => minutes > 20;

  String get distanceLabel {
    if (meters < 1000) return '${(meters / 10).round() * 10}m';
    return '${(meters / 1000).toStringAsFixed(1)}km';
  }

  String get minutesLabel {
    if (minutes < 60) return '$minutes분';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h시간' : '$h시간 $m분';
  }
}

String _formatDateWithWeekday(DateTime date) {
  const weekdays = ['월요일', '화요일', '수요일', '목요일', '금요일', '토요일', '일요일'];
  return '${date.month}월 ${date.day}일 ${weekdays[date.weekday - 1]}';
}

/// 'HH:mm' 두 시각 사이 걸리는 시간 ('1시간 30분'). 시각 형식이 아니거나 같으면 빈 문자열.
String _durationOrEmpty(String start, String end) {
  final clock = RegExp(r'^\d{1,2}:\d{2}$');
  final s = start.trim();
  final e = end.trim();
  if (!clock.hasMatch(s) || !clock.hasMatch(e) || s == e) return '';
  return _durationLabel(s, e);
}

String _durationLabel(String start, String end) {
  int toMinutes(String value) {
    final parts = value.split(':');
    return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
  }

  var diff = toMinutes(end) - toMinutes(start);
  if (diff < 0) diff += 24 * 60;
  final hours = diff ~/ 60;
  final minutes = diff % 60;
  if (hours > 0 && minutes > 0) return '${hours}시간 ${minutes}분';
  if (hours > 0) return '${hours}시간';
  return '${minutes}분';
}

class _DemoSchedule {
  final String id;
  final String courseId; // 일정 편집에서 코스를 만들 때의 설문 답을 다시 읽을 때 쓴다
  final String groupSessionId; // 모임 코스면 그 모임 id (연필을 방장만 쓰게, ScheduleEditRole). 혼자 코스는 ''
  String title; // 사용자가 바꿀 수 있음
  bool titleEdited; // 사용자가 직접 바꾼 제목이면 true (일정 편집에서 장소를 고쳐도 제목을 다시 짓지 않는다)
  DateTime date;
  String startTime;
  String endTime;
  final List<String> participants;
  List<_DemoStop> stops; // 일정 편집으로 바뀔 수 있음
  final SelectedLocation? meetingLocation; // 코스를 만들 때 고른 만날 장소
  final TransportMode transportMode; // 코스를 만들 때 고른 이동 방법 (예전 코스는 걷기만)
  final bool avoidLongWalk; // '걷는 거리가 먼 곳'을 피했는지 (탈것 구간을 가르는 걷는 시간 15분 → 10분)
  final bool ridesToStart; // 다른 동네에서 고른 가게(1번)까지 탈것으로 가는 코스 (2026-12-09)
  final ReviewContext reviewContext; // 코스를 만들 때의 설문 답 (AI 맞춤 후기 요약용)
  VisitRecord visit; // 다녀온 뒤 남긴 후기·길찾기 도착 기록 (후기 고치기·도착으로 바뀔 수 있음)

  _DemoSchedule({
    required this.id,
    this.courseId = '',
    this.groupSessionId = '',
    required this.title,
    this.titleEdited = false,
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.participants,
    required this.stops,
    this.meetingLocation,
    this.transportMode = TransportMode.walk,
    this.avoidLongWalk = false,
    this.ridesToStart = false,
    this.reviewContext = const ReviewContext(),
    this.visit = VisitRecord.empty,
  });

  /// 이보다 오래 걸어야 하는 구간은 탈것으로 잇는다 (코스를 만들 때와 같은 기준, RideLegs.isRide)
  int get walkLimit => TransportRules.walkLimit(avoidLongWalk: avoidLongWalk);

  /// 2026-11-24 버그 점검 M23·M24: 끝나는 시각 기준으로 볼 때마다 계산한다.
  /// (불러올 때 한 번 정해 두면 날짜·시간을 바꾸거나 일정이 끝나도 그대로였다)
  bool get isPast => !SavedScheduleRecord.endOf(date: date, startTime: startTime, endTime: endTime)
      .isAfter(Kst.now());

  /// 후기 남기기·같은 코스로 다시 가기에 넘길 지금 모습 (일정 편집으로 바뀐 장소·시간 포함)
  SavedScheduleRecord toRecord() => SavedScheduleRecord(
        id: id,
        courseId: courseId,
        groupSessionId: groupSessionId,
        title: title,
        titleEdited: titleEdited,
        estimatedDuration: '',
        date: date,
        startTime: startTime,
        endTime: endTime,
        participants: participants,
        stops: [
          for (var i = 0; i < stops.length; i++)
            SavedCoursePlace(
              id: '$i',
              name: stops[i].name,
              category: stops[i].category,
              timeRange: stops[i].timeRange,
              info: [stops[i].kind.isNotEmpty ? stops[i].kind : stops[i].category, stops[i].location, stops[i].distance]
                  .where((s) => s.isNotEmpty)
                  .join(' · '),
              x: stops[i].x,
              y: stops[i].y,
              placeUrl: stops[i].placeUrl,
              reason: stops[i].reason,
              googlePlaceId: stops[i].googlePlaceId,
              order: i,
              reserve: stops[i].reserve,
            ),
        ],
        meetingLocation: meetingLocation,
        transportMode: transportMode,
        avoidLongWalk: avoidLongWalk,
        ridesToStart: ridesToStart,
        reviewContext: reviewContext,
        visit: visit,
      );

  /// 장소의 다녀온 기록 열쇠 (models/visit.dart)
  static String visitKeyOf(_DemoStop stop) => VisitPlaceKey.of(name: stop.name, placeUrl: stop.placeUrl);

  factory _DemoSchedule.fromSavedRecord(SavedScheduleRecord record) {
    return _DemoSchedule(
      id: record.id,
      courseId: record.courseId,
      groupSessionId: record.groupSessionId,
      title: record.title,
      titleEdited: record.titleEdited,
      date: record.date,
      startTime: record.startTime,
      endTime: record.endTime,
      participants: record.participants,
      stops: record.stops
          .map((place) => _DemoStop.parse(
                name: place.name,
                category: place.category,
                info: place.info,
                timeRange: place.timeRange,
                x: place.x,
                y: place.y,
                placeUrl: place.placeUrl,
                reason: place.reason,
                googlePlaceId: place.googlePlaceId,
                reserve: place.reserve,
              ))
          .toList(),
      meetingLocation: record.meetingLocation,
      transportMode: record.transportMode,
      avoidLongWalk: record.avoidLongWalk,
      ridesToStart: record.ridesToStart,
      reviewContext: record.reviewContext,
      visit: record.visit,
    );
  }
}

String _emojiForCategory(String category) {
  if (category.contains('카페') || category.contains('베이커리')) return '☕';
  if (category.contains('공원') || category.contains('활동') || category.contains('산책')) return '🌳';
  if (category.contains('식사') || category.contains('음식') || category.contains('한식') || category.contains('레스토랑')) return '🍲';
  return '📍';
}

Color _tintForCategory(String category) {
  if (category.contains('카페') || category.contains('베이커리')) return const Color(0xFFF8D8C2);
  if (category.contains('공원') || category.contains('활동') || category.contains('산책')) return const Color(0xFFDDEFE2);
  return const Color(0xFFFFE4D2);
}

/// 일정 공유에 넣을 지도 링크 종류
/// 일정 공유 방법: 카톡 코스 카드(2026-12-07) 또는 글 + 카카오맵·네이버 지도 링크
enum _ShareMap { card, kakao, naver }

class _DemoStop {
  final String name;
  final String category;
  final String kind; // 업종 (저장된 정보의 맨 앞, 예: "여행 > 공원 > 도시근린공원"). 모르면 빈 문자열
  final String location;
  final String timeRange;
  final String distance;
  final double? x; // 경도
  final double? y; // 위도
  final String placeUrl; // 카카오맵 가게 링크 (공유용)
  final String reason; // AI 추천 이유
  final String googlePlaceId; // Google 장소 id (없으면 빈 문자열)
  final String reserve; // 2026-12-07 예약 권장 표시 (ReservationHint.code, 없으면 빈 문자열)
  final String emoji;
  final Color tint;

  const _DemoStop({
    required this.name,
    required this.category,
    this.kind = '',
    required this.location,
    required this.timeRange,
    required this.distance,
    this.x,
    this.y,
    this.placeUrl = '',
    this.reason = '',
    this.googlePlaceId = '',
    this.reserve = '',
    required this.emoji,
    required this.tint,
  });

  /// 예약 권장 표시 (없으면 null)
  ReservationHint? get reservation => ReservationHint.fromCode(reserve);

  /// 저장된 장소 정보('업종 · 주소 · 거리')에서 주소와 거리를 나눠 일정 장소로 만든다.
  factory _DemoStop.parse({
    required String name,
    required String category,
    required String info,
    required String timeRange,
    double? x,
    double? y,
    String placeUrl = '',
    String reason = '',
    String googlePlaceId = '',
    String reserve = '',
  }) {
    final infoParts = info
        .split(RegExp(r'[·•]'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    final distanceMatches = infoParts.where((part) =>
        RegExp(r'^\d+(?:\.\d+)?\s*(?:km|m)$', caseSensitive: false).hasMatch(part)).toList();
    final distance = distanceMatches.isNotEmpty ? distanceMatches.first : '';
    final withoutDistance = infoParts.where((part) => part != distance).toList();
    final location = withoutDistance.length >= 2
        ? withoutDistance[1]
        : (withoutDistance.isNotEmpty ? withoutDistance.first : info);
    return _DemoStop(
      name: name,
      category: category,
      kind: withoutDistance.length >= 2 ? withoutDistance.first : '',
      location: location,
      timeRange: timeRange,
      distance: distance,
      x: x,
      y: y,
      placeUrl: placeUrl,
      reason: reason,
      googlePlaceId: googlePlaceId,
      reserve: reserve,
      emoji: _emojiForCategory(category),
      tint: _tintForCategory(category),
    );
  }

  /// 일정 편집에서 고친 장소
  factory _DemoStop.fromCourseStop(CourseStop stop) => _DemoStop.parse(
        name: stop.name,
        category: stop.category,
        info: stop.info,
        timeRange: stop.timeRange,
        x: stop.x,
        y: stop.y,
        placeUrl: stop.placeUrl,
        reason: stop.reason,
        googlePlaceId: stop.googlePlaceId,
        reserve: ReservationHint.ofVerified(stop.verified)?.code ?? '',
      );

  /// 시간만 [minutes]분 옮긴 장소 (날짜·시간 변경)
  _DemoStop shiftedBy(int minutes) => _DemoStop(
        name: name,
        category: category,
        kind: kind,
        location: location,
        timeRange: SavedCoursePlace.shiftTimeRange(timeRange, minutes),
        distance: distance,
        x: x,
        y: y,
        placeUrl: placeUrl,
        reason: reason,
        googlePlaceId: googlePlaceId,
        reserve: reserve,
        emoji: emoji,
        tint: tint,
      );
}

class _SchedulePalette {
  static const background = AppColors.background;
  static const text = AppColors.textPrimary;
  static const secondaryText = AppColors.textSecondary;
  static const primary = AppColors.primary;
  static const peach = AppColors.primarySoft;
  static const mint = AppColors.aiSoft;
  static const mintDark = AppColors.ai;
  static const danger = AppColors.danger;
  static const divider = AppColors.divider;
  static const routeLine = Color(0xFFFFC19C); // 장소 번호 사이 연결선 (카드·상세 타임라인)
}