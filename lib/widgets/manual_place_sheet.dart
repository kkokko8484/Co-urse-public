import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../app_colors.dart';
import '../models/models.dart';
import '../services/kakao_local_service.dart';
import '../services/store_search.dart';

/// 지도 링크·주소로 가게를 직접 넣는 아래 창 (2026-12-09, 탐색 검색에서 카카오·구글 어디에도 없는 가게).
/// 네이버·카카오·구글 지도의 공유 링크나 공유 글, 주소를 넣으면 그 자리를 찾아 장소로 돌려준다. 닫으면 null.
Future<KakaoPlace?> showManualPlaceSheet(
  BuildContext context, {
  required String name,
  SelectedLocation? here,
  KakaoLocalService? kakao,
}) {
  return showModalBottomSheet<KakaoPlace>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => _ManualPlaceSheet(name: name, here: here, kakao: kakao ?? KakaoLocalService()),
  );
}

class _ManualPlaceSheet extends StatefulWidget {
  final String name;
  final SelectedLocation? here;
  final KakaoLocalService kakao;

  const _ManualPlaceSheet({required this.name, required this.here, required this.kakao});

  @override
  State<_ManualPlaceSheet> createState() => _ManualPlaceSheetState();
}

class _ManualPlaceSheetState extends State<_ManualPlaceSheet> {
  static const _slots = ['식사', '카페', '술집', '활동'];

  late final TextEditingController _name = TextEditingController(text: widget.name);
  final TextEditingController _where = TextEditingController();
  String _slot = '식사';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _where.dispose();
    super.dispose();
  }

  /// 짧은 링크(naver.me·maps.app.goo.gl·kko.to 등)를 따라가 긴 주소를 얻는다. 웹은 브라우저가 막아서 못 한다
  Future<String?> _expand(String url) async {
    if (kIsWeb) return null;
    var current = Uri.tryParse(url);
    final client = http.Client();
    try {
      for (var i = 0; i < 5 && current != null; i++) {
        final request = http.Request('GET', current)..followRedirects = false;
        final response = await client.send(request).timeout(const Duration(seconds: 8));
        final location = response.headers['location'];
        await response.stream.drain<void>();
        if (location == null || response.statusCode < 300 || response.statusCode >= 400) break;
        current = current.resolve(location);
        if (StoreSearch.coordsFromLink(current.toString()) != null) break;
      }
      return current?.toString();
    } catch (e) {
      debugPrint('짧은 링크 따라가기 실패: $e');
      return null;
    } finally {
      client.close();
    }
  }

  /// 기준 위치에서 가장 가까운 주소 (같은 도로명이 여러 도시에 있을 때)
  KakaoAddress _nearest(List<KakaoAddress> list) {
    final here = widget.here;
    if (here == null || list.length < 2) return list.first;
    return (List.of(list)
          ..sort((a, b) => StoreSearch.meters(here.x, here.y, a.x, a.y)
              .compareTo(StoreSearch.meters(here.x, here.y, b.x, b.y))))
        .first;
  }

  /// 넣은 글에서 자리를 찾는다: 링크 속 좌표 → (짧은 링크면 따라가서) → 공유 글의 주소 줄 → 넣은 글 전체를 주소로
  Future<KakaoAddress?> _locate(String text) async {
    final link = StoreSearch.linkIn(text);
    var coords = StoreSearch.coordsFromLink(link ?? text);
    if (coords == null && link != null) {
      final long = await _expand(link);
      if (long != null) coords = StoreSearch.coordsFromLink(long);
    }
    if (coords != null) {
      final (x, y) = coords;
      final address = await widget.kakao.coordToAddress(x: x, y: y).catchError((Object _) => null);
      return address ?? KakaoAddress(addressName: '', roadAddressName: '', x: x, y: y);
    }
    // 공유 글은 "[네이버 지도]\n가게 이름\n주소\n링크"처럼 온다. 링크와 꺾쇠 줄을 빼고 줄마다 주소로 찾아본다
    final lines = [
      for (final line in text.split(RegExp(r'[\r\n]+')))
        if (line.trim().isNotEmpty && StoreSearch.linkIn(line) == null && !line.trim().startsWith('[')) line.trim(),
    ];
    for (final line in lines.reversed) {
      final found = await widget.kakao.searchAddress(line);
      final usable = found.where((a) => a.x != 0 && a.y != 0).toList();
      if (usable.isNotEmpty) {
        final best = _nearest(usable);
        // 좌표로 다시 바꿔 구·동 이름까지 받는다
        final full = await widget.kakao.coordToAddress(x: best.x, y: best.y).catchError((Object _) => null);
        return full ?? best;
      }
    }
    return null;
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    final where = _where.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '가게 이름을 넣어 주세요');
      return;
    }
    if (where.isEmpty) {
      setState(() => _error = '지도 링크나 주소를 넣어 주세요');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    KakaoAddress? address;
    try {
      address = await _locate(where);
    } catch (e) {
      debugPrint('직접 넣기 위치 찾기 실패: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '위치를 찾지 못했어요. 네트워크를 확인해 주세요.';
      });
      return;
    }
    if (!mounted) return;
    if (address == null) {
      setState(() {
        _busy = false;
        _error = StoreSearch.linkIn(where) != null
            ? '이 링크에서 위치를 못 읽었어요. 가게 주소를 넣어 주세요.'
            : '주소를 찾지 못했어요. 도로명이나 지번 주소로 넣어 주세요.';
      });
      return;
    }
    Navigator.of(context).pop(StoreSearch.manual(name: name, slot: _slot, address: address, from: widget.here));
  }

  InputDecoration _field(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: AppText.body.copyWith(color: AppColors.textTertiary),
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: Text('가게 직접 넣기', style: AppText.title3)),
                  IconButton(
                    tooltip: '닫기',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Text('네이버·카카오·구글 지도의 공유 링크나 가게 주소를 넣으면 그 자리로 코스를 짤 수 있어요', style: AppText.caption),
              const SizedBox(height: 18),
              const Text('가게 이름', style: AppText.label),
              const SizedBox(height: 8),
              TextField(controller: _name, style: AppText.body, decoration: _field('예: 마시또마라농어카오위')),
              const SizedBox(height: 16),
              const Text('지도 링크 또는 주소', style: AppText.label),
              const SizedBox(height: 8),
              TextField(
                controller: _where,
                style: AppText.body,
                minLines: 1,
                maxLines: 4,
                decoration: _field('예: https://naver.me/… 또는 도림로 144'),
              ),
              const SizedBox(height: 16),
              const Text('어떤 곳인가요?', style: AppText.label),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final slot in _slots)
                    ChoiceChip(
                      label: Text(slot),
                      selected: _slot == slot,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _slot = slot),
                      labelStyle: AppText.label.copyWith(
                        color: _slot == slot ? Colors.white : AppColors.textPrimary,
                        fontWeight: _slot == slot ? FontWeight.w600 : FontWeight.w500,
                      ),
                      selectedColor: AppColors.textPrimary,
                      backgroundColor: Colors.white,
                      side: BorderSide(color: _slot == slot ? AppColors.textPrimary : AppColors.divider),
                      shape: const StadiumBorder(),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: AppText.caption.copyWith(color: AppColors.danger)),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: _busy ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.5),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text('이 가게 넣기', style: AppText.bodyStrong.copyWith(color: Colors.white)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
