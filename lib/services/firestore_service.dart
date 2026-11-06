import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/models.dart';
import 'auth_stream.dart';
import 'course_api_service.dart';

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
    final userId = _currentUserId;
    final location =
        data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
    final date = data.date;

    final courseRef = await _firestore.collection('courses').add({
      'userId': userId,
      'mode': data.mode.name,
      'withWhom': data.withWhom,
      'situation': data.situation,
      'courseSlots': data.courseSlots,
      'foodTypes': data.foodTypes,
      'moods': data.moods,
      'activities': data.activities,
      'priorities': data.priorities,
      'budget': data.budget,
      'avoidFactors': data.avoidFactors,
      'dietaryRestrictions': data.dietaryRestrictions,
      'dietaryNote': data.dietaryNote,
      'meetingDate': date == null
          ? null
          : Timestamp.fromDate(DateTime(date.year, date.month, date.day)),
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

    for (final stop in course.stops) {
      final placeRef = _firestore.collection('course_places').doc();

      batch.set(placeRef, {
        'userId': userId,
        'courseId': courseRef.id,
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
        'createdAt': FieldValue.serverTimestamp(),
      });
    }

    await batch.commit();
    return courseRef.id;
  }

  /// 저장한 일정 문서 id를 돌려준다. (저장 후 일정 상세로 이동할 때 사용)
  Future<String> saveSchedule({
    required String courseId,
    required DateTime date,
    required String startTime,
    required String endTime,
  }) async {
    final userId = _currentUserId;

    final scheduleRef = await _firestore.collection('schedules').add({
      'userId': userId,
      'courseId': courseId,
      'date': Timestamp.fromDate(date),
      'startTime': startTime,
      'endTime': endTime,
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

      return _firestore
          .collection('schedules')
          .where('userId', isEqualTo: user.uid)
          .snapshots()
          .asyncMap((snapshot) async {
        final records = await Future.wait(
          snapshot.docs.map((doc) => _loadScheduleRecord(doc)),
        );
        records.sort((a, b) => b.date.compareTo(a.date));
        return records;
      });
    });
  }

  Future<SavedScheduleRecord> _loadScheduleRecord(
      QueryDocumentSnapshot<Map<String, dynamic>> scheduleDoc,
      ) async {
    final scheduleData = scheduleDoc.data();
    final courseId = (scheduleData['courseId'] ?? '').toString();

    Map<String, dynamic> courseData = <String, dynamic>{};
    if (courseId.isNotEmpty) {
      final courseSnapshot =
      await _firestore.collection('courses').doc(courseId).get();
      courseData = courseSnapshot.data() ?? <String, dynamic>{};
    }

    final placeSnapshot = courseId.isEmpty
        ? null
        : await _firestore
        .collection('course_places')
        .where('courseId', isEqualTo: courseId)
        .get();

    final stops = (placeSnapshot?.docs ?? [])
        .map((doc) => SavedCoursePlace.fromMap(doc.id, doc.data()))
        .toList()
      ..sort((a, b) => a.timeRange.compareTo(b.timeRange));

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

    return SavedScheduleRecord(
      id: scheduleDoc.id,
      courseId: courseId,
      // 사용자가 바꾼 제목이 있으면 그걸, 없으면 코스 제목 (두 줄 제목은 한 줄로)
      title: ((scheduleData['title']?.toString().trim().isNotEmpty ?? false)
              ? scheduleData['title']
              : courseData['headerTitle'] ?? '저장된 코스')
          .toString()
          .replaceAll('\n', ' '),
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
      reviewContext: _reviewContextOf(courseData),
    );
  }

  /// 저장된 코스의 설문 답. 모임 코스는 참여자 이름만 있어서 '단체 모임'으로 보고,
  /// 모두의 답은 후기 요약할 때 모임 기록에서 합친다.
  ReviewContext _reviewContextOf(Map<String, dynamic> courseData) {
    List<String> strings(dynamic value) =>
        value is List ? value.map((e) => e.toString()).toList() : const [];
    final groupId = courseData['groupSessionId']?.toString();

    return ReviewContext(
      withWhom: groupId != null ? const ['단체 모임'] : strings(courseData['withWhom']),
      situation: courseData['situation']?.toString(),
      moods: strings(courseData['moods']),
      priorities: strings(courseData['priorities']),
      avoidFactors: strings(courseData['avoidFactors']),
      groupSessionId: groupId,
    );
  }

  DateTime _toDateTime(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value) ?? DateTime.now();
    return DateTime.now();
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
      'date': Timestamp.fromDate(DateTime(date.year, date.month, date.day)),
      'startTime': startTime,
      'endTime': endTime,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// 일정 편집용: 코스를 만들 때의 설문 답과 약속 정보를 다시 흐름 데이터로 만든다.
  /// (모임 코스는 설문 답이 없어서 만날 장소·시간만 채워진다)
  Future<CourseFlowData> loadCourseFlowData(String courseId) async {
    final snapshot = await _firestore.collection('courses').doc(courseId).get();
    final d = snapshot.data() ?? <String, dynamic>{};
    List<String> strings(dynamic value) =>
        value is List ? value.map((e) => e.toString()).toList() : const [];

    final data = CourseFlowData(
      mode: FlowMode.values.firstWhere(
        (m) => m.name == d['mode'],
        orElse: () => FlowMode.solo,
      ),
    )
      ..situation = d['situation']?.toString()
      ..budget = d['budget']?.toString()
      ..dietaryNote = (d['dietaryNote'] ?? '').toString();
    data.withWhom.addAll(strings(d['withWhom']));
    data.courseSlots.addAll(strings(d['courseSlots']));
    data.foodTypes.addAll(strings(d['foodTypes']));
    data.moods.addAll(strings(d['moods']));
    data.activities.addAll(strings(d['activities']));
    data.priorities.addAll(strings(d['priorities']));
    data.avoidFactors.addAll(strings(d['avoidFactors']));
    data.dietaryRestrictions.addAll(strings(d['dietaryRestrictions']));

    final durationHours = d['durationHours'];
    if (durationHours is num) data.durationHours = durationHours.toInt();
    if (d['meetingLocation'] is Map) {
      data.meetingLocation = SelectedLocation.fromMap(
          Map<String, dynamic>.from(d['meetingLocation'] as Map));
    }
    return data;
  }

  /// 일정 편집에서 고친 코스를 이 일정에 저장한다.
  /// 원래 코스는 모임 친구들과 같이 쓸 수 있어서 건드리지 않고, 새 코스를 만들어 이 일정만 바꿔 연결한다.
  Future<void> replaceScheduleCourse({
    required String scheduleId,
    required CourseFlowData data,
    required RecommendedCourse course,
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
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// 일정 문서만 삭제합니다. 코스 정보는 다른 곳에서 재사용될 가능성이 있어 보존합니다.
  Future<void> deleteSchedule(String scheduleId) async {
    final userId = _currentUserId;
    final ref = _firestore.collection('schedules').doc(scheduleId);
    final snapshot = await ref.get();
    if (!snapshot.exists || snapshot.data()?['userId'] != userId) {
      throw Exception('삭제할 일정을 찾을 수 없습니다.');
    }
    await ref.delete();
  }
}

/// 일정 목록/상세 UI에 필요한 형태로 합친 데이터입니다.
class SavedScheduleRecord {
  final String id;
  final String courseId;
  final String title;
  final String estimatedDuration;
  final DateTime date;
  final String startTime;
  final String endTime;
  final List<String> participants;
  final List<SavedCoursePlace> stops;

  /// 코스를 만들 때 고른 만날 장소. 예전에 만든 코스는 null 일 수 있습니다.
  final SelectedLocation? meetingLocation;

  /// 코스를 만들 때의 설문 답 (AI 맞춤 후기 요약용)
  final ReviewContext reviewContext;

  const SavedScheduleRecord({
    required this.id,
    required this.courseId,
    required this.title,
    required this.estimatedDuration,
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.participants,
    required this.stops,
    this.meetingLocation,
    this.reviewContext = const ReviewContext(),
  });

  bool get isPast {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final scheduleDay = DateTime(date.year, date.month, date.day);
    return scheduleDay.isBefore(today);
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
  });

  bool get hasCoordinate => x != null && y != null;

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
    );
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