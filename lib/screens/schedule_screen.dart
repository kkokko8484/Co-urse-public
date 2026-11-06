import 'dart:async';
import '../app_colors.dart';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/firestore_service.dart';
import '../services/kakao_local_service.dart';
import '../services/place_info_service.dart';
import '../services/tmap_service.dart';
import '../widgets/inline_title.dart';
import '../widgets/tmap_route_map.dart';
import 'login_required.dart';
import 'mypage_screen.dart';
import 'api_course_recommend_screen.dart';
import 'place_detail_screen.dart';
import 'walk_navigation_screen.dart';

/// Firestore에 실제 저장된 일정을 실시간으로 표시하는 일정 탭 화면입니다.
/// 기존 하단 네비게이션의 일정 탭에 ScheduleScreen을 연결해서 사용합니다.
class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});

  /// 열어야 할 일정 id (예: 일정 저장 직후). 목록에 나타나면 상세를 연다.
  static final ValueNotifier<String?> openRequest = ValueNotifier<String?>(null);

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  bool _showUpcoming = true;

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
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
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

  Widget _buildLoginRequired() {
    return Scaffold(
      backgroundColor: _SchedulePalette.background,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.event_note_rounded, size: 64, color: _SchedulePalette.primary),
                const SizedBox(height: 16),
                const Text(
                  '로그인이 필요해요',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: _SchedulePalette.text),
                ),
                const SizedBox(height: 8),
                const Text(
                  '일정은 로그인 후 확인할 수 있어요.\n로그인하고 저장한 코스와 약속을 관리해 보세요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 1.5, color: _SchedulePalette.secondaryText),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _SchedulePalette.primary),
                    onPressed: _openLogin,
                    child: const Text('로그인'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 요청된 일정이 목록에 있으면 상세를 연다.
  /// 저장 직후에는 아직 목록에 없을 수 있어서, 다음 목록 갱신 때 다시 시도한다.
  void _openRequestedSchedule() {
    final id = ScheduleScreen.openRequest.value;
    if (id == null || !mounted) return;

    final index = _schedules.indexWhere((schedule) => schedule.id == id);
    if (index < 0) return;

    ScheduleScreen.openRequest.value = null;
    final schedule = _schedules[index];

    setState(() => _showUpcoming = !schedule.isPast);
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

  // 예정: 가까운 약속이 위 (날짜·시작 시간 빠른 순)
  // 지난 일정: 최근에 다녀온 게 위 (날짜·시작 시간 늦은 순)
  List<_DemoSchedule> get _visibleSchedules {
    DateTime startOf(_DemoSchedule s) {
      final parts = s.startTime.split(':');
      return DateTime(
        s.date.year,
        s.date.month,
        s.date.day,
        int.tryParse(parts.first) ?? 0,
        int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
      );
    }

    return _schedules.where((schedule) => schedule.isPast == !_showUpcoming).toList()
      ..sort((a, b) => _showUpcoming
          ? startOf(a).compareTo(startOf(b))
          : startOf(b).compareTo(startOf(a)));
  }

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
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('일정을 삭제하지 못했어요.\n$e')),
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
                  Text('로그인 상태와 Firestore 권한을 확인해주세요.\n$_scheduleError', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, height: 1.5, color: _SchedulePalette.secondaryText)),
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

    final items = _visibleSchedules;
    final upcomingCount = _schedules.where((item) => !item.isPast).length;

    return Scaffold(
      backgroundColor: _SchedulePalette.background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    sliver: SliverToBoxAdapter(
                      child: Row(
                        children: [
                          const Text(
                            '일정',
                            style: AppText.tabTitle,
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '저장된 일정',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: _SchedulePalette.text,
                              letterSpacing: -0.4,
                            ),
                          ),
                          const SizedBox(height: 7),
                          const Text(
                            '함께할 약속을 한곳에 모아보세요',
                            style: TextStyle(
                              fontSize: 14,
                              color: _SchedulePalette.secondaryText,
                            ),
                          ),
                          const SizedBox(height: 22),
                          // 흰 알약 바탕 위에 고른 쪽만 주황 알약
                          Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: const [
                                BoxShadow(color: Color(0x12000000), blurRadius: 16, offset: Offset(0, 4)),
                              ],
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _ScheduleTabPill(
                                    label: '예정 $upcomingCount',
                                    selected: _showUpcoming,
                                    onTap: () => setState(() => _showUpcoming = true),
                                  ),
                                ),
                                Expanded(
                                  child: _ScheduleTabPill(
                                    label: '지난 일정',
                                    selected: !_showUpcoming,
                                    onTap: () => setState(() => _showUpcoming = false),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _EmptyScheduleState(
                        isUpcoming: _showUpcoming,
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                              (context, index) => Padding(
                            padding: EdgeInsets.only(bottom: index == items.length - 1 ? 0 : 16),
                            child: _ScheduleCard(
                              schedule: items[index],
                              onTap: () => _openDetail(items[index]),
                              onDelete: () { _deleteSchedule(items[index]); },
                              onEdit: () => _openDetail(items[index]),
                            ),
                          ),
                          childCount: items.length,
                        ),
                      ),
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

class _ScheduleTabPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ScheduleTabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // 고른 쪽: 주황 알약 + 흰 글자 / 안 고른 쪽: 흰 바탕 + 진한 글자
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: selected ? AppColors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : AppColors.textPrimary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              fontSize: 15,
            ),
          ),
        ),
      ),
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  final _DemoSchedule schedule;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback onEdit;

  const _ScheduleCard({
    required this.schedule,
    required this.onTap,
    required this.onDelete,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final firstStop = schedule.stops.isNotEmpty ? schedule.stops.first : null;
    final thumbnails = schedule.stops.take(3).toList();

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      elevation: 1.5,
      shadowColor: const Color(0x14000000),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(17, 15, 15, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    _formatDateWithWeekday(schedule.date),
                    style: const TextStyle(
                      fontSize: 13,
                      color: _SchedulePalette.secondaryText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    height: 28,
                    width: 28,
                    child: PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.more_vert_rounded, color: _SchedulePalette.secondaryText, size: 21),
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
              const SizedBox(height: 2),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      schedule.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        color: _SchedulePalette.text,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                  if (!schedule.isPast) ...[
                    const SizedBox(width: 9),
                    const _AiBadge(),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _ParticipantAvatars(names: schedule.participants),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      schedule.participants.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.schedule_rounded, size: 20, color: _SchedulePalette.secondaryText),
                  const SizedBox(width: 8),
                  Text(
                    '${schedule.startTime} – ${schedule.endTime}',
                    style: const TextStyle(fontSize: 14, color: _SchedulePalette.secondaryText),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.location_on_rounded, size: 20, color: _SchedulePalette.secondaryText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      schedule.stops.map((stop) => stop.name).join('  →  '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText, height: 1.4),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 15),
              Row(
                children: [
                  for (var i = 0; i < thumbnails.length; i++) ...[
                    if (i > 0) const SizedBox(width: 9),
                    Expanded(child: _StopThumbnail(key: ValueKey(thumbnails[i].name), stop: thumbnails[i], compact: thumbnails.length == 1)),
                  ],
                ],
              ),
              if (firstStop != null && schedule.isPast) ...[
                const SizedBox(height: 12),
                const Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: _SchedulePalette.mintDark, size: 16),
                    SizedBox(width: 5),
                    Text('완료한 일정', style: TextStyle(color: _SchedulePalette.mintDark, fontSize: 12, fontWeight: FontWeight.w600)),
                  ],
                ),
              ],
            ],
          ),
        ),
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
  final bool compact;
  const _StopThumbnail({super.key, required this.stop, this.compact = false});

  @override
  State<_StopThumbnail> createState() => _StopThumbnailState();
}

/// 가게 사진(Google)이 있으면 사진, 없으면 업종 그림. 사진은 앱이 켜져 있는 동안만 기억한다.
class _StopThumbnailState extends State<_StopThumbnail> {
  static final PlaceInfoService _placeInfo = PlaceInfoService();

  _DemoStop get stop => widget.stop;
  bool get compact => widget.compact;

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
    return Container(
      height: compact ? 104 : 88,
      decoration: BoxDecoration(
        color: stop.tint,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<String>(
        future: _photo,
        builder: (context, snapshot) {
          final url = snapshot.data ?? '';
          if (url.isEmpty) return _illustration();
          // 가게 이름은 옆에 따로 보여 주므로 사진 위에는 쓰지 않는다.
          return Image.network(
            url,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _illustration(),
          );
        },
      ),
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
              size: compact ? 82 : 68,
              color: Colors.white.withOpacity(0.52),
            ),
          ),
          Center(child: Text(stop.emoji, style: TextStyle(fontSize: compact ? 35 : 30))),
        ],
    );
  }

  IconData _iconForStop(String category) {
    if (category.contains('카페') || category.contains('베이커리')) return Icons.local_cafe_rounded;
    if (category.contains('공원') || category.contains('산책')) return Icons.park_rounded;
    if (category.contains('시장')) return Icons.storefront_rounded;
    return Icons.restaurant_rounded;
  }
}

class _EmptyScheduleState extends StatelessWidget {
  final bool isUpcoming;
  const _EmptyScheduleState({required this.isUpcoming});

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
              isUpcoming ? '아직 저장된 일정이 없어요' : '지난 일정이 없어요',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _SchedulePalette.text),
            ),
            const SizedBox(height: 7),
            const Text(
              '마음에 드는 코스를 저장하고\n약속을 한곳에서 관리해보세요.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText, height: 1.5),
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

class _ScheduleDetailScreenState extends State<_ScheduleDetailScreen> {
  _DemoSchedule get schedule => widget.schedule;

  /// 장소를 누르면 추천 코스 목록과 같은 장소 정보 화면을 연다.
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
                  '어떤 지도 링크로 보낼까요?',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 8),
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

    await SharePlus.instance.share(
      ShareParams(text: _shareText(map), subject: schedule.title),
    );
  }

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
  bool _isLoadingWalk = true;

  @override
  void initState() {
    super.initState();
    _loadWalkingSegments();
  }

  /// 인접한 장소끼리 도보 거리/시간을 계산합니다.
  /// 1) Firestore 에 저장된 좌표를 사용하고, 없으면(예전 코스) 카카오 검색으로 좌표를 찾습니다.
  /// 2) TMAP 보행자 경로 API 로 실제 도보 거리/시간을 조회합니다.
  /// 3) TMAP 키가 없거나 실패하면 직선거리 기반 추정치로 대체합니다.
  Future<void> _loadWalkingSegments() async {
    final stops = schedule.stops;
    if (stops.isEmpty) {
      if (mounted) setState(() => _isLoadingWalk = false);
      return;
    }

    final coords = await Future.wait(stops.map((stop) async {
      if (stop.x != null && stop.y != null) return _LatLng(stop.y!, stop.x!);
      return _resolveCoordinate(stop);
    }));

    final segments = <_WalkInfo?>[];
    final paths = <List<(double, double)>>[];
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
      // 거의 같은 위치(50m 미만)는 API 를 호출하지 않고 추정치를 사용합니다.
      if (estimate.meters < 50) {
        segments.add(estimate);
        paths.add(straightLine);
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

    if (!mounted) return;
    setState(() {
      _walkSegments = segments;
      _stopCoords = coords;
      _routePaths = paths;
      _isLoadingWalk = false;
    });
  }

  /// 상단 지도 영역.
  /// 좌표 계산 중에는 로딩 화면, 좌표가 하나도 없으면 기존 그림 지도를 보여줍니다.
  Widget _buildRouteMap() {
    final fallback = _RouteMapPreview(stops: schedule.stops);

    if (_isLoadingWalk) {
      return const SizedBox(
        height: 258,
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
      stops: mapStops,
      routes: _routePaths,
      fallback: fallback,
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
  Future<void> _editCourse() async {
    if (_openingEditor) return;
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
        ),
      ),
    );
    if (edited == null || !mounted) return;

    setState(() {
      schedule.title = edited.headerTitle.replaceAll('\n', ' ');
      schedule.stops = [for (final stop in edited.stops) _DemoStop.fromCourseStop(stop)];
      _walkSegments = [];
      _stopCoords = [];
      _routePaths = [];
      _isLoadingWalk = true;
    });
    widget.onChanged();
    _loadWalkingSegments();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('일정을 수정했어요.')),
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
        info: [stop.category, stop.location, stop.distance].where((s) => s.isNotEmpty).join(' · '),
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
    final pickedStart = await showTimePicker(context: context, initialTime: start, helpText: '시작 시간 선택');
    if (pickedStart == null || !mounted) return;

    final end = _parseTime(schedule.endTime);
    final pickedEnd = await showTimePicker(context: context, initialTime: end, helpText: '종료 시간 선택');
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
      setState(() {
        schedule.date = newDate;
        schedule.startTime = newStartTime;
        schedule.endTime = newEndTime;
      });
      widget.onChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('일정을 수정했어요.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('일정을 수정하지 못했어요.\n$e')),
      );
    }
  }

  bool get _canStartNavigation => !_isLoadingWalk && _stopCoords.any((c) => c != null);

  /// 좌표가 있는 장소만 모아 도보 안내 화면을 엽니다.
  void _startNavigation() {
    final stops = <WalkNavStop>[
      for (var i = 0; i < schedule.stops.length && i < _stopCoords.length; i++)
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
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WalkNavigationScreen(
          stops: stops,
          meetingLocation: schedule.meetingLocation,
          courseLines: _routePaths,
        ),
      ),
    );
  }

  TimeOfDay _parseTime(String text) {
    final parts = text.split(':');
    return TimeOfDay(hour: int.tryParse(parts[0]) ?? 12, minute: int.tryParse(parts[1]) ?? 0);
  }

  String _formatTime(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _SchedulePalette.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 12, 6),
              // 제목은 화면 가운데 (왼쪽 버튼 1개, 오른쪽 2개라 Row에 두면 왼쪽으로 치우친다)
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const Text(
                    '일정 상세',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _SchedulePalette.text),
                  ),
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: _share,
                        tooltip: '공유',
                        icon: const Icon(Icons.ios_share_rounded, size: 22),
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_horiz_rounded, size: 25),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                        color: Colors.white,
                        onSelected: (value) {
                          if (value == 'edit') _editCourse();
                          if (value == 'time') _editSchedule();
                          if (value == 'delete') widget.onDelete();
                        },
                        itemBuilder: (_) => [
                          if (!schedule.isPast) const PopupMenuItem(value: 'edit', child: Text('일정 편집')),
                          const PopupMenuItem(value: 'time', child: Text('날짜·시간 변경')),
                          const PopupMenuItem(value: 'delete', child: Text('일정 삭제', style: TextStyle(color: _SchedulePalette.danger))),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildRouteMap(),
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 0),
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              // 제목을 누르면 그 자리에서 바로 고친다 (내 일정에만 저장)
                              Expanded(
                                child: InlineTitle(
                                  title: schedule.title,
                                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: _SchedulePalette.text, letterSpacing: -0.6),
                                  onSaved: (title) async {
                                    await FirestoreService().renameSchedule(scheduleId: schedule.id, title: title);
                                    if (!mounted) return;
                                    setState(() => schedule.title = title);
                                    widget.onChanged();
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              const _AiBadge(),
                            ],
                          ),
                          const SizedBox(height: 17),
                          _DetailInfoRow(icon: Icons.calendar_month_rounded, text: _formatFullDate(schedule.date)),
                          const SizedBox(height: 10),
                          _DetailInfoRow(
                            icon: Icons.access_time_rounded,
                            text: '${schedule.startTime} – ${schedule.endTime}  ·  총 ${_durationLabel(schedule.startTime, schedule.endTime)}',
                          ),
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const Icon(Icons.people_alt_outlined, size: 21, color: _SchedulePalette.secondaryText),
                              const SizedBox(width: 10),
                              _ParticipantAvatars(names: schedule.participants),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  schedule.participants.join(', '),
                                  style: const TextStyle(fontSize: 13, color: _SchedulePalette.secondaryText),
                                ),
                              ),
                            ],
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 18),
                            child: Divider(height: 1, color: _SchedulePalette.divider),
                          ),
                          for (var i = 0; i < schedule.stops.length; i++) ...[
                            _TimelineStop(
                              stop: schedule.stops[i],
                              index: i,
                              isLast: i == schedule.stops.length - 1,
                              onTap: () => _openPlace(i),
                            ),
                            // 다음 장소까지의 도보 거리/시간
                            if (i < schedule.stops.length - 1)
                              _WalkingSegment(
                                info: i < _walkSegments.length ? _walkSegments[i] : null,
                                isLoading: _isLoadingWalk,
                              ),
                          ],
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _canStartNavigation ? _startNavigation : null,
                      icon: const Icon(Icons.navigation_rounded, size: 20),
                      label: Text(_isLoadingWalk ? '경로 준비 중...' : '출발하기'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.surface,
                        disabledForegroundColor: AppColors.textTertiary,
                        minimumSize: const Size.fromHeight(56),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        textStyle: AppText.headline,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: schedule.isPast ? _editSchedule : (_openingEditor ? null : _editCourse),
                      icon: const Icon(Icons.edit_outlined, size: 19),
                      label: Text(schedule.isPast ? '날짜·시간 변경' : '일정 편집'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: widget.onDelete,
                      icon: const Icon(Icons.delete_outline_rounded, size: 19),
                      label: const Text('일정 삭제'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.danger,
                        minimumSize: const Size.fromHeight(48),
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

class _RouteMapPreview extends StatelessWidget {
  final List<_DemoStop> stops;
  const _RouteMapPreview({required this.stops});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 258,
      width: double.infinity,
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            final positions = <Offset>[
              Offset(width * 0.20, height * 0.20),
              Offset(width * 0.79, height * 0.43),
              Offset(width * 0.49, height * 0.78),
            ];
            return Stack(
              children: [
                const Positioned.fill(child: CustomPaint(painter: _MapBackdropPainter())),
                Positioned.fill(child: CustomPaint(painter: _TriangleRoutePainter(positions: positions))),
                Positioned(
                  left: width * 0.46,
                  top: height * 0.46,
                  child: const Text('광명시', style: TextStyle(fontSize: 17, color: AppColors.textSecondary, fontWeight: FontWeight.w700)),
                ),
                for (var i = 0; i < math.min(3, stops.length); i++)
                  Positioned(
                    left: _labelLeft(width, positions[i].dx, i),
                    top: _labelTop(height, positions[i].dy, i),
                    child: Container(
                      constraints: BoxConstraints(maxWidth: width * 0.38),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.94),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 7, offset: Offset(0, 2))],
                      ),
                      child: Text(
                        stops[i].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _SchedulePalette.text),
                      ),
                    ),
                  ),
                for (var i = 0; i < math.min(3, stops.length); i++)
                  Positioned(
                    left: positions[i].dx - 17,
                    top: positions[i].dy - 18,
                    child: _MapPin(number: i + 1),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  double _labelLeft(double width, double pinX, int index) {
    if (index == 1) return math.max(8.0, pinX - width * 0.48).toDouble();
    return pinX + 16;
  }

  double _labelTop(double height, double pinY, int index) {
    if (index == 0) return pinY - 28;
    if (index == 1) return pinY - 13;
    return pinY + 1;
  }
}

class _MapPin extends StatelessWidget {
  final int number;
  const _MapPin({required this.number});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 35,
      height: 35,
      decoration: BoxDecoration(
        color: _SchedulePalette.primary,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.5),
        boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 5, offset: Offset(0, 2))],
      ),
      alignment: Alignment.center,
      child: Text('$number', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
    );
  }
}

class _MapBackdropPainter extends CustomPainter {
  const _MapBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFFF4F0E8));

    // 지도처럼 보이는 연한 녹지 영역
    final parks = Paint()..color = const Color(0xFFDDEBD8);
    final park1 = Path()
      ..moveTo(0, size.height * 0.05)
      ..lineTo(size.width * 0.22, 0)
      ..lineTo(size.width * 0.36, size.height * 0.20)
      ..lineTo(size.width * 0.25, size.height * 0.42)
      ..lineTo(size.width * 0.08, size.height * 0.36)
      ..close();
    canvas.drawPath(park1, parks);
    final park2 = Path()
      ..moveTo(size.width * 0.30, size.height * 0.53)
      ..lineTo(size.width * 0.60, size.height * 0.48)
      ..lineTo(size.width * 0.70, size.height * 0.70)
      ..lineTo(size.width * 0.53, size.height * 0.95)
      ..lineTo(size.width * 0.28, size.height * 0.82)
      ..close();
    canvas.drawPath(park2, parks);

    // 하천
    final river = Path()
      ..moveTo(size.width * 0.92, -10)
      ..cubicTo(size.width * 0.78, size.height * 0.20, size.width * 0.99, size.height * 0.36, size.width * 0.82, size.height * 0.55)
      ..cubicTo(size.width * 0.72, size.height * 0.69, size.width * 0.92, size.height * 0.83, size.width * 0.82, size.height + 20);
    canvas.drawPath(river, Paint()..color = const Color(0xFFBDE0E7)..style = PaintingStyle.stroke..strokeWidth = size.width * 0.105..strokeCap = StrokeCap.round);
    canvas.drawPath(river, Paint()..color = const Color(0xFFD8EDF0)..style = PaintingStyle.stroke..strokeWidth = size.width * 0.077..strokeCap = StrokeCap.round);

    // 도로와 골목길
    final roadPaint = Paint()..color = const Color(0xFFFFFFFF)..style = PaintingStyle.stroke..strokeWidth = 7;
    final roadEdge = Paint()..color = const Color(0xFFE9E2D7)..style = PaintingStyle.stroke..strokeWidth = 8;
    final roads = <Path>[
      Path()..moveTo(-20, size.height * 0.25)..cubicTo(size.width * .25, size.height * .15, size.width * .62, size.height * .32, size.width + 20, size.height * .25),
      Path()..moveTo(-10, size.height * .62)..cubicTo(size.width * .30, size.height * .51, size.width * .55, size.height * .66, size.width + 20, size.height * .57),
      Path()..moveTo(size.width * .12, -10)..cubicTo(size.width * .25, size.height * .33, size.width * .12, size.height * .68, size.width * .25, size.height + 10),
      Path()..moveTo(size.width * .59, -10)..cubicTo(size.width * .48, size.height * .28, size.width * .66, size.height * .69, size.width * .57, size.height + 10),
      Path()..moveTo(-10, size.height * .86)..lineTo(size.width * .76, size.height * .08),
    ];
    for (final road in roads) {
      canvas.drawPath(road, roadEdge);
      canvas.drawPath(road, roadPaint);
    }

    // 작은 블록을 흩뿌려 지도 질감을 만듭니다.
    final blockPaint = Paint()..color = const Color(0xFFE9E1D5).withOpacity(0.65);
    for (var row = 0; row < 5; row++) {
      for (var col = 0; col < 7; col++) {
        final x = (col * 0.16 + 0.02) * size.width;
        final y = (row * 0.19 + 0.03) * size.height;
        if (x > size.width * 0.76 && y > size.height * 0.1) continue;
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, y, size.width * .045, size.height * .04), const Radius.circular(3)),
          blockPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _TriangleRoutePainter extends CustomPainter {
  final List<Offset> positions;
  const _TriangleRoutePainter({required this.positions});

  @override
  void paint(Canvas canvas, Size size) {
    if (positions.length < 3) return;
    final linePaint = Paint()
      ..color = _SchedulePalette.primary
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    _drawDashedLine(canvas, positions[0], positions[1], linePaint);
    _drawDashedLine(canvas, positions[1], positions[2], linePaint);
    _drawDashedLine(canvas, positions[2], positions[0], linePaint);
  }

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    final delta = end - start;
    final distance = delta.distance;
    if (distance == 0) return;
    final direction = delta / distance;
    const dashLength = 7.0;
    const gapLength = 5.0;
    var current = 0.0;
    while (current < distance) {
      final finish = math.min(current + dashLength, distance);
      canvas.drawLine(start + direction * current, start + direction * finish, paint);
      current += dashLength + gapLength;
    }
  }

  @override
  bool shouldRepaint(covariant _TriangleRoutePainter oldDelegate) => oldDelegate.positions != positions;
}

class _DetailInfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _DetailInfoRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 21, color: _SchedulePalette.secondaryText),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 14, color: _SchedulePalette.secondaryText))),
      ],
    );
  }
}

class _TimelineStop extends StatelessWidget {
  final _DemoStop stop;
  final int index;
  final bool isLast;
  final VoidCallback onTap;
  const _TimelineStop({required this.stop, required this.index, required this.isLast, required this.onTap});

  @override
  Widget build(BuildContext context) {
    // 누르면 장소 정보 화면 (추천 코스 목록과 같은 화면)
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: _content(),
    );
  }

  Widget _content() {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 32,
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
                    child: Container(width: 2, color: const Color(0xFFFFC19C), margin: const EdgeInsets.symmetric(vertical: 3)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 9),
          Padding(
            padding: const EdgeInsets.only(bottom: 15),
            child: SizedBox(
              width: 76,
              height: 76,
              child: _StopThumbnail(key: ValueKey(stop.name), stop: stop, compact: true),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 1, bottom: 17),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stop.timeRange, style: const TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText)),
                  const SizedBox(height: 5),
                  Text(stop.name, style: const TextStyle(fontSize: 15, color: _SchedulePalette.text, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('${stop.category}  ·  ${stop.location}  ·  ${stop.distance}', style: const TextStyle(fontSize: 11, color: _SchedulePalette.secondaryText)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 타임라인의 두 장소 사이에 들어가는 도보 이동 정보 행입니다.
class _WalkingSegment extends StatelessWidget {
  final _WalkInfo? info;
  final bool isLoading;
  const _WalkingSegment({required this.info, required this.isLoading});

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (isLoading) {
      content = const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.6, color: _SchedulePalette.primary),
          ),
          SizedBox(width: 7),
          Text('도보 거리 계산 중…', style: TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText)),
        ],
      );
    } else if (info == null) {
      content = const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.directions_walk_rounded, size: 15, color: _SchedulePalette.secondaryText),
          SizedBox(width: 5),
          Text('도보 정보를 불러오지 못했어요', style: TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText)),
        ],
      );
    } else {
      final walk = info!;
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.directions_walk_rounded, size: 15, color: _SchedulePalette.primary),
          const SizedBox(width: 5),
          Text(
            '도보 약 ${walk.minutesLabel}',
            style: const TextStyle(fontSize: 12, color: _SchedulePalette.text, fontWeight: FontWeight.w700),
          ),
          Text(
            '  ·  ${walk.distanceLabel}',
            style: const TextStyle(fontSize: 12, color: _SchedulePalette.secondaryText),
          ),
          if (walk.isEstimated)
            const Text(
              '  ·  추정',
              style: TextStyle(fontSize: 11, color: _SchedulePalette.secondaryText),
            ),
          if (walk.isLong)
            const Text(
              '  ·  조금 멀어요',
              style: TextStyle(fontSize: 12, color: _SchedulePalette.primary, fontWeight: FontWeight.w600),
            ),
        ],
      );
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 32,
            child: Center(
              child: Container(width: 2, color: const Color(0xFFFFC19C)),
            ),
          ),
          const SizedBox(width: 9),
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: content,
            ),
          ),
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

String _formatFullDate(DateTime date) =>
    '${date.year}년 ${date.month}월 ${date.day}일 (${['월', '화', '수', '목', '금', '토', '일'][date.weekday - 1]})';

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
  String title; // 사용자가 바꿀 수 있음
  DateTime date;
  String startTime;
  String endTime;
  final List<String> participants;
  List<_DemoStop> stops; // 일정 편집으로 바뀔 수 있음
  bool isPast;
  final SelectedLocation? meetingLocation; // 코스를 만들 때 고른 만날 장소
  final ReviewContext reviewContext; // 코스를 만들 때의 설문 답 (AI 맞춤 후기 요약용)

  _DemoSchedule({
    required this.id,
    this.courseId = '',
    required this.title,
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.participants,
    required this.stops,
    this.isPast = false,
    this.meetingLocation,
    this.reviewContext = const ReviewContext(),
  });

  factory _DemoSchedule.fromSavedRecord(SavedScheduleRecord record) {
    return _DemoSchedule(
      id: record.id,
      courseId: record.courseId,
      title: record.title,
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
              ))
          .toList(),
      isPast: record.isPast,
      meetingLocation: record.meetingLocation,
      reviewContext: record.reviewContext,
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
enum _ShareMap { kakao, naver }

class _DemoStop {
  final String name;
  final String category;
  final String location;
  final String timeRange;
  final String distance;
  final double? x; // 경도
  final double? y; // 위도
  final String placeUrl; // 카카오맵 가게 링크 (공유용)
  final String reason; // AI 추천 이유
  final String googlePlaceId; // Google 장소 id (없으면 빈 문자열)
  final String emoji;
  final Color tint;

  const _DemoStop({
    required this.name,
    required this.category,
    required this.location,
    required this.timeRange,
    required this.distance,
    this.x,
    this.y,
    this.placeUrl = '',
    this.reason = '',
    this.googlePlaceId = '',
    required this.emoji,
    required this.tint,
  });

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
      location: location,
      timeRange: timeRange,
      distance: distance,
      x: x,
      y: y,
      placeUrl: placeUrl,
      reason: reason,
      googlePlaceId: googlePlaceId,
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
}