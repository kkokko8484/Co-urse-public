import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../screens/home_screen.dart';
import '../screens/login_required.dart';
import '../screens/schedule_screen.dart';
import '../services/firestore_service.dart';
import '../utils/kst.dart';
import 'month_calendar.dart';
import 'wheel_time_picker.dart';

/// 코스를 일정으로 등록하는 데 필요한 조각들.
/// 추천 코스 화면(한 화면에서 바로 등록)과 코스 확인 화면이 함께 쓴다.
/// - [ScheduleWhen]: 날짜·시작 시각·함께할 시간과 표시용 글자
/// - [ScheduleSummaryCard]: "11월 27일 (금) 18:00 ~ 22:00 / 만나는 곳 · 누구 · 4시간 [변경]"
/// - [editScheduleWhen]: [변경]을 눌렀을 때 날짜·시작 시각만 고치는 시트
/// - [registerCourseSchedule]: 로그인 확인 → 코스·일정 저장 → 일정 탭의 그 일정으로 이동

/// 날짜·시작 시각·함께할 시간 (함께할 시간은 코스 구성과 묶여 있어서 바꾸지 않는다)
class ScheduleWhen {
  final DateTime date;
  final TimeOfDay startTime;
  final int durationHours;

  /// 함께할 시간을 분까지 정할 때 (같은 코스로 다시 가기: 지난 일정이 3시간 20분이면 200). 없으면 [durationHours]시간
  final int? durationMinutes;

  const ScheduleWhen({
    required this.date,
    required this.startTime,
    required this.durationHours,
    this.durationMinutes,
  });

  static const List<String> _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  static DateTime get today {
    final now = Kst.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// 흐름에서 고른 날짜·시작 시각 (날짜가 없으면 오늘)
  /// 2026-11-24 버그 점검 M10: 지난 날짜(설문 중 자정이 지남)를 말없이 오늘로 바꾸지 않는다. 시각은 그대로라
  /// 약속이 하루 밀렸다. 그대로 두면 등록할 때 '지난 시간' 검사가 막고 [변경]으로 고르게 안내한다.
  factory ScheduleWhen.fromFlow(CourseFlowData data) {
    final date = data.date ?? today;
    return ScheduleWhen(
      date: DateTime(date.year, date.month, date.day),
      startTime: data.startTime,
      durationHours: data.durationHours,
    );
  }

  ScheduleWhen copyWith({DateTime? date, TimeOfDay? startTime}) => ScheduleWhen(
        date: date ?? this.date,
        startTime: startTime ?? this.startTime,
        durationHours: durationHours,
        durationMinutes: durationMinutes,
      );

  int get startMinutes => startTime.hour * 60 + startTime.minute;
  int get totalMinutes => durationMinutes ?? durationHours * 60;
  int get endMinutes => startMinutes + totalMinutes;

  DateTime get startAt => DateTime(date.year, date.month, date.day, startTime.hour, startTime.minute);

  static String fmt(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String fmtMinutes(int minutes) {
    final m = minutes % (24 * 60);
    return fmt(TimeOfDay(hour: m ~/ 60, minute: m % 60));
  }

  String get startText => fmt(startTime);
  String get endText => fmtMinutes(endMinutes);

  /// 예: 11월 2일 (토) 22:00 ~ 다음 날 02:00
  String get summary {
    final nextDay = endMinutes >= 24 * 60 ? '다음 날 ' : '';
    return '${date.month}월 ${date.day}일 (${_weekdays[date.weekday - 1]}) '
        '$startText ~ $nextDay$endText';
  }

  /// 예: 하안동 · 친구 · 4시간
  /// 2026-11-24 버그 점검 L4: '누구와'에 직접 적은 말도 보이게 라벨을 쓴다. (예: [친구, 기타] + "동호회" → 친구, 동호회)
  String subSummary(CourseFlowData data) => [
        if (data.meetingLocation != null) data.meetingLocation!.displayName,
        if (data.withWhomLabels.isNotEmpty) data.withWhomLabels.join(', '),
        '$durationHours시간',
      ].join(' · ');

  /// 이 날짜·시각을 약속 정보에 반영한다 (코스 저장에 함께 기록된다).
  CourseFlowData applyTo(CourseFlowData data) => data
    ..date = date
    ..startTime = startTime
    ..durationHours = durationHours;
}

/// 위쪽 약속 요약 + [변경]
class ScheduleSummaryCard extends StatelessWidget {
  final String summary;
  final String subSummary;
  final VoidCallback onEdit;

  /// 두 줄 아래, 글자 줄에 맞춰 붙는 것 (상황별 결과의 날씨 알약, 2026-12-09 모임 접은 약속 카드처럼)
  final Widget? footer;

  const ScheduleSummaryCard({
    super.key,
    required this.summary,
    required this.subSummary,
    required this.onEdit,
    this.footer,
  });

  /// 달력 아이콘(20) + 간격(12): [footer]를 글자 줄에 맞춘다
  static const double _textIndent = 32;

  @override
  Widget build(BuildContext context) {
    final footer = this.footer;
    return Container(
      width: double.infinity,
      // 주황 배경 대신 테두리 없는 회색 바탕 (주황은 버튼에만)
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: footer == null
          ? _row()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _row(),
                Padding(padding: const EdgeInsets.only(left: _textIndent), child: footer),
              ],
            ),
    );
  }

  Widget _row() {
    return Row(
      children: [
        const Icon(Icons.calendar_today_rounded, size: 20, color: AppColors.textSecondary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                summary,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subSummary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        TextButton(
          onPressed: onEdit,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textPrimary,
            backgroundColor: AppColors.background,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: AppColors.divider),
            ),
          ),
          child: const Text('변경', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

/// [변경]: 날짜·시작 시각만 고치는 바텀시트. 바꾸지 않고 닫으면 null.
/// [event]: 행사로 만든 코스면 그 행사의 기간·시간. 열리는 날만 고를 수 있고, 시간이 안 맞으면 바꾸지 않는다.
Future<ScheduleWhen?> editScheduleWhen(
  BuildContext context,
  ScheduleWhen current, {
  EventWindow? event,
}) async {
  // M10: 지난 날짜(설문 중 자정이 지남)는 달력에서 고를 수 없으니 오늘부터 고르게 한다.
  var date = current.date.isBefore(ScheduleWhen.today) ? ScheduleWhen.today : current.date;
  var time = current.startTime;
  String? problem;

  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setSheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '날짜·시간 변경',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                '함께할 시간(${current.durationHours}시간)은 코스에 맞춰 그대로 둬요.',
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 14),
              MonthCalendar(
                selectedDate: date,
                firstDate: ScheduleWhen.today,
                lastDate: event?.end,
                isClosed: event == null ? null : (d) => !event.openOn(d),
                onSelected: (d) => setSheet(() {
                  date = d;
                  problem = null;
                }),
              ),
              if (event != null) ...[
                const SizedBox(height: 10),
                Text('행사 ${event.summary}', style: AppText.small),
              ],
              const SizedBox(height: 14),
              _TimeBox(
                label: '시작 시간',
                time: ScheduleWhen.fmt(time),
                onTap: () async {
                  final picked = await showWheelTimePicker(
                    context: sheetContext,
                    initialTime: time,
                    title: '시작 시간',
                    date: date,
                  );
                  if (picked != null) {
                    setSheet(() {
                      time = picked;
                      problem = null;
                    });
                  }
                },
              ),
              if (problem != null) ...[
                const SizedBox(height: 8),
                Text(problem!, style: AppText.caption.copyWith(color: AppColors.danger)),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                    ),
                  ),
                  onPressed: () {
                    // 행사 코스면 행사 기간·시간 안이어야 바꾼다.
                    final reason = event?.check(date, time);
                    if (reason != null) {
                      setSheet(() => problem = reason);
                      return;
                    }
                    Navigator.of(sheetContext).pop(true);
                  },
                  child: const Text(
                    '변경하기',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  if (changed != true) return null;
  return current.copyWith(date: date, startTime: time);
}

/// 2026-11-24 버그 점검 H11: 일정 저장 시간 제한. 와이파이가 끊기면 Firestore 저장이 서버 응답을 기다리느라
/// 끝나지 않아 버튼이 계속 돌았다.
const Duration scheduleSaveTimeout = Duration(seconds: 15);

/// 2026-11-24 버그 점검 L10: 약속(흐름) 하나의 일정 저장
class _ScheduleSave {
  _ScheduleSave(this.future, this.signature);

  /// 저장한 일정 id
  final Future<String> future;

  /// 무엇을 저장했는지 (코스 장소·날짜·시간). 같은 약속이라도 저장한 뒤 코스나 시간을 바꿔 다시 등록하면
  /// 바꾼 코스를 새로 저장한다. (같은 내용이면 같은 일정이 두 개 생기지 않게 이 저장을 다시 쓴다)
  final String signature;

  /// 저장이 끝났으면 일정 id (다시 등록하면 '이미 일정에 등록한 약속'이라고 알린다)
  String? savedId;

  /// 기다리던 화면이 시간 제한으로 손을 뗐는지. 그러면 늦게라도 저장이 끝났을 때 따로 알린다.
  bool notifyLate = false;
}

/// 약속(흐름)마다 진행 중이거나 끝난 일정 저장. 같은 약속을 다시 등록하면 새로 저장하지 않고 이 저장을 기다린다.
/// (저장 중에 뒤로 갔다 와서 다시 누르거나, 시간 제한이 지난 뒤 다시 눌러도 같은 일정이 두 개 생기지 않게.
/// 시간 제한이 지나도 Firestore는 연결되면 마저 저장한다)
final Expando<_ScheduleSave> _scheduleSaves = Expando('일정 저장');

_ScheduleSave _scheduleSaveFor(CourseFlowData data, String signature, Future<String> Function() save) {
  final existing = _scheduleSaves[data];
  if (existing != null && existing.signature == signature) return existing;
  final created = _ScheduleSave(save(), signature);
  _scheduleSaves[data] = created;
  // 실패하면 잊어서 다시 시도할 수 있게 한다.
  created.future.then<void>((id) {
    created.savedId = id;
  }, onError: (Object _) {
    if (identical(_scheduleSaves[data], created)) _scheduleSaves[data] = null;
  });
  return created;
}

/// [data] 약속의 일정 저장: 진행 중이거나 끝난 저장이 있으면 그 결과를, 없으면 [save]로 새로 저장한다. (L10)
@visibleForTesting
Future<String> saveScheduleOnce(CourseFlowData data, Future<String> Function() save, {String signature = ''}) =>
    _scheduleSaveFor(data, signature, save).future;

/// 저장할 내용의 구분 값: 코스 장소(칸·이름)와 날짜·시간
String _scheduleSignature(RecommendedCourse course, ScheduleWhen when) => [
      for (final s in course.stops) '${s.category}:${s.name}',
      '${when.date.year}-${when.date.month}-${when.date.day}',
      when.startText,
      when.endText,
    ].join('|');

/// H11: 저장 실패 안내. Firestore 오류 원문(영어)은 보여 주지 않는다.
String _saveErrorMessage(Object error) {
  if (error is FirebaseException && (error.code == 'unavailable' || error.code == 'deadline-exceeded')) {
    return '저장하지 못했어요. 인터넷 연결을 확인해 주세요.';
  }
  return '저장하지 못했어요. 잠시 후 다시 시도해 주세요.';
}

/// 코스를 일정에 등록한다: 지난 시각이면 막고, 회원 로그인을 확인한 뒤 코스·일정을 저장하고
/// 홈의 일정 탭에서 방금 저장한 일정 상세를 연다. 저장했으면 true.
/// 호출한 화면은 스택에 남아 있으므로 로그인하고 돌아와도 만든 약속 정보가 유지된다.
/// [titleEdited]: 등록하기 전에 사용자가 코스 이름을 직접 바꿨으면 true (나중에 장소를 고쳐도 그 이름을 그대로 둔다)
Future<bool> registerCourseSchedule(
  BuildContext context, {
  required CourseFlowData data,
  required RecommendedCourse course,
  required ScheduleWhen when,
  EventWindow? event,
  bool titleEdited = false,
}) async {
  // L10: 저장하는 동안 화면이 닫혀도(뒤로) 안내하고 일정을 열 수 있게 미리 잡아 둔다.
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);

  // M10: 설문 중 자정이 지나 날짜가 지났어도 여기서 막힌다. (날짜를 오늘로 바꾸지 않으므로)
  if (when.startAt.isBefore(Kst.now())) {
    messenger.showSnackBar(
      const SnackBar(content: Text('이미 지난 시간이에요. [변경]에서 날짜와 시작 시간을 다시 골라 주세요.')),
    );
    return false;
  }

  // 행사로 만든 코스는 행사 기간·시간 안에서만 저장한다. (마지막 확인)
  final problem = event?.check(when.date, when.startTime);
  if (problem != null) {
    messenger.showSnackBar(SnackBar(content: Text('$problem. [변경]에서 다시 골라 주세요.')));
    return false;
  }

  // 모임 참여용 게스트(익명) 계정도 일정 저장은 회원가입이 필요하다.
  final loggedIn = await ensureMemberLogin(
    context,
    feature: '일정 등록은',
    detail: '로그인하면 지금 만든 코스를 바로 일정에 등록해 드릴게요.',
  );
  if (!loggedIn || !context.mounted) return false;

  // 3. 홈의 일정 탭으로 돌아가서 방금 저장한 일정 상세를 연다.
  //    상세 화면이 흐름 화면들과 함께 닫히지 않도록 먼저 홈까지 닫는다.
  void openSchedule(String scheduleId) {
    if (!navigator.mounted) return;
    navigator.popUntil((route) => route.isFirst);
    HomeScreen.tabRequest.value = HomeScreen.scheduleTab;
    ScheduleScreen.openRequest.value = scheduleId;
  }

  // 저장이 끝났다고 알린다. 등록한 화면이 이미 닫혔으면(저장 중 뒤로) 지금 화면을 두고 [보기]로 열게 한다.
  void announce(String scheduleId, {required bool screenOpen, bool already = false}) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(already ? '이미 일정에 등록한 약속이에요' : '일정에 등록했어요!'),
        // 버튼이 있는 안내도 저절로 사라지게 (Flutter 3.41은 기본으로 계속 띄운다)
        persist: screenOpen ? null : false,
        action: screenOpen ? null : SnackBarAction(label: '보기', onPressed: () => openSchedule(scheduleId)),
      ));
    if (screenOpen) openSchedule(scheduleId);
  }

  final firestore = FirestoreService();
  // L10: 같은 약속·같은 코스를 저장 중이거나 이미 저장했으면 새로 저장하지 않고 그 저장을 기다린다.
  // (저장한 뒤 코스나 시간을 바꿨으면 바꾼 코스를 새로 저장한다)
  final save = _scheduleSaveFor(data, _scheduleSignature(course, when), () async {
    // 1. 코스 저장
    final courseId = await firestore.saveCourse(data: when.applyTo(data), course: course);

    // 2. 일정 저장 (종료가 자정을 넘기면 다음 날 시각으로 저장된다)
    return firestore.saveSchedule(
      courseId: courseId,
      date: when.date,
      startTime: when.startText,
      endTime: when.endText,
      customTitle: titleEdited ? course.headerTitle.replaceAll('\n', ' ') : null,
    );
  });
  // 이 화면이 기다리는 동안은 늦은 안내를 하지 않는다 (끝나면 여기서 알린다).
  save.notifyLate = false;
  final already = save.savedId != null;

  try {
    final scheduleId = await save.future.timeout(scheduleSaveTimeout);
    // L10: 저장 중에 화면이 닫혔어도 안내한다. (전에는 아무 말이 없어서 다시 저장해 같은 일정이 두 개 생겼다)
    announce(scheduleId, screenOpen: context.mounted, already: already);
    return true;
  } on TimeoutException {
    // H11: 시간이 지나면 손을 떼고 안내한다. Firestore는 연결되면 마저 저장하므로, 늦게라도 끝나면 그때 알린다.
    debugPrint('일정 저장이 ${scheduleSaveTimeout.inSeconds}초 안에 끝나지 않음');
    if (!save.notifyLate) {
      save.notifyLate = true;
      save.future.then<void>((scheduleId) {
        if (!save.notifyLate) return;
        save.notifyLate = false;
        announce(scheduleId, screenOpen: false);
      }, onError: (Object _) {});
    }
    messenger.showSnackBar(
      const SnackBar(content: Text('저장이 늦어지고 있어요. 인터넷 연결을 확인하고 다시 눌러 주세요.')),
    );
    return false;
  } catch (e) {
    debugPrint('일정 저장 실패: $e');
    messenger.showSnackBar(SnackBar(content: Text(_saveErrorMessage(e))));
    return false;
  }
}

class _TimeBox extends StatelessWidget {
  final String label;
  final String time;
  final VoidCallback onTap;

  const _TimeBox({
    required this.label,
    required this.time,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textTertiary)),
            const SizedBox(height: 4),
            Text(
              time,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
