import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../data/survey_values.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../models/visit.dart';
import 'auth_stream.dart';
import 'course_api_service.dart';
import 'place_conditions.dart';
import 'reservation_hint.dart';
import 'restore_codec.dart';
import '../utils/kst.dart';

/// Firebase에 코스/일정을 저장하고, 저장한 일정을 화면에 제공하는 서비스.
class FirestoreService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  String get _currentUserId {
    final user = _auth.currentUser;

    if (user == null) {
      throw Exception('로그인이 필요한 기능입니다.');
    }

    return user.uid;
  }

  Future<String> saveCourse({
    required CourseFlowData data,
    required RecommendedCourse course,
  }) async {
    // 장소가 없는 코스는 일정에 넣지 않는다 (2026-12-09: 빈 코스가 일정에 남지 않게)
    if (course.stops.isEmpty) throw Exception('장소가 없는 코스는 일정에 넣을 수 없어요.');
    final userId = _currentUserId;
    final location =
        data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
    final date = data.date;

    final courseRef = await _firestore.collection('courses').add({
      'userId': userId,
      'mode': data.mode.name,
      'withWhom': data.withWhom,
      'situation': data.situation,
      // '누구와'·'상황'에 직접 적은 말 (일정에서 다시 추천할 때도 AI에게 전한다)
      'withWhomNote': data.withWhomNote,
      'situationNote': data.situationNote,
      'courseSlots': data.courseSlots,
      'cafeKind': data.cafeKind,
      'maxWalkMinutes': data.maxWalkMinutes,
      // 이동 방법과 '어디까지' (2026-12-05). 잰 이동 시간은 저장하지 않는다 (카카오 약관, transport_modes.md)
      'transportMode': data.transportMode.name,
      'reachMinutes': data.reachRange.minutes,
      // 탐색 '다른 동네'에서 고른 가게까지 탈것으로 가는 코스 (2026-12-09). 일정에서 만나는 곳 → 1번 탈것 줄을 그리고,
      // 일정에서 코스를 고칠 때도 그 가게를 1번으로 둔다 (다른 코스는 넣지 않는다)
      if (data.ridesToStart) 'ridesToStart': true,
      if (data.startPlace case final p? when p.away) 'startPlace': RestoreCodec.startPlaceMap(p),
      'foodTypes': data.foodTypes,
      // 2026-12-03 설문 바꾸기 3단계: 분위기(moods) 대신 칸별 자리 조건
      'conditions': data.conditions,
      'activities': data.activities,
      'priorities': data.priorities,
      'budget': data.budget,
      'avoidFactors': data.avoidFactors,
      'dietaryRestrictions': data.dietaryRestrictions,
      'dietaryNote': data.dietaryNote,
      // 못 먹는 음식 중 '조금도 안 돼요(알레르기)'인 것 (2026-12-07). 다시 추천할 때도 같이 뺀다
      'strictDietary': data.strictDietary,
      'meetingDate': date == null
          ? null
          : Kst.timestamp(DateTime(date.year, date.month, date.day)),
      'startTime': '${data.startTime.hour.toString().padLeft(2, '0')}:'
          '${data.startTime.minute.toString().padLeft(2, '0')}',
      'durationHours': data.durationHours,
      'meetingLocation': location == null
          ? null
          : {
        'displayName': location.displayName,
        'address': location.address,
        'x': location.x,
        'y': location.y,
      },
      'headerTitle': course.headerTitle,
      'estimatedDuration': course.estimatedDuration,
      'createdAt': FieldValue.serverTimestamp(),
    });

    final batch = _firestore.batch();

    for (var i = 0; i < course.stops.length; i++) {
      final stop = course.stops[i];
      final placeRef = _firestore.collection('course_places').doc();

      batch.set(placeRef, {
        'userId': userId,
        'courseId': courseRef.id,
        // 2026-11-24 버그 점검 M22: 코스 안 순서 (0부터). 시간 글자로 정렬하면 자정을 넘는 코스가 뒤바뀐다.
        'order': i,
        'category': stop.category,
        'timeRange': stop.timeRange,
        'name': stop.name,
        'info': stop.info,
        // 도보 길찾기(TMAP)에 쓰는 좌표 (WGS84 경도/위도)
        'x': stop.x,
        'y': stop.y,
        // 일정 공유에 쓰는 카카오맵 가게 링크
        'placeUrl': stop.placeUrl,
        // AI가 쓴 추천 이유 (없으면 빈 문자열)
        'reason': stop.reason,
        // 같은 장소의 Google 정보를 다시 맞춰 보지 않고 바로 찾기 위한 id (모르면 빈 문자열)
        'googlePlaceId': stop.googlePlaceId,
        // 2026-12-07 예약 권장 표시 (예: 'must:mustPosts'). 일정 상세에서도 [예약 필수]를 보여 준다
        if (ReservationHint.ofVerified(stop.verified) case final hint?) 'reserve': hint.code,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }

    await batch.commit();
    return courseRef.id;
  }

  /// 저장한 일정 문서 id를 돌려준다. (저장 후 일정 상세로 이동할 때 사용)
  /// [customTitle]: 등록하기 전에 사용자가 직접 바꾼 이름. 있으면 내 일정 제목으로 적고 바꾼 이름이라고 표시한다
  /// (장소를 고쳐도 이 이름은 다시 짓지 않는다, [scheduleTitleOf])
  Future<String> saveSchedule({
    required String courseId,
    required DateTime date,
    required String startTime,
    required String endTime,
    String? customTitle,
  }) async {
    final userId = _currentUserId;

    final scheduleRef = await _firestore.collection('schedules').add({
      'userId': userId,
      'courseId': courseId,
      'date': Kst.timestamp(date),
      'startTime': startTime,
      'endTime': endTime,
      if (customTitle != null && customTitle.trim().isNotEmpty) ...{
        'title': customTitle.trim(),
        'titleEdited': true,
      },
      'createdAt': FieldValue.serverTimestamp(),
    });

    return scheduleRef.id;
  }

  /// 현재 로그인한 사용자의 일정을 실시간으로 조회합니다.
  /// 일정 문서의 courseId를 이용해 courses와 course_places 정보도 함께 읽습니다.
  /// 로그아웃하거나 모임 게스트(익명) 계정이면 빈 목록을 보낸다. (일정 탭은 회원 전용)
  Stream<List<SavedScheduleRecord>> watchSchedules() {
    return switchOnAuthChanges((user) {
      if (user == null || user.isAnonymous) {
        return Stream.value(const <SavedScheduleRecord>[]);
      }

      final schedules = _firestore
          .collection('schedules')
          .where('userId', isEqualTo: user.uid)
          .snapshots();

      // 일정이 바뀔 때와, 모임 코스를 함께 고쳐 장소가 바뀔 때(course_places) 모두 다시 읽는다.
      // 2026-12-09: 코스를 다 읽지 못한 일정은 빈 카드로 보여 주지 않는다 ([sortOutSchedules]). 전에는 이름이
      // '저장된 코스'인 빈 일정으로 보였다. 다 읽은 일정은 이 계정 동안 기억해 두고, 못 읽을 때 대신 보여 준다.
      final lastGood = <String, SavedScheduleRecord>{};
      return switchMap(schedules, (snapshot) {
        // 연결 문제로 못 읽은 일정이 있으면 잠시 뒤 다시 읽는다 ([_retryDelays]만큼)
        final retry = StreamController<void>();
        var retries = 0;

        Future<List<SavedScheduleRecord>> load() async {
          // 2026-11-24 버그 점검 M25: 일정 하나를 못 읽어도(예: 나간 모임의 코스) 목록 전체가 실패하지 않게 일정마다 따로 읽는다.
          final loads = await Future.wait(snapshot.docs.map(_loadSchedule));
          final sorted = sortOutSchedules(loads, lastGood);
          // 볼 수 없는 코스·장소 없는 코스: 서버가 되살리거나(예전 모임 코스) 다시 볼 수 없는 일정을 지운다
          if (sorted.repair.isNotEmpty) _askRepairSchedules(user.uid, sorted.repair, empty: sorted.empty);
          if (sorted.retry && retries < _retryDelays.length) {
            Timer(_retryDelays[retries++], () {
              if (retry.hasListener) retry.add(null);
            });
          }
          return sorted.visible;
        }

        final courseIds = {
          for (final doc in snapshot.docs)
            if ((doc.data()['courseId'] ?? '').toString().isNotEmpty) doc.data()['courseId'].toString(),
        }.take(30).toList(); // whereIn은 30개까지
        // 장소가 바뀔 때, 서버가 일정을 되살리거나 지웠을 때, 다시 읽을 때가 됐을 때 읽는다
        return mergeStreams<void>([
          if (courseIds.isNotEmpty) _placeChanges(courseIds) else Stream<void>.value(null),
          _schedulesRepaired.stream,
          retry.stream,
        ]).asyncMap((_) => load());
      });
    });
  }

  /// 연결 문제로 못 읽은 일정을 다시 읽기까지 기다리는 시간 (세 번까지)
  static const _retryDelays = [Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 15)];

  /// 코스 장소가 바뀔 때마다 신호를 보낸다.
  /// 2026-11-24 버그 점검 M25: 실시간 구독이 거절되면 한 번만 보내서, 일정 목록은 그대로 읽어 보여 준다.
  Stream<void> _placeChanges(List<String> courseIds) async* {
    try {
      await for (final _ in _firestore
          .collection('course_places')
          .where('courseId', whereIn: courseIds)
          .snapshots()) {
        yield null;
      }
    } catch (e) {
      debugPrint('일정 장소 실시간 구독 실패: $e');
      yield null;
    }
  }

  /// 서버가 일정을 되살리거나 지우면, 일정을 구독 중인 화면(일정·홈·알림·다녀온 곳)이 모두 다시 읽게 알린다
  static final StreamController<void> _schedulesRepaired = StreamController<void>.broadcast();

  /// 이미 서버에 맡긴 일정 묶음 (계정 + 일정 id들). 같은 묶음은 앱을 켠 동안 다시 맡기지 않는다
  static final Set<String> _repairAsked = {};

  /// 코스를 다 읽지 못한 일정을 서버에 맡긴다 (functions repairSchedules, 2026-12-09). 기다리지 않는다.
  /// 서버는 예전 모임 코스면 읽는 사람 명단(memberIds)을 채워 되살리고, 다시 볼 수 없는 일정
  /// (코스가 없음·볼 수 있는 사람이 아님·장소가 하나도 없음)은 지운다. [empty]는 장소가 없어 보인 일정 (서버가 다시 센다).
  /// 답이 오면 되살린 것이 없어도 모두 다시 읽는다 (나가기 정리 함수가 먼저 명단을 채웠을 수 있다).
  void _askRepairSchedules(String uid, List<String> scheduleIds, {List<String> empty = const []}) {
    final key = '$uid:${(List.of(scheduleIds)..sort()).join(',')}';
    if (!_repairAsked.add(key)) return;
    unawaited(() async {
      try {
        final result = await FirebaseFunctions.instanceFor(region: 'asia-northeast3')
            .httpsCallable('repairSchedules')
            .call({'empty': empty});
        final data = Map<String, dynamic>.from(result.data as Map);
        debugPrint('일정 정리: 되살림 ${data['restored']}개 · 지움 ${data['removed']}개');
        _schedulesRepaired.add(null);
      } catch (e) {
        debugPrint('일정 정리 실패: $e');
      }
    }());
  }

  /// 일정 하나를 읽는다 (2026-12-09). 코스와 장소를 다 읽었으면 [ScheduleLoad.loaded], 아니면 못 읽은 까닭.
  Future<ScheduleLoad> _loadSchedule(QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    try {
      final record = await _loadScheduleRecord(doc);
      if (record.stops.isEmpty) return ScheduleLoad.failed(doc.id, ScheduleCourseProblem.empty);
      return ScheduleLoad.loaded(record);
    } catch (e) {
      debugPrint('일정 불러오기 실패 (${doc.id}): $e');
      return ScheduleLoad.failed(doc.id, ScheduleCourseProblem.of(e));
    }
  }

  /// 일정 목록에 보일 것만 고른다 (2026-12-09). 코스를 다 읽지 못한 일정은 빈 카드로 보여 주지 않는다.
  /// - 전에 다 읽어 둔 것([lastGood])이 있으면 그것을 보여 준다 (연결이 잠깐 끊김, 서버가 되살리는 중)
  /// - repair: 서버에 맡길 일정 (볼 수 없는 코스·장소 없는 코스), empty: 그중 장소 없는 코스
  /// - retry: 연결 문제로 못 읽은 일정이 있어서 잠시 뒤 다시 읽을지
  /// 다 읽은 일정은 [lastGood]에 적고, 목록에서 빠진(지운) 일정은 [lastGood]에서도 지운다.
  @visibleForTesting
  static ({List<SavedScheduleRecord> visible, List<String> repair, List<String> empty, bool retry}) sortOutSchedules(
    List<ScheduleLoad> loads,
    Map<String, SavedScheduleRecord> lastGood,
  ) {
    final ids = {for (final load in loads) load.id};
    lastGood.removeWhere((id, _) => !ids.contains(id));
    final visible = <SavedScheduleRecord>[];
    final repair = <String>[];
    final empty = <String>[];
    var retry = false;
    for (final load in loads) {
      final record = load.record;
      if (record != null) {
        lastGood[load.id] = record;
        visible.add(record);
        continue;
      }
      switch (load.problem!) {
        case ScheduleCourseProblem.unavailable:
          repair.add(load.id);
        case ScheduleCourseProblem.empty:
          repair.add(load.id);
          empty.add(load.id);
        case ScheduleCourseProblem.loadFailed:
          retry = true;
      }
      final previous = lastGood[load.id];
      if (previous != null) visible.add(previous);
    }
    visible.sort((a, b) => b.date.compareTo(a.date));
    return (visible: visible, repair: repair, empty: empty, retry: retry);
  }

  /// 일정 하나를 목록과 같은 방법으로 다시 읽는다 (없으면 null).
  /// 일정 상세에서 방장이 모두의 코스를 고친 뒤, 합쳐진 장소·이름으로 화면을 바꿀 때 쓴다 (2026-12-08).
  Future<SavedScheduleRecord?> loadScheduleRecord(String scheduleId) async {
    final doc = await _firestore.collection('schedules').doc(scheduleId).get();
    if (!doc.exists) return null;
    final record = await _loadScheduleRecord(doc);
    // 장소가 하나도 없는 코스는 보여 주지 않는다 (2026-12-09, watchSchedules와 같게)
    return record.stops.isEmpty ? null : record;
  }

  Future<SavedScheduleRecord> _loadScheduleRecord(
      DocumentSnapshot<Map<String, dynamic>> scheduleDoc,
      ) async {
    final scheduleData = scheduleDoc.data() ?? <String, dynamic>{};
    final courseId = (scheduleData['courseId'] ?? '').toString();

    Map<String, dynamic> courseData = <String, dynamic>{};
    if (courseId.isNotEmpty) {
      // 코스를 못 읽으면(나간 모임·지워진 코스·연결) 이 일정은 다 읽지 못한 것이다 (2026-12-09, watchSchedules가 빼고 보여 준다).
      // 전에는 코스 정보 없이 장소만 읽으려 했고, 장소도 못 읽으면 '저장된 코스'라는 빈 일정이 됐다.
      final courseSnapshot = await _firestore.collection('courses').doc(courseId).get();
      courseData = courseSnapshot.data() ??
          (throw FirebaseException(plugin: 'cloud_firestore', code: 'not-found', message: '코스가 없어요 ($courseId)'));
    }

    final placeSnapshot = courseId.isEmpty
        ? null
        : await _firestore
        .collection('course_places')
        .where('courseId', isEqualTo: courseId)
        .get();

    // 모임 코스를 함께 고치면 새 번호(version)로 장소가 추가된다. 가장 큰 번호만 쓴다. (없으면 0)
    final placeDocs = placeSnapshot?.docs ?? [];
    int versionOf(Map<String, dynamic> d) => (d['version'] as num?)?.toInt() ?? 0;
    final latest = placeDocs.fold<int>(0, (m, doc) => versionOf(doc.data()) > m ? versionOf(doc.data()) : m);
    final latestDocs = placeDocs.where((doc) => versionOf(doc.data()) == latest).toList();

    // 2026-11-24 버그 점검 M22: 'HH:mm' 글자 순서가 아니라 코스 안 순서(order, 없으면 시작 시각부터 지난 시간)로.
    // 장소 시간은 코스를 만들 때의 시작 시각(courses.startTime) 기준이다.
    final scheduleStart = (scheduleData['startTime'] ?? '12:00').toString();
    final courseStart = courseData['startTime']?.toString();
    final ordered = SavedCoursePlace.inCourseOrder(
      latestDocs.map((doc) => SavedCoursePlace.fromMap(doc.id, doc.data())),
      startTime: SavedCoursePlace.clockMinutes(courseStart) != null ? courseStart : scheduleStart,
    );
    // 2026-11-24 버그 점검 M23: 일정 시작 시각을 바꿨는데 장소 시간은 그대로면(모임 코스는 함께 쓰는 문서라
    // 고치지 않는다) 시작 시각 차이만큼 옮겨 보여 준다. 혼자 코스는 장소도 함께 고쳐서 차이가 0이다.
    final shift = SavedCoursePlace.minutesBetweenClocks(courseStart, scheduleStart);
    final stops = [for (final place in ordered) place.shiftedBy(shift)];

    // 모임 코스는 참여자 uid가 있으므로 '나'를 빼고 다른 사람 이름 + '나'로 보여준다.
    // (withWhom에는 내 닉네임도 들어 있어서 그대로 쓰면 내가 두 번 나온다)
    final List<String> participants;
    final groupParticipants = courseData['participants'];
    if (groupParticipants is Iterable) {
      final myUid = _auth.currentUser?.uid;
      participants = [
        for (final p in groupParticipants.whereType<Map<String, dynamic>>())
          if (p['userId'] != myUid) (p['nickname'] ?? '참여자').toString(),
      ];
    } else {
      final rawParticipants = courseData['withWhom'];
      participants = rawParticipants is Iterable
          ? rawParticipants.map((value) => value.toString()).where((value) => value.trim().isNotEmpty).toList()
          : <String>[];
    }
    if (!participants.contains('나')) participants.add('나');

    final title = scheduleTitleOf(
      schedule: scheduleData,
      course: courseData,
      latestPlaces: [for (final doc in latestDocs) doc.data()],
    );

    return SavedScheduleRecord(
      id: scheduleDoc.id,
      courseId: courseId,
      groupSessionId: (courseData['groupSessionId'] ?? '').toString(),
      title: title.title,
      titleEdited: title.edited,
      estimatedDuration: (courseData['estimatedDuration'] ?? '').toString(),
      date: _toDateTime(scheduleData['date']),
      startTime: (scheduleData['startTime'] ?? '12:00').toString(),
      endTime: (scheduleData['endTime'] ?? '13:00').toString(),
      participants: participants,
      stops: stops,
      meetingLocation: courseData['meetingLocation'] is Map
          ? SelectedLocation.fromMap(
              Map<String, dynamic>.from(courseData['meetingLocation'] as Map))
          : null,
      transportMode: TransportMode.fromName(courseData['transportMode']?.toString()),
      ridesToStart: courseData['ridesToStart'] == true,
      avoidLongWalk: courseData['avoidFactors'] is List &&
          (courseData['avoidFactors'] as List).contains('걷는 거리가 먼 곳'),
      reviewContext: _reviewContextOf(courseData),
      visit: VisitRecord.fromMap(scheduleData['visit']),
    );
  }

  /// 일정에 보여 줄 제목과, 사용자가 직접 바꾼 제목인지 (2026-11-25)
  /// - 내 일정에서 바꾼 제목(schedules.title)이 있으면 그것. 없으면 코스 이름: 모임 코스를 함께 고쳤으면
  ///   가장 큰 번호 장소에 적힌 이름(courseTitle, GroupService.editedTitle), 아니면 courses.headerTitle. 두 줄 제목은 한 줄로.
  /// - 직접 바꾼 제목: 바꿀 때 titleEdited 표시를 남긴다. 표시가 없던 예전 일정은 코스 이름과 다르면 바꾼 것으로 본다.
  ///   (일정 편집 저장은 schedules.title에 코스 이름을 그대로 적어서, 같으면 바꾼 게 아니다)
  static ({String title, bool edited}) scheduleTitleOf({
    required Map<String, dynamic> schedule,
    required Map<String, dynamic> course,
    Iterable<Map<String, dynamic>> latestPlaces = const [],
  }) {
    String oneLine(dynamic value) => (value ?? '').toString().replaceAll('\n', ' ').trim();
    final edited = latestPlaces
        .map((place) => oneLine(place['courseTitle']))
        .firstWhere((t) => t.isNotEmpty, orElse: () => '');
    final courseTitle = edited.isNotEmpty ? edited : oneLine(course['headerTitle']);
    final mine = oneLine(schedule['title']);
    return (
      title: mine.isNotEmpty ? mine : (courseTitle.isNotEmpty ? courseTitle : '저장된 코스'),
      edited: mine.isNotEmpty && (schedule['titleEdited'] == true || mine != courseTitle),
    );
  }

  /// 저장된 코스의 설문 답. 모임 코스는 참여자 이름만 있어서 '단체 모임'으로 보고,
  /// 모두의 답은 후기 요약할 때 모임 기록에서 합친다.
  ReviewContext _reviewContextOf(Map<String, dynamic> courseData) {
    List<String> strings(dynamic value) =>
        value is List ? value.map((e) => e.toString()).toList() : const [];
    final groupId = courseData['groupSessionId']?.toString();

    final withWhom = groupId != null ? const ['단체 모임'] : strings(courseData['withWhom']);
    return ReviewContext(
      withWhom: withWhom,
      situation: courseData['situation']?.toString(),
      // 혼자 코스면 단체석은 빼고 요약한다 (코스를 만들 때와 같게, [CourseFlowData.activeConditions])
      conditions: PlaceConditions.forCompanions(PlaceConditions.sanitize(strings(courseData['conditions'])), withWhom),
      priorities: strings(courseData['priorities']),
      avoidFactors: strings(courseData['avoidFactors']),
      groupSessionId: groupId,
    );
  }

  DateTime _toDateTime(dynamic value) {
    if (value is Timestamp) return Kst.fromTimestamp(value);
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value) ?? Kst.now();
    return Kst.now();
  }

  /// 일정 날짜/시간을 수정합니다.
  Future<void> updateSchedule({
    required String scheduleId,
    required DateTime date,
    required String startTime,
    required String endTime,
  }) async {
    final userId = _currentUserId;
    final ref = _firestore.collection('schedules').doc(scheduleId);
    final snapshot = await ref.get();
    if (!snapshot.exists || snapshot.data()?['userId'] != userId) {
      throw Exception('수정할 일정을 찾을 수 없습니다.');
    }

    await ref.update({
      'date': Kst.timestamp(DateTime(date.year, date.month, date.day)),
      'startTime': startTime,
      'endTime': endTime,
      'updatedAt': FieldValue.serverTimestamp(),
    });

    // 2026-11-24 버그 점검 M23: 혼자 코스는 장소별 시간도 새 시작 시각으로 옮긴다.
    // 실패해도 일정 화면이 시작 시각 차이만큼 옮겨 보여 주므로 일정 수정은 성공으로 둔다.
    final courseId = (snapshot.data()?['courseId'] ?? '').toString();
    if (courseId.isEmpty) return;
    try {
      await _moveSoloCoursePlaces(
        courseId: courseId,
        userId: userId,
        oldStartTime: (snapshot.data()?['startTime'] ?? '').toString(),
        newStartTime: startTime,
      );
    } catch (e) {
      debugPrint('일정 장소 시간 옮기기 실패 ($courseId): $e');
    }
  }

  /// 혼자 코스의 장소 시간을 [newStartTime]부터로 옮기고, 코스 시작 시각(장소 시간의 기준)도 같이 바꾼다.
  /// 모임 코스는 여러 사람이 함께 쓰는 문서라 고치지 않는다.
  /// 장소마다 코스 안 순서(order)도 함께 적는다. (예전 문서는 없어서)
  Future<void> _moveSoloCoursePlaces({
    required String courseId,
    required String userId,
    required String oldStartTime,
    required String newStartTime,
  }) async {
    final courseRef = _firestore.collection('courses').doc(courseId);
    final course = (await courseRef.get()).data();
    if (course == null || course['userId'] != userId || course['groupSessionId'] != null) return;

    // 장소 시간의 기준: 코스 시작 시각 (없는 예전 코스는 바꾸기 전 일정 시작 시각)
    final courseStart = course['startTime']?.toString();
    final base = SavedCoursePlace.clockMinutes(courseStart) != null ? courseStart! : oldStartTime;
    final shift = SavedCoursePlace.minutesBetweenClocks(base, newStartTime);
    if (shift == 0) return;

    final placeSnapshot = await _firestore
        .collection('course_places')
        .where('courseId', isEqualTo: courseId)
        .where('userId', isEqualTo: userId)
        .get();
    int versionOf(Map<String, dynamic> d) => (d['version'] as num?)?.toInt() ?? 0;
    final latest = placeSnapshot.docs.fold<int>(0, (m, doc) => versionOf(doc.data()) > m ? versionOf(doc.data()) : m);
    final refs = {for (final doc in placeSnapshot.docs) doc.id: doc.reference};
    final ordered = SavedCoursePlace.inCourseOrder(
      placeSnapshot.docs
          .where((doc) => versionOf(doc.data()) == latest)
          .map((doc) => SavedCoursePlace.fromMap(doc.id, doc.data())),
      startTime: base,
    );

    final batch = _firestore.batch();
    for (var i = 0; i < ordered.length; i++) {
      batch.update(refs[ordered[i].id]!, {
        'timeRange': SavedCoursePlace.shiftTimeRange(ordered[i].timeRange, shift),
        'order': i,
      });
    }
    batch.update(courseRef, {'startTime': newStartTime});
    await batch.commit();
  }

  /// 일정 편집용: 코스를 만들 때의 설문 답과 약속 정보를 다시 흐름 데이터로 만든다.
  /// (모임 코스는 설문 답이 없어서 만날 장소·시간만 채워진다)
  Future<CourseFlowData> loadCourseFlowData(String courseId) async {
    final snapshot = await _firestore.collection('courses').doc(courseId).get();
    final d = snapshot.data() ?? <String, dynamic>{};
    List<String> strings(dynamic value) =>
        value is List ? value.map((e) => e.toString()).toList() : const [];

    // 2026-12-03 설문 바꾸기: 예전에 저장한 상황·카페 종류·활동·예산·피할 요소는 새 선택지로 옮긴다
    final situation = SurveyValues.situation(d['situation']?.toString(), (d['situationNote'] ?? '').toString());
    final data = CourseFlowData(
      mode: FlowMode.values.firstWhere(
        (m) => m.name == d['mode'],
        orElse: () => FlowMode.solo,
      ),
    )
      ..situation = situation.situation
      ..withWhomNote = (d['withWhomNote'] ?? '').toString()
      ..situationNote = situation.note
      ..budget = SurveyValues.budget(d['budget']?.toString())
      ..cafeKind = SurveyValues.cafeKind(d['cafeKind']?.toString())
      ..dietaryNote = (d['dietaryNote'] ?? '').toString();
    final maxWalk = d['maxWalkMinutes'];
    if (maxWalk is num) data.maxWalkMinutes = maxWalk.toInt();
    // 이동 방법이 없는 예전 코스는 걷기만
    data.transportMode = TransportMode.fromName(d['transportMode']?.toString());
    final reach = d['reachMinutes'];
    data.reachRange = ReachRange.fromMinutes(reach is num ? reach.toInt() : null);
    data.withWhom.addAll(strings(d['withWhom']));
    data.courseSlots.addAll(strings(d['courseSlots']));
    data.foodTypes.addAll(strings(d['foodTypes']));
    // 예전 일정의 분위기(moods)는 읽지 않는다 (칸별 조건과 뜻이 달라서)
    data.conditions.addAll(PlaceConditions.sanitize(strings(d['conditions'])));
    data.activities.addAll(SurveyValues.activities(strings(d['activities'])));
    data.priorities.addAll(strings(d['priorities']));
    data.avoidFactors.addAll(SurveyValues.avoidFactors(strings(d['avoidFactors'])));
    data.dietaryRestrictions.addAll(strings(d['dietaryRestrictions']));
    // 예전 코스는 없다 (주메뉴만 피하기)
    data.strictDietary.addAll(strings(d['strictDietary']));

    final durationHours = d['durationHours'];
    if (durationHours is num) data.durationHours = durationHours.toInt();
    if (d['meetingLocation'] is Map) {
      data.meetingLocation = SelectedLocation.fromMap(
          Map<String, dynamic>.from(d['meetingLocation'] as Map));
    }
    // 다른 동네에서 고른 가게 (2026-12-09). 고칠 때도 1번으로 두고 탈것으로 간다
    data.startPlace = RestoreCodec.startPlaceFromMap(d['startPlace']);
    return data;
  }

  /// 일정 편집에서 고친 코스를 이 일정에 저장한다.
  /// 원래 코스는 모임 친구들과 같이 쓸 수 있어서 건드리지 않고, 새 코스를 만들어 이 일정만 바꿔 연결한다.
  /// [titleEdited]: 사용자가 직접 바꾼 이름을 그대로 둔 것이면 true (바꾼 이름이라는 표시를 남긴다)
  Future<void> replaceScheduleCourse({
    required String scheduleId,
    required CourseFlowData data,
    required RecommendedCourse course,
    bool titleEdited = false,
  }) async {
    final userId = _currentUserId;
    final ref = _firestore.collection('schedules').doc(scheduleId);
    final snapshot = await ref.get();
    if (!snapshot.exists || snapshot.data()?['userId'] != userId) {
      throw Exception('수정할 일정을 찾을 수 없습니다.');
    }

    final oldCourseId = (snapshot.data()?['courseId'] ?? '').toString();
    final newCourseId = await saveCourse(data: data, course: course);

    // 모임 코스였다면 참여자·모임 정보를 새 코스에도 옮긴다. (일정 카드의 참여자, 모임 후기 요약)
    if (oldCourseId.isNotEmpty) {
      final old = (await _firestore.collection('courses').doc(oldCourseId).get()).data();
      final group = <String, dynamic>{
        if (old?['participants'] != null) 'participants': old!['participants'],
        if (old?['groupSessionId'] != null) 'groupSessionId': old!['groupSessionId'],
      };
      if (group.isNotEmpty) {
        await _firestore.collection('courses').doc(newCourseId).update(group);
      }
    }

    await ref.update({
      'courseId': newCourseId,
      'title': course.headerTitle.replaceAll('\n', ' ').trim(),
      if (titleEdited) 'titleEdited': true,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// 일정 제목을 바꿉니다. 모임 코스는 여러 사람이 같은 코스를 쓰므로,
  /// 코스가 아니라 내 일정에만 제목을 저장합니다.
  Future<void> renameSchedule({
    required String scheduleId,
    required String title,
  }) async {
    final userId = _currentUserId;
    final ref = _firestore.collection('schedules').doc(scheduleId);
    final snapshot = await ref.get();
    if (!snapshot.exists || snapshot.data()?['userId'] != userId) {
      throw Exception('수정할 일정을 찾을 수 없습니다.');
    }

    await ref.update({
      'title': title.trim(),
      // 직접 바꾼 이름은 장소를 고쳐도 다시 짓지 않는다 (scheduleTitleOf)
      'titleEdited': true,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// 일정을 삭제합니다.
  /// 2026-11-25 사용 테스트 G14: 전에는 일정 문서만 지워서 코스·장소 문서가 남았다. 이제는 아무도 안 쓰는 내 혼자 코스면
  /// courses 문서와 그 course_places(userId == 나)도 함께 지운다. ([isMySoloCourse]이고, 내 다른 일정이 같은 코스를 안 쓸 때)
  /// - 모임 코스(groupSessionId 있음)는 다른 참여자 일정이 함께 쓰므로 지우지 않는다.
  /// - 보안 규칙으로 되는 조회만 쓴다: 코스는 내 것일 때만 읽고, 일정·장소는 userId == 나 조건으로 찾는다.
  /// - 코스 정리가 실패해도(권한·연결) 일정 삭제는 성공으로 둔다. 남은 코스는 화면에 나오지 않는다.
  Future<void> deleteSchedule(String scheduleId) async {
    final userId = _currentUserId;
    final ref = _firestore.collection('schedules').doc(scheduleId);
    final snapshot = await ref.get();
    if (!snapshot.exists || snapshot.data()?['userId'] != userId) {
      throw Exception('삭제할 일정을 찾을 수 없습니다.');
    }
    await ref.delete();

    final courseId = (snapshot.data()?['courseId'] ?? '').toString();
    if (courseId.isEmpty) return;
    try {
      final courseRef = _firestore.collection('courses').doc(courseId);
      // 없는 코스나 나간 모임의 코스는 읽기가 거절된다 (아래 catch에서 그냥 넘어간다)
      if (!isMySoloCourse((await courseRef.get()).data(), userId)) return;

      // 내 다른 일정이 같은 코스를 쓰면 남긴다 (지운 일정은 이미 빠져 있다)
      final others = await _firestore
          .collection('schedules')
          .where('userId', isEqualTo: userId)
          .where('courseId', isEqualTo: courseId)
          .limit(1)
          .get();
      if (others.docs.isNotEmpty) return;

      final places = await _firestore
          .collection('course_places')
          .where('courseId', isEqualTo: courseId)
          .where('userId', isEqualTo: userId)
          .get();
      final batch = _firestore.batch();
      for (final place in places.docs) {
        batch.delete(place.reference);
      }
      batch.delete(courseRef);
      await batch.commit();
    } catch (e) {
      debugPrint('일정 삭제 뒤 코스 정리 실패 ($courseId): $e');
    }
  }

  /// 일정을 지울 때 함께 지워도 되는 코스인지 (G14): 내 코스이고 모임 코스가 아님. 없는 코스면 false
  static bool isMySoloCourse(Map<String, dynamic>? course, String userId) =>
      course != null && course['userId'] == userId && course['groupSessionId'] == null;
}

/// 일정의 코스를 다 읽지 못한 까닭 (2026-12-09). 이런 일정은 목록에 보여 주지 않는다 ([FirestoreService.sortOutSchedules]).
/// 전에는 까닭과 상관없이 이름이 '저장된 코스'인 빈 일정으로 보였다.
enum ScheduleCourseProblem {
  /// 코스가 지워졌거나 내가 볼 수 있는 코스가 아니다 (보안 규칙이 거절, 없는 코스도 거절로 온다).
  /// 서버가 예전 모임 코스면 되살리고, 다시 볼 수 없는 일정이면 지운다 (functions repairSchedules)
  unavailable,

  /// 연결이 끊기는 등 이번에만 못 읽었다. 잠시 뒤 다시 읽는다
  loadFailed,

  /// 코스는 읽었는데 장소가 하나도 없다. 서버가 다시 세어 보고 일정을 지운다
  empty;

  static ScheduleCourseProblem of(Object error) =>
      error is FirebaseException && (error.code == 'permission-denied' || error.code == 'not-found')
          ? unavailable
          : loadFailed;
}

/// 일정 하나를 읽은 결과 (2026-12-09): 코스와 장소를 다 읽었으면 [record], 아니면 못 읽은 까닭 [problem]
class ScheduleLoad {
  final String id;
  final SavedScheduleRecord? record;
  final ScheduleCourseProblem? problem;

  ScheduleLoad.loaded(SavedScheduleRecord this.record)
      : id = record.id,
        problem = null;

  ScheduleLoad.failed(this.id, ScheduleCourseProblem this.problem) : record = null;
}

/// 일정 목록/상세 UI에 필요한 형태로 합친 데이터입니다.
class SavedScheduleRecord {
  final String id;
  final String courseId;

  /// 모임 코스면 그 모임 id (courses.groupSessionId), 혼자 코스는 빈 문자열.
  /// 일정 탭 연필을 누가 쓰는지 정할 때 이 모임을 읽는다 (ScheduleEditRole, 2026-12-08)
  final String groupSessionId;
  final String title;

  /// 사용자가 직접 바꾼 제목이면 true. 장소를 고쳐도 제목을 다시 짓지 않는다 (FirestoreService.scheduleTitleOf)
  final bool titleEdited;
  final String estimatedDuration;
  final DateTime date;
  final String startTime;
  final String endTime;
  final List<String> participants;
  final List<SavedCoursePlace> stops;

  /// 코스를 만들 때 고른 만날 장소. 예전에 만든 코스는 null 일 수 있습니다.
  final SelectedLocation? meetingLocation;

  /// 코스를 만들 때 고른 이동 방법 (예전 코스는 걷기만). 탈것 구간과 길 안내 버튼을 정한다.
  final TransportMode transportMode;

  /// '걷는 거리가 먼 곳'을 피했는지 (탈것 구간을 가르는 걷는 시간이 15분 → 10분)
  final bool avoidLongWalk;

  /// 탐색 '다른 동네'에서 고른 가게(1번)까지 탈것으로 가는 코스 (courses.ridesToStart, 2026-12-09, RideLegs.rideToFirst)
  final bool ridesToStart;

  /// 코스를 만들 때의 설문 답 (AI 맞춤 후기 요약용)
  final ReviewContext reviewContext;

  /// 다녀온 뒤 남긴 후기·길찾기 도착 기록 (schedules/{id}.visit, models/visit.dart)
  final VisitRecord visit;

  const SavedScheduleRecord({
    required this.id,
    required this.courseId,
    this.groupSessionId = '',
    required this.title,
    this.titleEdited = false,
    required this.estimatedDuration,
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

  /// 후기만 바꾼 복사본 (화면이 저장을 기다리지 않고 바로 바뀌게)
  SavedScheduleRecord withVisit(VisitRecord visit) => SavedScheduleRecord(
        id: id,
        courseId: courseId,
        groupSessionId: groupSessionId,
        title: title,
        titleEdited: titleEdited,
        estimatedDuration: estimatedDuration,
        date: date,
        startTime: startTime,
        endTime: endTime,
        participants: participants,
        stops: stops,
        meetingLocation: meetingLocation,
        transportMode: transportMode,
        avoidLongWalk: avoidLongWalk,
        ridesToStart: ridesToStart,
        reviewContext: reviewContext,
        visit: visit,
      );

  /// 2026-11-24 버그 점검 M24: 날짜만 보지 않고 일정이 끝나는 시각(모르면 시작 시각)이 지났는지 본다.
  bool get isPast => isPastAt(Kst.now());

  /// [now](한국 시각)에 이미 끝난 일정인지
  bool isPastAt(DateTime now) =>
      !endOf(date: date, startTime: startTime, endTime: endTime).isAfter(now);

  /// 일정이 끝나는 한국 시각. 끝 시각이 시작 시각보다 이르면 자정을 넘긴 것이라 다음 날로 본다.
  /// 끝 시각을 모르면 시작 시각, 둘 다 모르면 그날이 끝날 때(다음 날 0시).
  static DateTime endOf({
    required DateTime date,
    required String startTime,
    required String endTime,
  }) {
    final start = SavedCoursePlace.clockMinutes(startTime);
    final end = SavedCoursePlace.clockMinutes(endTime) ?? start;
    // 날짜 성분으로 계산해서 서머타임이 있는 시간대에서도 하루가 23·25시간이 되지 않게 한다.
    if (end == null) return DateTime(date.year, date.month, date.day + 1);
    final nextDay = start != null && end < start;
    return DateTime(date.year, date.month, date.day + (nextDay ? 1 : 0), 0, end);
  }
}

class SavedCoursePlace {
  final String id;
  final String name;
  final String category;
  final String timeRange;
  final String info;

  /// 좌표 (WGS84). 좌표 저장 기능 이전에 만든 코스는 null 입니다.
  final double? x;
  final double? y;

  /// 카카오맵 가게 링크. 링크 저장 이전에 만든 코스는 빈 문자열입니다.
  final String placeUrl;

  /// AI가 쓴 추천 이유 (없으면 빈 문자열)
  final String reason;

  /// Google 장소 id. id 저장 이전에 만든 코스는 빈 문자열입니다.
  final String googlePlaceId;

  /// 코스 안 순서 (0부터). 순서 저장 이전에 만든 코스는 null 입니다.
  final int? order;

  /// 2026-12-07 예약 권장 표시 ([ReservationHint.code], 없으면 빈 문자열)
  final String reserve;

  const SavedCoursePlace({
    required this.id,
    required this.name,
    required this.category,
    required this.timeRange,
    required this.info,
    this.x,
    this.y,
    this.placeUrl = '',
    this.reason = '',
    this.googlePlaceId = '',
    this.order,
    this.reserve = '',
  });

  bool get hasCoordinate => x != null && y != null;

  /// 예약 권장 표시 (없으면 null)
  ReservationHint? get reservation => ReservationHint.fromCode(reserve);

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  factory SavedCoursePlace.fromMap(String id, Map<String, dynamic> map) {
    return SavedCoursePlace(
      id: id,
      name: (map['name'] ?? '이름 없는 장소').toString(),
      category: (map['category'] ?? '장소').toString(),
      timeRange: (map['timeRange'] ?? '').toString(),
      info: (map['info'] ?? '').toString(),
      x: _toDouble(map['x']),
      y: _toDouble(map['y']),
      placeUrl: (map['placeUrl'] ?? '').toString(),
      reason: (map['reason'] ?? '').toString(),
      googlePlaceId: (map['googlePlaceId'] ?? '').toString(),
      order: map['order'] is num ? (map['order'] as num).toInt() : null,
      reserve: (map['reserve'] ?? '').toString(),
    );
  }

  /// 시간만 [minutes]분 옮긴 장소 (0이면 그대로)
  SavedCoursePlace shiftedBy(int minutes) {
    if (minutes % (24 * 60) == 0) return this;
    return SavedCoursePlace(
      id: id,
      name: name,
      category: category,
      timeRange: shiftTimeRange(timeRange, minutes),
      info: info,
      x: x,
      y: y,
      placeUrl: placeUrl,
      reason: reason,
      googlePlaceId: googlePlaceId,
      order: order,
      reserve: reserve,
    );
  }

  /// 2026-11-24 버그 점검 M22: 코스 안 순서대로 정렬한다.
  /// 모두 [order]가 있으면 그 순서, 아니면(예전 문서) 코스 시작 시각 [startTime]부터 지난 시간 순서.
  /// ('HH:mm' 글자로 정렬하면 자정을 넘는 코스에서 '00:20 ~'이 '21:00 ~'보다 앞에 온다)
  static List<SavedCoursePlace> inCourseOrder(
    Iterable<SavedCoursePlace> places, {
    String? startTime,
  }) {
    const day = 24 * 60;
    final start = clockMinutes(startTime);
    final list = places.toList();
    final byOrder = list.isNotEmpty && list.every((p) => p.order != null);
    int keyOf(SavedCoursePlace p) {
      if (byOrder) return p.order!;
      final at = clockMinutes(p.timeRange);
      if (at == null) return day; // 시각을 모르면 맨 뒤
      return start == null ? at : (at - start) % day;
    }

    final indexes = List<int>.generate(list.length, (i) => i)
      ..sort((a, b) {
        final byKey = keyOf(list[a]).compareTo(keyOf(list[b]));
        return byKey != 0 ? byKey : a.compareTo(b);
      });
    return [for (final i in indexes) list[i]];
  }

  /// 글자에서 처음 나오는 'H:mm' 시각을 0시부터 지난 분으로 (예: '21:30 ~ 23:00' → 1290). 없으면 null.
  static int? clockMinutes(String? text) {
    final match = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(text ?? '');
    if (match == null) return null;
    final hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    if (hour > 23 || minute > 59) return null;
    return hour * 60 + minute;
  }

  /// [from] 시각에서 [to] 시각까지 몇 분 뒤인지 (0 ~ 1439, 자정을 넘기면 이어서 센다). 둘 중 하나를 모르면 0.
  static int minutesBetweenClocks(String? from, String? to) {
    final a = clockMinutes(from);
    final b = clockMinutes(to);
    if (a == null || b == null) return 0;
    return (b - a) % (24 * 60);
  }

  /// '18:00 ~ 19:30' 안의 시각을 모두 [minutes]분 옮긴다 (자정을 넘기면 0시부터 다시).
  static String shiftTimeRange(String timeRange, int minutes) {
    const day = 24 * 60;
    if (minutes % day == 0) return timeRange;
    return timeRange.replaceAllMapped(RegExp(r'(\d{1,2}):(\d{2})'), (m) {
      final hour = int.parse(m.group(1)!);
      final minute = int.parse(m.group(2)!);
      if (hour > 23 || minute > 59) return m.group(0)!;
      final moved = (hour * 60 + minute + minutes) % day;
      return '${(moved ~/ 60).toString().padLeft(2, '0')}:${(moved % 60).toString().padLeft(2, '0')}';
    });
  }

  List<String> get _infoParts => info
      .split(RegExp(r'[·•]'))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();

  String get location {
    final parts = _infoParts;
    if (parts.isEmpty) return '';
    final distanceIndex = parts.indexWhere(_looksLikeDistance);
    final nonDistance = [
      for (var i = 0; i < parts.length; i++)
        if (i != distanceIndex) parts[i],
    ];
    if (nonDistance.length >= 2) return nonDistance[1];
    return nonDistance.isNotEmpty ? nonDistance.first : parts.first;
  }

  String get distance {
    for (final part in _infoParts.reversed) {
      if (_looksLikeDistance(part)) return part;
    }
    return '';
  }

  bool _looksLikeDistance(String value) =>
      RegExp(r'^\d+(?:\.\d+)?\s*(?:km|m)$', caseSensitive: false)
          .hasMatch(value.trim());
}