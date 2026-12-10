import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 아래 탭 화면(일정·마이페이지) 맨 위 제목 줄.
/// 상태 표시줄 뒤까지 흰 바탕을 채우고, 제목은 탐색 탭 AppBar(높이 64)와 같은 자리에 둔다.
/// 그 아래는 회색(AppColors.surface) 바탕에 흰 카드를 놓는다.
class TabHeader extends StatelessWidget {
  final String title;

  const TabHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(20, top, 20, 0),
      height: top + 64,
      alignment: Alignment.centerLeft,
      child: Text(title, style: AppText.tabTitle),
    );
  }
}
