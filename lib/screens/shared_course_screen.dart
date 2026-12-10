import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_colors.dart';
import '../services/course_share_service.dart';
import '../services/map_links.dart';
import '../services/screen_restore.dart';
import '../widgets/primary_button.dart';
import '../widgets/weather_chip.dart';

/// 짧은 링크(?s=문서 id)로 받은 코스: 저장해 둔 코스를 불러와 [SharedCourseScreen]을 보여 준다.
/// 로그인하지 않아도 읽을 수 있다 (firestore.rules shared_courses).
class SharedCourseLoaderScreen extends StatefulWidget {
  final String id;

  /// 테스트에서 가짜 저장소를 넣을 때
  final SharedCourseStore? store;

  const SharedCourseLoaderScreen({super.key, required this.id, this.store});

  @override
  State<SharedCourseLoaderScreen> createState() => _SharedCourseLoaderScreenState();
}

class _SharedCourseLoaderScreenState extends State<SharedCourseLoaderScreen> {
  late Future<SharedCourse?> _course = _load();

  Future<SharedCourse?> _load() {
    final future = (widget.store ?? FirestoreSharedCourseStore()).load(widget.id);
    // FutureBuilder가 다음 프레임에 받기 전에 실패해도 '처리 안 된 오류'로 새지 않게 (화면은 그대로 오류를 받는다)
    future.ignore();
    return future;
  }

  @override
  void didUpdateWidget(SharedCourseLoaderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.store != widget.store) _course = _load();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<SharedCourse?>(
      future: _course,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const _SharedCourseFrame(child: Center(child: CircularProgressIndicator()));
        }
        final course = snap.data;
        if (course != null) return SharedCourseScreen(course: course);
        if (snap.hasError) debugPrint('받은 코스 불러오기 실패: ${snap.error}');
        return _SharedCourseFrame(
          child: _SharedCourseProblem(
            message: snap.hasError
                ? '코스를 불러오지 못했어요.\n인터넷 연결을 확인하고 다시 시도해 주세요.'
                : '코스를 찾지 못했어요.\n보낸 지 오래된 링크이거나 주소가 잘렸을 수 있어요.',
            onRetry: snap.hasError
                ? () => setState(() {
                      _course = _load();
                    })
                : null,
          ),
        );
      },
    );
  }
}

/// 받은 코스 화면의 틀 (불러오는 중·문제가 있을 때)
class _SharedCourseFrame extends StatelessWidget {
  final Widget child;

  const _SharedCourseFrame({required this.child});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: _sharedCourseAppBar(),
      body: SafeArea(child: child),
    );
  }
}

class _SharedCourseProblem extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const _SharedCourseProblem({required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    // 가운데 정렬: Column은 가장 긴 줄 너비만큼만 잡혀서 Center로 감싸야 화면 가운데에 온다
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.link_off_rounded, size: 40, color: AppColors.textTertiary),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: AppText.body.copyWith(color: AppColors.textSecondary)),
            const SizedBox(height: 20),
            if (onRetry != null) ...[
              OutlinedButton(onPressed: onRetry, child: const Text('다시 시도')),
              const SizedBox(height: 8),
            ],
            TextButton(
              onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
              child: const Text('Co:urse 홈으로'),
            ),
          ],
        ),
      ),
    );
  }
}

PreferredSizeWidget _sharedCourseAppBar() => AppBar(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: true,
      title: const Text(
        '받은 코스',
        style: TextStyle(color: AppColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
      ),
    );

/// 카톡 코스 카드로 받은 코스 (2026-12-07, docs/specs/share.md)
/// 앱이 없어도(웹 버전) 볼 수 있다. 장소마다 카카오맵·네이버 지도로 가게를 연다.
class SharedCourseScreen extends StatefulWidget {
  final SharedCourse course;

  const SharedCourseScreen({super.key, required this.course});

  @override
  State<SharedCourseScreen> createState() => _SharedCourseScreenState();
}

class _SharedCourseScreenState extends State<SharedCourseScreen> with RestorableScreen<SharedCourseScreen> {
  SharedCourse get course => widget.course;

  // 웹: 카카오맵·네이버 지도에 다녀오는 사이 사파리가 페이지를 다시 열어도 받은 코스로 돌아오게
  // (링크 주소는 열 때 지워서 다시 열면 홈이 됐다, services/screen_restore.dart). 짧은 링크로 받았어도 코스 코드로 적는다
  @override
  String get restoreKind => 'shared';

  @override
  Map<String, dynamic> restoreData() => {'code': course.encode()};

  @override
  Widget build(BuildContext context) {
    final spot = course.spot;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: _sharedCourseAppBar(),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            const Text('친구가 Co:urse에서 보낸 코스예요', style: AppText.caption),
            const SizedBox(height: 4),
            Text(course.title, style: AppText.title2),
            if (course.whenLabel.isNotEmpty) ...[
              const SizedBox(height: 8),
              _InfoLine(icon: Icons.event_outlined, text: course.whenLabel),
            ],
            if (course.meeting.isNotEmpty) ...[
              const SizedBox(height: 4),
              _InfoLine(icon: Icons.place_outlined, text: '만나는 곳 · ${course.meeting}'),
            ],
            // 약속 시간 날씨 (16일보다 먼 약속·지난 약속·연결 문제면 보이지 않는다)
            WeatherForWindow(
              lat: spot?.$1,
              lng: spot?.$2,
              window: course.window,
              padding: const EdgeInsets.only(top: 12),
            ),
            const SizedBox(height: 20),
            for (var i = 0; i < course.stops.length; i++) _SharedStopCard(index: i, stop: course.stops[i]),
            const SizedBox(height: 4),
            const Text('가게 정보와 영업시간은 지도 앱에서 다시 확인해 주세요.', style: AppText.small),
            const SizedBox(height: 20),
            PrimaryButton(
              label: '나도 코스 짜 보기',
              onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;

  const _InfoLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.textSecondary),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: AppText.label.copyWith(color: AppColors.textPrimary))),
      ],
    );
  }
}

class _SharedStopCard extends StatelessWidget {
  final int index;
  final SharedStop stop;

  const _SharedStopCard({required this.index, required this.stop});

  Future<void> _kakao(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var opened = false;
    try {
      opened = await launchUrl(stop.kakaoUri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('카카오맵 열기 실패: $e');
    }
    if (!opened) messenger?.showSnackBar(const SnackBar(content: Text('카카오맵을 열지 못했어요.')));
  }

  Future<void> _naver(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!await MapLinks.openNaver(stop.naverQuery)) {
      messenger?.showSnackBar(const SnackBar(content: Text('네이버 지도를 열지 못했어요.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = [stop.category, stop.time].where((s) => s.isNotEmpty).join(' · ');
    const small = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, 36)),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: WidgetStatePropertyAll(
        TextStyle(fontFamily: AppText.fontFamily, fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
            child: Text(
              '${index + 1}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primaryText),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (sub.isNotEmpty) Text(sub, style: AppText.caption),
                Text(stop.name, style: AppText.bodyStrong),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    OutlinedButton(style: small, onPressed: () => _kakao(context), child: const Text('카카오맵')),
                    OutlinedButton(style: small, onPressed: () => _naver(context), child: const Text('네이버 지도')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
