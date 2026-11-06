import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/notification_service.dart';
import 'group_lobby_screen.dart';
import 'home_screen.dart';
import 'schedule_screen.dart';

/// 홈 상단 오른쪽 종 아이콘. 안 읽은 알림이 있으면 빨간 점과 개수를 보여 준다.
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context) {
    final service = NotificationService.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([service.items, service.readIds]),
      builder: (context, _) {
        final unread = service.unreadCount;
        // 흰 동그라미 안에 큰 종 (안 읽은 알림 수는 동그라미 오른쪽 위)
        return Badge(
          isLabelVisible: unread > 0,
          label: Text(unread > 9 ? '9+' : '$unread'),
          backgroundColor: AppColors.danger,
          offset: const Offset(-2, 2),
          child: Material(
            color: Colors.white,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const NotificationScreen()),
              ),
              child: Tooltip(
                message: '알림',
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Icon(
                    unread > 0 ? Icons.notifications_rounded : Icons.notifications_none_rounded,
                    size: 26,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 알림 목록. 열면 지금 보이는 알림을 모두 읽음으로 한다. (안 읽었던 알림은 이번에 열었을 때까지 표시)
class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  final NotificationService _service = NotificationService.instance;

  /// 이 화면을 열 때 안 읽었던 알림 (화면에 점으로 표시)
  late final Set<String> _unreadOnOpen = {
    for (final n in _service.items.value)
      if (!_service.readIds.value.contains(n.id)) n.id,
  };

  @override
  void initState() {
    super.initState();
    // 화면을 그리는 중에 홈의 종 아이콘을 바꾸지 않도록 한 프레임 뒤에 읽음으로 한다.
    WidgetsBinding.instance.addPostFrameCallback((_) => _service.markAllRead());
    // 화면을 보는 중에 새로 생긴 알림도 읽음으로 한다.
    _service.items.addListener(_markRead);
  }

  @override
  void dispose() {
    _service.items.removeListener(_markRead);
    super.dispose();
  }

  void _markRead() => _service.markAllRead();

  void _open(AppNotification n) {
    switch (n.kind) {
      case AppNotificationKind.group:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => GroupLobbyScreen(sessionId: n.targetId)),
        );
      case AppNotificationKind.schedule:
        // 홈의 일정 탭으로 가서 그 일정 상세를 연다.
        Navigator.of(context).popUntil((route) => route.isFirst);
        HomeScreen.tabRequest.value = HomeScreen.scheduleTab;
        ScheduleScreen.openRequest.value = n.targetId;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('알림'),
      ),
      body: ValueListenableBuilder<List<AppNotification>>(
        valueListenable: _service.items,
        builder: (context, items, _) {
          if (items.isEmpty) return _buildEmpty();
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            itemCount: items.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) => _buildItem(items[index]),
          );
        },
      ),
    );
  }

  Widget _buildItem(AppNotification n) {
    final unread = _unreadOnOpen.contains(n.id);
    final isGroup = n.kind == AppNotificationKind.group;
    return InkWell(
      onTap: () => _open(n),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: isGroup ? AppColors.primarySoft : AppColors.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                isGroup ? Icons.groups_rounded : Icons.event_rounded,
                size: 21,
                color: isGroup ? AppColors.primary : AppColors.textSecondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    style: AppText.bodyStrong,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    n.body,
                    style: AppText.caption,
                  ),
                ],
              ),
            ),
            if (unread)
              Container(
                margin: const EdgeInsets.only(left: 8, top: 6),
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: AppColors.danger,
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.notifications_none, size: 40, color: AppColors.textTertiary),
          SizedBox(height: 10),
          Text(
            '새 알림이 없어요',
            style: AppText.bodyStrong,
          ),
          SizedBox(height: 4),
          Text(
            '모임 진행 상황과 오늘·내일 일정을 알려 드려요.',
            style: AppText.caption,
          ),
        ],
      ),
    );
  }
}
