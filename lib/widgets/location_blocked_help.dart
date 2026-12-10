import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_colors.dart';
import '../services/location_help.dart';
import '../web/web_bridge.dart' as web;

/// 웹에서 위치가 막혔을 때: 열린 곳(사파리·크롬·카카오톡·네이버 앱 등)에 맞춰 푸는 방법을 보여 주는 창 (2026-12-10).
/// 카카오톡·안드로이드 앱 안이면 다른 브라우저로 여는 버튼, 아이폰 앱 안이면 주소 복사 버튼을 둔다.
Future<void> showLocationBlockedHelp(BuildContext context, {String? userAgent}) {
  final help = LocationHelp.forUserAgent(userAgent ?? web.browserUserAgent);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(help.title, style: AppText.title3),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(help.lead, style: AppText.body),
            for (final (i, step) in help.steps.indexed) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    margin: const EdgeInsets.only(top: 2, right: 8),
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
                    child: Text('${i + 1}', style: AppText.small.copyWith(color: AppColors.primaryText, fontWeight: FontWeight.w700)),
                  ),
                  Expanded(child: Text(step, style: AppText.label.copyWith(color: AppColors.textPrimary))),
                ],
              ),
            ],
            const SizedBox(height: 14),
            const Text('위치 없이도 동네를 직접 고르면 그대로 쓸 수 있어요.', style: AppText.caption),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('닫기'),
        ),
        if (help.actionLabel != null)
          TextButton(
            onPressed: () async {
              final messenger = ScaffoldMessenger.maybeOf(context);
              Navigator.of(dialogContext).pop();
              switch (help.action) {
                case LocationHelpAction.openOutsideKakaoTalk:
                  web.openOutsideKakaoTalk();
                case LocationHelpAction.openInChrome:
                  web.openInChrome();
                case LocationHelpAction.copyAddress:
                  await Clipboard.setData(ClipboardData(text: web.browserHref));
                  messenger?.showSnackBar(
                    const SnackBar(content: Text('주소를 복사했어요. 사파리 주소창에 붙여 넣어 열어 주세요')),
                  );
                case LocationHelpAction.none:
                  break;
              }
            },
            child: Text(help.actionLabel!),
          ),
      ],
    ),
  );
}
