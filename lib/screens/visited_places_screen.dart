import 'dart:async';

import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/visit.dart';
import '../services/firestore_service.dart';
import '../services/visit_service.dart';
import '../utils/kst.dart';
import '../widgets/visit_widgets.dart';
import 'course_reuse_screen.dart';
import 'home_screen.dart';
import 'schedule_screen.dart';

/// 마이 › 다녀온 곳 (2026-12-03 시안 8번): 후기를 남긴 코스와 장소를 모아 보고 고친다. 나만 본다.
/// - 다시 안 넣는 곳: 아쉬웠다고 남긴 곳. [다시 넣기]로 다음 추천에 다시 나올 수 있게 한다 (이 화면에선 [되돌리기]도)
/// - 좋았던 코스: [다시 가기]로 같은 코스를 새 날짜에 (course_reuse_screen.dart)
/// - 다녀온 기록: 누르면 그 일정 상세(남긴 후기·후기 고치기)
/// - 다녀온 곳 기록하기 켜기·끄기, 기록 모두 지우기
class VisitedPlacesScreen extends StatefulWidget {
  const VisitedPlacesScreen({super.key});

  @override
  State<VisitedPlacesScreen> createState() => _VisitedPlacesScreenState();
}

class _VisitedPlacesScreenState extends State<VisitedPlacesScreen> {
  StreamSubscription<List<SavedScheduleRecord>>? _subscription;
  List<SavedScheduleRecord>? _records;
  bool _failed = false;

  /// 이 화면에서 다시 넣은 곳: 목록에서 바로 빼지 않고 [되돌리기]를 보여 준다
  final Map<String, SkippedPlace> _restored = {};
  final Set<String> _restoredKeys = {};

  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    VisitService.instance.start();
    _subscription = FirestoreService().watchSchedules().listen(
      (records) {
        if (mounted) setState(() => _records = records);
      },
      onError: (Object e) {
        debugPrint('다녀온 곳 불러오기 실패: $e');
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _showMessage(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        action: action,
        // 버튼이 있어도 시간이 지나면 닫히게 (버그 점검 M8)
        persist: action == null ? null : false,
      ));
  }

  Future<void> _restore(SkippedPlace place) async {
    setState(() {
      _restored[place.key] = place;
      _restoredKeys.add(place.key);
    });
    try {
      await VisitService.instance.restorePlace(place);
    } catch (e) {
      debugPrint('다시 넣기 실패: $e');
      if (!mounted) return;
      setState(() => _restoredKeys.remove(place.key));
      _showMessage('바꾸지 못했어요. 잠시 후 다시 시도해 주세요.');
    }
  }

  Future<void> _skipAgain(SkippedPlace place) async {
    setState(() => _restoredKeys.remove(place.key));
    try {
      await VisitService.instance.skipAgain(place);
    } catch (e) {
      debugPrint('다시 넣기 되돌리기 실패: $e');
      if (!mounted) return;
      setState(() => _restoredKeys.add(place.key));
      _showMessage('바꾸지 못했어요. 잠시 후 다시 시도해 주세요.');
    }
  }

  /// 다녀온 기록을 누르면 일정 탭의 그 일정 상세 (남긴 후기·후기 고치기)
  void _openSchedule(SavedScheduleRecord record) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    HomeScreen.tabRequest.value = HomeScreen.scheduleTab;
    ScheduleScreen.openRequest.value = record.id;
  }

  Future<void> _setRecording(bool on) async {
    try {
      await VisitService.instance.setRecording(on);
    } catch (e) {
      debugPrint('기록하기 바꾸기 실패: $e');
      if (mounted) _showMessage('바꾸지 못했어요. 잠시 후 다시 시도해 주세요.');
    }
  }

  Future<void> _clearAll(List<SavedScheduleRecord> records) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
        title: const Text('기록을 모두 지울까요?'),
        content: const Text(
          '남긴 후기와 길찾기 도착 기록, 다시 안 넣는 곳이 모두 지워져요. 일정과 코스는 그대로 남아요.\n지운 기록은 되돌릴 수 없어요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('취소', style: TextStyle(color: AppColors.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      await VisitService.instance.clearAll(records);
      if (!mounted) return;
      setState(() {
        _restored.clear();
        _restoredKeys.clear();
      });
      _showMessage('기록을 모두 지웠어요');
    } catch (e) {
      debugPrint('기록 모두 지우기 실패: $e');
      if (mounted) _showMessage('지우지 못했어요. 잠시 후 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        title: const Text('다녀온 곳'),
        centerTitle: true,
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    final records = _records;
    if (records == null) {
      if (_failed) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: Text(
              '다녀온 곳을 불러오지 못했어요.\n인터넷 연결을 확인해 주세요.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.textSecondary),
            ),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    return ValueListenableBuilder<VisitPrefs>(
      valueListenable: VisitService.instance.prefs,
      builder: (context, prefs, _) => _buildList(records, prefs),
    );
  }

  Widget _buildList(List<SavedScheduleRecord> records, VisitPrefs prefs) {
    final now = Kst.now();
    // 이 화면에서 다시 넣은 곳은 회원 문서에서 빠진 뒤에도 [되돌리기]와 함께 남기고,
    // 되돌린 곳은 회원 문서에 다시 들어오기 전에도 그대로 보여 준다 (누르는 순간 줄이 사라졌다 나오지 않게)
    final places = <String, SkippedPlace>{
      for (final p in _restored.values) p.key: p,
      for (final s in prefs.skipped) s.key: s,
    }.values.toList()
      ..sort((a, b) => (b.addedAt ?? DateTime(0)).compareTo(a.addedAt ?? DateTime(0)));
    final skippedCount = places.where((p) => !_restoredKeys.contains(p.key)).length;
    final liked = VisitRules.likedCourses(records, now);
    final visited = VisitRules.visited(records).where((r) => r.visit.course != CourseVerdict.skipped).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text('후기를 남긴 코스와 장소예요. 나만 볼 수 있어요.', style: AppText.caption),
        ),
        const SizedBox(height: 12),
        _Section(
          title: '다시 안 넣는 곳',
          count: skippedCount,
          empty: '아쉬웠다고 남긴 곳이 여기에 모여요. 다음 코스 추천에서 빼 드려요.',
          children: [
            for (final place in places)
              _SkippedRow(
                place: place,
                restored: _restoredKeys.contains(place.key),
                onRestore: () => _restore(place),
                onUndo: () => _skipAgain(place),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _Section(
          title: '좋았던 코스',
          count: liked.length,
          empty: '좋았어요를 남긴 코스가 여기에 모여요. 같은 코스로 다시 갈 수 있어요.',
          children: [
            for (final record in liked)
              _LikedRow(record: record, onReuse: () => startCourseReuse(context, record)),
          ],
        ),
        const SizedBox(height: 12),
        _Section(
          title: '다녀온 기록',
          count: visited.length,
          empty: '다녀온 다음 날 홈에서 코스가 어땠는지 물어볼게요.',
          dense: true,
          children: [
            for (var i = 0; i < visited.length; i++)
              _VisitedRow(
                record: visited[i],
                last: i == visited.length - 1,
                onTap: () => _openSchedule(visited[i]),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _buildSettings(records, prefs),
      ],
    );
  }

  Widget _buildSettings(List<SavedScheduleRecord> records, VisitPrefs prefs) {
    return _Card(
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '다녀온 곳 기록하기',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                      ),
                      SizedBox(height: 2),
                      Text('끄면 다음 날 묻지 않고, 길찾기 도착도 적지 않아요', style: AppText.caption),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Switch(
                  value: prefs.recording,
                  activeThumbColor: Colors.white,
                  activeTrackColor: AppColors.primary,
                  onChanged: _setRecording,
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.dividerSoft),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _clearing ? null : () => _clearAll(records),
              icon: _clearing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textTertiary),
                    )
                  : const Icon(Icons.delete_outline_rounded, size: 20),
              label: const Text('기록 모두 지우기'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textSecondary,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                textStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 흰 카드 (마이페이지와 같은 옅은 그림자)
class _Card extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const _Card({required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [BoxShadow(color: Color(0x0F191F28), blurRadius: 3, offset: Offset(0, 1))],
      ),
      child: child,
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final int count;
  final String empty;
  final List<Widget> children;

  /// 줄 사이 간격 없이 줄마다 구분선 (다녀온 기록)
  final bool dense;

  const _Section({
    required this.title,
    required this.count,
    required this.empty,
    required this.children,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    return _Card(
      padding: dense ? const EdgeInsets.fromLTRB(16, 16, 16, 8) : const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              text: '$title ',
              children: [
                TextSpan(
                  text: '$count',
                  style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.textSecondary),
                ),
              ],
            ),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          if (children.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: 8, bottom: dense ? 8 : 0),
              child: Text(empty, style: AppText.caption),
            )
          else
            for (final child in children)
              Padding(padding: EdgeInsets.only(top: dense ? 0 : 12), child: child),
        ],
      ),
    );
  }
}

class _SkippedRow extends StatelessWidget {
  final SkippedPlace place;
  final bool restored;
  final VoidCallback onRestore;
  final VoidCallback onUndo;

  const _SkippedRow({
    required this.place,
    required this.restored,
    required this.onRestore,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) {
    final visitedOn = place.visitedOn;
    final detail = [
      if (place.area.isNotEmpty) place.area,
      if (visitedOn != null) '${VisitRules.shortDate(visitedOn)} 아쉬웠어요' else '아쉬웠어요',
    ].join(' · ');
    return Row(
      children: [
        VisitCategoryTile(category: place.category, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                place.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              ),
              restored
                  ? const Text(
                      '다음 코스에 다시 넣을 수 있어요',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: visitSuccessText),
                    )
                  : Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
            ],
          ),
        ),
        const SizedBox(width: 8),
        restored
            ? TextButton(
                onPressed: onUndo,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('되돌리기', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              )
            : OutlinedButton(
                onPressed: onRestore,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.divider),
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: const Text('다시 넣기', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
      ],
    );
  }
}

class _LikedRow extends StatelessWidget {
  final SavedScheduleRecord record;
  final VoidCallback onReuse;

  const _LikedRow({required this.record, required this.onReuse});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                record.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              ),
              Text(
                '${VisitRules.shortDate(record.date)} · 장소 ${record.stops.length}곳',
                style: AppText.caption,
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        FilledButton(
          onPressed: onReuse,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primarySoft,
            foregroundColor: AppColors.primaryText,
            elevation: 0,
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text('다시 가기', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

class _VisitedRow extends StatelessWidget {
  final SavedScheduleRecord record;
  final bool last;
  final VoidCallback onTap;

  const _VisitedRow({required this.record, required this.last, required this.onTap});

  /// '12월 5일 · 좋았어요 1 · 아쉬웠어요 1'
  static String summaryOf(SavedScheduleRecord record) {
    var good = 0, bad = 0, missed = 0;
    for (final stop in VisitRules.stopsOf(record)) {
      switch (record.visit.placeVerdict(stop.key)) {
        case PlaceVerdict.good:
          good++;
        case PlaceVerdict.bad:
          bad++;
        case PlaceVerdict.notVisited:
          missed++;
        case null:
          break;
      }
    }
    return [
      VisitRules.shortDate(record.date),
      if (good > 0) '좋았어요 $good',
      if (bad > 0) '아쉬웠어요 $bad',
      if (missed > 0) '안 갔어요 $missed',
      if (good + bad + missed == 0 && record.visit.course != null) record.visit.course!.label,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: last ? null : const Border(bottom: BorderSide(color: AppColors.dividerSoft)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                  Text(summaryOf(record), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
          ],
        ),
      ),
    );
  }
}
