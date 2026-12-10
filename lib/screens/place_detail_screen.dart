import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/google_places_service.dart';
import '../services/kakao_hours_service.dart';
import '../services/kakao_local_service.dart';
import '../services/map_links.dart';
import '../services/place_info_service.dart';
import '../services/reservation_hint.dart';
import '../services/restore_codec.dart';
import '../services/screen_restore.dart';
import '../widgets/kakao_place_section.dart';
import '../widgets/reservation_sheet.dart';
import '../widgets/review_summary_card.dart';
import '../utils/kst.dart';

/// 코스 속 장소(1·2·3)를 눌렀을 때 뜨는 장소 정보 화면.
/// 추천 코스 목록과 일정 상세에서 함께 쓰고, 탐색 탭에서 가게를 눌렀을 때도 연다.
/// Google Places에서 사진·평점·영업시간·가격대·전화번호를 불러오고,
/// Google에 없는 가게는 지어낸 값 없이 카카오맵·Google 지도에서 찾아볼 수 있게 한다.
///
/// 구성: 사진 / 번호·칸·시간(코스 안에서만) · 이름 · 별점·업종 · 주소 / 추천 이유(있을 때만) /
/// [전화] [카카오맵] [Google 리뷰] / 영업시간 · 가격대 / (회색 띠) / 후기 요약 / 아래 고정 버튼(탐색 탭)
class PlaceDetailScreen extends StatefulWidget {
  final CourseStop stop;

  /// 코스 안에서 몇 번째 장소인지 (0부터, 제목 위 번호 표시용).
  /// 탐색 탭처럼 코스 밖에서 열면 null: 번호·칸·시간 줄을 보여 주지 않는다.
  final int? index;

  /// 이 약속의 설문 답 (AI 맞춤 후기 요약을 이 기준으로 맞춘다)
  final ReviewContext reviewContext;

  /// 탐색 탭에서 연 카카오 가게. 있으면 전화번호·카카오맵 링크를 다시 찾지 않고,
  /// Google 정보도 이 가게의 전화번호·도로명 주소로 맞춰 본다 (검색 결과 카드와 같은 기억을 쓴다).
  final KakaoPlace? kakaoPlace;

  /// 화면 아래에 고정할 버튼 (탐색 탭: [이 장소로 코스 짜기])
  final Widget? bottomBar;

  const PlaceDetailScreen({
    super.key,
    required this.stop,
    this.index,
    this.reviewContext = const ReviewContext(),
    this.kakaoPlace,
    this.bottomBar,
  });

  @override
  State<PlaceDetailScreen> createState() => _PlaceDetailScreenState();
}

class _PlaceDetailScreenState extends State<PlaceDetailScreen> with RestorableScreen<PlaceDetailScreen> {
  final PlaceInfoService _placeInfo = PlaceInfoService();

  // 웹: 네이버 지도·카카오맵에 다녀오는 사이 사파리가 페이지를 다시 열어도 이 화면으로 돌아오게 (services/screen_restore.dart)
  @override
  String get restoreKind => 'place';

  @override
  Map<String, dynamic> restoreData() => {
        'stop': RestoreCodec.stop(widget.stop),
        if (widget.index != null) 'index': widget.index,
        'review': RestoreCodec.review(widget.reviewContext),
        if (widget.kakaoPlace case final kakao?) 'kakao': RestoreCodec.kakao(kakao),
        // 아래 버튼은 탐색 탭의 [이 장소로 코스 짜기]뿐이라 있었는지만 적는다
        if (widget.bottomBar != null && widget.kakaoPlace != null) 'startBar': true,
      };

  /// 폰(앱 기준 폭 411, 내용 폭 371)에서 사진 높이 220과 같은 비율.
  /// 태블릿처럼 넓은 화면에서는 폭에 맞춰 이 비율로 키운다. (예전엔 220 고정이라 넓적하고 작게 보였다)
  static const double _photoRatio = 220 / 371;

  /// 태블릿을 가로로 들었을 때처럼 아주 넓은 화면에서는 내용을 이 폭으로 묶어 가운데에 둔다.
  static const double _maxContentWidth = 640;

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
      // 탐색 탭: 카카오 가게 id로 기억하고, 전화번호·도로명 주소까지 보고 같은 가게를 고른다.
      final kakao = widget.kakaoPlace;
      if (kakao != null) {
        return await _placeInfo.lookupAt(
          kakao.name,
          lat: kakao.y,
          lng: kakao.x,
          cacheKey: PlaceInfoService.keyOf(kakao),
          phone: kakao.phone,
          address: kakao.roadAddressName,
          rethrowErrors: true,
        );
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

  /// 카카오맵 정보 (2026-12-10): 영업시간·사진·평점·장점·시설·메뉴 등. 장소 링크의 id로, 없으면 이름·좌표로 찾은 가게의 id로
  late final Future<KakaoPlaceHours?> _kakaoInfo = _loadKakaoInfo();

  Future<KakaoPlaceHours?> _loadKakaoInfo() async {
    final fromUrl = RegExp(r'place\.map\.kakao\.com/(\d+)').firstMatch(stop.placeUrl)?.group(1);
    final id = fromUrl ?? (await _kakaoPlace)?.id;
    if (id == null || id.isEmpty) return null;
    return KakaoHoursService.known(id) ?? (await KakaoHoursService.fetch([id]))[id];
  }

  /// 카카오맵에 등록된 같은 가게 (전화번호·장소 링크용). 필요할 때만 조회하고, 못 찾으면 null.
  /// 탐색 탭에서 열었으면 그 가게를 그대로 쓴다.
  late final Future<KakaoPlace?> _kakaoPlace =
      widget.kakaoPlace != null ? Future.value(widget.kakaoPlace) : _findKakaoPlace();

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

  /// 2026-12-07 예약 권장 표시 (docs/specs/reservation.md): 코스를 만들 때 블로그 후기로 본 것,
  /// 그런 정보가 없으면(탐색 탭 등) 예약제 업종(방탈출·공방·오마카세 등)인지만
  ReservationHint? get _reservation =>
      ReservationHint.ofVerified(stop.verified) ??
      (ReservationHint.categoryRequires(stop.name, _category)
          ? const ReservationHint(ReserveLevel.must, ReserveReason.category)
          : null);

  /// 네이버 지도에서 이 가게 찾기 (앱 → 웹)
  Future<void> _openNaver() async {
    final opened = await MapLinks.openNaver(MapLinks.searchQuery(stop.name, _address));
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('네이버 지도를 열지 못했어요.')));
    }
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
      bottomNavigationBar: widget.bottomBar,
      body: SafeArea(
        child: FutureBuilder<GooglePlace?>(
          future: _info,
          builder: (context, snapshot) {
            final loading = snapshot.connectionState != ConnectionState.done;
            final info = snapshot.data;

            return SingleChildScrollView(
              padding: const EdgeInsets.only(top: 4, bottom: 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _photos(info, loading),
                            const SizedBox(height: 18),
                            _header(info),
                            if (stop.reason.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              _reasonBox(),
                            ],
                            const SizedBox(height: 16),
                            if (loading)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 24),
                                child: Center(
                                  child: CircularProgressIndicator(color: AppColors.primary),
                                ),
                              )
                            else ...[
                              _actions(info),
                              const SizedBox(height: 18),
                              _details(info),
                              FutureBuilder<KakaoPlaceHours?>(
                                future: _kakaoInfo,
                                builder: (context, kakao) => kakao.data == null
                                    ? const SizedBox.shrink()
                                    : Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: KakaoPlaceSection(
                                          info: kakao.data!,
                                          showHours: info == null || info.weekdayHours.isEmpty,
                                          showRating: (info?.userRatingCount ?? 0) == 0,
                                        ),
                                      ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // 가게 정보와 후기 요약 사이 회색 띠
                      const SizedBox(height: 6),
                      Container(height: 8, color: AppColors.dividerSoft),
                      const SizedBox(height: 22),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: ReviewSummaryCard(stop: stop, reviewContext: widget.reviewContext),
                      ),
                      if (info != null)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
                          child: Text('사진·평점·영업시간 출처: 카카오맵', style: AppText.small),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 사진 넘겨 보기. 사진이 없으면 업종 아이콘.
  /// 폰은 지금처럼 높이 220, 태블릿처럼 넓은 화면은 폭에 맞춰 같은 비율로 키운다 (화면 높이의 45%까지).
  Widget _photos(GooglePlace? info, bool loading) {
    final google = info == null ? const <String>[] : _placeInfo.photoUrlsOf(info);
    if (google.isNotEmpty || loading) return _photoBox(google, loading);
    // Google에 사진이 없으면 카카오맵 사진 (2026-12-10)
    return FutureBuilder<KakaoPlaceHours?>(
      future: _kakaoInfo,
      builder: (context, kakao) => _photoBox(
        PlaceInfoService.usablePhotos(kakao.data?.photos ?? const []),
        kakao.connectionState != ConnectionState.done,
      ),
    );
  }

  Widget _photoBox(List<String> urls, bool loading) {

    Widget placeholder() => Container(
          color: AppColors.surface,
          alignment: Alignment.center,
          child: loading
              ? const CircularProgressIndicator(color: AppColors.primary)
              : Icon(stop.icon, color: AppColors.textTertiary, size: 64),
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxHeight = math.max(220.0, MediaQuery.sizeOf(context).height * 0.45);
        final height = (constraints.maxWidth * _photoRatio).clamp(220.0, maxHeight);
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: urls.isEmpty
                ? placeholder()
                : _PhotoPager(urls: urls, fallback: placeholder),
          ),
        );
      },
    );
  }

  /// ① 식사  18:00 ~ 19:30 / 이름 / ★ 4.6 (49) · 업종 / 주소
  /// 코스 밖(탐색 탭)에서 열면 첫 줄(번호·칸·시간)은 없다.
  Widget _header(GooglePlace? info) {
    final index = widget.index;
    final kind = _category.split('>').last.trim();
    final showRating =
        info != null && PlaceInfoService.ratingReliable(info.rating, info.userRatingCount);
    // 리뷰가 적으면 별점은 믿기 어려워서 리뷰 수만 보여 준다.
    final reviewCountOnly = info != null && !showRating && info.userRatingCount > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (index != null) ...[
          Row(
            children: [
              Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    height: 1,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                stop.category,
                style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppColors.primary),
              ),
              if (stop.timeRange.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(stop.timeRange, style: AppText.label),
              ],
            ],
          ),
          const SizedBox(height: 6),
        ],
        Text(stop.name, style: AppText.title1),
        if (showRating || reviewCountOnly || kind.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              if (showRating) ...[
                const Icon(Icons.star_rounded, size: 18, color: AppColors.star),
                const SizedBox(width: 2),
                Text(
                  info.rating!.toStringAsFixed(1),
                  style: AppText.label.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  ' (${info.userRatingCount})',
                  style: AppText.label.copyWith(color: AppColors.textTertiary),
                ),
              ] else if (reviewCountOnly)
                Text('리뷰 ${info.userRatingCount}개', style: AppText.label),
              if ((showRating || reviewCountOnly) && kind.isNotEmpty)
                const Text('  ·  ', style: AppText.label),
              if (kind.isNotEmpty)
                Flexible(
                  child: Text(
                    kind,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label,
                  ),
                ),
            ],
          ),
        ],
        if (_address.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(_address, style: AppText.label),
        ],
      ],
    );
  }

  /// AI가 이 장소를 고른 이유: 회색 상자에 진한 글자로 (초록은 작은 아이콘에만)
  Widget _reasonBox() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 3),
            child: Icon(Icons.auto_awesome, size: 16, color: AppColors.ai),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(stop.reason, style: AppText.bodyStrong)),
        ],
      ),
    );
  }

  /// [전화] [카카오맵] [Google 리뷰]. 전화번호를 못 찾으면 전화 버튼은 뺀다.
  /// Google에 없는 장소는 카카오맵(등록돼 있으면 장소 페이지, 없으면 이름으로 찾기) + Google 지도에서 찾기.
  Widget _actions(GooglePlace? info) {
    final googlePhone = info?.phone ?? '';
    // 카카오에서 찾아야 할 때만 기다린다: 전화번호가 없거나, Google에 없어서 카카오 장소 링크가 필요할 때
    final needKakao = googlePhone.isEmpty || (info == null && stop.placeUrl.isEmpty);

    return FutureBuilder<KakaoPlace?>(
      future: needKakao ? _kakaoPlace : null,
      builder: (context, snapshot) {
        final kakao = snapshot.data;
        final phone = googlePhone.isNotEmpty ? googlePhone : kakao?.phone ?? '';
        final String kakaoUrl;
        if (stop.placeUrl.isNotEmpty) {
          kakaoUrl = stop.placeUrl;
        } else if (kakao != null && kakao.placeUrl.isNotEmpty) {
          kakaoUrl = kakao.placeUrl;
        } else {
          kakaoUrl = info != null ? _kakaoLink : _kakaoSearchLink;
        }

        final reservation = _reservation;
        final buttons = Row(
          children: [
            if (phone.isNotEmpty) ...[
              Expanded(
                child: _ActionButton(
                  icon: Icons.call_outlined,
                  label: '전화',
                  onTap: () => _open('tel:${phone.replaceAll(RegExp(r'[^0-9+]'), '')}'),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: _ActionButton(
                icon: Icons.map_outlined,
                label: '카카오맵',
                onTap: () => _open(kakaoUrl, inApp: true),
              ),
            ),
            const SizedBox(width: 8),
            // 2026-12-07 네이버 지도 (앱이 있으면 앱, 없으면 웹). 가게 페이지의 [예약]으로 예약할 수 있다
            Expanded(
              child: _ActionButton(
                icon: Icons.near_me_outlined,
                label: '네이버 지도',
                onTap: _openNaver,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ActionButton(
                // 2026-12-10 가게 정보는 카카오맵에서 읽는다. 구글은 지도 검색 링크만 둔다
                icon: Icons.travel_explore,
                label: 'Google 지도',
                onTap: () => _open(_googleSearchLink),
              ),
            ),
          ],
        );
        if (reservation == null) return buttons;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            buttons,
            const SizedBox(height: 10),
            _ReservationBox(
              hint: reservation,
              onTap: () => showReservationSheet(
                context,
                hint: reservation,
                name: stop.name,
                address: _address,
                placeUrl: kakaoUrl.contains('place.map.kakao.com') ? kakaoUrl : stop.placeUrl,
                lat: stop.y,
                lng: stop.x,
                phone: phone,
              ),
            ),
          ],
        );
      },
    );
  }

  /// 영업시간 · 가격대 (이름표 없이 아이콘 + 굵은 글자 한 줄씩)
  Widget _details(GooglePlace? info) {
    if (info == null) {
      // Google에 없는 장소: 지어낸 값 없이, 어디서 찾아볼 수 있는지만 짧게 알려 준다.
      return FutureBuilder<bool>(
        future: _onKakao,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox.shrink();
          }
          final onKakao = snapshot.data ?? false;
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Text(
              // 조회가 실패한 것과 정말 등록되지 않은 것을 구분한다.
              _infoFailed
                  ? '지금은 영업시간·사진을 불러오지 못했어요'
                  : onKakao
                      ? '영업시간·사진은 카카오맵에서 볼 수 있어요'
                      : '지도에 아직 없는 $_placeWord예요. 새로 생긴 곳일 수 있어요',
              style: AppText.label,
            ),
          );
        },
      );
    }

    final openNow = info.openPeriods == null || info.openPeriods!.isEmpty
        ? null
        : info.isOpenFor(Kst.now(), stayMinutes: 0);
    final price = PlaceInfoService.priceLabel(info);

    // Google에 없는 칸은 '정보 없음'을 늘어놓지 않는다: 영업시간은 카카오맵 안내, 가격대는 숨긴다.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoRow(
          icon: Icons.schedule,
          child: info.weekdayHours.isEmpty
              ? InkWell(
                  onTap: () => _open(_kakaoLink, inApp: true),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '영업시간은 카카오맵에서 확인',
                        style: AppText.body.copyWith(color: AppColors.textSecondary),
                      ),
                      const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textTertiary),
                    ],
                  ),
                )
              : _HoursText(
                  // Google 요일 문구는 월요일부터 시작한다.
                  week: [for (final line in info.weekdayHours) _DayHours.parse(line)],
                  todayIndex: Kst.now().weekday - 1,
                  openNow: openNow,
                ),
        ),
        if (price.isNotEmpty)
          _InfoRow(
            icon: Icons.sell_outlined,
            child: Text(price, style: AppText.bodyStrong),
          ),
        if (info.businessStatus == 'CLOSED_TEMPORARILY')
          _InfoRow(
            icon: Icons.info_outline,
            child: Text(
              '지금 임시 휴업 중이에요',
              style: AppText.bodyStrong.copyWith(color: AppColors.danger),
            ),
          ),
      ],
    );
  }
}

/// 아이콘 위, 글자 아래인 네모 버튼 (전화 · 카카오맵 · Google 리뷰)
class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ActionButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      side: const BorderSide(color: AppColors.divider),
    );
    return Material(
      color: AppColors.background,
      shape: shape,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        child: SizedBox(
          height: 64,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: AppColors.textPrimary),
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: _ButtonLabel(label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 2026-12-07 예약 안내 한 줄: "예약 필수 · 최근 블로그 후기에 '예약 필수'라는 말이… [예약하기 ›]". 누르면 예약 안내 창
class _ReservationBox extends StatelessWidget {
  final ReservationHint hint;
  final VoidCallback onTap;

  const _ReservationBox({required this.hint, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final must = hint.isMust;
    final color = must ? AppColors.primaryText : AppColors.textSecondary;
    return Material(
      color: must ? AppColors.primarySoft : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Icon(Icons.event_available_outlined, size: 20, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hint.title, style: AppText.bodyStrong.copyWith(color: color)),
                    Text(hint.because, style: AppText.caption.copyWith(color: color)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text('예약하기', style: AppText.label.copyWith(color: color, fontWeight: FontWeight.w700)),
              Icon(Icons.chevron_right_rounded, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

/// 버튼 문구. 버튼 폭이 좁아도 두 줄로 꺾이지 않고 한 줄 안에서 줄어든다.
class _ButtonLabel extends StatelessWidget {
  final String text;
  const _ButtonLabel(this.text);

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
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
            headers: GooglePlacesService.imageHeaders(widget.urls[i]),
            fit: BoxFit.cover,
            width: double.infinity,
            // 웹: 카카오맵 사진은 CORS를 주지 않아서 그때는 <img>로 그린다 (2026-12-10)
            webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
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

  /// Google 문구 한 줄을 나눈다. 시각은 24시간제로 짧게 바꾼다.
  /// "목요일: 오전 11:00 ~ 오후 2:30, 오후 4:00~9:00" → ("목", ["11:00 ~ 14:30", "16:00 ~ 21:00"])
  /// "일요일: 휴무일" → ("일", [])
  static _DayHours parse(String line) {
    // 첫 ':'는 요일 뒤에 온다 ("오전 11:00"의 ':'보다 앞).
    final colon = line.indexOf(':');
    final day = colon < 0 ? '' : line.substring(0, colon).trim();
    final rest = colon < 0 ? line.trim() : line.substring(colon + 1).trim();
    if (rest.contains('휴무')) return _DayHours(_short(day), const []);

    final ranges = rest
        .split(',')
        .map((r) => _to24h(r.trim().replaceAll(RegExp(r'\s*~\s*'), ' ~ ')))
        .where((r) => r.isNotEmpty)
        .toList();
    return _DayHours(_short(day), ranges);
  }

  static String _short(String day) => day.isEmpty ? '' : day.substring(0, 1);

  /// "오전 11:00 ~ 오후 8:00" → "11:00 ~ 20:00".
  /// 오전·오후가 없는 시각은 앞 시각을 따른다 ("오후 4:00 ~ 9:00" → "16:00 ~ 21:00").
  /// 오전·오후가 아예 없는 문구(다른 언어 등)는 그대로 둔다.
  static String _to24h(String range) {
    if (!range.contains('오전') && !range.contains('오후')) return range;
    String? marker;
    return range.replaceAllMapped(RegExp(r'(오전|오후)?\s*(\d{1,2}):(\d{2})'), (m) {
      marker = m.group(1) ?? marker;
      var hour = int.parse(m.group(2)!);
      if (marker == '오후' && hour < 12) hour += 12;
      if (marker == '오전' && hour == 12) hour = 0;
      return '${hour.toString().padLeft(2, '0')}:${m.group(3)}';
    });
  }

  /// 구간 사이 쉬는 시간 (예: "14:30 ~ 16:00"). 구간이 하나면 빈 문자열.
  String get breakTime {
    if (ranges.length < 2) return '';
    String end(String r) => r.split('~').last.trim();
    String start(String r) => r.split('~').first.trim();
    return '${end(ranges[0])} ~ ${start(ranges[1])}';
  }
}

/// ● 영업 중  11:00 ~ 20:00  ⌄ (누르면 요일별 전체)
/// 영업 중·종료는 작은 점의 색으로만 구분하고 글자는 진한 색 그대로 둔다.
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
    final openNow = widget.openNow;

    return InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (openNow != null) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: openNow ? AppColors.success : _closedColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(openNow ? '영업 중' : '영업 종료', style: AppText.bodyStrong),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  today == null
                      ? '요일별 보기'
                      : today.closed
                          ? '오늘 휴무'
                          : today.ranges.join('\n'),
                  style: AppText.body.copyWith(
                    color: today?.closed ?? false ? _closedColor : AppColors.textPrimary,
                  ),
                ),
              ),
              Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 20,
                color: AppColors.textTertiary,
              ),
            ],
          ),
          if (today != null && today.breakTime.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('쉬는 시간 ${today.breakTime}', style: AppText.caption),
            ),
          if (_expanded) ...[
            const SizedBox(height: 10),
            for (var i = 0; i < widget.week.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text(
                        widget.week[i].day,
                        style: AppText.label.copyWith(
                          fontWeight: i == widget.todayIndex ? FontWeight.w700 : FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        widget.week[i].closed ? '휴무' : widget.week[i].ranges.join('\n'),
                        style: AppText.label.copyWith(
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

/// 아이콘 + 내용 한 줄 (이름표 칸 없이)
class _InfoRow extends StatelessWidget {
  final IconData icon;
  final Widget child;

  const _InfoRow({required this.icon, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 19, color: AppColors.textTertiary),
          ),
          const SizedBox(width: 10),
          Expanded(child: child),
        ],
      ),
    );
  }
}
