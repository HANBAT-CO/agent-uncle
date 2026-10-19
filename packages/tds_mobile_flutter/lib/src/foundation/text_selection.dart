import 'package:flutter/cupertino.dart'
    show DefaultCupertinoLocalizations, cupertinoTextSelectionHandleControls;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show TapDragUpDetails;
import 'package:flutter/material.dart'
    show
        AdaptiveTextSelectionToolbar,
        DefaultMaterialLocalizations,
        materialTextSelectionHandleControls;
import 'package:flutter/widgets.dart';

// 기존 입력면은 유지하고 Flutter의 플랫폼별 선택 제스처와 편집 메뉴만 연결한다.
mixin TdsEditableSelection<T extends StatefulWidget> on State<T>
    implements TextSelectionGestureDetectorBuilderDelegate {
  @override
  final editableTextKey = GlobalKey<EditableTextState>();

  @override
  bool get forcePressEnabled => defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get selectionEnabled => true;

  void onSelectionTap() {}

  late final _selectionGestures = _SelectionGestures(this, onSelectionTap);

  Widget selectionGestures(Widget child) =>
      _selectionGestures.buildGestureDetector(
        behavior: HitTestBehavior.translucent,
        child: child,
      );

  TextSelectionControls get platformSelectionControls =>
      switch (defaultTargetPlatform) {
        TargetPlatform.iOS ||
        TargetPlatform.macOS => cupertinoTextSelectionHandleControls,
        _ => materialTextSelectionHandleControls,
      };

  Widget selectionMenu(BuildContext context, EditableTextState state) {
    if (SystemContextMenu.isSupportedByField(state)) {
      return SystemContextMenu.editableText(editableTextState: state);
    }
    // WidgetsApp에서도 플랫폼 메뉴가 동작하도록 메뉴에만 기본 지역화를 제공한다.
    // 버튼의 실제 허용 여부와 동작은 EditableText가 결정한다(비밀번호/읽기 전용 포함).
    final korean = Localizations.localeOf(context).languageCode == 'ko';
    final items = state.contextMenuButtonItems.map((item) {
      if (!korean) return item;
      final label = switch (item.type) {
        ContextMenuButtonType.cut => '잘라내기',
        ContextMenuButtonType.copy => '복사',
        ContextMenuButtonType.paste => '붙여넣기',
        ContextMenuButtonType.selectAll => '전체 선택',
        ContextMenuButtonType.lookUp => '찾아보기',
        ContextMenuButtonType.searchWeb => '웹 검색',
        ContextMenuButtonType.share => '공유',
        _ => item.label,
      };
      return ContextMenuButtonItem(
        type: item.type,
        label: label,
        onPressed: item.onPressed,
      );
    }).toList();
    return Localizations.override(
      context: context,
      locale: const Locale('en'),
      delegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultCupertinoLocalizations.delegate,
      ],
      child: AdaptiveTextSelectionToolbar.buttonItems(
        anchors: state.contextMenuAnchors,
        buttonItems: items,
      ),
    );
  }
}

class _SelectionGestures extends TextSelectionGestureDetectorBuilder {
  _SelectionGestures(
    TextSelectionGestureDetectorBuilderDelegate delegate,
    this.onTap,
  ) : super(delegate: delegate);
  final VoidCallback onTap;

  @override
  void onSingleTapUp(TapDragUpDetails details) {
    super.onSingleTapUp(details);
    onTap();
  }
}
