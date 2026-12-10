import 'package:flutter/material.dart';

import '../services/course_share_service.dart';
import '../services/restore_codec.dart';
import '../services/screen_restore.dart';
import 'api_course_recommend_screen.dart';
import 'course_screen.dart';
import 'group_join_screen.dart';
import 'group_lobby_screen.dart';
import 'place_detail_screen.dart';
import 'schedule_screen.dart';
import 'shared_course_screen.dart';

/// 웹에서 사파리가 페이지를 다시 열었을 때 적어 둔 화면들을 홈 위에 다시 쌓는다 (services/screen_restore.dart).
/// 홈(HomeScreen)이 이미 맨 아래에 있어야 한다. 하나를 못 되살리면 그 위 화면들은 쌓지 않는다.
class ScreenRestorer {
  ScreenRestorer._();

  static Future<void> rebuild(NavigatorState navigator, List<SavedScreen> screens) async {
    for (final screen in screens) {
      if (!navigator.mounted) return;
      bool ok;
      try {
        ok = await _restore(navigator, screen);
      } catch (e) {
        debugPrint('화면 되살리기 실패 (${screen.kind}): $e');
        ok = false;
      }
      if (!ok) return;
    }
  }

  static Future<bool> _restore(NavigatorState navigator, SavedScreen screen) async {
    final data = screen.data;
    switch (screen.kind) {
      case 'course':
        final page = ApiCourseRecommendScreen.fromRestore(data);
        if (page == null) return false;
        navigator.push(RestoredPageRoute(builder: (_) => page));
        return true;

      case 'place':
        final stop = RestoreCodec.stopFrom(data['stop']);
        if (stop == null) return false;
        final kakao = RestoreCodec.kakaoFrom(data['kakao']);
        final index = data['index'];
        navigator.push(RestoredPageRoute(
          builder: (_) => PlaceDetailScreen(
            stop: stop,
            index: index is num ? index.toInt() : null,
            reviewContext: RestoreCodec.reviewFrom(data['review']),
            kakaoPlace: kakao,
            bottomBar: data['startBar'] == true && kakao != null ? CourseScreen.placeStartBar(kakao) : null,
          ),
        ));
        return true;

      case 'group':
        final id = data['id'];
        if (id is! String || id.isEmpty) return false;
        navigator.push(RestoredPageRoute(builder: (_) => GroupLobbyScreen(sessionId: id)));
        return true;

      case 'shared':
        final course = SharedCourse.decode(data['code'] is String ? data['code'] as String : null);
        if (course == null) return false;
        navigator.push(RestoredPageRoute(builder: (_) => SharedCourseScreen(course: course)));
        return true;

      case 'join':
        // 초대 코드로 모임 참여: 로그인하러 간 사이 탭이 다시 열려도 코드가 채워진 채로 (이미 회원이면 바로 참여한다)
        final code = data['code'];
        navigator.push(RestoredPageRoute(
          builder: (_) => GroupJoinScreen(initialCode: code is String && code.isNotEmpty ? code : null),
        ));
        return true;

      case 'schedule':
        // 일정 상세는 일정 탭이 목록을 받은 뒤 연다 (ScheduleScreen.openRequest). 열릴 때까지 기다렸다가 그 위를 쌓는다.
        // (일정 탭은 홈을 만들 때 적어 둔 탭으로 이미 골라져 있다. HomeScreen.tabRequest는 홈이 아직 듣기 전이라 쓰지 않는다)
        final id = data['id'];
        if (id is! String || id.isEmpty) return false;
        ScheduleScreen.openRequest.value = id;
        final opened = await ScreenRestore.instance.waitFor(
          (s) => s.restoreKind == 'schedule' && s.restoreData()?['id'] == id,
        );
        // 못 열었으면(지워진 일정 등) 나중에 갑자기 열리지 않게 요청을 거둔다
        if (!opened && ScheduleScreen.openRequest.value == id) ScheduleScreen.openRequest.value = null;
        return opened;
    }
    return false;
  }
}

/// 되살린 화면: 바로 보이고(밀려 들어오는 움직임 없이), 닫을 때는 보통 화면처럼 밀려 나간다
class RestoredPageRoute<T> extends MaterialPageRoute<T> {
  RestoredPageRoute({required super.builder});

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);
}
