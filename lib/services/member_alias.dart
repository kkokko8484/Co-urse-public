/// AI에게 모임 참여자를 이름 대신 번호(m1, m2 …)로 알린다 (2026-12-09 개인정보 점검).
///
/// 처리방침은 "취향·건강 정보가 이름 없이 전달된다"고 쓰는데, 모임 AI 요청에는 닉네임이 못 먹는 것·알레르기·메모와
/// 같이 갔다. Gemini 무료 등급은 구글이 질문을 서비스 개선에 쓰고 사람이 읽을 수도 있어서, 누구의 건강 정보인지
/// 알 수 있게 보내지 않는다. 앱이 붙이던 이름만 번호로 바꾸고, 취향·못 먹는 것·메모·주인공 표시는 그대로 보낸다
/// (AI가 고르는 데 쓰는 정보는 같다). AI 답(제목·소개·이유)에 번호가 나오면 [restore]로 이름을 되돌린다.
///
/// 메모·상황처럼 사람이 직접 쓴 말 속 참여자 이름도 [mask]로 번호로 바꾼다. 이름이 다른 낱말의 일부(하늘공원)면
/// 그대로 둔다: 이름 뒤에 아무것도 없거나 조사·호칭만 붙은 낱말일 때만 바꾼다.
class MemberAlias {
  /// [userIds] 순서대로 m1, m2 …
  MemberAlias(List<String> userIds, Map<String, String> nicknames)
      : _labelOf = {for (var i = 0; i < userIds.length; i++) userIds[i]: 'm${i + 1}'},
        _nameOf = {for (var i = 0; i < userIds.length; i++) 'm${i + 1}': nicknames[userIds[i]] ?? '참여자'};

  final Map<String, String> _labelOf;
  final Map<String, String> _nameOf;

  // 이름 뒤에 붙어도 되는 것: (이·님·씨) + 조사 두 개까지. 그 뒤는 낱말 끝이어야 한다 ("준호가", "서연이랑", "준호님은")
  static const String _nameTail = '(?:이|님|씨)?'
      '(?:이랑|랑|이나|하고|에게|한테|생일|가|는|를|와|의|도|만|네|은|이|을|과|나)?'
      '(?:이|가|은|는|을|를|과|와|의|도|만)?'
      '(?![가-힣A-Za-z0-9])';

  /// 사람이 직접 쓴 말(메모·상황) 속 참여자 이름을 번호로 바꾼다 ("준호 생일이라" → "m1 생일이라").
  /// [replacement]를 주면 번호 대신 그 말로 바꾼다 (번호를 따로 매기는 요청용, 예: 메모 읽기).
  /// 한 글자 이름, '참여자', 두 사람이 같은 이름이면 번호를 정할 수 없어 [replacement] 또는 '참여자'로.
  String mask(String text, {String? replacement}) {
    if (text.isEmpty) return text;
    final counts = <String, int>{};
    for (final name in _nameOf.values) {
      counts[name] = (counts[name] ?? 0) + 1;
    }
    final names = counts.keys
        .where((n) => n.trim().length >= 2 && n != '참여자' && !RegExp(r'^[mM]\d+$').hasMatch(n))
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length)); // 긴 이름부터 ("서연이"를 "서연"보다 먼저)
    var out = text;
    for (final name in names) {
      final label = replacement ??
          (counts[name] == 1 ? _nameOf.entries.firstWhere((e) => e.value == name).key : '참여자');
      out = out.replaceAll(RegExp('(?<![가-힣A-Za-z0-9])${RegExp.escape(name.trim())}(?=$_nameTail)'), label);
    }
    return out;
  }

  /// AI에게 보낼 번호. 모르는 사람이면 '참여자'
  String label(String userId) => _labelOf[userId] ?? '참여자';

  /// 번호 → userId (AI 답에서 사람을 찾을 때). 모르는 번호면 null
  String? userIdOf(String label) {
    for (final e in _labelOf.entries) {
      if (e.value == label) return e.key;
    }
    return null;
  }

  // 번호 뒤 조사. 두 글자 이상(이에요·이랑·으로 …)은 뒤에 무엇이 와도 조사로 보고, 한 글자(은·는·이·가 …)는
  // 뒤가 한글이 아닐 때만 조사로 본다 ("m1가게"의 '가'는 조사가 아니다).
  static final RegExp _labelPattern = RegExp(
    r'(?<![A-Za-z0-9])[mM](\d{1,2})(?![0-9])(님|씨)?'
    r'(?:(과의|와의|과도|와도|과는|와는|이에요|예요|이지만|지만|이랑|랑|이나|나|이라|라|이고|고|이며|며|으로|로)'
    r'|(은|는|이|가|을|를|과|와)(?![가-힣]))?',
  );

  /// 조사 → (받침 있는 이름 뒤, 받침 없는 이름 뒤)
  static const Map<String, (String, String)> _pairs = {
    '과의': ('과의', '와의'), '와의': ('과의', '와의'),
    '과도': ('과도', '와도'), '와도': ('과도', '와도'),
    '과는': ('과는', '와는'), '와는': ('과는', '와는'),
    '이에요': ('이에요', '예요'), '예요': ('이에요', '예요'),
    '이지만': ('이지만', '지만'), '지만': ('이지만', '지만'),
    '이랑': ('이랑', '랑'), '랑': ('이랑', '랑'),
    '이나': ('이나', '나'), '나': ('이나', '나'),
    '이라': ('이라', '라'), '라': ('이라', '라'),
    '이고': ('이고', '고'), '고': ('이고', '고'),
    '이며': ('이며', '며'), '며': ('이며', '며'),
    '으로': ('으로', '로'), '로': ('으로', '로'),
    '은': ('은', '는'), '는': ('은', '는'),
    '이': ('이', '가'), '가': ('이', '가'),
    '을': ('을', '를'), '를': ('을', '를'),
    '과': ('과', '와'), '와': ('과', '와'),
  };

  /// AI가 쓴 글의 번호(m1 …)를 이름으로 되돌린다. 조사는 이름에 맞춘다 ("m1과 m2 모두" → "준호와 하늘 모두").
  /// 모르는 번호·번호가 없는 글은 그대로.
  String restore(String text) {
    if (text.isEmpty || _nameOf.isEmpty) return text;
    return text.replaceAllMapped(_labelPattern, (m) {
      final name = _nameOf['m${m.group(1)}'];
      if (name == null) return m.group(0)!;
      final honorific = m.group(2) ?? '';
      final particle = m.group(3) ?? m.group(4) ?? '';
      // '님'·'씨'가 붙었으면 조사는 이미 그 글자에 맞다
      if (honorific.isNotEmpty || particle.isEmpty) return '$name$honorific$particle';
      return '$name${_particleFor(name, particle)}';
    });
  }

  static String _particleFor(String name, String particle) {
    final pair = _pairs[particle];
    if (pair == null || name.isEmpty) return particle;
    final code = name.codeUnitAt(name.length - 1);
    // 한글로 끝나지 않는 이름은 받침을 몰라서 AI가 쓴 조사를 그대로 둔다
    if (code < 0xAC00 || code > 0xD7A3) return particle;
    final batchim = (code - 0xAC00) % 28;
    if (pair.$1 == '으로') return batchim == 0 || batchim == 8 ? '로' : '으로'; // ㄹ 받침은 '로'
    return batchim != 0 ? pair.$1 : pair.$2;
  }
}
