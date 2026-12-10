import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../models/visit.dart';
import '../utils/kst.dart';
import 'auth_stream.dart';
import 'firestore_service.dart';
import 'google_places_service.dart';
import 'kakao_local_service.dart';

/// 다녀온 코스 기억하기의 저장·불러오기 (models/visit.dart 맨 위 설명 참고).
/// - 일정 후기·도착 기록: schedules/{id}.visit (내 일정 문서)
/// - 다시 안 넣는 곳·기록하기 켜짐: users/{uid}.skipPlaces, users/{uid}.visitRecording (내 회원 문서)
/// 회원 문서를 [prefs]로 늘 따라가서, 추천 엔진이 기다리지 않고 바로 다시 안 넣는 곳을 본다.
class VisitService {
  VisitService._();

  static final VisitService instance = VisitService._();

  // 단위 테스트에서 Firebase 없이 [prefs]를 읽을 수 있게 필요할 때만 꺼낸다.
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// 지금 로그인한 회원의 기록 설정 (로그아웃·게스트면 기본값)
  final ValueNotifier<VisitPrefs> prefs = ValueNotifier(VisitPrefs.initial);

  /// 기록 모두 지우기를 할 때마다 1씩 는다 (홈이 이번 실행에서 기억해 둔 답을 버리게)
  final ValueNotifier<int> clearedCount = ValueNotifier(0);

  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSubscription;
  String? _uid;

  // 지금 회원의 일정 (홈이 일정 목록을 받을 때마다 [noteSchedules]로 넘긴다. 일정을 따로 다시 읽지 않는다)
  List<SavedScheduleRecord> _schedules = const [];

  /// 홈이 시작할 때 부른다. 로그인이 바뀌면 그 회원의 문서를 따라간다.
  void start() {
    _authSubscription ??= accountChanges().listen(_follow);
  }

  /// 홈이 내 일정 목록을 받을 때마다 부른다 ([visitedKeys]가 쓴다)
  void noteSchedules(List<SavedScheduleRecord> schedules) => _schedules = schedules;

  /// 다음 혼자 코스에서 뒤로 미룰 다녀온 곳의 열쇠 ([VisitRules.visitedKeys]). 기록하기를 껐으면 비어 있다.
  /// 부를 때 시각으로 정한다 (오늘 일정이 끝나면 바로 다녀온 곳이 된다).
  Set<String> visitedKeys({DateTime? now}) =>
      prefs.value.recording ? VisitRules.visitedKeys(_schedules, now ?? Kst.now()) : const {};

  void _follow(User? user) {
    final uid = (user == null || user.isAnonymous) ? null : user.uid;
    if (uid == _uid && _userSubscription != null) return;
    _uid = uid;
    // 다른 계정의 일정으로 다녀온 곳을 정하지 않게 비운다 (새 계정의 일정은 홈이 곧 다시 넘긴다)
    _schedules = const [];
    _userSubscription?.cancel();
    _userSubscription = null;
    if (uid == null) {
      prefs.value = VisitPrefs.initial;
      return;
    }
    _userSubscription = _db.collection('users').doc(uid).snapshots().listen(
      (doc) => prefs.value = VisitPrefs.fromUserDoc(doc.data()),
      onError: (Object e) => debugPrint('다녀온 기록 설정 불러오기 실패: $e'),
    );
  }

  String get _currentUid {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) throw StateError('로그인이 필요한 기능입니다.');
    return user.uid;
  }

  DocumentReference<Map<String, dynamic>> get _userDoc => _db.collection('users').doc(_currentUid);

  DocumentReference<Map<String, dynamic>> _scheduleDoc(String scheduleId) =>
      _db.collection('schedules').doc(scheduleId);

  /// 일정 [scheduleId]의 후기를 [course]·[places]로 정한다. (둘 다 비면 후기를 지운다, 도착 기록은 그대로)
  /// 아쉬웠던 곳은 다시 안 넣는 곳에 더하고, 이 일정에서 전에 아쉬웠다고 했다가 바꾼 곳은 다시 안 넣는 곳에서 뺀다.
  Future<void> saveVisit({
    required String scheduleId,
    required DateTime date,
    required List<VisitStop> stops,
    required CourseVerdict? course,
    required Map<String, PlaceVerdict> places,
    // 저장 전 장소 후기: 새로 아쉬웠던 곳만 다시 안 넣는 곳에 더한다 ([VisitRules.skipChanges])
    Map<String, PlaceVerdict> before = const {},
    // [되돌리기]: 저장 전의 다시 안 넣는 곳. 주면 이 코스 장소들의 칸을 그때 모습 그대로 되돌린다
    List<SkippedPlace>? restoreSkipped,
  }) async {
    final batch = _db.batch();
    final clear = course == null && places.isEmpty;
    batch.update(_scheduleDoc(scheduleId), {
      'visit.course': course?.name ?? FieldValue.delete(),
      'visit.places': clear ? FieldValue.delete() : {for (final e in places.entries) e.key: e.value.name},
      'visit.answeredAt': clear ? FieldValue.delete() : FieldValue.serverTimestamp(),
    });

    final Map<String, dynamic> changes;
    if (restoreSkipped != null) {
      final old = {for (final s in restoreSkipped) s.key: s};
      changes = {for (final stop in stops) stop.key: old[stop.key]?.toMap() ?? FieldValue.delete()};
    } else {
      final plan = VisitRules.skipChanges(
        scheduleId: scheduleId,
        stops: stops,
        before: before,
        after: places,
        skipped: prefs.value.skipped,
      );
      changes = {
        for (final stop in plan.add)
          stop.key: SkippedPlace.fromStop(stop, scheduleId: scheduleId, visitedOn: date).toMap(),
        for (final key in plan.remove) key: FieldValue.delete(),
      };
    }
    if (changes.isNotEmpty) {
      batch.set(_userDoc, {'skipPlaces': changes}, SetOptions(merge: true));
    }
    await batch.commit();
  }

  /// 길찾기로 [placeKey]에 도착한 시각을 적는다. 기록하기를 껐으면 적지 않는다.
  Future<void> recordArrival(String scheduleId, String placeKey) async {
    if (!prefs.value.recording) return;
    await _scheduleDoc(scheduleId).update({
      FieldPath(['visit', 'arrivals', placeKey]): Kst.timestamp(Kst.now()),
    });
  }

  /// 다녀온 곳 기록하기 켜기·끄기
  Future<void> setRecording(bool on) =>
      _userDoc.set({'visitRecording': on}, SetOptions(merge: true));

  /// 다시 안 넣는 곳에서 뺀다 (다음 코스에 다시 넣을 수 있다)
  Future<void> restorePlace(SkippedPlace place) =>
      _userDoc.set({'skipPlaces': {place.key: FieldValue.delete()}}, SetOptions(merge: true));

  /// 다시 넣기를 되돌린다
  Future<void> skipAgain(SkippedPlace place) =>
      _userDoc.set({'skipPlaces': {place.key: place.toMap()}}, SetOptions(merge: true));

  /// 기록 모두 지우기: 내 일정의 후기·도착 기록과 다시 안 넣는 곳을 지운다. (일정과 코스는 그대로)
  Future<void> clearAll(Iterable<SavedScheduleRecord> schedules) async {
    final targets = [for (final s in schedules) if (s.visit.hasAnything) s.id];
    // 한 번에 500개까지 쓸 수 있어서 나눠 쓴다
    for (var i = 0; i < targets.length; i += 400) {
      final batch = _db.batch();
      for (final id in targets.skip(i).take(400)) {
        batch.update(_scheduleDoc(id), {'visit': FieldValue.delete()});
      }
      await batch.commit();
    }
    await _userDoc.set({'skipPlaces': FieldValue.delete()}, SetOptions(merge: true));
    clearedCount.value++;
  }
}

/// 언제 묻고, 무엇을 보여 주고, 어떻게 말할지 (화면 없이 시험할 수 있게 모았다)
class VisitRules {
  VisitRules._();

  /// 일정 날짜 다음 날부터 며칠 동안 홈에서 묻는지
  static const int askDays = 3;

  static const List<String> _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  /// [from] 날짜에서 [to] 날짜까지 며칠 (시각은 보지 않는다)
  static int daysBetween(DateTime from, DateTime to) =>
      DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

  /// 홈 '어제 다녀온 코스'에서 물어볼 일정: 일정 날짜 다음 날부터 [askDays]일 동안, 끝났고 장소가 있고
  /// 아직 후기가 없는 일정 중 가장 최근 것. [keepId]는 이번 실행에서 답한 일정이라 답한 모습으로 남긴다.
  /// [verdictOf]: 이번 실행에서 누른 답을 먼저 보는 후기 (스트림이 따라오기 전에도 바로 바뀌게)
  static SavedScheduleRecord? toAsk(
    Iterable<SavedScheduleRecord> schedules,
    DateTime now, {
    required bool recording,
    CourseVerdict? Function(SavedScheduleRecord record)? verdictOf,
    String? keepId,
  }) {
    if (!recording) return null;
    SavedScheduleRecord? best;
    for (final s in schedules) {
      if (s.stops.isEmpty || !s.isPastAt(now)) continue;
      final days = daysBetween(s.date, now);
      if (days < 1 || days > askDays) continue;
      final verdict = verdictOf != null ? verdictOf(s) : s.visit.course;
      if (verdict != null && s.id != keepId) continue;
      if (best == null || _endOf(s).isAfter(_endOf(best))) best = s;
    }
    return best;
  }

  static DateTime _endOf(SavedScheduleRecord s) =>
      SavedScheduleRecord.endOf(date: s.date, startTime: s.startTime, endTime: s.endTime);

  /// 좋았던 코스 (최근 것이 위). 다시 갈 수 있게 장소가 있는 지난 일정만.
  static List<SavedScheduleRecord> likedCourses(Iterable<SavedScheduleRecord> schedules, DateTime now) =>
      schedules.where((s) => s.visit.course == CourseVerdict.liked && s.stops.isNotEmpty && s.isPastAt(now)).toList()
        ..sort((a, b) => _endOf(b).compareTo(_endOf(a)));

  /// 후기를 남긴 일정 (최근 것이 위)
  static List<SavedScheduleRecord> visited(Iterable<SavedScheduleRecord> schedules) =>
      schedules.where((s) => s.visit.answered).toList()..sort((a, b) => _endOf(b).compareTo(_endOf(a)));

  /// 일정의 장소들 (후기를 묻는 순서 그대로)
  static List<VisitStop> stopsOf(SavedScheduleRecord record) => [
        for (final p in record.stops)
          VisitStop.of(
            name: p.name,
            category: p.category,
            timeRange: p.timeRange,
            placeUrl: p.placeUrl,
            location: p.location,
          ),
      ];

  /// '어제' / '그저께' / '3일 전'
  static String daysAgoLabel(int days) => switch (days) {
        0 => '오늘',
        1 => '어제',
        2 => '그저께',
        _ => '$days일 전',
      };

  /// '12월 5일 (토)'
  static String dateLabel(DateTime d) => '${d.month}월 ${d.day}일 (${_weekdays[d.weekday - 1]})';

  /// '12월 5일'
  static String shortDate(DateTime d) => '${d.month}월 ${d.day}일';

  /// 'HH:mm'
  static String clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// 받침이 있으면 true (한글이 아니면 false)
  static bool _hasBatchim(String word) {
    if (word.isEmpty) return false;
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return false;
    return (code - 0xAC00) % 28 != 0;
  }

  /// 은/는
  static String topic(String word) => _hasBatchim(word) ? '은' : '는';

  /// 을/를
  static String object(String word) => _hasBatchim(word) ? '을' : '를';

  /// 로/으로: 글자 끝 쪽의 마지막 한글을 본다 ('12월 27일 (일)' → 로, '12월 25일 (목)' → 으로). ㄹ 받침은 '로'
  static String ro(String text) {
    for (var i = text.length - 1; i >= 0; i--) {
      final code = text.codeUnitAt(i);
      if (code < 0xAC00 || code > 0xD7A3) continue;
      final last = (code - 0xAC00) % 28;
      return last == 0 || last == 8 ? '로' : '으로';
    }
    return '로';
  }

  /// 함께 보낼 시간: '4시간' / '3시간 20분' / '50분'
  static String durationLabel(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m분';
    return m == 0 ? '$h시간' : '$h시간 $m분';
  }

  /// 지난 일정이 몇 분이었는지 (자정을 넘기면 이어서 센다). 시각을 모르면 [fallback]
  static int durationOf(String startTime, String endTime, {int fallback = 240}) {
    final minutes = SavedCoursePlace.minutesBetweenClocks(startTime, endTime);
    return minutes <= 0 ? fallback : minutes;
  }

  /// 누구와 갔는지 한 마디 (예: [친구] → 친구와, [연인] → 연인과, 모임 코스 → 모임). 모르면 빈 글자
  static String withWhomLabel(List<String> withWhom) {
    final labels = withWhom.map((w) => w.trim()).where((w) => w.isNotEmpty && w != '기타').toList();
    if (labels.isEmpty) return '';
    if (labels.contains('혼자')) return '혼자';
    if (labels.contains('단체 모임')) return '모임';
    final first = labels.first;
    return switch (first) {
      '아이와 함께' => '아이와',
      // 사람이 아니라 어떤 자리인지라서 그대로 쓴다
      '소개팅' || '비즈니스 미팅' => first,
      _ when first.endsWith('와') || first.endsWith('과') => first,
      _ => '$first${_hasBatchim(first) ? '과' : '와'}',
    };
  }

  /// 장소 이름을 '→'로 잇는다 (예: 골목 국숫집 → 창고 로스터리 → 성수 사진 전시관)
  static String route(Iterable<String> names) => names.join(' → ');

  /// 추천 결과 안내: "지난번 아쉬웠던 모퉁이 디저트는 빼고 골랐어요"
  static String skippedNotice(List<String> names) {
    final text = names.join('·');
    return '지난번 아쉬웠던 $text${topic(text)} 빼고 골랐어요';
  }

  /// 장소 후기를 저장한 뒤 안내: 아쉬웠던 곳이 있으면 "모퉁이 디저트는 다음 코스에 넣지 않을게요"
  /// [badNames]는 이번에 새로 아쉬웠던 곳만 ([newlyBadNames]). 없으면 처음 남길 때 '후기를 남겼어요', 장소 후기를
  /// 고칠 때([edited]) '후기를 고쳤어요' — 아래 [되돌리기]는 이번에 바꾼 것만 되돌리므로 전에 뺀 곳을 다시 말하지 않는다.
  static String savedMessage(List<String> badNames, {bool edited = false}) {
    if (badNames.isEmpty) return edited ? '후기를 고쳤어요' : '후기를 남겼어요';
    final text = badNames.join('·');
    return '$text${topic(text)} 다음 코스에 넣지 않을게요';
  }

  /// 이번 저장에서 새로 '아쉬웠어요'가 된 곳 (코스 순서대로). 전에도 아쉬웠던 곳은 뺀다.
  static List<String> newlyBadNames(
    List<VisitStop> stops,
    Map<String, PlaceVerdict> before,
    Map<String, PlaceVerdict> after,
  ) =>
      [
        for (final s in stops)
          if (after[s.key] == PlaceVerdict.bad && before[s.key] != PlaceVerdict.bad) s.name,
      ];

  /// 후기를 저장할 때 다시 안 넣는 곳을 어떻게 바꿀지.
  /// - 새로 아쉬웠던 곳([before]에서는 아쉽지 않았던 곳)만 더한다. 전에도 아쉬웠던 곳은 지금 모습 그대로 둔다:
  ///   마이 › 다녀온 곳에서 [다시 넣기]를 했으면 같은 일정의 다른 장소 후기만 고쳐도 다시 빼지 않는다 (2026-12-03 기기 확인)
  /// - 아쉽지 않게 된 곳은 이 일정이 넣은 것만 뺀다 (다른 일정에서 아쉬웠다고 한 곳은 그대로).
  ///   [skipped]에 아직 없어도 뺀다: 방금 이 일정이 넣었는데 목록이 아직 따라오지 않았을 수 있다 (없는 칸을 지우는 것은 아무 일도 하지 않는다)
  static ({List<VisitStop> add, List<String> remove}) skipChanges({
    required String scheduleId,
    required List<VisitStop> stops,
    required Map<String, PlaceVerdict> before,
    required Map<String, PlaceVerdict> after,
    required List<SkippedPlace> skipped,
  }) {
    final byKey = {for (final s in skipped) s.key: s};
    final add = <VisitStop>[];
    final remove = <String>[];
    for (final stop in stops) {
      if (after[stop.key] == PlaceVerdict.bad) {
        if (before[stop.key] != PlaceVerdict.bad) add.add(stop);
      } else {
        final entry = byKey[stop.key];
        if (entry == null || entry.scheduleId == scheduleId) remove.add(stop.key);
      }
    }
    return (add: add, remove: remove);
  }

  /// 다녀온 곳 (2026-12-07 '사람 없이 만족도 가늠하기' 제안 2): 끝난 일정의 장소 중 '좋았어요'를 남기지 않은 곳의 열쇠.
  /// 다음 혼자 코스에서 빼지는 않고 같은 등급 안에서 뒤로 미룬다 (CourseApiService 후보 순서).
  /// - 좋았어요(코스 전체나 그 장소)를 한 번이라도 남긴 곳은 넣지 않는다: 좋았던 곳에 다시 가는 것이 가장 만족스러웠다
  ///   (여행로그 '과거 경험' +19%p).
  /// - 안 갔어요(코스 전체나 그 장소)는 다녀온 곳이 아니다.
  /// - 후기를 안 남긴 지난 일정은 일정대로 다녀왔다고 본다.
  /// - 아쉬웠어요는 이미 다시 안 넣는 곳으로 빠지고, [다시 넣기]로 풀었으면 다녀온 곳으로 뒤에 선다.
  static Set<String> visitedKeys(Iterable<SavedScheduleRecord> schedules, DateTime now) {
    final visited = <String>{};
    final liked = <String>{};
    for (final s in schedules) {
      if (s.stops.isEmpty || !s.isPastAt(now) || s.visit.course == CourseVerdict.skipped) continue;
      for (final p in s.stops) {
        if (p.name.trim().isEmpty) continue;
        final key = VisitPlaceKey.of(name: p.name, placeUrl: p.placeUrl);
        final verdict = s.visit.placeVerdict(key);
        if (verdict == PlaceVerdict.good) {
          liked.add(key);
        } else if (verdict != PlaceVerdict.notVisited) {
          visited.add(key);
        }
      }
    }
    return visited.difference(liked);
  }

  /// 추천 후보가 [keys](다녀온 곳) 중 한 곳인지. 가게 번호로 적힌 곳은 번호로만, 이름으로 적힌 곳은 이름으로 맞춘다
  /// ([SkippedPlace.matches]와 같다: 같은 이름의 다른 지점은 다른 곳).
  static bool isVisited(Set<String> keys, KakaoPlace place) =>
      keys.isNotEmpty &&
      ((place.id.isNotEmpty && keys.contains('k${place.id}')) ||
          keys.contains('n${VisitPlaceKey.normalizeName(place.name)}'));

  /// 추천 후보에서 다시 안 넣는 곳을 뺀다. (남은 후보, 뺀 가게 이름)
  static (List<KakaoPlace>, List<String>) dropSkipped(List<KakaoPlace> places, List<SkippedPlace> skipped) {
    if (skipped.isEmpty) return (places, const []);
    final kept = <KakaoPlace>[];
    final dropped = <String>[];
    for (final place in places) {
      if (skipped.any((s) => s.matches(id: place.id, name: place.name))) {
        dropped.add(place.name);
      } else {
        kept.add(place);
      }
    }
    return (kept, dropped);
  }

  /// 길찾기 도착을 다녀온 기록으로 볼지: 일정 시작 3시간 전부터 끝나고 3시간 뒤까지만 (미리 길을 보는 것은 빼려고)
  static bool arrivalCounts({
    required DateTime date,
    required String startTime,
    required String endTime,
    required DateTime now,
  }) {
    final start = SavedCoursePlace.clockMinutes(startTime);
    final startAt = DateTime(date.year, date.month, date.day, 0, start ?? 0);
    final endAt = SavedScheduleRecord.endOf(date: date, startTime: startTime, endTime: endTime);
    return !now.isBefore(startAt.subtract(const Duration(hours: 3))) &&
        !now.isAfter(endAt.add(const Duration(hours: 3)));
  }

  /// 다시 갈 날짜 기본값: 지난번과 같은 요일 중 [startTime]이 아직 안 지난 가장 가까운 날
  static DateTime defaultReuseDate(DateTime visited, DateTime now, {required int startMinutes}) {
    final today = DateTime(now.year, now.month, now.day);
    for (var i = 0; i <= 7; i++) {
      final d = DateTime(today.year, today.month, today.day + i);
      final startAt = DateTime(d.year, d.month, d.day, 0, startMinutes);
      if (d.weekday == visited.weekday && startAt.isAfter(now)) return d;
    }
    return DateTime(today.year, today.month, today.day + 7);
  }
}

/// 같은 코스로 다시 갈 때 장소마다 그날 여는지 (같은 코스로 다시 가기 화면)
enum ReuseOpenKind { open, closedDay, closedTime, closed, unknown }

class ReuseOpenStatus {
  final ReuseOpenKind kind;

  /// 그날 영업시간 (예: "11:00 – 21:00", 24시간이면 "24시간"). 모르면 빈 글자
  final String hours;

  /// 문을 닫은 가게 안내 (영업 종료·임시 휴업)
  final String closedLabel;

  const ReuseOpenStatus(this.kind, {this.hours = '', this.closedLabel = ''});

  static const ReuseOpenStatus unknown = ReuseOpenStatus(ReuseOpenKind.unknown);

  bool get isProblem =>
      kind == ReuseOpenKind.closedDay || kind == ReuseOpenKind.closedTime || kind == ReuseOpenKind.closed;

  /// 장소 카드 아래 한 줄
  String label(DateTime visitAt) => switch (kind) {
        ReuseOpenKind.open => hours.isEmpty ? '그날 영업해요' : '그날 영업해요 · $hours',
        ReuseOpenKind.closedDay => '${VisitRules._weekdays[visitAt.weekday - 1]}요일은 쉬어요',
        ReuseOpenKind.closedTime => hours.isEmpty ? '그 시간엔 문을 닫아요' : '그 시간엔 문을 닫아요 · 영업 $hours',
        ReuseOpenKind.closed => closedLabel,
        ReuseOpenKind.unknown => '영업시간을 확인하지 못했어요',
      };

  /// [visitAt]에 가서 [stayMinutes]분 머물 때 여는지 (Google 영업시간 기준)
  static ReuseOpenStatus of(GooglePlace? info, DateTime visitAt, int stayMinutes) {
    if (info == null) return unknown;
    if (info.businessStatus == 'CLOSED_PERMANENTLY') {
      return const ReuseOpenStatus(ReuseOpenKind.closed, closedLabel: '문을 닫은 가게예요');
    }
    if (info.businessStatus == 'CLOSED_TEMPORARILY') {
      return const ReuseOpenStatus(ReuseOpenKind.closed, closedLabel: '임시 휴업 중이에요');
    }
    final periods = info.openPeriods;
    if (periods == null || periods.isEmpty) return unknown;
    if (periods.any((p) => p.$3 == null || p.$4 == null)) {
      return const ReuseOpenStatus(ReuseOpenKind.open, hours: '24시간');
    }

    // DateTime.weekday: 월=1 … 일=7 → Google: 일=0 … 토=6
    final day = visitAt.weekday % 7;
    String hm(int minutes) {
      final m = minutes % (24 * 60);
      return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    }

    final today = [
      for (final (openDay, openMin, _, closeMin) in periods)
        if (openDay == day) '${hm(openMin)} – ${hm(closeMin!)}',
    ];
    if (info.isOpenFor(visitAt, stayMinutes: stayMinutes)) {
      return ReuseOpenStatus(ReuseOpenKind.open, hours: today.join(', '));
    }
    // 전날 밤에 열어 자정을 넘겨 여는 곳은 그날 여는 시간이 없어도 쉬는 날이 아닐 수 있어서, 그날 여는 시간이 없을 때만 쉬는 날로 본다.
    if (today.isEmpty) return const ReuseOpenStatus(ReuseOpenKind.closedDay);
    return ReuseOpenStatus(ReuseOpenKind.closedTime, hours: today.join(', '));
  }
}
