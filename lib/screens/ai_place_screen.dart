import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/ai_place_search_service.dart';
import '../services/capture_place_service.dart';
import '../services/google_places_service.dart';
import '../services/kakao_local_service.dart';
import '../services/place_info_service.dart';
import '../widgets/course_mode_sheet.dart';

/// 탐색 탭 'AI에게 장소 물어보기'의 답 화면.
/// 물어볼 때마다 아래로 이어지고, 이어서 말하면 앞의 조건을 이어 가며 좁힌다.
/// 코스는 여기서 짜지 않고, 마음에 드는 곳의 '이 장소로 코스 짜기'로 코스 흐름에 넘긴다 (누구와 정할지는 탐색 탭이 묻는다).
/// 검색 결과에서 넘어오면([from]) 검색어·동네·켠 필터를 이어 받아 AI가 먼저 "뭘 더 원해요?"라고 묻는다.
/// 2026-12-07 캡처로 장소 찾기 (docs/specs/capture_place.md): 입력칸 옆 사진 버튼으로 캡처를 고르면
/// AI가 사진 속 가게 이름을 읽어 카카오맵에서 찾는다. 찾은 뒤에는 "이 근처 술집도"처럼 이어서 물을 수 있다.
class AiPlaceScreen extends StatefulWidget {
  /// 탐색 탭 AI 카드에서 처음 물어본 말 (검색에서 넘어오면 null)
  final String? request;

  /// 검색 결과에서 'AI에게 조건 더 말하기'로 넘어왔을 때의 조건
  final AiPlaceContext? from;

  /// 지금 기준 위치 (말에 동네가 없으면 여기 근처)
  final SelectedLocation? here;

  /// 탐색에 보여 줄 장소인지 (마트·병원 등 제외)
  final bool Function(KakaoPlace place) keep;

  final void Function(KakaoPlace place) onStartCourse;
  final void Function(KakaoPlace place) onShowPlace;
  final void Function(KakaoPlace place) onOpenMap;

  /// 테스트에서 가짜 검색을 넣을 때
  final AiPlaceSearchService? service;

  /// 열자마자 캡처를 고르게 한다 (탐색 탭의 '캡처로 찾기')
  final bool startWithPhoto;

  /// 테스트에서 가짜 캡처 찾기·사진 고르기를 넣을 때
  final CapturePlaceService? captureService;
  final Future<Uint8List?> Function()? pickImage;

  /// 웹: '캡처로 찾기'를 누른 그 순간에 열어 둔 사진 고르기 ([pickPhoto]).
  /// 아이폰 사파리는 누른 순간이 아니면 사진 고르기 창을 막는데, 이 화면을 올린 다음 프레임에 열면 늦다 (2026-12-09)
  final Future<Uint8List?>? startPhoto;

  /// 앨범에서 사진 한 장 고르기 (웹은 버튼을 누른 그 자리에서 불러야 창이 열린다)
  static Future<Uint8List?> pickPhoto() => _AiPlaceScreenState._pickFromGallery();

  const AiPlaceScreen({
    super.key,
    this.request,
    this.from,
    required this.here,
    required this.keep,
    required this.onStartCourse,
    required this.onShowPlace,
    required this.onOpenMap,
    this.service,
    this.startWithPhoto = false,
    this.captureService,
    this.pickImage,
    this.startPhoto,
  });

  @override
  State<AiPlaceScreen> createState() => _AiPlaceScreenState();
}

/// 검색 결과에서 넘어온 조건 (예: 성수동2가 · 갈비 · 영업 중)
class AiPlaceContext {
  final String query;
  final String areaName;

  /// 켠 필터 (예: ["영업 중", "평점 4.5+"])
  final List<String> filters;

  /// 필터로 0곳이었는지 (AI가 넓혀 찾자고 먼저 말한다)
  final bool empty;

  const AiPlaceContext({required this.query, required this.areaName, this.filters = const [], this.empty = false});

  /// AI에게 앞서 한 말로 넘길 문장 (예: "성수동2가 근처 갈비 (영업 중, 평점 4.5+)")
  String get sentence =>
      '${areaName.isEmpty ? '' : '$areaName 근처 '}$query${filters.isEmpty ? '' : ' (${filters.join(', ')})'}';

  /// AI의 첫 말
  String get greeting {
    if (!empty) return '"$query"에서 뭘 더 원해요? 필터로는 못 거르는 것도 말해 주세요.';
    final where = areaName.isEmpty ? '' : '$areaName에서 ';
    final cond = filters.isEmpty ? '' : '${filters.join(', ')} 조건에 맞는 ';
    return '$where$cond"$query"은(는) 없었어요. 조금 넓혀서 찾아볼까요?';
  }

  /// 눌러서 바로 보낼 예시
  List<String> get suggestions => empty
      ? [
          if (filters.any((f) => f.startsWith('걸어서'))) '걸어서 20분까지 괜찮아',
          if (filters.any((f) => f.startsWith('평점'))) '평점 4.0도 괜찮아',
          '비슷한 다른 메뉴도 괜찮아',
        ]
      : const ['주차 되는 곳', '단체석 있는 곳', '조용한 곳', '더 저렴한 곳'];
}

class _Turn {
  final String request;

  /// 캡처로 찾기에서 고른 사진 (말풍선에 작게 보인다)
  final Uint8List? image;
  AiPlaceAnswer? answer;
  String? error;

  /// 다음 말에 이어 갈 앞의 말 (캡처로 찾았으면 "성수동 어니언 성수 근처"처럼 찾은 곳으로)
  String? context;

  _Turn(this.request, {this.image});

  bool get loading => answer == null && error == null;
}

class _AiPlaceScreenState extends State<AiPlaceScreen> {
  late final AiPlaceSearchService _service = widget.service ?? AiPlaceSearchService();
  late final CapturePlaceService _capture = widget.captureService ?? CapturePlaceService();
  final PlaceInfoService _placeInfo = PlaceInfoService();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_Turn> _turns = [];

  bool get _busy => _turns.isNotEmpty && _turns.last.loading;

  @override
  void initState() {
    super.initState();
    // 첫 화면이 그려진 뒤에 물어본다 (initState 안에서는 setState를 못 쓴다)
    final first = widget.request;
    if (first != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ask(first));
    } else if (widget.startWithPhoto) {
      final picked = widget.startPhoto;
      WidgetsBinding.instance.addPostFrameCallback((_) => _askPhoto(picked: picked));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _ask(String text) async {
    final request = text.trim();
    if (request.isEmpty || _busy) return;
    // 앞서 답을 받은 말만 이어 간다 (실패한 말은 빼고)
    final earlier = [
      if (widget.from case final from?) from.sentence,
      for (final t in _turns)
        if (t.answer != null) t.context ?? t.request,
    ];
    final turn = _Turn(request);
    _input.clear();
    setState(() => _turns.add(turn));
    _toBottom();

    try {
      turn.answer = await _service.ask(request, earlier: earlier, here: widget.here, keep: widget.keep);
    } on AiPlaceException catch (e) {
      turn.error = e.message;
    } catch (e) {
      debugPrint('AI 장소 찾기 실패: $e');
      turn.error = '장소를 찾다가 문제가 생겼어요. 잠시 후 다시 물어봐 주세요.';
    }
    if (!mounted) return;
    setState(() {});
    _toBottom();
  }

  /// 캡처로 찾기: 사진을 고르면 AI가 사진 속 가게 이름을 읽어 카카오맵에서 찾는다.
  /// [picked]: 이미 열어 둔 사진 고르기 ([AiPlaceScreen.startPhoto])
  Future<void> _askPhoto({Future<Uint8List?>? picked}) async {
    if (_busy) return;
    Uint8List? bytes;
    try {
      bytes = await (picked ?? (widget.pickImage ?? _pickFromGallery)());
    } catch (e) {
      debugPrint('사진 고르기 실패: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('사진을 열지 못했어요. 다시 골라 주세요.')));
      }
      return;
    }
    if (bytes == null || bytes.isEmpty || !mounted || _busy) return;
    final turn = _Turn('캡처한 화면에서 가게를 찾아 줘', image: bytes);
    setState(() => _turns.add(turn));
    _toBottom();

    try {
      final answer = await _capture.find(bytes, here: widget.here, keep: widget.keep);
      turn.answer = answer;
      final first = answer.places.first.place;
      turn.context = '${answer.areaName.isEmpty ? '' : '${answer.areaName} '}${first.name} 근처';
    } on AiPlaceException catch (e) {
      turn.error = e.message;
    } catch (e) {
      debugPrint('캡처로 찾기 실패: $e');
      turn.error = '사진을 읽다가 문제가 생겼어요. 잠시 후 다시 해 주세요.';
    }
    if (!mounted) return;
    setState(() {});
    _toBottom();
  }

  /// 앨범에서 사진 한 장 (긴 변 1600px로 줄여 받는다: 글자는 읽히고 보내는 양은 작게)
  static Future<Uint8List?> _pickFromGallery() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: CapturePlaceService.maxSide,
      maxHeight: CapturePlaceService.maxSide,
      imageQuality: 88,
      requestFullMetadata: false,
    );
    return file?.readAsBytes();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('AI 장소 찾기'),
        centerTitle: true,
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  if (widget.from case final from?) ..._fromWidgets(from),
                  // 캡처로 찾기로 열었는데 아직 사진을 안 골랐으면 (고르다 닫은 경우)
                  if (widget.from == null && widget.request == null && _turns.isEmpty) _photoIntro(),
                  for (final t in _turns) ..._turnWidgets(t),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppColors.divider)),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      // 2026-12-09 사용자 요청: 입력칸 옆 '캡처로 찾기' 사진 버튼은 뺐다 (탐색 탭 예시 칩도)
                      Expanded(
                        child: TextField(
                          controller: _input,
                          minLines: 1,
                          maxLines: 3,
                          textInputAction: TextInputAction.send,
                          onSubmitted: _ask,
                          style: AppText.body,
                          decoration: InputDecoration(
                            hintText: '조건을 더 말해 보세요 (예: 더 싼 데)',
                            hintStyle: AppText.body.copyWith(color: AppColors.textSecondary, fontSize: 14),
                            filled: true,
                            fillColor: AppColors.surface,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(28),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _SendButton(onPressed: _busy ? null : () => _ask(_input.text)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'AI가 고른 곳이에요. 영업시간은 가기 전에 한 번 더 확인해 주세요',
                    style: AppText.small.copyWith(fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 검색에서 넘어왔을 때 맨 위: 이어 받은 조건 칩 + AI의 첫 말 + 예시 (예시는 물어보기 전까지만)
  List<Widget> _fromWidgets(AiPlaceContext from) => [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (from.areaName.isNotEmpty) _ConditionChip(icon: Icons.location_on_outlined, label: from.areaName),
              _ConditionChip(icon: Icons.search, label: from.query),
              for (final f in from.filters) _ConditionChip(icon: Icons.check, label: f),
            ],
          ),
        ),
        _AiLine(child: Text(from.greeting, style: AppText.body)),
        if (_turns.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 24, bottom: 12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in from.suggestions)
                  ActionChip(
                    label: Text(s, style: AppText.label.copyWith(color: AppColors.textPrimary, fontSize: 13)),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: AppColors.divider),
                    shape: const StadiumBorder(),
                    onPressed: () => _ask(s),
                  ),
              ],
            ),
          ),
      ];

  /// 캡처로 찾기 안내 + [캡처 고르기]
  Widget _photoIntro() => _AiLine(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('인스타·블로그·지도 앱에서 캡처한 화면을 고르면 사진 속 가게를 찾아 드려요.', style: AppText.body),
            const SizedBox(height: 4),
            const Text('사진은 가게 이름을 읽는 데만 쓰고 저장하지 않아요.', style: AppText.caption),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : _askPhoto,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: const Text('캡처 고르기'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
            ),
          ],
        ),
      );

  List<Widget> _turnWidgets(_Turn t) {
    final answer = t.answer;
    return [
      _UserBubble(text: t.request, image: t.image),
      if (t.loading)
        _AiLine(child: _Searching(text: t.image == null ? null : '캡처에서 가게 이름을 읽고 있어요'))
      else if (t.error != null)
        _AiLine(child: Text(t.error!, style: AppText.body))
      else if (answer != null) ...[
        _AiLine(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(answer.reply, style: AppText.body),
              if (answer.wantsCourse) ...[
                const SizedBox(height: 4),
                const Text(
                  '코스는 마음에 드는 곳의 \'$startCourseHereLabel\'로 이어서 짤 수 있어요.',
                  style: AppText.caption,
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (answer.areaName.isNotEmpty)
                _ConditionChip(icon: Icons.location_on_outlined, label: answer.areaName),
              for (final c in answer.conditions)
                _ConditionChip(icon: t.image == null ? Icons.check : Icons.image_outlined, label: c),
            ],
          ),
        ),
        for (var i = 0; i < answer.places.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _PlaceCard(
              number: i + 1,
              pick: answer.places[i],
              // 거리를 잰 곳: 보통은 찾은 동네 가운데, 캡처로 찾았으면 사진 속 동네가 아니라 지금 기준 위치
              // (CapturePlaceService.match가 기준 위치에서 잰다)
              distanceFrom: t.image == null ? answer.areaName : (widget.here?.displayName ?? ''),
              photoUrl: answer.places[i].info == null ? '' : _placeInfo.photoUrlOf(answer.places[i].info!),
              onTap: () => widget.onShowPlace(answer.places[i].place),
              onOpenMap: () => widget.onOpenMap(answer.places[i].place),
              onStartCourse: () => widget.onStartCourse(answer.places[i].place),
            ),
          ),
        const SizedBox(height: 8),
      ],
    ];
  }
}

class _UserBubble extends StatelessWidget {
  final String text;

  /// 캡처로 찾기에서 고른 사진 (말풍선 위에 작게)
  final Uint8List? image;

  const _UserBubble({required this.text, this.image});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 56, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (image case final bytes?)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: Image.memory(
                  bytes,
                  height: 140,
                  fit: BoxFit.cover,
                  semanticLabel: '고른 캡처',
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: Text(text, style: AppText.body.copyWith(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

/// AI의 말: 작은 회색 반짝이 아이콘 + 글자. 말풍선·색 배경 없이 (초록은 쓰지 않는다, 2026-11-24)
class _AiLine extends StatelessWidget {
  final Widget child;

  const _AiLine({required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Icon(Icons.auto_awesome, size: 16, color: AppColors.textSecondary),
          ),
          const SizedBox(width: 8),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _Searching extends StatelessWidget {
  /// 기다리는 동안 보일 말 (없으면 장소 찾기 문장)
  final String? text;

  const _Searching({this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textTertiary),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            text ?? '근처 가게를 찾고 평점을 확인하고 있어요',
            style: AppText.body.copyWith(color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

class _ConditionChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _ConditionChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.divider),
        borderRadius: BorderRadius.circular(40),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppColors.textSecondary),
          const SizedBox(width: 4),
          Text(label, style: AppText.label.copyWith(color: AppColors.textPrimary, fontSize: 13)),
        ],
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  final VoidCallback? onPressed;

  const _SendButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 48,
      child: IconButton.filled(
        tooltip: '보내기',
        onPressed: onPressed,
        style: IconButton.styleFrom(
          backgroundColor: AppColors.primary,
          disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.45),
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white,
        ),
        icon: const Icon(Icons.arrow_upward_rounded, size: 24),
      ),
    );
  }
}

/// 찾은 장소 한 곳. 추천 코스 카드와 같은 모양 (테두리 없이 옅은 그림자):
/// 번호 · 종류 · 거리 / 이름 / 별점 · 1인 가격 / 사진, 얇은 선 아래 AI 이유 회색 한 줄, [카카오맵] [이 장소로 코스 짜기]
class _PlaceCard extends StatelessWidget {
  final int number;
  final AiPlacePick pick;

  /// 거리를 잰 곳의 이름 ('성수동에서 195m'). 비어 있으면 거리만
  final String distanceFrom;
  final String photoUrl;
  final VoidCallback onTap;
  final VoidCallback onOpenMap;
  final VoidCallback onStartCourse;

  const _PlaceCard({
    required this.number,
    required this.pick,
    required this.distanceFrom,
    required this.photoUrl,
    required this.onTap,
    required this.onOpenMap,
    required this.onStartCourse,
  });

  /// 카드 첫 줄 (추천 코스 카드의 '식사  18:00 ~ 19:30'과 같은 글자)
  static const TextStyle _firstLine = TextStyle(
    fontSize: 13,
    height: 1.4,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
  );

  String get _distance {
    final d = pick.place.distance;
    if (d <= 0) return '';
    final length = d < 1000 ? '${d}m' : '${(d / 1000).toStringAsFixed(1)}km';
    return distanceFrom.isEmpty ? length : '$distanceFrom에서 $length';
  }

  @override
  Widget build(BuildContext context) {
    final place = pick.place;
    final info = pick.info;
    final kind = place.categoryName.isEmpty ? '장소' : place.categoryName.split('>').last.trim();
    // 리뷰가 적은 별점은 믿기 어려워 보여 주지 않는다. 가격은 1인 가격 범위를 알 때만.
    final rating = info != null && PlaceInfoService.ratingReliable(info.rating, info.userRatingCount) ? info.rating : null;
    final price = info == null ? '' : PlaceInfoService.priceRangeLabel(info);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: AppShadow.card,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _NumberBadge(number),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  kind,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _firstLine.copyWith(fontWeight: FontWeight.w700, color: AppColors.primary),
                                ),
                              ),
                              if (_distance.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(_distance, maxLines: 1, overflow: TextOverflow.ellipsis, style: _firstLine),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            place.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.title3.copyWith(height: 1.35),
                          ),
                          if (rating != null || price.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            _meta(rating, info?.userRatingCount ?? 0, price),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    _photo(),
                  ],
                ),
                if (pick.reason.isNotEmpty) _reason(),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (place.placeUrl.isNotEmpty)
                      TextButton.icon(
                        onPressed: onOpenMap,
                        icon: const Icon(Icons.open_in_new, size: 15),
                        label: Text('카카오맵', style: AppText.label.copyWith(color: AppColors.textSecondary, fontSize: 13)),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                        ),
                      ),
                    const Spacer(),
                    TextButton(
                      onPressed: onStartCourse,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        backgroundColor: AppColors.primarySoft,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(0, 36),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
                      ),
                      child: Text(
                        startCourseHereLabel,
                        style: AppText.label.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// ★ 4.8 (1097)  ·  1인 1~2만원
  Widget _meta(double? rating, int ratingCount, String price) {
    return Row(
      children: [
        if (rating != null) ...[
          const Icon(Icons.star_rounded, size: 15, color: AppColors.star),
          const SizedBox(width: 2),
          Text(
            rating.toStringAsFixed(1),
            style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
          Text(' ($ratingCount)', style: AppText.caption.copyWith(color: AppColors.textTertiary)),
        ],
        if (price.isNotEmpty) ...[
          if (rating != null) const Text('  ·  ', style: AppText.caption),
          Flexible(child: Text(price, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption)),
        ],
      ],
    );
  }

  /// 사진 (없거나 못 불러오면 회색 칸에 종류 아이콘)
  Widget _photo() {
    final icon = switch (pick.place.categoryGroupCode) {
      'CE7' => Icons.local_cafe_outlined,
      'FD6' => Icons.restaurant_outlined,
      _ => Icons.storefront_outlined,
    };
    final empty = Container(
      color: AppColors.surface,
      alignment: Alignment.center,
      child: Icon(icon, size: 26, color: AppColors.textTertiary),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox(
        width: 76,
        height: 76,
        child: photoUrl.isEmpty
            ? empty
            : Image.network(photoUrl,
                fit: BoxFit.cover,
                // 웹: 카카오 사진 서버는 CORS가 없어 <img>로 그린다 (2026-12-10)
                webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                headers: GooglePlacesService.imageHeaders(photoUrl),
                errorBuilder: (context, error, stack) => empty),
      ),
    );
  }

  /// AI가 고른 이유: 얇은 선 아래 회색 한 줄 (색 상자·초록 없이)
  Widget _reason() {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1, thickness: 1, color: AppColors.dividerSoft),
          const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.auto_awesome, size: 14, color: AppColors.textTertiary),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(pick.reason, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 카드 첫 줄의 주황 번호
class _NumberBadge extends StatelessWidget {
  final int number;
  const _NumberBadge(this.number);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
      child: Text(
        '$number',
        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, height: 1),
      ),
    );
  }
}
