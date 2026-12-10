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

  Future<bool> _confirm(BuildContext context, String title, String message, String action, {Color? color}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('취소')),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: color),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void _toast(String text) =>
      ScaffoldMessenger.of(parentContext).showSnackBar(SnackBar(content: Text(text)));

  /// 나만 나가기: 다른 사람들의 모임은 그대로 진행된다.
  /// 2026-11-25 사용 테스트 G14: 확정된 모임도 목록에 나온다.
  /// 2026-12-09: 전에는 나가면 내 일정에서 코스 장소를 볼 수 없었다(빈 '저장된 코스'). 이제 확정 코스에 읽는 사람
  /// 명단(courses.memberIds)이 있어서 나가도 내 일정의 코스는 그대로 보인다 (firestore.rules canReadCourse).
  Future<void> _leave(BuildContext context, GroupSession session) async {
    final isHost = session.isHost(GroupService().currentUserId);
    final confirmed = session.status == GroupStatus.confirmed;
    final ok = await _confirm(
      context,
      '모임에서 나갈까요?',
      confirmed
          ? '"${session.title}"에서 나만 빠져요. 확정된 코스는 내 일정에 그대로 남아요.'
          : '"${session.title}"에서 나만 빠지고, 다른 친구들의 모임은 그대로 진행돼요. 내 취향 응답도 지워져요.'
              '${isHost ? '\n방장은 가장 먼저 들어온 친구에게 넘어가요.' : ''}',
      '나가기',
    );
    if (!ok) return;
    try {
      await GroupService().leaveSession(session.id);
      _toast('모임에서 나왔어요');
    } catch (e) {
      _toast('나가지 못했어요.\n${groupErrorMessage(e)}');
    }
  }

  /// 방장: 모임 삭제 (모두에게서 사라진다)
  /// 2026-11-25 사용 테스트 G14: 확정된 모임을 지워도 확정 코스와 모두의 일정은 남는다 (모임 문서만 지운다)
  /// 2026-12-09: 서버(forgetGroupSession)가 참여 기록을 지우기 전에 코스의 읽는 사람 명단을 채워서, 정말로 남는다.
  Future<void> _delete(BuildContext context, GroupSession session) async {
    final confirmed = session.status == GroupStatus.confirmed;
    final ok = await _confirm(
      context,
      '모임을 삭제할까요?',
      confirmed
          ? '"${session.title}"이(가) 모든 참여자의 모임 목록에서 사라지고 되돌릴 수 없어요. 확정된 코스는 모두의 일정에 그대로 남아요.'
          : '"${session.title}"이(가) 모든 참여자에게서 사라지고 되돌릴 수 없어요.',
      '삭제',
      color: AppColors.danger,
    );
    if (!ok) return;
    try {
      await GroupService().deleteSession(session.id);
      _toast('모임을 삭제했어요');
    } catch (e) {
      _toast('삭제하지 못했어요.\n${groupErrorMessage(e)}');
    }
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
            // 2026-11-25 사용 테스트 G14: 확정된 모임도 약속 날짜가 지나기 전까지 '확정' 표시와 함께 보여 준다.
            // (전에는 확정되면 목록에서 빠져서, 방장이 지우거나 대기실을 다시 열 곳이 없었다)
            StreamBuilder<List<GroupSession>>(
              stream: GroupService().watchMySessions(includeConfirmed: true),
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
                      Builder(builder: (context) {
                        final isHost = session.isHost(GroupService().currentUserId);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(session.title, style: AppText.bodyStrong, overflow: TextOverflow.ellipsis),
                              ),
                              if (isHost) ...[
                                const SizedBox(width: 6),
                                const _Badge(label: '방장'),
                              ],
                              if (session.status == GroupStatus.confirmed) ...[
                                const SizedBox(width: 6),
                                const _Badge(
                                  label: '확정',
                                  color: AppColors.success,
                                  background: AppColors.successSoft,
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            formatGroupSchedule(session.date, session.startTime, session.durationHours),
                            style: AppText.caption,
                          ),
                          // 방장은 모임 삭제만, 참여자는 나가기만
                          trailing: isHost
                              ? IconButton(
                                  tooltip: '모임 삭제',
                                  icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                                  onPressed: () => _delete(context, session),
                                )
                              : IconButton(
                                  tooltip: '모임 나가기',
                                  icon: const Icon(Icons.logout, color: AppColors.textSecondary),
                                  onPressed: () => _leave(context, session),
                                ),
                          onTap: () => _open(
                            context,
                            GroupLobbyScreen(sessionId: session.id),
                          ),
                        );
                      }),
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

/// 참여 중인 모임 이름 옆 '방장'·'확정' 표시 (확정은 2026-11-25 사용 테스트 G14)
class _Badge extends StatelessWidget {
  final String label;
  final Color color;
  final Color background;

  const _Badge({
    required this.label,
    this.color = AppColors.primaryDark,
    this.background = AppColors.primarySoft,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: AppText.small.copyWith(color: color, fontWeight: FontWeight.w600),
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
