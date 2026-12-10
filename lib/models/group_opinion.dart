/// 모임 코스 '처음부터 1개 + 의견 한 번' 방식의 데이터 (2026-12-03 최종 방식,
/// reports/모임 코스 짜기 최종 방식 2026-12-03.md).
/// - [GroupPoolPlace]: 칸마다 만나는 곳 둘레에서 한 번에 모아 확인한 후보 하나
/// - [GroupOpinion]: 의견 받기에서 한 사람이 낸 의견 ([좋아요] 또는 [한 칸 바꾸기])
/// - [GroupOpinionResult]: 마감에 의견을 합친 결과 (확정 뒤 각자에게 알린다)
library;

/// 모임 코스 후보 장소 하나. 코스 고르기·예비 장소·의견 합치기에 쓴다 (services/group_consensus.dart).
class GroupPoolPlace {
  /// 칸 (식사 / 카페 / 활동 / 술집)
  final String slot;

  /// 장소 key (카카오 id, 없으면 이름)
  final String placeId;
  final String name;

  /// 카카오 업종 전체 (예: "음식점 > 한식 > 육류,고기"). 만족도 계산이 음식·활동 종류를 읽는다.
  final String categoryName;

  /// 도로명 주소 (없으면 지번 주소)
  final String address;
  final String placeUrl;

  /// 경도·위도 (모르면 0)
  final double x;
  final double y;

  /// 확인한 정보 한 줄 (평점·가격·최근 블로그·웨이팅·자리 조건 근거). 가격대·웨이팅·자리 조건을 여기서 읽는다.
  final String verified;

  /// 그 칸 후보 안에서 좋은 순 (0이 가장 좋다). 말로 고쳐 새로 찾은 곳은 [unranked]
  final int rank;

  /// 앞 장소에서 탈것(대중교통·택시·자차)으로 가는 곳 (2026-12-05 이동 수단: 마지막 칸을 '어디까지' 동네에서 고른 곳).
  /// 이곳으로 가는 구간은 걷지 않아서 장소 사이 걷는 기준과 도보 시간에서 뺀다 (GroupConsensus.gapMeters)
  final bool ride;

  static const unranked = 99;

  const GroupPoolPlace({
    required this.slot,
    required this.placeId,
    required this.name,
    required this.categoryName,
    this.address = '',
    this.placeUrl = '',
    this.x = 0,
    this.y = 0,
    this.verified = '',
    this.rank = unranked,
    this.ride = false,
  });

  bool get hasCoord => x != 0 && y != 0;

  Map<String, dynamic> toMap() => {
        'slot': slot,
        'placeId': placeId,
        'name': name,
        'categoryName': categoryName,
        'address': address,
        'placeUrl': placeUrl,
        'x': x,
        'y': y,
        'verified': verified,
        'rank': rank,
        if (ride) 'ride': true,
      };

  factory GroupPoolPlace.fromMap(Map<String, dynamic> map) => GroupPoolPlace(
        slot: (map['slot'] ?? '').toString(),
        placeId: (map['placeId'] ?? '').toString(),
        name: (map['name'] ?? '').toString(),
        categoryName: (map['categoryName'] ?? '').toString(),
        address: (map['address'] ?? '').toString(),
        placeUrl: (map['placeUrl'] ?? '').toString(),
        x: (map['x'] as num?)?.toDouble() ?? 0,
        y: (map['y'] as num?)?.toDouble() ?? 0,
        verified: (map['verified'] ?? '').toString(),
        rank: (map['rank'] as num?)?.toInt() ?? unranked,
        ride: map['ride'] == true,
      );
}

/// 의견 받기에서 한 사람이 낸 의견 (한 사람에 하나, 마감 전까지 바꿀 수 있다).
/// Firestore group_members/{sessionId}_{userId}의 opinion 칸에 둔다 ([round]가 모임의 지금 round와 같을 때만 쓴다).
class GroupOpinion {
  static const like = 'like';
  static const change = 'change';

  final String userId;

  /// [like] 또는 [change]
  final String kind;

  /// 바꿀 칸 ([change]만)
  final String slot;

  /// 바꿀 곳 ([change]만). 예비 장소에서 골랐거나 말로 고쳐 새로 찾은 곳
  final GroupPoolPlace? place;

  /// 말로 고쳤으면 그 말 (예: "고기 말고 파스타"). 예비 장소에서 골랐으면 빈 글자
  final String words;

  /// 낸 시각 (기록용. 2026-12-03 새 규칙부터 합칠 때 먼저 낸 순서를 앞세우지 않는다)
  final DateTime at;

  /// 어느 코스에 낸 의견인지 (모임의 round)
  final int round;

  const GroupOpinion({
    required this.userId,
    required this.kind,
    this.slot = '',
    this.place,
    this.words = '',
    required this.at,
    this.round = 0,
  });

  bool get isLike => kind == like;
  bool get isChange => kind == change && place != null && slot.isNotEmpty;

  Map<String, dynamic> toMap() => {
        'kind': kind,
        if (slot.isNotEmpty) 'slot': slot,
        if (place != null) 'place': place!.toMap(),
        if (words.isNotEmpty) 'words': words,
        'at': at.millisecondsSinceEpoch,
        'round': round,
      };

  /// [map]: 참여자 문서의 opinion 칸. 모양이 맞지 않으면 null
  static GroupOpinion? fromMap(String userId, Object? map) {
    if (map is! Map) return null;
    final kind = (map['kind'] ?? '').toString();
    if (kind != like && kind != change) return null;
    final place = map['place'];
    final at = map['at'];
    return GroupOpinion(
      userId: userId,
      kind: kind,
      slot: (map['slot'] ?? '').toString(),
      place: place is Map ? GroupPoolPlace.fromMap(Map<String, dynamic>.from(place)) : null,
      words: (map['words'] ?? '').toString(),
      at: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : DateTime.fromMillisecondsSinceEpoch(0),
      round: (map['round'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 'AI에게 수정 요청하기'로 낸 요청 하나 (2026-12-07 모임 '말로 요청 → 마감에 한 번에 합치기').
/// Firestore group_members/{sessionId}_{userId}의 requests 목록에 둔다 (한 사람 최대 [maxPerMember]개, 한 칸에 하나).
/// - 말로만 내고 장소는 보여 주지 않는다. 받을 때 코드가 그 칸 자리에서 후보([pool], 최대 5곳)를 미리 찾아 둔다.
/// - 마감에 모두의 요청을 한 번에 합친다 (services/group_request_merge.dart). 반영할지는 코드가 정한다.
class GroupRequest {
  static const maxPerMember = 3;

  /// 요청 id (무작위. userId를 넣지 않는다: 결과에는 이 id만 남기고, 각자 자기 요청 id로 '내 요청'을 찾는다)
  final String id;

  /// 어느 코스(모임의 round)에 낸 요청인지
  final int round;

  /// 바꿀 칸 (식사 / 카페 / 활동 / 술집)
  final String slot;

  /// 사용자가 한 말 그대로 (본인 화면에만 보인다. 결과에는 넣지 않는다)
  final String text;

  /// 정리한 한 줄 (예: "카페: 조용한 카페"). 코드가 정한 틀이다.
  final String summary;

  /// 1이 가장 먼저 (먼저 적은 것)
  final int priority;

  /// 미리 찾아 둔 후보 (그 칸 자리에서 걸어갈 수 있고 꼭 지킬 조건에 걸리지 않는 곳, 최대 5곳)
  final List<GroupPoolPlace> pool;

  /// 낸 시각 (기록용. 합칠 때 쓰지 않는다)
  final DateTime at;

  const GroupRequest({
    required this.id,
    required this.round,
    required this.slot,
    required this.text,
    required this.summary,
    required this.priority,
    required this.pool,
    required this.at,
  });

  GroupRequest withPriority(int value) => GroupRequest(
        id: id,
        round: round,
        slot: slot,
        text: text,
        summary: summary,
        priority: value,
        pool: pool,
        at: at,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'round': round,
        'slot': slot,
        'text': text,
        'summary': summary,
        'priority': priority,
        'pool': [for (final p in pool) p.toMap()],
        'at': at.millisecondsSinceEpoch,
      };

  /// 모양이 맞지 않으면 null
  static GroupRequest? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final slot = (raw['slot'] ?? '').toString();
    final pool = [
      for (final p in (raw['pool'] as List<dynamic>? ?? const []))
        if (p is Map) GroupPoolPlace.fromMap(Map<String, dynamic>.from(p)),
    ];
    if (slot.isEmpty || pool.isEmpty) return null;
    final at = raw['at'];
    return GroupRequest(
      id: (raw['id'] ?? '').toString(),
      round: (raw['round'] as num?)?.toInt() ?? 0,
      slot: slot,
      text: (raw['text'] ?? '').toString(),
      summary: (raw['summary'] ?? '').toString(),
      priority: (raw['priority'] as num?)?.toInt() ?? 1,
      pool: pool,
      at: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  /// 예전 의견([GroupOpinion.change], 장소 1곳)을 요청 하나로 읽는다
  static GroupRequest? fromOpinion(GroupOpinion opinion) {
    final place = opinion.place;
    if (!opinion.isChange || place == null) return null;
    return GroupRequest(
      id: 'legacy-${opinion.slot}',
      round: opinion.round,
      slot: opinion.slot,
      text: opinion.words,
      summary: '${opinion.slot}: ${place.name}',
      priority: 1,
      pool: [place],
      at: opinion.at,
    );
  }

  /// 같은 칸은 하나만(순위가 높은 것), 최대 [maxPerMember]개, 순위를 1부터 다시 매긴 목록
  static List<GroupRequest> normalized(Iterable<GroupRequest> requests) {
    final sorted = [...requests]..sort((a, b) => a.priority.compareTo(b.priority));
    final out = <GroupRequest>[];
    for (final r in sorted) {
      if (out.any((o) => o.slot == r.slot)) continue;
      if (out.length >= maxPerMember) break;
      out.add(r.withPriority(out.length + 1));
    }
    return out;
  }
}

/// 의견 하나를 합친 결과 (확정 뒤 그 사람에게 알린다. 다른 사람에게는 바뀐 칸만 보인다)
/// 2026-12-07부터는 요청 하나의 결과다: [requestId]·[summary]·[outcome]만 저장한다 (userId·이름·원문 없이).
class GroupOpinionResult {
  /// 반영됨
  static const applied = 'applied';

  /// 바꾼 코스와 지금 코스를 모두의 만족도로 견줘 보니 지금 코스가 더 나아서 그대로 둠 (2026-12-03 새 규칙 ⑦)
  static const notBetter = 'notBetter';

  /// 예전 값 (2026-12-03 오후 '손해 검사'로 뺀 의견). 이제 만들지 않고, 읽으면 [notBetter]와 같은 말로 보여 준다.
  static const harm = 'harm';

  /// 같은 칸을 다른 곳으로 바꾸는 쪽이 모두에게 더 잘 맞아서 그쪽을 반영함
  static const conflict = 'conflict';

  /// 앞뒤 장소와 이동 기준을 넘음 (합친 뒤 실제 길로 확인해서 넘은 것 포함)
  static const travel = 'travel';

  /// 누군가 못 먹는 음식·피하고 싶은 곳·예산 같은 꼭 지킬 조건에 걸림 (누구인지는 밝히지 않는다)
  static const blocked = 'blocked';

  /// 지금 코스와 같은 곳이거나 코스에 없는 칸이라 바꿀 것이 없음
  static const unchanged = 'unchanged';

  // ── 2026-12-07 요청 결과 (요청마다, 이름 없이) ──

  /// 같은 칸의 다른 요청이 모두에게 더 잘 맞아서 그쪽을 반영함
  static const sameSlot = 'sameSlot';

  /// 바꾸면 손해를 보는 친구가 있음 (혼자 넣어도)
  static const harmsAlone = 'harmsAlone';

  /// 다른 요청과 함께 보니 손해를 보는 친구가 생기거나 모두에게 덜 맞음
  static const harmsTogether = 'harmsTogether';

  /// 예전 만든 결과에는 없다. 그 밖은 [travel](앞뒤와 너무 멂)·[blocked](꼭 지킬 조건)·[unchanged](바꿀 곳 없음)를 함께 쓴다.

  /// 예전(2026-12-03 ~ 12-07) 결과의 사람. 새 결과는 저장하지 않는다 (빈 글자)
  final String userId;

  /// 요청 id ([GroupRequest.id]). 예전 결과는 빈 글자
  final String requestId;
  final String slot;

  /// 정리한 한 줄 (예: "카페: 조용한 카페"). 예전 결과는 빈 글자
  final String summary;

  /// 처음 코스의 그 칸 장소 이름 (예전 결과만)
  final String from;

  /// 바꾸려던 장소 이름 (예전 결과만)
  final String to;
  final String outcome;

  const GroupOpinionResult({
    this.userId = '',
    this.requestId = '',
    required this.slot,
    this.summary = '',
    this.from = '',
    this.to = '',
    required this.outcome,
  });

  bool get isApplied => outcome == applied;

  /// 요청(2026-12-07) 결과인지
  bool get isRequest => requestId.isNotEmpty;

  GroupOpinionResult withOutcome(String outcome) => GroupOpinionResult(
        userId: userId,
        requestId: requestId,
        slot: slot,
        summary: summary,
        from: from,
        to: to,
        outcome: outcome,
      );

  /// 요청 결과 짧은 말: "반영했어요" / "그대로 뒀어요"
  String get shortOutcome => isApplied ? '반영했어요' : '그대로 뒀어요';

  /// 요청 결과의 이유 한 줄 (이름·남의 취향은 쓰지 않는다)
  String get reason => switch (outcome) {
        applied => '반영했어요',
        sameSlot || conflict => '같은 칸의 다른 요청이 모두에게 더 잘 맞아서 그쪽을 반영했어요',
        harmsAlone => '바꾸면 손해를 보는 친구가 있어서 그대로 뒀어요',
        harmsTogether || notBetter || harm => '다른 요청과 함께 보니 손해를 보는 친구가 생겨서 그대로 뒀어요',
        travel => '바꾸면 앞뒤 장소와 너무 멀어져서 그대로 뒀어요',
        blocked => '모두가 지키기로 한 조건(못 먹는 음식·술자리 등)에 걸려서 그대로 뒀어요',
        _ => '바꿀 곳이 없어서 그대로 뒀어요',
      };

  /// 의견을 낸 사람에게 보여 줄 한 줄
  String get message => switch (outcome) {
        applied => '$slot${_topic(slot)} $to${toParticle(to)} 바꿨어요',
        notBetter || harm => '모두의 만족도를 견줘 보니 지금 $from${_topic(from)} 그대로 두는 게 더 나았어요',
        conflict => '같은 칸을 다른 곳으로 바꾸는 쪽이 모두에게 더 잘 맞아서 $to${toParticle(to)}는 못 바꿨어요',
        travel => '$to${toParticle(to)} 바꾸면 앞뒤 장소와 너무 멀어져서 그대로 뒀어요',
        blocked => '$to${_topic(to)} 모두가 지키기로 한 조건(못 먹는 음식·예산 등)에 걸려서 그대로 뒀어요',
        _ => '바꿀 것이 없어서 그대로 뒀어요',
      };

  /// 모임 문서(로그인한 누구나 읽음)에 둔다: 요청 결과는 userId·이름·원문 없이 요청 id·칸·정리한 한 줄·결과만
  Map<String, dynamic> toMap() => isRequest
      ? {'requestId': requestId, 'slot': slot, 'summary': summary, 'outcome': outcome}
      : {'userId': userId, 'slot': slot, 'from': from, 'to': to, 'outcome': outcome};

  /// 요청 결과(requestId가 있음)는 userId가 있어도 읽지 않는다
  factory GroupOpinionResult.fromMap(Map<String, dynamic> map) {
    final requestId = (map['requestId'] ?? '').toString();
    return GroupOpinionResult(
      userId: requestId.isEmpty ? (map['userId'] ?? '').toString() : '',
      requestId: requestId,
      slot: (map['slot'] ?? '').toString(),
      summary: (map['summary'] ?? '').toString(),
      from: (map['from'] ?? '').toString(),
      to: (map['to'] ?? '').toString(),
      outcome: (map['outcome'] ?? '').toString(),
    );
  }

  /// 받침이 있으면 '은', 없으면 '는'
  static String _topic(String word) => _hasBatchim(word) ? '은' : '는';

  /// 받침이 없거나 ㄹ 받침이면 '로', 그 밖의 받침이면 '으로' (한 칸 바꾸기 화면의 "달빛 디저트로 바꾸자고 했어요"도 쓴다)
  static String toParticle(String word) {
    if (word.isEmpty) return '로';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '로';
    final batchim = (code - 0xAC00) % 28;
    return batchim == 0 || batchim == 8 ? '로' : '으로';
  }

  static bool _hasBatchim(String word) {
    if (word.isEmpty) return false;
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return false;
    return (code - 0xAC00) % 28 != 0;
  }
}
