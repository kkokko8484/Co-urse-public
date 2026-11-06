import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/models.dart';
import '../services/group_service.dart';
import 'date_time_screen.dart';
import 'group_join_screen.dart';
import 'group_lobby_screen.dart';
import 'login_required.dart';

/// 홈 '친구들과 함께 코스 만들기'를 눌렀을 때: 모임 만들기 / 코드로 참여 / 참여 중인 모임.
/// (하단 '모임' 탭은 5단계에서 추가 예정. 그 전까지 진행 중인 모임은 여기서 다시 연다.)
Future<void> showGroupEntrySheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => _GroupEntrySheet(parentContext: context),
  );
}

class _GroupEntrySheet extends StatelessWidget {
  /// 시트를 닫은 뒤 화면을 띄울 때 쓰는 홈 화면의 context
  final BuildContext parentContext;

  const _GroupEntrySheet({required this.parentContext});

  void _open(BuildContext context, Widget screen) {
    Navigator.of(context).pop();
    Navigator.of(parentContext).push(MaterialPageRoute(builder: (_) => screen));
  }

  /// 모임 만들기는 회원 전용. (초대 코드 참여는 가입 없이 가능)
  /// 로그인하고 돌아오면 바로 모임 만들기로 이어간다.
  Future<void> _createGroup(BuildContext context) async {
    Navigator.of(context).pop();

    final loggedIn = await ensureMemberLogin(
      parentContext,
      feature: '모임 만들기는',
    );
    if (!loggedIn || !parentContext.mounted) return;

    Navigator.of(parentContext).push(
      MaterialPageRoute(
        builder: (_) => DateTimeScreen(
          data: CourseFlowData(mode: FlowMode.friends),
          // 날짜·시간 → 장소 → 모임 설정
          stepTotal: 3,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('친구들과 함께 코스 만들기', style: AppText.title3),
            const SizedBox(height: 14),
            _EntryTile(
              icon: Icons.group_add_outlined,
              title: '모임 만들기',
              subtitle: '날짜·장소를 정하고 친구들을 초대해요',
              onTap: () => _createGroup(context),
            ),
            _EntryTile(
              icon: Icons.vpn_key_outlined,
              title: '초대 코드로 참여',
              subtitle: '친구에게 받은 6자리 코드를 입력해요',
              onTap: () => _open(context, const GroupJoinScreen()),
            ),
            StreamBuilder<List<GroupSession>>(
              stream: GroupService().watchMySessions(),
              builder: (context, snapshot) {
                final sessions = snapshot.data ?? const <GroupSession>[];
                if (sessions.isEmpty) return const SizedBox.shrink();

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 16),
                    const Text('참여 중인 모임', style: AppText.headline),
                    const SizedBox(height: 4),
                    for (final session in sessions.take(5))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(session.title, style: AppText.bodyStrong),
                        subtitle: Text(
                          formatGroupSchedule(session.date, session.startTime, session.durationHours),
                          style: AppText.caption,
                        ),
                        trailing: const Icon(Icons.chevron_right, color: AppColors.textTertiary),
                        onTap: () => _open(
                          context,
                          GroupLobbyScreen(sessionId: session.id),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _EntryTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: AppColors.divider),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.bodyStrong),
                    const SizedBox(height: 2),
                    Text(subtitle, style: AppText.caption),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
