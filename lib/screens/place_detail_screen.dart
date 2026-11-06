import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/google_places_service.dart';
import '../services/kakao_local_service.dart';
import '../services/place_info_service.dart';
import '../widgets/review_summary_card.dart';

/// 코스 속 장소(1·2·3)를 눌렀을 때 뜨는 장소 정보 화면.
/// 추천 코스 목록과 일정 상세에서 함께 쓴다.
/// Google Places에서 사진·평점·영업시간·가격대·전화번호를 불러오고,
/// Google에 없는 가게는 지어낸 값 없이 '정보 없음'으로 보여 준다.
class PlaceDetailScreen extends StatefulWidget {
  final CourseStop stop;

  /// 코스 안에서 몇 번째 장소인지 (0부터, 제목 옆 번호 표시용)
  final int index;

  /// 이 약속의 설문 답 (AI 맞춤 후기 요약을 이 기준으로 맞춘다)
  final ReviewContext reviewContext;

  const PlaceDetailScreen({
    super.key,
    required this.stop,
    required this.index,
    this.reviewContext = const ReviewContext(),
  });

  @override
  State<PlaceDetailScreen> createState() => _PlaceDetailScreenState();
}

class _PlaceDetailScreenState extends State<PlaceDetailScreen> {
  final PlaceInfoService _placeInfo = PlaceInfoService();

  /// Google 정보. 조회 자체가 실패하면(한도 초과·네트워크) 오류로 끝나서
  /// '등록되지 않은 가게'와 구분해 보여 준다.
  late final Future<GooglePlace?> _info = _loadInfo();

  /// 조회 실패로 Google 정보를 못 받았는지 (등록 안 된 것과 다름)
  bool _infoFailed = false;

  CourseStop get stop => widget.stop;

  /// 장소 좌표. 저장된 좌표가 없으면(예전에 저장한 코스 등) 이름 + 주소로 카카오에서 찾는다.
  late final Future<(double, double)?> _coords =
      _placeInfo.resolveCoords(stop, address: _address);

  Future<GooglePlace?> _loadInfo() async {
    try {
      // 저장해 둔 Google 장소 id가 있으면 바로 가져온다.
      if (stop.googlePlaceId.isNotEmpty) {
        final byId = await _placeInfo.lookupById(stop.googlePlaceId, rethrowErrors: true);
        if (byId != null) return byId;
      }
      final c = await _coords;
      if (c == null) return null;
      return await _placeInfo.lookupAt(
        stop.name,
        lat: c.$2,
        lng: c.$1,
        cacheKey: '${stop.name}@${c.$1},${c.$2}',
        address: _address,
        rethrowErrors: true,
      );
    } catch (_) {
      _infoFailed = true;
      return null;
    }
  }

  /// 카카오맵에 등록된 같은 가게 (전화번호·장소 링크용). 필요할 때만 조회하고, 못 찾으면 null.
  late final Future<KakaoPlace?> _kakaoPlace = _findKakaoPlace();

  Future<KakaoPlace?> _findKakaoPlace() async {
    final c = await _coords;
    if (c == null) return null;
    try {
      final results = await KakaoLocalService().searchKeyword(
        stop.name,
        size: 5,
        x: c.$1,
        y: c.$2,
        radius: 200,
      );
      for (final p in results) {
        if (PlaceInfoService.isSameName(stop.name, p.name)) return p;
      }
    } catch (e) {
      debugPrint('카카오 장소 조회 실패 (${stop.name}): $e');
    }
    return null;
  }

  /// 카카오맵에 등록돼 있는지. 저장된 장소 링크가 있으면 다시 찾지 않는다.
  late final Future<bool> _onKakao = stop.placeUrl.isNotEmpty
      ? Future.value(true)
      : _kakaoPlace.then((p) => p != null);

  /// 가게가 아닌 장소(공원 등)는 안내 문구에서 '장소'라고 부른다.
  String get _placeWord => stop.category == '활동' ? '장소' : '가게';

  /// 저장된 주소 (info 문구 "업종 · 주소 · 거리" 중 주소 부분)
  String get _address {
    final parts = stop.info
        .split(RegExp(r'[·•]'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    return parts.length >= 2 ? parts[1] : '';
  }

  /// 업종 (info 문구 "업종 · 주소 · 거리" 중 업종 부분)
  String get _category {
    final first = stop.info.split(RegExp(r'[·•]')).first.trim();
    return first == _address ? '' : first;
  }

  /// [inApp]이면 앱 안의 브라우저 화면으로 연다 (카카오맵 장소 페이지).
  Future<void> _open(String url, {bool inApp = false}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final mode = inApp ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication;
    if (!await launchUrl(uri, mode: mode) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('링크를 열지 못했어요.')),
      );
    }
  }

  String get _kakaoLink {
    if (stop.placeUrl.isNotEmpty) return stop.placeUrl;
    final name = Uri.encodeComponent(stop.name.replaceAll(',', ' '));
    if (stop.x != null && stop.y != null) {
      return 'https://map.kakao.com/link/map/$name,${stop.y},${stop.x}';
    }
    return 'https://map.kakao.com/link/search/$name';
  }

  /// 카카오맵에 없는 가게를 이름으로 찾아보는 링크
  String get _kakaoSearchLink =>
      'https://map.kakao.com/link/search/${Uri.encodeComponent(stop.name)}';

  /// Google에 없는 가게를 Google 지도에서 이름 + 주소로 찾아보는 링크
  String get _googleSearchLink => Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': _address.isEmpty ? stop.name : '${stop.name} $_address',
      }).toString();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('장소 정보'),
      ),
      body: SafeArea(
        child: FutureBuilder<GooglePlace?>(
          future: _info,
          builder: (context, snapshot) {
            final loading = snapshot.connectionState != ConnectionState.done;
            final info = snapshot.data;

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _photos(info, loading),
                  const SizedBox(height: 16),
                  _header(info),
                  if (stop.reason.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _reasonBox(),
                  ],
                  const SizedBox(height: 18),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: CircularProgressIndicator(color: AppColors.primary),
                      ),
                    )
                  else
                    _details(info),
                  const SizedBox(height: 16),
                  ReviewSummaryCard(stop: stop, reviewContext: widget.reviewContext),
                  const SizedBox(height: 18),
                  _links(info, loading: loading),
                  if (info != null) ...[
                    const SizedBox(height: 12),
                    const Text(
                      '사진·평점·영업시간 출처: Google',
                      style: AppText.small,
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// 사진 넘겨 보기. 사진이 없으면 업종 아이콘.
  Widget _photos(GooglePlace? info, bool loading) {
    final urls = info == null ? const <String>[] : _placeInfo.photoUrlsOf(info);

    Widget placeholder() => Container(
          color: AppColors.surface,
          alignment: Alignment.center,
          child: loading
              ? const CircularProgressIndicator(color: AppColors.primary)
              : Icon(stop.icon, color: AppColors.textTertiary, size: 64),
        );

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: SizedBox(
        height: 220,
        width: double.infinity,
        child: urls.isEmpty
            ? placeholder()
            : _PhotoPager(urls: urls, fallback: placeholder),
      ),
    );
  }

  Widget _header(GooglePlace? info) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          stop.timeRange.isEmpty
              ? '${widget.index + 1}. ${stop.category}'
              : '${widget.index + 1}. ${stop.category}  ·  ${stop.timeRange}',
          style: AppText.caption.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          stop.name,
          style: AppText.title2,
        ),
        if (_address.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(_address, style: AppText.caption),
        ],
        if (info != null &&
            PlaceInfoService.ratingReliable(info.rating, info.userRatingCount)) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.star_rounded, size: 18, color: AppColors.star),
              const SizedBox(width: 3),
              Text(
                info.rating!.toStringAsFixed(1),
                style: AppText.label.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '(리뷰 ${info.userRatingCount}개)',
                style: AppText.caption,
              ),
            ],
          ),
        ] else if (info != null && info.userRatingCount > 0) ...[
          // 리뷰가 적으면 별점은 믿기 어려워서 리뷰 수만 보여 준다.
          const SizedBox(height: 8),
          Text(
            '리뷰 ${info.userRatingCount}개 · 새로 생긴 곳일 수 있어요',
            style: AppText.caption,
          ),
        ],
      ],
    );
  }

  Widget _reasonBox() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.aiSoft,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.auto_awesome, size: 16, color: AppColors.ai),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              stop.reason,
              style: AppText.caption.copyWith(color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _details(GooglePlace? info) {
    if (info == null) {
      // Google에 없는 장소: 지어낸 값 없이 카카오에서 받은 정보만 보여 주고,
      // 어느 지도에 등록돼 있는지에 따라 어디서 찾아볼 수 있는지 안내한다.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_category.isNotEmpty)
            _InfoRow(
              icon: Icons.storefront_outlined,
              label: '업종',
              // 카카오 분류 전체 대신 마지막 단계만 ("음식점 > 카페 > 디저트카페" → "디저트카페")
              child: _InfoText(_category.split('>').last.trim()),
            ),
          _phoneRow(''),
          FutureBuilder<bool>(
            future: _onKakao,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox.shrink();
              }
              final onKakao = snapshot.data ?? false;
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Text(
                  // 조회가 실패한 것과 정말 등록되지 않은 것을 구분한다.
                  _infoFailed
                      ? '사진·평점·영업시간을 지금 불러오지 못했어요.\n'
                          '잠시 뒤 다시 열어 보시거나 카카오맵에서 확인해 주세요.'
                      : onKakao
                          ? 'Google에는 아직 등록되지 않은 $_placeWord예요.\n'
                              '영업시간·후기·사진은 카카오맵에서 볼 수 있어요.'
                          : 'Google과 카카오맵에 아직 등록되지 않은 $_placeWord예요.\n'
                              '새로 생긴 곳일 수 있어요. 아래 지도에서 직접 찾아보세요.',
                  style: AppText.caption,
                ),
              );
            },
          ),
        ],
      );
    }

    final openNow = info.openPeriods == null || info.openPeriods!.isEmpty
        ? null
        : info.isOpenFor(DateTime.now(), stayMinutes: 0);
    final price = PlaceInfoService.priceLabel(info);

    // Google에 없는 칸은 '정보 없음'을 늘어놓지 않는다.
    // 영업시간은 카카오맵 안내로 바꾸고, 가격대는 숨기고, 전화는 카카오 번호로 채운다.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoRow(
          icon: Icons.schedule,
          label: '영업시간',
          child: info.weekdayHours.isEmpty
              ? InkWell(
                  onTap: () => _open(_kakaoLink, inApp: true),
                  child: Text(
                    '카카오맵에서 확인하기',
                    style: AppText.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                )
              : _HoursText(
                  // Google 요일 문구는 월요일부터 시작한다.
                  week: [for (final line in info.weekdayHours) _DayHours.parse(line)],
                  todayIndex: DateTime.now().weekday - 1,
                  openNow: openNow,
                ),
        ),
        if (price.isNotEmpty)
          _InfoRow(
            icon: Icons.sell_outlined,
            label: '가격대',
            child: _InfoText(price),
          ),
        _phoneRow(info.phone),
        if (info.businessStatus == 'CLOSED_TEMPORARILY')
          const _InfoRow(
            icon: Icons.info_outline,
            label: '알림',
            child: _InfoText('지금 임시 휴업 중이에요'),
          ),
      ],
    );
  }

  /// 전화번호 줄. Google 번호가 없으면 카카오 번호를 찾아 보고, 둘 다 없으면 줄을 숨긴다.
  Widget _phoneRow(String googlePhone) {
    Widget row(String phone) => _InfoRow(
          icon: Icons.call_outlined,
          label: '전화',
          child: InkWell(
            onTap: () => _open('tel:${phone.replaceAll(RegExp(r'[^0-9+]'), '')}'),
            child: Text(
              phone,
              style: AppText.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
          ),
        );

    if (googlePhone.isNotEmpty) return row(googlePhone);
    return FutureBuilder<KakaoPlace?>(
      future: _kakaoPlace,
      builder: (context, snapshot) {
        final phone = snapshot.data?.phone ?? '';
        return phone.isEmpty ? const SizedBox.shrink() : row(phone);
      },
    );
  }

  Widget _kakaoButton({required String url, required String label}) => OutlinedButton.icon(
        onPressed: () => _open(url, inApp: true),
        icon: const Icon(Icons.map_outlined, size: 18),
        label: _ButtonLabel(label),
        style: _linkStyle(),
      );

  Widget _links(GooglePlace? info, {required bool loading}) {
    // Google에 없는 장소: 카카오맵에 있으면 장소 페이지, 없으면 이름으로 찾기 + Google 지도에서 찾기
    if (info == null && !loading) {
      return FutureBuilder<KakaoPlace?>(
        future: stop.placeUrl.isNotEmpty ? Future.value(null) : _kakaoPlace,
        builder: (context, snapshot) {
          final found = snapshot.data;
          final onKakao = stop.placeUrl.isNotEmpty || found != null;
          final kakaoUrl = stop.placeUrl.isNotEmpty
              ? stop.placeUrl
              : (found?.placeUrl.isNotEmpty ?? false)
                  ? found!.placeUrl
                  : _kakaoSearchLink;
          return Row(
            children: [
              Expanded(
                child: _kakaoButton(
                  url: kakaoUrl,
                  label: onKakao ? '카카오맵에서 보기' : '카카오맵에서 찾기',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _open(_googleSearchLink),
                  icon: const Icon(Icons.travel_explore, size: 18),
                  label: const _ButtonLabel('Google 지도'),
                  style: _linkStyle(),
                ),
              ),
            ],
          );
        },
      );
    }

    return Row(
      children: [
        Expanded(child: _kakaoButton(url: _kakaoLink, label: '카카오맵에서 보기')),
        if (info != null && info.googleMapsUri.isNotEmpty) ...[
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _open(info.googleMapsUri),
              icon: const Icon(Icons.reviews_outlined, size: 18),
              label: const _ButtonLabel('Google 리뷰'),
              style: _linkStyle(),
            ),
          ),
        ],
      ],
    );
  }

  /// 지도 링크 버튼: 테마의 회색 채움 보조 버튼 (색은 테마 기본값)
  ButtonStyle _linkStyle() => OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(46),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      );
}

/// 버튼 문구. 버튼 폭이 좁아도 두 줄로 꺾이지 않고 한 줄 안에서 줄어든다.
class _ButtonLabel extends StatelessWidget {
  final String text;
  const _ButtonLabel(this.text);

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(text, maxLines: 1, softWrap: false),
      );
}

class _PhotoPager extends StatefulWidget {
  final List<String> urls;
  final Widget Function() fallback;

  const _PhotoPager({required this.urls, required this.fallback});

  @override
  State<_PhotoPager> createState() => _PhotoPagerState();
}

class _PhotoPagerState extends State<_PhotoPager> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        PageView.builder(
          itemCount: widget.urls.length,
          onPageChanged: (i) => setState(() => _page = i),
          itemBuilder: (_, i) => Image.network(
            widget.urls[i],
            fit: BoxFit.cover,
            width: double.infinity,
            errorBuilder: (_, __, ___) => widget.fallback(),
          ),
        ),
        if (widget.urls.length > 1)
          Positioned(
            right: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '${_page + 1} / ${widget.urls.length}',
                style: AppText.small.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
              ),
            ),
          ),
      ],
    );
  }
}

/// 하루치 영업시간: 요일 한 글자("목")와 영업 구간들. 휴무면 구간이 비어 있다.
class _DayHours {
  final String day;
  final List<String> ranges;

  const _DayHours(this.day, this.ranges);

  bool get closed => ranges.isEmpty;

  /// Google 문구 한 줄을 나눈다.
  /// "목요일: 오전 11:00 ~ 오후 2:30, 오후 4:00~9:00" → ("목", ["오전 11:00 ~ 오후 2:30", "오후 4:00 ~ 9:00"])
  /// "일요일: 휴무일" → ("일", [])
  static _DayHours parse(String line) {
    // 첫 ':'는 요일 뒤에 온다 ("오전 11:00"의 ':'보다 앞).
    final colon = line.indexOf(':');
    final day = colon < 0 ? '' : line.substring(0, colon).trim();
    final rest = colon < 0 ? line.trim() : line.substring(colon + 1).trim();
    if (rest.contains('휴무')) return _DayHours(_short(day), const []);

    final ranges = rest
        .split(',')
        .map((r) => r.trim().replaceAll(RegExp(r'\s*~\s*'), ' ~ '))
        .where((r) => r.isNotEmpty)
        .toList();
    return _DayHours(_short(day), ranges);
  }

  static String _short(String day) => day.isEmpty ? '' : day.substring(0, 1);

  /// 구간 사이 쉬는 시간 (예: "오후 2:30 ~ 오후 4:00"). 구간이 하나면 빈 문자열.
  String get breakTime {
    if (ranges.length < 2) return '';
    String end(String r) => r.split('~').last.trim();
    String start(String r) => r.split('~').first.trim();
    return '${end(ranges[0])} ~ ${start(ranges[1])}';
  }
}

/// 오늘 영업시간(구간마다 한 줄) + 지금 영업 중인지, 누르면 요일별 전체
class _HoursText extends StatefulWidget {
  final List<_DayHours> week;
  final int todayIndex;
  final bool? openNow;

  const _HoursText({required this.week, required this.todayIndex, required this.openNow});

  @override
  State<_HoursText> createState() => _HoursTextState();
}

class _HoursTextState extends State<_HoursText> {
  bool _expanded = false;

  static const _closedColor = AppColors.danger;

  @override
  Widget build(BuildContext context) {
    final today = widget.todayIndex < widget.week.length ? widget.week[widget.todayIndex] : null;

    return InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (widget.openNow != null) ...[
                Text(
                  widget.openNow! ? '지금 영업 중' : '지금 영업 종료',
                  style: AppText.caption.copyWith(
                    fontWeight: FontWeight.w700,
                    color: widget.openNow! ? AppColors.success : _closedColor,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  today == null ? '요일별 보기' : '오늘(${today.day})',
                  style: AppText.caption,
                ),
              ),
              Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: AppColors.textTertiary,
              ),
            ],
          ),
          if (today != null) ...[
            const SizedBox(height: 4),
            if (today.closed)
              Text(
                '오늘 휴무',
                style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: _closedColor),
              )
            else ...[
              for (final range in today.ranges) _InfoText(range),
              if (today.breakTime.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '쉬는 시간 ${today.breakTime}',
                    style: AppText.small,
                  ),
                ),
            ],
          ],
          if (_expanded) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < widget.week.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        widget.week[i].day,
                        style: AppText.caption.copyWith(
                          fontWeight: i == widget.todayIndex ? FontWeight.w700 : FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        widget.week[i].closed ? '휴무' : widget.week[i].ranges.join('\n'),
                        style: AppText.caption.copyWith(
                          color: widget.week[i].closed ? _closedColor : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final Widget child;

  const _InfoRow({required this.icon, required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          SizedBox(
            width: 60,
            child: Text(label, style: AppText.caption.copyWith(color: AppColors.textTertiary)),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _InfoText extends StatelessWidget {
  final String text;
  const _InfoText(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
      );
}
