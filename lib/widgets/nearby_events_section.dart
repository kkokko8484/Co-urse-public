import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../screens/nearby_events_screen.dart';
import '../services/course_api_service.dart';
import '../services/nearby_event_service.dart';
import '../utils/kst.dart';
import 'nearby_event_sheet.dart';

/// 홈 '이번 주 근처 행사' (docs/specs/home_events.md)
/// 홈 위치(= 탐색 탭 위치) 근처에서 이번 주에 열리는 전시·공연·축제를 사진 카드로 보여 준다.
/// 카드를 누르면 행사 자세히 → [여기서 코스 만들기]. 위치가 아직 없으면 위치를 정하라고 안내한다.
/// 홈의 다른 칸(다가오는 일정 등)과 같은 모양: 제목 줄 + [전체 보기], 좌우 20 여백, 200×248 사진 카드.
class NearbyEventsSection extends StatefulWidget {
  /// 위치가 없을 때 [위치 정하기] (홈 상단 위치 고르기와 같은 화면)
  final VoidCallback? onPickLocation;

  const NearbyEventsSection({super.key, this.onPickLocation});

  @override
  State<NearbyEventsSection> createState() => _NearbyEventsSectionState();
}

class _NearbyEventsSectionState extends State<NearbyEventsSection> {
  static const double _cardWidth = 200;
  static const double _cardHeight = 248;

  /// 홈 카드로는 가까운 몇 곳만, 나머지는 '전체 보기'에서
  static const int _cardLimit = 10;

  final NearbyEventService _service = NearbyEventService();

  SelectedLocation? _location;
  Future<List<NearbyEvent>>? _future;

  @override
  void initState() {
    super.initState();
    CourseApiServiceLocation.changes.addListener(_onLocationChanged);
    _onLocationChanged();
  }

  @override
  void dispose() {
    CourseApiServiceLocation.changes.removeListener(_onLocationChanged);
    super.dispose();
  }

  void _onLocationChanged() {
    final location = CourseApiServiceLocation.selectedLocation;
    if (!mounted) return;
    setState(() {
      _location = location;
      _future = location == null ? null : _load(location);
    });
  }

  Future<List<NearbyEvent>> _load(SelectedLocation location) async {
    try {
      return await _service.thisWeekNear(location);
    } catch (e) {
      // 못 읽어도 홈은 그대로 쓴다 (빈 안내만 보인다).
      debugPrint('이번 주 근처 행사 불러오기 실패: $e');
      return const [];
    }
  }

  DateTime get _today {
    final now = Kst.now();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  Widget build(BuildContext context) {
    if (_location == null || _future == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(context, const []),
          const SizedBox(height: 12),
          _infoCard(
            icon: Icons.local_activity_outlined,
            title: '위치를 정하면 보여 드려요',
            subtitle: '이번 주 근처에서 열리는 전시·공연·축제',
            action: widget.onPickLocation == null
                ? null
                : TextButton(
                    onPressed: widget.onPickLocation,
                    style: TextButton.styleFrom(foregroundColor: AppColors.primary),
                    child: const Text('위치 정하기', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
          ),
        ],
      );
    }

    return FutureBuilder<List<NearbyEvent>>(
      future: _future,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final events = snapshot.data ?? const <NearbyEvent>[];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(context, events),
            const SizedBox(height: 12),
            if (loading)
              _placeholder()
            else if (events.isEmpty)
              _infoCard(
                icon: Icons.event_busy_outlined,
                title: '이번 주 근처 행사가 없어요',
                subtitle: '행사 정보는 매일 아침 새로 모아요',
              )
            else ...[
              SizedBox(
                height: _cardHeight,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: events.length.clamp(0, _cardLimit),
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, index) => _EventCard(
                    event: events[index],
                    today: _today,
                    onTap: () => showNearbyEventSheet(context, events[index]),
                  ),
                ),
              ),
              // 공공누리·서울 열린데이터광장 약관: 출처를 밝힌다
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(NearbyEvent.attribution, style: AppText.small),
              ),
            ],
          ],
        );
      },
    );
  }

  /// 홈의 다른 칸 제목 줄과 같은 모양. [전체 보기]는 행사가 있을 때만.
  Widget _header(BuildContext context, List<NearbyEvent> events) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            const Expanded(child: Text('이번 주 근처 행사', style: AppText.title3)),
            if (events.isNotEmpty)
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => NearbyEventsScreen(events: events)),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('전체 보기', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder() {
    return SizedBox(
      height: _cardHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 2,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, __) => Container(
          width: _cardWidth,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
        ),
      ),
    );
  }

  /// 안내 카드 (홈 '다가오는 일정'이 없을 때 카드와 같은 모양)
  Widget _infoCard({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md + 2),
              ),
              child: Icon(icon, size: 24, color: AppColors.textTertiary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.headline),
                  const SizedBox(height: 2),
                  Text(subtitle, style: AppText.caption),
                ],
              ),
            ),
            if (action != null) action,
          ],
        ),
      ),
    );
  }
}

/// 행사 사진 카드 (홈 사진 카드와 같은 모양: 200×248, 왼쪽 위 알약, 아래 흰 글자)
class _EventCard extends StatelessWidget {
  final NearbyEvent event;
  final DateTime today;
  final VoidCallback onTap;

  const _EventCard({required this.event, required this.today, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: _NearbyEventsSectionState._cardWidth,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 행사 사진 (포스터)
              event.imageUrl.isEmpty
                  ? _fallback()
                  : Image.network(
                      event.imageUrl,
                      fit: BoxFit.cover,
                      loadingBuilder: (context, child, progress) =>
                          progress == null ? child : Container(color: AppColors.surface),
                      errorBuilder: (_, __, ___) => _fallback(),
                    ),

              // 사진 아래쪽을 어둡게 해서 글자가 잘 보이게
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x11000000), Color(0x00000000), Color(0xE6000000)],
                    stops: [0.0, 0.4, 1.0],
                  ),
                ),
              ),

              // 왼쪽 위: 종류 (+ 무료)
              Positioned(
                top: 14,
                left: 14,
                right: 14,
                child: Wrap(
                  spacing: 6,
                  children: [
                    _Tag(event.kind),
                    if (event.isFree == true) const _Tag('무료'),
                  ],
                ),
              ),

              // 아래: 제목 / 장소 · 거리 / 기간
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      event.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.location_on, size: 14, color: Colors.white),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '${event.placeLabel} · ${event.distanceLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      event.periodLabel(today),
                      style: const TextStyle(fontSize: 12, color: Color(0xDDFFFFFF)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallback() => Container(
        color: AppColors.primarySoft,
        alignment: Alignment.center,
        child: const Icon(Icons.local_activity_outlined, size: 36, color: AppColors.primary),
      );
}

class _Tag extends StatelessWidget {
  final String label;
  const _Tag(this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
      ),
    );
  }
}
