import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:kakao_flutter_sdk_share/kakao_flutter_sdk_share.dart';
import 'package:share_plus/share_plus.dart';

import '../web/web_bridge.dart' show webAppUrl;
import 'invite_link_service.dart' show InviteLinkService;
import 'map_links.dart';

/// 카톡 코스 카드에 담는 장소 하나 (2026-12-07, docs/specs/share.md)
class SharedStop {
  final String name;

  /// 식사·카페·활동·술집 같은 칸 이름 (보여 주기만)
  final String category;

  /// "14:00~15:30" (모르면 빈 문자열)
  final String time;

  /// 카카오 장소 id (가게 페이지를 연다, 모르면 빈 문자열)
  final String placeId;

  /// 동네 (네이버 지도에서 같은 이름의 다른 가게를 줄이려고 이름 뒤에 붙인다. 예: '종로구', '사직동')
  final String area;

  final double? lat;
  final double? lng;

  const SharedStop({
    required this.name,
    this.category = '',
    this.time = '',
    this.placeId = '',
    this.area = '',
    this.lat,
    this.lng,
  });

  /// 카카오맵 가게 링크(http://place.map.kakao.com/12345)에서 장소 id. 아니면 빈 문자열
  static String placeIdOf(String placeUrl) =>
      RegExp(r'place\.map\.kakao\.com/(?:m/)?(\d+)').firstMatch(placeUrl)?.group(1) ?? '';

  /// "서울 종로구 사직동 1-1" → "종로구" (시·구·군이 둘째 단어일 때만)
  static String areaFromAddress(String address) {
    final parts = address.trim().split(RegExp(r'\s+'));
    return parts.length >= 2 && RegExp(r'(구|시|군)$').hasMatch(parts[1]) ? parts[1] : '';
  }

  /// 코스 카드의 장소 정보 줄("한식 · 사직동 · 1km")에서 동네 이름. 없으면 빈 문자열
  static String areaFromInfo(String info) {
    for (final part in info.split('·')) {
      final word = part.trim();
      if (!word.contains(' ') && RegExp(r'^[가-힣][가-힣0-9]*(동|가|읍|면|리|구)$').hasMatch(word)) return word;
    }
    return '';
  }

  String get placeUrl => placeId.isEmpty ? '' : 'https://place.map.kakao.com/$placeId';

  /// 카카오맵에서 열 주소 (가게 페이지 → 좌표 → 이름 검색 순서)
  Uri get kakaoUri => MapLinks.kakao(name: name, placeUrl: placeUrl, lat: lat, lng: lng);

  /// 네이버 지도에서 찾을 말
  String get naverQuery => area.isEmpty || name.contains(area) ? name : '$name $area';

  SharedStop _cut(int max, {bool coords = true}) => SharedStop(
        name: _clip(name, max),
        category: category,
        time: time,
        placeId: placeId,
        area: area,
        lat: coords ? lat : null,
        lng: coords ? lng : null,
      );

  /// 좌표는 가게 id가 없을 때만 담는다 (카카오맵에서 그 자리를 찍으려고). 날씨용 자리는 코스에 하나만 담는다.
  List<Object> _toJson() => [
        name,
        category,
        time,
        placeId,
        area,
        if (placeId.isEmpty && lat != null && lng != null) ...[_round(lat!), _round(lng!)],
      ];

  static SharedStop? _fromJson(Object? raw) {
    if (raw is! List || raw.isEmpty) return null;
    String text(int i, int max) => i < raw.length && raw[i] is String ? _clip((raw[i] as String).trim(), max) : '';
    double? number(int i) => i < raw.length && raw[i] is num ? (raw[i] as num).toDouble() : null;
    final name = text(0, 60);
    if (name.isEmpty) return null;
    final placeId = text(3, 20);
    final point = _korea(number(5), number(6));
    return SharedStop(
      name: name,
      category: text(1, 10),
      time: text(2, 20),
      placeId: RegExp(r'^\d+$').hasMatch(placeId) ? placeId : '',
      area: text(4, 20),
      lat: point?.$1,
      lng: point?.$2,
    );
  }
}

double _round(double v) => double.parse(v.toStringAsFixed(4));

/// 한국 안 좌표만 (잘못 들어온 값은 버린다)
(double, double)? _korea(double? lat, double? lng) {
  if (lat == null || lng == null || lat < 33 || lat > 39 || lng < 124 || lng > 132) return null;
  return (lat, lng);
}

/// 카톡으로 보내는 코스 (2026-12-07, docs/specs/share.md)
/// 코스 내용을 코드(base64url JSON)로 만든다. 카드 링크에는 이 코드를 저장한 문서 id만 담고(?s=, [SharedCourseStore]),
/// 저장하지 못했을 때 보내는 글에는 코드를 그대로 담는다(?c=). 받는 사람은 웹 버전(앱이 있으면 앱)에서
/// [SharedCourseScreen]으로 본다. 사진 주소(Google 사진은 API 키가 들어 있다)·개인 정보는 담지 않는다.
class SharedCourse {
  static const int version = 1;

  /// 링크 주소에서 코스 코드를 담는 이름 (?c=)
  static const String param = 'c';

  /// 링크 주소에서 저장해 둔 코스 문서 id를 담는 이름 (?s=)
  static const String shortParam = 's';

  /// 코드 길이 한도 (좌표 빼기 → 이름 줄이기). 글로 보내는 링크가 너무 길지 않게. 보통 코스는 450자 안팎이다.
  static const int maxCodeLength = 700;

  final String title;

  /// 약속 날짜 (모르면 null)
  final DateTime? date;

  /// "14:00" (모르면 빈 문자열)
  final String start;

  /// "18:00" (모르면 빈 문자열)
  final String end;

  /// 만나는 곳 이름 (모르면 빈 문자열)
  final String meeting;

  final List<SharedStop> stops;

  /// 날씨를 볼 자리 (받은 코드에 담겨 온 것. 없으면 장소 좌표로)
  final (double, double)? center;

  const SharedCourse({
    required this.title,
    this.date,
    this.start = '',
    this.end = '',
    this.meeting = '',
    required this.stops,
    this.center,
  });

  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  /// "12/12(토) 14:00~18:00". 날짜를 모르면 시간만, 둘 다 모르면 빈 문자열
  String get whenLabel {
    final time = start.isEmpty ? '' : (end.isEmpty ? start : '$start~$end');
    final d = date;
    if (d == null) return time;
    final day = '${d.month}/${d.day}(${_weekdays[d.weekday - 1]})';
    return time.isEmpty ? day : '$day $time';
  }

  /// 약속 시간 (시작, 끝). 날짜·시작 시각을 모르면 null. 끝이 시작보다 이르면 다음 날로 본다.
  (DateTime, DateTime)? get window {
    final d = date;
    final from = _clock(start);
    if (d == null || from == null) return null;
    final begin = DateTime(d.year, d.month, d.day, from.$1, from.$2);
    final to = _clock(end);
    var finish = to == null ? begin.add(const Duration(hours: 3)) : DateTime(d.year, d.month, d.day, to.$1, to.$2);
    if (!finish.isAfter(begin)) finish = finish.add(const Duration(days: 1));
    return (begin, finish);
  }

  /// 날씨를 볼 자리: 담겨 온 자리, 없으면 좌표가 있는 첫 장소
  (double, double)? get spot {
    if (center != null) return center;
    for (final s in stops) {
      if (s.lat != null && s.lng != null) return (s.lat!, s.lng!);
    }
    return null;
  }

  static (int, int)? _clock(String hm) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hm.trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    if (h > 24 || min > 59) return null;
    return (h % 24, min);
  }

  Map<String, Object> _toJson() => {
        'v': version,
        't': title,
        if (date != null)
          'd': '${date!.year}-${date!.month.toString().padLeft(2, '0')}-${date!.day.toString().padLeft(2, '0')}',
        if (start.isNotEmpty) 's': start,
        if (end.isNotEmpty) 'e': end,
        if (meeting.isNotEmpty) 'm': meeting,
        if (spot case (final lat, final lng)) 'g': [_round(lat), _round(lng)],
        'p': [for (final s in stops.take(4)) s._toJson()],
      };

  static String _encodeJson(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

  SharedCourse _cut(int max, {required bool coords}) => SharedCourse(
        title: _clip(title, max + 6),
        date: date,
        start: start,
        end: end,
        meeting: _clip(meeting, max),
        stops: [for (final s in stops) s._cut(max, coords: coords)],
        center: spot,
      );

  /// 링크에 넣을 코드 (base64url). 너무 길면 좌표를 빼고, 그래도 길면 이름을 줄인다.
  String encode() {
    var code = _encodeJson(_toJson());
    if (code.length <= maxCodeLength) return code;
    code = _encodeJson(_cut(60, coords: false)._toJson());
    for (final max in const [24, 16, 10]) {
      if (code.length <= maxCodeLength) return code;
      code = _encodeJson(_cut(max, coords: false)._toJson());
    }
    return code;
  }

  /// 코드 → 코스. 이상한 값이면 null
  static SharedCourse? decode(String? code) {
    if (code == null) return null;
    final trimmed = code.trim();
    if (trimmed.isEmpty || trimmed.length > 4000 || !RegExp(r'^[A-Za-z0-9_-]+={0,2}$').hasMatch(trimmed)) return null;
    try {
      final json = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(trimmed))));
      if (json is! Map || json['v'] != version) return null;
      final stops = [
        for (final raw in (json['p'] is List ? json['p'] as List : const []).take(4))
          if (SharedStop._fromJson(raw) case final stop?) stop,
      ];
      if (stops.isEmpty) return null;
      String text(String key, int max) => json[key] is String ? _clip((json[key] as String).trim(), max) : '';
      final title = text('t', 60);
      final g = json['g'];
      final center = g is List && g.length == 2 && g[0] is num && g[1] is num
          ? _korea((g[0] as num).toDouble(), (g[1] as num).toDouble())
          : null;
      return SharedCourse(
        title: title.isEmpty ? '친구가 보낸 코스' : title,
        date: DateTime.tryParse(text('d', 10)),
        start: _clock(text('s', 5)) == null ? '' : text('s', 5),
        end: _clock(text('e', 5)) == null ? '' : text('e', 5),
        meeting: text('m', 40),
        stops: stops,
        center: center,
      );
    } catch (e) {
      debugPrint('받은 코스 읽기 실패: $e');
      return null;
    }
  }

  /// 카톡 버튼·웹 주소(…?c=코드)에서 코스. 없으면 null
  static SharedCourse? fromLink(String? link) {
    if (link == null || link.isEmpty) return null;
    final uri = Uri.tryParse(link);
    return decode(uri?.queryParameters[param]);
  }

  /// 짧은 링크(…?s=문서 id)에서 문서 id (영문·숫자 12~40자). 아니면 null
  static String? shortIdOf(String? link) {
    if (link == null || link.isEmpty) return null;
    final id = Uri.tryParse(link)?.queryParameters[shortParam]?.trim() ?? '';
    return RegExp(r'^[A-Za-z0-9]{12,40}$').hasMatch(id) ? id : null;
  }
}

/// 짧은 코스 링크(?s=)의 코스 코드 저장소 (2026-12-07, docs/specs/share.md 3절)
///
/// 카톡 카드는 머리말·장소 줄·버튼 링크를 카카오가 기기별(앱·모바일 웹·PC 웹)로 몇 벌씩 펼쳐 담아서,
/// 코드(450자 안팎)를 링크에 바로 넣으면 장소 2~3곳 카드가 10KB 한도를 넘는다(실측 3곳 15.8KB, 2곳 10.9KB).
/// 그래서 코드는 Firestore `shared_courses/{id}`에 두고 링크에는 id(20자)만 담는다.
abstract class SharedCourseStore {
  /// 코드를 저장하고 문서 id를 돌려준다. 로그인 전이거나 실패하면 null (그때는 긴 링크로 글을 보낸다)
  Future<String?> save(String code);

  /// 문서 id → 코스. 없거나(지났거나 지움) 이상하면 null, 연결 문제는 예외
  Future<SharedCourse?> load(String id);
}

class FirestoreSharedCourseStore implements SharedCourseStore {
  static const String collection = 'shared_courses';

  /// 보관 기간 (expireAt. Firestore TTL 정책을 켜면 이 시각이 지나면 지워진다)
  static const Duration keep = Duration(days: 180);

  static const Duration timeout = Duration(seconds: 6);

  @override
  Future<String?> save(String code) async {
    if (FirebaseAuth.instance.currentUser == null) return null;
    try {
      final doc = FirebaseFirestore.instance.collection(collection).doc();
      await doc.set({
        'code': code,
        'createdAt': FieldValue.serverTimestamp(),
        'expireAt': Timestamp.fromDate(DateTime.now().add(keep)),
      }).timeout(timeout);
      return doc.id;
    } catch (e) {
      // 연결이 없으면 쓰기가 기기에 남아 나중에 올라갈 수 있다 (그래도 이번에는 긴 링크로 보낸다)
      debugPrint('코스 링크 저장 실패, 긴 링크 글로 보냄: $e');
      return null;
    }
  }

  @override
  Future<SharedCourse?> load(String id) async {
    final snap = await FirebaseFirestore.instance.collection(collection).doc(id).get().timeout(timeout);
    final code = snap.data()?['code'];
    return code is String ? SharedCourse.decode(code) : null;
  }
}

String _clip(String text, int max) => text.length <= max ? text : '${text.substring(0, max - 1)}…';

/// 카톡 코스 카드 보내기 (2026-12-07, docs/specs/share.md)
/// - 먼저 코스 코드를 저장해 짧은 링크(?s=문서 id)를 만든다 ([SharedCourseStore]).
/// - 카드: 장소가 2~3곳이면 리스트 카드(장소마다 한 줄), 1곳이면 피드 카드. 사진은 넣지 않는다.
/// - 카드를 누르면 웹 버전이 열린다 (안드로이드·아이폰·PC 모두). 앱 실행 값(androidExecutionParams)은 넣지 않는다:
///   넣으면 앱이 없는 안드로이드 친구에게 플레이 스토어가 열리는데, 이 앱은 스토어에 없다.
///   웹 주소는 카카오 디벨로퍼스 > 앱 > 제품 링크 관리 > 웹 도메인에 등록된 주소만 쓸 수 있다 (초대 카드와 같은 주소).
/// - 저장하지 못했거나(로그인 전·연결 문제) 카카오톡이 없거나 웹 버전이면, 휴대폰 공유 창으로
///   글(장소 링크 + 코스 보기 링크)을 보낸다. 저장했으면 짧은 링크, 못 했으면 코드를 담은 긴 링크.
class CourseShareService {
  CourseShareService._();

  /// 웹 버전에서 코스를 여는 주소 (코드를 그대로 담은 긴 링크)
  static Uri webUrl(String code) => Uri.parse('$webAppUrl/?${SharedCourse.param}=$code');

  /// 웹 버전에서 저장해 둔 코스를 여는 짧은 주소
  static Uri shortUrl(String id) => Uri.parse('$webAppUrl/?${SharedCourse.shortParam}=$id');

  /// 카드 링크: 웹 버전으로만 연다 (모바일·PC 카카오톡)
  static Link linkOf(String id) {
    final web = shortUrl(id);
    return Link(webUrl: web, mobileWebUrl: web);
  }

  /// 카드 머리말: "성수 감성 코스 · 12/12(토) 14:00~18:00" (200자까지)
  static String headerOf(SharedCourse course) =>
      _clip([course.title, course.whenLabel].where((s) => s.isNotEmpty).join(' · '), 200);

  static String _describe(SharedStop stop) => [stop.category, stop.time].where((s) => s.isNotEmpty).join(' · ');

  /// 카드. [id]는 저장해 둔 코스 문서 id (카드의 모든 링크가 이 코스를 연다)
  static DefaultTemplate template(SharedCourse course, {required String id}) {
    final link = linkOf(id);
    final header = headerOf(course);
    final stops = course.stops.take(3).toList();
    if (stops.length >= 2) {
      return ListTemplate(
        headerTitle: header,
        headerLink: link,
        contents: [
          for (var i = 0; i < stops.length; i++)
            Content(title: '${i + 1}. ${stops[i].name}', description: _describe(stops[i]), link: link),
        ],
        buttonTitle: '코스 보기',
      );
    }
    final only = stops.isEmpty ? null : stops.first;
    return FeedTemplate(
      content: Content(
        title: header,
        description: only == null ? '' : [only.name, _describe(only)].where((s) => s.isNotEmpty).join(' · '),
        link: link,
      ),
      buttonTitle: '코스 보기',
    );
  }

  /// 카카오톡이 없을 때 보내는 글
  /// [Co:urse] 성수 감성 코스
  /// 12/12(토) 14:00~18:00
  /// 만나는 곳: 성수역
  ///
  /// 1. 어니언 성수 (카페) 14:00~15:30
  ///    https://place.map.kakao.com/123
  ///
  /// 코스 보기: https://course-80961.web.app/?s=... (저장하지 못했으면 ?c=코드)
  static String text(SharedCourse course, {String? id}) {
    final buffer = StringBuffer('[Co:urse] ${course.title}\n');
    if (course.whenLabel.isNotEmpty) buffer.writeln(course.whenLabel);
    if (course.meeting.isNotEmpty) buffer.writeln('만나는 곳: ${course.meeting}');
    for (var i = 0; i < course.stops.length; i++) {
      final stop = course.stops[i];
      final what = [if (stop.category.isNotEmpty) '(${stop.category})', stop.time].where((s) => s.isNotEmpty).join(' ');
      buffer
        ..writeln()
        ..writeln('${i + 1}. ${stop.name}${what.isEmpty ? '' : ' $what'}')
        ..writeln('   ${stop.kakaoUri}');
    }
    buffer
      ..writeln()
      ..write('코스 보기: ${id == null ? webUrl(course.encode()) : shortUrl(id)}');
    return buffer.toString();
  }

  /// 웹에서 짧은 링크 저장을 기다리는 시간 ([share])
  static const Duration webSaveWait = Duration(milliseconds: 1500);

  /// 테스트에서 바꿔 끼운다
  static Future<bool> Function(DefaultTemplate template)? sendCardOverride;
  static Future<void> Function(String text, String subject)? sendTextOverride;
  static SharedCourseStore? storeOverride;

  /// 카톡 코스 카드로 보낸다. 코스를 저장하지 못했거나 카카오톡이 없거나(웹 포함) 실패하면
  /// 휴대폰 공유 창으로 글을 보낸다. 카드로 보냈으면 true, 글로 보냈으면 false.
  static Future<bool> share(SharedCourse course) async {
    final saving = (storeOverride ?? FirestoreSharedCourseStore()).save(course.encode());
    // 웹은 버튼을 누르고 5초 안에 공유 창을 열어야 한다: 아이폰 사파리는 그 뒤에 열면 막고, share_plus는 대신 메일 앱을 연다.
    // 그래서 짧은 링크 저장은 잠깐만 기다리고, 늦으면 긴 링크(?c=코드)로 보낸다 (저장은 뒤에서 마저 끝난다, 2026-12-09)
    final id = kIsWeb ? await saving.timeout(webSaveWait, onTimeout: () => null) : await saving;
    final sendCard = sendCardOverride ?? _sendCard;
    if (id != null && await sendCard(template(course, id: id))) return true;
    final sendText = sendTextOverride ??
        (String text, String subject) => SharePlus.instance.share(ShareParams(text: text, subject: subject));
    await sendText(text(course, id: id), course.title);
    return false;
  }

  static Future<bool> _sendCard(DefaultTemplate template) async {
    // 웹은 폰 브라우저 + JavaScript 키가 있을 때만 카드로 (2026-12-10, InviteLinkService.webKakaoShareReady)
    if (kIsWeb && !InviteLinkService.webKakaoShareReady) return false;
    try {
      if (!await ShareClient.instance.isKakaoTalkSharingAvailable()) return false;
      await ShareClient.instance.shareDefault(template: template);
      return true;
    } catch (e) {
      debugPrint('카톡 코스 카드 보내기 실패, 글로 보냄: $e');
      return false;
    }
  }
}
