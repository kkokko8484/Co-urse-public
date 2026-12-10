import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 누르면 그 자리에서 바로 고칠 수 있는 제목.
/// 엔터, 체크 버튼, 다른 곳을 누르면(포커스가 빠지면) 저장한다. 비우면 원래 제목으로 돌아간다.
class InlineTitle extends StatefulWidget {
  final String title;
  final TextStyle style;
  final int maxLines;

  /// 바뀐 제목을 저장한다. 실패하면 예외를 던지면 원래 제목으로 돌아간다.
  final Future<void> Function(String title) onSaved;

  const InlineTitle({
    super.key,
    required this.title,
    required this.style,
    required this.onSaved,
    this.maxLines = 2,
  });

  @override
  State<InlineTitle> createState() => _InlineTitleState();
}

class _InlineTitleState extends State<InlineTitle> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.title);
  final FocusNode _focus = FocusNode();
  bool _editing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) _commit();
    });
  }

  @override
  void didUpdateWidget(InlineTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing && oldWidget.title != widget.title) {
      _controller.text = widget.title;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _start() {
    _controller
      ..text = widget.title
      ..selection = TextSelection(baseOffset: 0, extentOffset: widget.title.length);
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  Future<void> _commit() async {
    if (_saving) return;
    final text = _controller.text.trim();
    setState(() => _editing = false);
    if (text.isEmpty || text == widget.title) return;

    _saving = true;
    try {
      await widget.onSaved(text);
    } catch (e) {
      debugPrint('제목 바꾸기 실패: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('제목을 바꾸지 못했어요. 잠시 후 다시 시도해 주세요.')),
        );
      }
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_editing) {
      return TextField(
        controller: _controller,
        focusNode: _focus,
        style: widget.style,
        maxLength: 30,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _commit(),
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          contentPadding: const EdgeInsets.symmetric(vertical: 6),
          enabledBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.primary),
          ),
          focusedBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.primary, width: 1.6),
          ),
          suffixIcon: IconButton(
            icon: const Icon(Icons.check_rounded, color: AppColors.primary),
            onPressed: _commit,
          ),
        ),
      );
    }

    return InkWell(
      onTap: _start,
      borderRadius: BorderRadius.circular(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: Text(
              widget.title,
              maxLines: widget.maxLines,
              overflow: TextOverflow.ellipsis,
              style: widget.style,
            ),
          ),
          const SizedBox(width: 6),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Icon(Icons.edit_outlined, size: 16, color: AppColors.textTertiary),
          ),
        ],
      ),
    );
  }
}
