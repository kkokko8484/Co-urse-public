import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/weather.dart';
import '../services/weather_service.dart';

/// 약속 시간 날씨 한 줄 (2026-12-07, docs/specs/weather.md).
/// "☂ 비 80% · 4~6°  미세먼지 좋음  ›" — 누르면 시간별 예보 창([showWeatherSheet]).
/// 비·눈·미세먼지 나쁨·아주 추움/더움이면 챙길 것 한마디를 같이 보여 준다.
class WeatherChip extends StatelessWidget {
  final CourseWeather weather;

  const WeatherChip({super.key, required this.weather});

  @override
  Widget build(BuildContext context) {
    final air = weather.airLabel;
    final concern = weather.concern;
    return Semantics(
      button: true,
      label: '약속 시간 날씨 ${weather.headline}${air == null ? '' : ', $air'}. 누르면 시간별 예보',
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: () => showWeatherSheet(context, weather),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
            child: Row(
              children: [
                Icon(WeatherLook.icon(weather.sky, concern), size: 18, color: WeatherLook.color(weather.sky, concern)),
                const SizedBox(width: 8),
                // 2026-12-11: 날씨 글·미세먼지·한마디를 한 칸(Expanded)에 모아 화살표가 늘 오른쪽 끝에 붙게 한다.
                // 전에는 날씨 글(Flexible)과 빈칸(Spacer)이 남는 자리를 반씩 나눠 가져 화살표가 가운데쯤에 떠 있었다.
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          weather.headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                        ),
                      ),
                      if (air != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          air,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: weather.air?.isBad ?? false ? FontWeight.w700 : FontWeight.w400,
                            color: weather.air?.isBad ?? false ? AppColors.danger : AppColors.textSecondary,
                          ),
                        ),
                      ],
                      if (concern != null) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            WeatherLook.shortTip(concern),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 접은 약속 정보에 붙는 작은 날씨 알약 (2026-12-08 모임 대기실 가독성 C안): "☂ 비 100% · 7° · 우산 챙기기".
/// 누르면 [WeatherChip]과 같은 시간별 예보 창.
class WeatherPill extends StatelessWidget {
  final CourseWeather weather;

  /// 회색 바탕 위에 놓일 때 (상황별 결과의 약속 요약 상자): 흰 알약 + 얇은 테두리 (2026-12-09)
  final bool onGray;

  const WeatherPill({super.key, required this.weather, this.onGray = false});

  @override
  Widget build(BuildContext context) {
    final concern = weather.concern;
    final text = [weather.headline, if (concern != null) WeatherLook.shortTip(concern)].join(' · ');
    void open() => showWeatherSheet(context, weather);
    return Semantics(
      container: true,
      button: true,
      label: '약속 시간 날씨 $text. 누르면 시간별 예보',
      onTap: open,
      excludeSemantics: true,
      child: Material(
        color: onGray ? AppColors.background : AppColors.surface,
        shape: onGray ? const StadiumBorder(side: BorderSide(color: AppColors.divider)) : const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(WeatherLook.icon(weather.sky, concern), size: 15, color: WeatherLook.color(weather.sky, concern)),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppColors.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 날씨를 받아 [WeatherChip]으로 보여 준다. 못 받으면(16일보다 먼 약속·지난 약속·연결 문제) 아무것도 보이지 않는다.
/// 위치·시간이 바뀌면 다시 받는다 (같은 동네·날짜는 [WeatherService]가 30분 동안 모아 둔다).
class WeatherForWindow extends StatefulWidget {
  final double? lat;
  final double? lng;

  /// 약속 시간 (시작, 끝). 한국 시각
  final (DateTime, DateTime)? window;

  /// 날씨가 있을 때만 둘레에 둘 여백
  final EdgeInsetsGeometry padding;

  /// 작은 알약([WeatherPill])으로 보여 준다 (접은 약속 정보)
  final bool compact;

  /// 알약이 회색 바탕 위에 놓인다 ([WeatherPill.onGray])
  final bool onGray;

  const WeatherForWindow({
    super.key,
    required this.lat,
    required this.lng,
    required this.window,
    this.padding = EdgeInsets.zero,
    this.compact = false,
    this.onGray = false,
  });

  @override
  State<WeatherForWindow> createState() => _WeatherForWindowState();
}

class _WeatherForWindowState extends State<WeatherForWindow> {
  Future<CourseWeather?>? _future;
  String? _key;

  String? get _wantedKey {
    final lat = widget.lat;
    final lng = widget.lng;
    final window = widget.window;
    if (lat == null || lng == null || window == null) return null;
    return '$lat,$lng|${window.$1.toIso8601String()}|${window.$2.toIso8601String()}';
  }

  void _load() {
    final key = _wantedKey;
    if (key == _key) return;
    _key = key;
    final window = widget.window;
    _future = key == null
        ? null
        : WeatherService.instance.forWindow(lat: widget.lat!, lng: widget.lng!, from: window!.$1, to: window.$2);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant WeatherForWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<CourseWeather?>(
      future: future,
      builder: (context, snapshot) {
        final weather = snapshot.data;
        if (weather == null) return const SizedBox.shrink();
        return Padding(
          padding: widget.padding,
          child: widget.compact ? WeatherPill(weather: weather, onGray: widget.onGray) : WeatherChip(weather: weather),
        );
      },
    );
  }
}

/// 날씨 그림·색·짧은 말
class WeatherLook {
  WeatherLook._();

  static const Color rainBlue = Color(0xFF3D7BD9);
  static const Color sunAmber = Color(0xFFF2A100);

  static IconData icon(Sky? sky, [WeatherConcern? concern]) {
    if (concern == WeatherConcern.dust) return Icons.masks_outlined;
    return switch (sky) {
      Sky.clear => Icons.wb_sunny_outlined,
      Sky.partly => Icons.wb_cloudy_outlined,
      Sky.cloudy => Icons.cloud_outlined,
      Sky.fog => Icons.blur_on_rounded,
      Sky.drizzle || Sky.rain => Icons.umbrella_outlined,
      Sky.snow => Icons.ac_unit_rounded,
      Sky.thunder => Icons.flash_on_rounded,
      null => Icons.thermostat_rounded,
    };
  }

  static Color color(Sky? sky, [WeatherConcern? concern]) {
    if (concern == WeatherConcern.dust) return AppColors.danger;
    return switch (sky) {
      Sky.clear => sunAmber,
      Sky.drizzle || Sky.rain || Sky.thunder || Sky.snow => rainBlue,
      _ => AppColors.textSecondary,
    };
  }

  /// 한 줄에 붙이는 아주 짧은 말
  static String shortTip(WeatherConcern concern) => switch (concern) {
        WeatherConcern.rain || WeatherConcern.snow => '우산 챙기기',
        WeatherConcern.dust => '마스크 챙기기',
        WeatherConcern.cold => '따뜻하게',
        WeatherConcern.heat => '물 챙기기',
      };
}

/// 시간별 예보 창: 시간마다 하늘·기온(체감)·강수 확률·미세먼지, 챙길 것, 출처
Future<void> showWeatherSheet(BuildContext context, CourseWeather weather) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl))),
    builder: (context) => _WeatherSheet(weather: weather),
  );
}

class _WeatherSheet extends StatelessWidget {
  final CourseWeather weather;

  const _WeatherSheet({required this.weather});

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final from = weather.from;
    final to = weather.to;
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final concern = weather.concern;
    final air = weather.airLabel;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('약속 시간 날씨', style: AppText.title3),
              const SizedBox(height: 4),
              Text(
                '${from.month}월 ${from.day}일 (${weekdays[from.weekday - 1]}) '
                '${_two(from.hour)}:${_two(from.minute)} ~ ${_two(to.hour)}:${_two(to.minute)}',
                style: AppText.caption,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(WeatherLook.icon(weather.sky, concern), size: 28, color: WeatherLook.color(weather.sky, concern)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(weather.headline, style: AppText.headline),
                        if (air != null)
                          Text(
                            air,
                            style: AppText.caption.copyWith(
                              color: weather.air?.isBad ?? false ? AppColors.danger : AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (concern != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    weather.tip,
                    style: AppText.caption.copyWith(color: AppColors.primaryText, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.dividerSoft),
              for (final h in weather.hours) _HourRow(hour: h),
              const SizedBox(height: 12),
              Text(
                '날씨 정보: ${weather.source} (CC BY 4.0) · 기상청 예보와 조금 다를 수 있어요',
                style: AppText.small,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HourRow extends StatelessWidget {
  final HourWeather hour;

  const _HourRow({required this.hour});

  @override
  Widget build(BuildContext context) {
    final sky = hour.sky;
    final temp = hour.temp;
    final feels = hour.feelsLike;
    final pop = hour.rainChance;
    final air = hour.air;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text('${hour.time.hour}시', style: AppText.label.copyWith(color: AppColors.textPrimary)),
          ),
          Icon(WeatherLook.icon(hour.wet ? (sky != null && sky.wet ? sky : Sky.rain) : sky), size: 18,
              color: WeatherLook.color(hour.wet ? Sky.rain : sky)),
          const SizedBox(width: 8),
          SizedBox(
            width: 64,
            child: Text(
              temp == null ? '-' : '${temp.round()}°${feels == null || feels.round() == temp.round() ? '' : ' (${feels.round()}°)'}',
              style: AppText.label.copyWith(color: AppColors.textPrimary),
            ),
          ),
          Expanded(
            child: Text(
              pop == null ? '' : '비 $pop%',
              style: AppText.label.copyWith(color: hour.wet ? WeatherLook.rainBlue : AppColors.textSecondary),
            ),
          ),
          if (air != null)
            Text(
              '미세먼지 ${air.label}',
              style: AppText.caption.copyWith(color: air.isBad ? AppColors.danger : AppColors.textSecondary),
            ),
        ],
      ),
    );
  }
}
