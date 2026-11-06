import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/kakao_local_service.dart';
import '../services/location_service.dart';

export '../models/models.dart' show SelectedLocation;

class LocationSearchScreen extends StatefulWidget {
  const LocationSearchScreen({super.key});

  @override
  State<LocationSearchScreen> createState() =>
      _LocationSearchScreenState();
}

class _LocationSearchScreenState
    extends State<LocationSearchScreen> {
  final TextEditingController _controller =
  TextEditingController();

  final KakaoLocalService _kakao =
  KakaoLocalService();

  final LocationService _locationService = LocationService();

  bool _locating = false;

  List<KakaoPlace> _placeResults = [];
  List<KakaoAddress> _addressResults = [];

  bool _loading = false;

  Future<void> _search() async {
    final query = _controller.text.trim();

    if (query.isEmpty) {
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _loading = true;
      _placeResults = [];
      _addressResults = [];
    });

    try {
      // 1. 장소명/지역명/역명 등을 키워드로 검색
      final placeResults =
      await _kakao.searchKeyword(query);

      if (!mounted) return;

      // 키워드 검색 결과가 있으면 그대로 표시
      if (placeResults.isNotEmpty) {
        setState(() {
          _placeResults = placeResults;
        });
        return;
      }

      // 2. 키워드 결과가 없으면 주소 검색
      final addressResults =
      await _kakao.searchAddress(query);

      if (!mounted) return;

      setState(() {
        _addressResults = addressResults;
      });
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '검색하지 못했어요.\n$e',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  void _selectPlace(KakaoPlace place) {
    final location = SelectedLocation(
      displayName: place.name,
      address: place.roadAddressName.isNotEmpty
          ? place.roadAddressName
          : place.addressName,
      x: place.x,
      y: place.y,
    );

    Navigator.of(context).pop(location);
  }

  void _selectAddress(KakaoAddress address) {
    final location = SelectedLocation(
      displayName: address.shortName,
      address: address.addressName,
      x: address.x,
      y: address.y,
    );

    Navigator.of(context).pop(location);
  }

  /// GPS로 현재 위치를 받아 바로 선택한다.
  Future<void> _useCurrentLocation() async {
    if (_locating) return;

    FocusScope.of(context).unfocus();
    setState(() => _locating = true);

    try {
      final location = await _locationService.getCurrentLocation();

      if (!mounted) return;
      Navigator.of(context).pop(location);
    } on LocationException catch (e) {
      if (!mounted) return;
      await _showLocationError(e);
    } catch (e) {
      if (!mounted) return;
      // "Exception: " 같은 개발용 글자는 빼고 보여 준다.
      final message = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('현재 위치를 가져오지 못했어요.\n$message')),
      );
    } finally {
      if (mounted) {
        setState(() => _locating = false);
      }
    }
  }

  Future<void> _showLocationError(LocationException e) async {
    final needsSettings = e.reason != LocationFailure.denied;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: Text(e.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('닫기'),
          ),
          if (needsSettings)
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _locationService.openSettingsFor(e.reason);
              },
              child: const Text('설정 열기'),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasPlaceResults = _placeResults.isNotEmpty;
    final hasAddressResults = _addressResults.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('만날 장소 선택'),
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 20,
        ),
        child: Column(
          children: [
            const SizedBox(height: 8),

            TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: '주소나 장소를 검색해주세요',
                prefixIcon: const Icon(
                  Icons.search,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(
                    Icons.arrow_forward,
                  ),
                  onPressed: _search,
                ),
              ),
            ),

            const SizedBox(height: 10),

            // 현재 위치로 설정
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: _locating ? null : _useCurrentLocation,
                icon: _locating
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location, size: 18),
                label: Text(_locating ? '현재 위치 확인 중...' : '현재 위치로 설정'),
              ),
            ),

            const SizedBox(height: 20),

            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 30),
                child: CircularProgressIndicator(),
              )
            else if (!hasPlaceResults &&
                !hasAddressResults)
              const Padding(
                padding: EdgeInsets.only(top: 40),
                child: Text(
                  '주소나 장소를 검색해보세요.',
                  style: AppText.label,
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  itemCount: hasPlaceResults
                      ? _placeResults.length
                      : _addressResults.length,
                  separatorBuilder: (_, __) =>
                  const Divider(height: 1),
                  itemBuilder: (context, index) {
                    // 장소 검색 결과
                    if (hasPlaceResults) {
                      final item =
                      _placeResults[index];

                      final address =
                      item.roadAddressName.isNotEmpty
                          ? item.roadAddressName
                          : item.addressName;

                      return ListTile(
                        contentPadding:
                        const EdgeInsets.symmetric(
                          vertical: 8,
                        ),
                        leading: const Icon(
                          Icons.location_on_outlined,
                          color: AppColors.primary,
                        ),
                        title: Text(
                          item.name,
                          style: AppText.bodyStrong,
                        ),
                        subtitle: Padding(
                          padding:
                          const EdgeInsets.only(
                            top: 5,
                          ),
                          child: Text(
                            address,
                            style: AppText.caption,
                          ),
                        ),
                        onTap: () =>
                            _selectPlace(item),
                      );
                    }

                    // 주소 검색 결과
                    final item =
                    _addressResults[index];

                    return ListTile(
                      contentPadding:
                      const EdgeInsets.symmetric(
                        vertical: 8,
                      ),
                      leading: const Icon(
                        Icons.location_on_outlined,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        item.shortName,
                        style: AppText.bodyStrong,
                      ),
                      subtitle: Padding(
                        padding:
                        const EdgeInsets.only(
                          top: 5,
                        ),
                        child: Text(
                          item.addressName,
                          style: AppText.caption,
                        ),
                      ),
                      onTap: () =>
                          _selectAddress(item),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}