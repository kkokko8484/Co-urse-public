import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/models.dart';
import '../services/ai_course_service.dart';
import '../services/course_api_service.dart';
import '../services/group_service.dart' show GroupService, groupErrorMessage;
import 'api_course_recommend_screen.dart';
import 'group_course_edit.dart' show describeChanges;
import 'place_detail_screen.dart';

/// 채팅 수정에서 장소 하나를 새로 찾는 함수 (앱에서는 CourseApiService.findAlternative)
typedef ChatStopFinder = Future<CourseStop?> Function(
  CourseStop stop,
  Set<String> exclude, {
  double? nearX,
  double? nearY,
  double? nextX,
  double? nextY,
  List<String>? queries,
  String wish,
});

/// AI가 정한 편집 동작을 코스에 차례로 적용한다. 장소는 [find]가 기존 편집 규칙(앞 장소에서 걸어서 기준 안)으로 고른다.
/// 빼기·순서를 먼저 하고 바꾸기·넣기를 나중에 해서, 새 장소를 바뀐 순서의 앞 장소 근처에서 찾는다.
/// [notes]: 못 한 것 (예: 걸어갈 거리 안에 없음). 시간대는 부르는 쪽이 다시 나눈다.
/// [barAllowed]: 술집을 넣을 수 있는지. 술자리를 피하고 싶은 친구가 있는 모임이면 false (누군지는 밝히지 않는다)
/// [timeSlotsFor]: 칸 순서 → 칸마다 시간대 (앱에서는 CourseApiService.timeSlotsFor).
/// 2026-11-24 버그 점검 M4: 넣거나 바꿀 자리의 시간대로 장소를 찾는다 (전에는 넣을 때 시간이 비어 '시작 시각의 정시'로
/// 계산돼서, 18:30 시작이면 다음 날 18:00으로 보고 영업시간·요일을 잘못 판단했다).
Future<({List<CourseStop> stops, List<String> notes})> applyChatEdits(
  List<CourseStop> current,
  List<ChatEditAction> actions, {
  required ChatStopFinder find,
  double? meetX,
  double? meetY,
  Set<String> shown = const {},
  bool barAllowed = true,
  List<String> Function(List<String> categories)? timeSlotsFor,
}) async {
  final stops = List.of(current);
  final notes = <String>[];
  int indexOf(String slot) => stops.indexWhere((s) => CourseApiService.slotOf(s.category) == slot);

  const orderFirst = ['remove', 'first', 'last'];
  final ordered = [
    ...actions.where((a) => orderFirst.contains(a.type)),
    ...actions.where((a) => !orderFirst.contains(a.type)),
  ];

  for (final a in ordered) {
    final i = indexOf(a.slot);
    switch (a.type) {
      case 'remove':
        if (i < 0) continue;
        if (stops.length <= 1) {
          notes.add('코스에는 최소 한 곳이 있어야 해서 ${a.slot}은(는) 남겨 뒀어요.');
          continue;
        }
        stops.removeAt(i);
      case 'first':
        if (i > 0) stops.insert(0, stops.removeAt(i));
      case 'last':
        if (i >= 0 && i < stops.length - 1) stops.add(stops.removeAt(i));
      case 'replace' || 'add':
        if (a.type == 'add' && i >= 0) {
          notes.add('${a.slot}은(는) 이미 코스에 있어요. 칸마다 한 곳씩이에요.');
          continue;
        }
        // 술자리를 피하고 싶은 친구가 있으면 술집은 찾지도 않는다 (예전에는 "걸어서 갈 거리 안에 없어요"로 잘못 안내했다)
        if (a.slot == '술집' && !barAllowed) {
          notes.add('술자리를 피하고 싶은 친구가 있는 모임이라 술집은 넣지 않아요.');
          continue;
        }
        // 코스는 최대 3곳: 새 칸을 넣으려면 먼저 한 곳을 빼야 한다.
        if (i < 0 && stops.length >= CourseApiService.maxStops) {
          notes.add('코스는 최대 ${CourseApiService.maxStops}곳이라 ${a.slot}을(를) 넣으려면 한 곳을 빼야 해요. '
              '예: "활동 빼고 ${a.slot} 넣어 줘"');
          continue;
        }
        // 없는 칸이면 식사 → 카페 → 활동 → 술집 순서에서 들어갈 자리 (술집은 2차라 맨 뒤)
        var at = i;
        if (at < 0) {
          const order = CourseApiService.allSlots;
          at = stops.indexWhere(
            (s) => order.indexOf(CourseApiService.slotOf(s.category)) > order.indexOf(a.slot),
          );
          if (at < 0) at = stops.length;
        }
        final kind = CourseApiService.stopKinds[a.slot]!;
        // 이 자리에 들어갈 때의 시간대 (순서를 바꾼 뒤일 수 있어 지금 순서로 다시 나눈다)
        final categories = [for (final s in stops) s.category];
        if (i < 0) categories.insert(at, a.slot);
        final times = timeSlotsFor?.call(categories);
        final time = times != null && at < times.length ? times[at] : null;
        final target = i >= 0
            ? (time == null ? stops[i] : stops[i].withTimeRange(time))
            : CourseStop(category: a.slot, timeRange: time ?? '', name: '', info: '', icon: kind.$2, color: kind.$3);
        final prev = at == 0 ? null : stops[at - 1];
        // 2026-11-24 버그 점검 H2: 새 장소 → 다음 장소 구간도 걷는 시간 기준 안이어야 한다 (바꾸기면 그 뒤, 넣기면 넣을 자리 뒤)
        final nextIndex = i >= 0 ? i + 1 : at;
        final next = nextIndex < stops.length ? stops[nextIndex] : null;
        final found = await find(
          target,
          {...shown, ...current.map((s) => s.name), ...stops.map((s) => s.name)},
          nearX: prev == null ? meetX : prev.x,
          nearY: prev == null ? meetY : prev.y,
          nextX: next?.x,
          nextY: next?.y,
          queries: a.queries.isEmpty ? null : a.queries,
          wish: a.wish,
        );
        if (found == null) {
          final what = a.wish.isEmpty ? a.slot : '${a.wish} ${a.slot}';
          notes.add('걸어서 갈 수 있는 거리 안에서 $what 장소를 찾지 못해서 ${i >= 0 ? '그대로 뒀어요' : '넣지 못했어요'}.');
          continue;
        }
        if (i >= 0) {
          stops[i] = found;
        } else {
          stops.insert(at, found);
        }
    }
  }
  return (stops: stops, notes: notes);
}

/// 확정 코스 수정 요청을 AI와 채팅하듯 만든다. (docs/specs/group_recommend.md 7번)
/// 말로 요청하면 AI가 바꿀 칸을 정하고, 장소는 기존 편집 규칙으로 찾아 바뀐 곳을 카드로 보여 준다.
/// '이대로 요청 올리기'는 직접 편집의 '수정 요청 올리기'와 같다. 보내면 고친 코스를 돌려주며 닫힌다.
///
/// [GroupEditChatScreen.solo]: 혼자 코스 편집에서 쓰는 같은 채팅 (2026-12-07). 처음 코스와 비교해 바뀐 곳을 보여 주고,
/// '이대로 바꾸기'를 누르면 고친 코스를 돌려주며 닫힌다 (저장은 편집 화면이 한다).
class GroupEditChatScreen extends StatefulWidget {
  final CourseFlowData data;

  /// 처음 코스 (확정 코스, 이미 요청했으면 내 요청)
  final RecommendedCourse course;

  /// 비교 기준인 확정 코스
  final List<GroupStop> confirmedStops;

  /// 이미 내 요청이 있는지 (버튼 글자)
  final bool hasMine;

  /// 요청 올리기 (실패하면 던진다). 혼자 코스면 null: 고친 코스를 돌려주기만 한다.
  final Future<void> Function(RecommendedCourse course)? onSubmit;

  /// 혼자 코스 편집에서 열었는지
  final bool solo;

  const GroupEditChatScreen({
    super.key,
    required this.data,
    required this.course,
    required this.confirmedStops,
    required this.hasMine,
    required Future<void> Function(RecommendedCourse course) this.onSubmit,
  }) : solo = false;

  /// 혼자 코스 편집: [course]를 말로 고쳐 돌려준다.
  const GroupEditChatScreen.solo({
    super.key,
    required this.data,
    required this.course,
  })  : confirmedStops = const [],
        hasMine = false,
        onSubmit = null,
        solo = true;

  @override
  State<GroupEditChatScreen> createState() => _GroupEditChatScreenState();
}

class _ChatMessage {
  final bool mine;
  final String text;

  /// AI 답에 붙는 바뀐 코스 (없으면 말만)
  final List<CourseStop>? stops;

  const _ChatMessage({required this.mine, required this.text, this.stops});
}

class _GroupEditChatScreenState extends State<GroupEditChatScreen> {
  static const _hello = '어떤 걸 바꾸고 싶어요? 편하게 말해 주세요.\n'
      '예: "카페는 조용한 곳으로", "밥을 마지막에", "활동은 빼 줘"';
  static const _suggestions = ['카페를 조용한 곳으로', '밥을 마지막에', '한 곳 빼 줘', '더 가까운 곳으로'];

  final CourseApiService _api = CourseApiService();
  final AiCourseService _ai = AiCourseService();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  final List<_ChatMessage> _messages = [const _ChatMessage(mine: false, text: _hello)];
  late List<CourseStop> _draft = widget.course.stops;

  /// 이미 보여 준 장소 (다시 안 나오게)
  final Set<String> _shown = {};
  bool _thinking = false;
  bool _sending = false;

  SelectedLocation? get _meeting => widget.data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;

  String get _submitLabel => widget.solo
      ? '이대로 바꾸기'
      : widget.hasMine
          ? '이대로 내 요청 바꾸기'
          : '이대로 요청 올리기';

  /// 비교 기준(모임은 확정 코스, 혼자는 처음 코스)과 견준 바뀐 곳
  List<String> _changes(List<CourseStop> stops) => widget.solo
      ? GroupService.describeSlots(
          [for (final s in widget.course.stops) (s.category, s.name)],
          [for (final s in stops) (s.category, s.name)],
        )
      : describeChanges(widget.confirmedStops, stops);

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  RecommendedCourse _courseOf(List<CourseStop> stops) {
    final base = widget.course;
    return RecommendedCourse(
      headerTitle: base.headerTitle,
      estimatedDuration: base.estimatedDuration,
      detail: base.detail,
      detailStopIndex: -1,
      stops: stops,
      summary: base.summary,
      aiGenerated: base.aiGenerated,
      notice: base.notice,
    );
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

  Future<void> _send(String text) async {
    final request = text.trim();
    if (request.isEmpty || _thinking || _sending) return;
    _input.clear();
    setState(() {
      _messages.add(_ChatMessage(mine: true, text: request));
      _thinking = true;
    });
    _toBottom();

    final reply = await _answer(request);
    if (!mounted) return;
    setState(() {
      _messages.add(reply);
      _thinking = false;
    });
    _toBottom();
  }

  /// 말 한 번에 대한 AI 답: 편집 동작을 정하고 → 장소를 찾아 적용하고 → 바뀐 코스를 붙인다.
  Future<_ChatMessage> _answer(String request) async {
    final course = [
      for (var i = 0; i < _draft.length; i++)
        '${i + 1}. ${CourseApiService.slotOf(_draft[i].category)} ${_draft[i].name}',
    ].join(' / ');

    final plan = await _ai.chatEdit(widget.data, course, request);
    if (plan == null) {
      return _ChatMessage(
        mine: false,
        text: widget.solo
            ? '지금은 답하지 못했어요. 잠시 후 다시 말해 주거나 편집 화면에서 직접 바꿔 보세요.'
            : '지금은 답하지 못했어요. 잠시 후 다시 말해 주거나 위의 \'직접 편집\'으로 바꿔 보세요.',
      );
    }
    if (plan.actions.isEmpty) {
      return _ChatMessage(
        mine: false,
        text: plan.reply.isNotEmpty ? plan.reply : '어떤 곳을 어떻게 바꿀지 말해 주세요. 예: "카페는 조용한 곳으로"',
      );
    }

    try {
      final result = await applyChatEdits(
        _draft,
        plan.actions,
        find: (stop, exclude, {nearX, nearY, nextX, nextY, queries, wish = ''}) => _api.findAlternative(
          widget.data,
          stop,
          exclude,
          nearX: nearX,
          nearY: nearY,
          nextX: nextX,
          nextY: nextY,
          queries: queries,
          wish: wish,
        ),
        meetX: _meeting?.x,
        meetY: _meeting?.y,
        shown: _shown,
        // 모두의 피할 것을 합친 조건 (GroupService.courseEditFlowData)
        barAllowed: !widget.data.avoidFactors.contains('술자리'),
        // 2026-11-24 버그 점검 M4: 넣을 자리의 시간대로 영업시간·요일을 본다
        timeSlotsFor: (categories) => _api.timeSlotsFor(widget.data, categories),
      );

      final changed = result.stops.map((s) => s.name).join('|') != _draft.map((s) => s.name).join('|');
      if (!changed) {
        return _ChatMessage(
          mine: false,
          text: result.notes.isNotEmpty ? result.notes.join('\n') : '바꿀 곳을 찾지 못했어요. 조금 다르게 말해 주세요.',
        );
      }

      final times = _api.timeSlotsFor(widget.data, [for (final s in result.stops) s.category]);
      final stops = [for (var i = 0; i < result.stops.length; i++) result.stops[i].withTimeRange(times[i])];
      _shown.addAll(stops.map((s) => s.name));
      _draft = stops;

      // AI 답은 장소를 찾기 전에 쓴 말이라, 못 한 것이 있으면 그 말 대신 못 한 이유만 보여 준다
      // (2026-11-25 사용 테스트 G6: "전시회로 수정할게요"라고 해 놓고 만화카페로 바뀌었다)
      final lines = [if (plan.reply.isNotEmpty && result.notes.isEmpty) plan.reply, ...result.notes];
      return _ChatMessage(
        mine: false,
        text: lines.isEmpty ? '이렇게 바꿔 봤어요.' : lines.join('\n'),
        stops: stops,
      );
    } catch (e) {
      debugPrint('채팅 수정 적용 실패: $e');
      return const _ChatMessage(mine: false, text: '장소를 찾다가 문제가 생겼어요. 잠시 후 다시 말해 주세요.');
    }
  }

  Future<void> _submit(List<CourseStop> stops) async {
    if (_sending) return;
    setState(() => _sending = true);
    final course = _courseOf(stops);
    final onSubmit = widget.onSubmit;
    if (onSubmit == null) {
      Navigator.of(context).pop(course);
      return;
    }
    try {
      await onSubmit(course);
      if (!mounted) return;
      Navigator.of(context).pop(course);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(groupErrorMessage(e))));
    }
  }

  /// 지금까지 고친 코스를 직접 편집 화면(다시 추천·직접 찾기·빼기·순서)으로 연다.
  Future<void> _openEditor() async {
    final sent = await Navigator.of(context).push<RecommendedCourse>(
      MaterialPageRoute(
        builder: (_) => ApiCourseRecommendScreen(
          data: widget.data,
          isAlternate: false,
          preloaded: Future.value(_courseOf(_draft)),
          editTitle: '바꾸고 싶은 곳 요청',
          saveLabel: widget.hasMine ? '내 요청 바꾸기' : '수정 요청 올리기',
          onSave: widget.onSubmit,
        ),
      ),
    );
    if (sent != null && mounted) Navigator.of(context).pop(sent);
  }

  /// AI가 새로 고른 가게 정보 보기 (2026-12-11): 바꾸기 전에 사진·영업시간·메뉴를 확인할 수 있게
  void _openPlace(List<CourseStop> stops, int index) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlaceDetailScreen(
            stop: stops[index],
            index: index,
            reviewContext: ReviewContext.fromFlow(widget.data),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final lastCard = _messages.lastIndexWhere((m) => m.stops != null);
    final busy = _thinking || _sending;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(widget.solo ? 'AI와 대화로 코스 다듬기' : '바꾸고 싶은 곳 요청'),
        centerTitle: true,
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              // 혼자 코스는 편집 화면에서 왔으니 '직접 편집'은 뒤로 가기와 같아 버튼을 두지 않는다
              child: _CurrentCourseBar(
                stops: widget.course.stops,
                showEdit: !widget.solo,
                onEdit: busy ? null : _openEditor,
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                itemCount: _messages.length + (_thinking ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i == _messages.length) return const _AiBubble(child: _Thinking());
                  final m = _messages[i];
                  if (m.mine) return _MyBubble(text: m.text);
                  return _AiBubble(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.text, style: AppText.body),
                        if (m.stops != null) ...[
                          const SizedBox(height: 12),
                          _ChangeCard(
                            stops: m.stops!,
                            changes: _changes(m.stops!),
                            sameText: widget.solo ? '처음 코스와 같아요' : '처음 확정 코스와 같아요',
                            walkText: (index) => _walkText(m.stops!, index),
                            // 버튼은 가장 최근 코스에만
                            submitLabel: i == lastCard ? _submitLabel : null,
                            sending: _sending,
                            onSubmit: busy ? null : () => _submit(m.stops!),
                            onOpenPlace: (index) => _openPlace(m.stops!, index),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1, color: AppColors.divider),
            SizedBox(
              height: 52,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                itemCount: _suggestions.length,
                separatorBuilder: (context, i) =>const SizedBox(width: 8),
                itemBuilder: (context, i) => _SuggestionChip(
                  label: _suggestions[i],
                  onTap: busy ? null : () => _send(_suggestions[i]),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled: !_sending,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _send,
                      style: AppText.body,
                      decoration: InputDecoration(
                        hintText: 'AI에게 바꾸고 싶은 걸 말해 보세요',
                        hintStyle: AppText.body.copyWith(color: AppColors.textSecondary),
                        filled: true,
                        fillColor: AppColors.surface,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(28),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ListenableBuilder(
                    listenable: _input,
                    builder: (context, _) {
                      // 빈 칸이면 눌러도 아무 일 없음 (버튼은 시안처럼 늘 진하게, AI가 답하는 동안만 흐리게)
                      return SizedBox(
                        width: 52,
                        height: 52,
                        child: IconButton.filled(
                          tooltip: '보내기',
                          onPressed: busy ? null : () => _send(_input.text),
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.45),
                            foregroundColor: Colors.white,
                            disabledForegroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.arrow_upward_rounded, size: 26),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 새 장소 설명 줄의 걷는 시간 (1번은 만나는 곳에서)
  String? _walkText(List<CourseStop> stops, int index) {
    final stop = stops[index];
    final from = index == 0 ? null : stops[index - 1];
    final minutes = from == null
        ? _api.walkMinutesBetween(_meeting?.x, _meeting?.y, stop.x, stop.y)
        : _api.walkMinutesBetween(from.x, from.y, stop.x, stop.y);
    if (minutes == null) return null;
    if (from == null && minutes <= 1) return null;
    return '${from == null ? '만나는 곳' : CourseApiService.slotOf(from.category)}에서 도보 $minutes분';
  }
}

/// 맨 위 '지금 코스' 한 줄 + 직접 편집
class _CurrentCourseBar extends StatelessWidget {
  final List<CourseStop> stops;
  final VoidCallback? onEdit;
  final bool showEdit;

  const _CurrentCourseBar({required this.stops, required this.onEdit, this.showEdit = true});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.divider),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('지금 코스', style: AppText.caption),
                const SizedBox(height: 2),
                Text(
                  stops.map((s) => s.name).join(' → '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          if (showEdit)
            TextButton(
              onPressed: onEdit,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 36),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('직접 편집', style: AppText.label.copyWith(color: AppColors.primary, fontWeight: FontWeight.w600)),
                  const Icon(Icons.chevron_right, size: 20),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _MyBubble extends StatelessWidget {
  final String text;

  const _MyBubble({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 56, bottom: 14),
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: Text(text, style: AppText.body.copyWith(color: Colors.white)),
        ),
      ),
    );
  }
}

class _AiBubble extends StatelessWidget {
  final Widget child;

  const _AiBubble({required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 40, bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(color: AppColors.aiSoft, shape: BoxShape.circle),
            child: const Icon(Icons.auto_awesome, size: 20, color: AppColors.ai),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.ai),
        ),
        const SizedBox(width: 10),
        Text('근처에서 맞는 곳을 찾고 있어요', style: AppText.body.copyWith(color: AppColors.textSecondary)),
      ],
    );
  }
}

/// AI 답에 붙는 카드: 확정 코스와 비교해 바뀐 곳 + 바뀐 코스 + 요청 올리기
class _ChangeCard extends StatelessWidget {
  final List<CourseStop> stops;
  final List<String> changes;
  final String? Function(int index) walkText;

  /// 바뀐 곳이 없을 때 글
  final String sameText;

  /// null이면 버튼 없음 (예전 카드)
  final String? submitLabel;
  final bool sending;
  final VoidCallback? onSubmit;

  /// 코스의 [index]번 장소 상세 열기
  final void Function(int index) onOpenPlace;

  const _ChangeCard({
    required this.stops,
    required this.changes,
    required this.walkText,
    required this.sameText,
    required this.submitLabel,
    required this.sending,
    required this.onSubmit,
    required this.onOpenPlace,
  });

  /// 바뀐 줄에서 새로 들어온 장소 이름 ("카페: A → B"의 B, "카페 추가 (B)"의 B)
  static String? _newName(String change) {
    if (change.startsWith('순서')) return null;
    if (change.contains('→')) return change.split('→').last.trim();
    final added = RegExp(r'추가 \((.+)\)$').firstMatch(change);
    return added?.group(1);
  }

  /// 새 장소 설명: 추천 이유 · 평점 4.6(212) · 식사에서 도보 6분
  String? _detail(String name) {
    final index = stops.indexWhere((s) => s.name == name);
    if (index < 0) return null;
    final stop = stops[index];
    final parts = [
      if (stop.reason.isNotEmpty) stop.reason,
      if (stop.rating != null && stop.rating! > 0)
        '평점 ${stop.rating!.toStringAsFixed(1)}${stop.ratingCount > 0 ? '(${stop.ratingCount})' : ''}',
      if (walkText(index) case final walk?) walk,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.divider),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (changes.isEmpty)
            Text(sameText, style: AppText.caption)
          else
            for (final change in changes) _changeLine(change),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: AppColors.divider),
          ),
          const Text('바뀐 코스', style: AppText.caption),
          const SizedBox(height: 4),
          for (final s in stops)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '${CourseApiService.slotOf(s.category)} ${s.timeRange.split('~').first.trim()}  ${s.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.label.copyWith(color: AppColors.textPrimary),
              ),
            ),
          if (submitLabel != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 48,
              child: FilledButton(
                onPressed: changes.isEmpty ? null : onSubmit,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                ),
                child: sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(submitLabel!, style: AppText.bodyStrong.copyWith(color: Colors.white)),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '마음에 안 들면 아래에 다시 말해 주세요',
              textAlign: TextAlign.center,
              style: AppText.small.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _changeLine(String change) {
    final removed = change.contains('빼기');
    final icon = removed
        ? Icons.remove_circle_outline
        : change.startsWith('순서')
            ? Icons.swap_vert
            : change.contains('추가')
                ? Icons.add_circle_outline
                : Icons.swap_horiz;
    final color = removed ? AppColors.danger : AppColors.textPrimary;
    final name = _newName(change);
    final detail = name == null ? null : _detail(name);
    final index = name == null ? -1 : stops.indexWhere((s) => s.name == name);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(change, style: AppText.label.copyWith(color: color, fontWeight: FontWeight.w600)),
                if (detail != null) ...[
                  const SizedBox(height: 2),
                  Text(detail, style: AppText.caption),
                ],
                // 새로 들어온 가게는 상세 정보(사진·영업시간·메뉴·후기)를 열어 볼 수 있다
                if (index >= 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: InkWell(
                      onTap: () => onOpenPlace(index),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.storefront_outlined, size: 15, color: AppColors.primary),
                            const SizedBox(width: 4),
                            Text(
                              '가게 정보 보기',
                              style: AppText.small.copyWith(color: AppColors.primary, fontWeight: FontWeight.w700),
                            ),
                            const Icon(Icons.chevron_right_rounded, size: 16, color: AppColors.primary),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _SuggestionChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.textPrimary,
        backgroundColor: Colors.white,
        side: const BorderSide(color: AppColors.divider),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 38),
      ),
      child: Text(label, style: AppText.label.copyWith(color: AppColors.textPrimary)),
    );
  }
}
