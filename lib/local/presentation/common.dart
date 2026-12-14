import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';
import '../../core/navigation/app_page_route.dart';
import '../../core/theme/app_theme.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'layout.dart';
export 'layout.dart';

class TabSaveGuard {
  Future<void> Function()? save;
}

class TabSaveScope extends InheritedWidget {
  const TabSaveScope({required this.guard, required super.child, super.key});
  final TabSaveGuard guard;
  static TabSaveGuard? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TabSaveScope>()?.guard;
  @override
  bool updateShouldNotify(TabSaveScope oldWidget) => guard != oldWidget.guard;
}

Future<T?> openPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(appPageRoute<T>(builder: (context) => page));

void scrollToSection(GlobalKey key) {
  FocusManager.instance.primaryFocus?.unfocus();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final context = key.currentContext;
    if (context == null || !context.mounted) return;
    Scrollable.ensureVisible(
      context,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : TdsMotion.quick.duration,
      curve: TdsMotion.quick,
    );
  });
}

class PageFrame extends StatelessWidget {
  const PageFrame({
    required this.title,
    required this.children,
    this.subtitle,
    this.trailing,
    this.bottom,
    this.body,
    this.header,
    this.navigationLeading,
    this.navigationSubtitle,
    this.reserveNavigationSubtitle = false,
    this.showHeaderDivider = true,
    this.compactHeader = false,
    this.reverse = false,
    this.scrollController,
    this.back = true,
    this.scrollKey,
    super.key,
  });
  final String title;
  final String? subtitle;
  final String? navigationSubtitle;
  final bool reserveNavigationSubtitle;
  final bool showHeaderDivider;
  final bool compactHeader;
  final List<Widget> children;
  final Widget? trailing, bottom, header;
  final Widget? body;
  final Widget? navigationLeading;
  final bool back, reverse;
  final ScrollController? scrollController;
  final String? scrollKey;
  @override
  Widget build(BuildContext context) => TdsToastProvider(
    child: TdsDialogProvider(
      child: ColoredBox(
        color: TdsTheme.of(context).color('background'),
        child: Column(
          children: [
            TdsAssetFrame(
              key: const ValueKey('page-header'),
              shape: const TdsAssetFrameShape(
                width: double.infinity,
                transparent: true,
              ),
              content: SafeArea(
                bottom: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        back ? 12 : 20,
                        12,
                        16,
                        compactHeader ? 4 : 12,
                      ),
                      child: Row(
                        children: [
                          if (back) ...[
                            const TdsTopNavigationBackButton(),
                            const SizedBox(width: 8),
                          ],
                          if (navigationLeading != null) ...[
                            navigationLeading!,
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: TdsFontScaleLimit(
                              limit: 135,
                              child: Builder(
                                builder: (context) => Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Semantics(
                                      key: const ValueKey('page-title'),
                                      header: true,
                                      child: TdsText(
                                        title,
                                        typography: TdsTypography.t4,
                                        fontWeight: TdsFontWeight.bold,
                                        ellipsisAfterLines: 1,
                                      ),
                                    ),
                                    if (navigationSubtitle != null ||
                                        reserveNavigationSubtitle) ...[
                                      const TdsSpacing(2),
                                      Visibility(
                                        visible: navigationSubtitle != null,
                                        maintainState: true,
                                        maintainAnimation: true,
                                        maintainSize: true,
                                        child: TdsText(
                                          navigationSubtitle ?? ' ',
                                          typography: TdsTypography.t7,
                                          color: TdsTheme.of(
                                            context,
                                          ).color('grey600'),
                                          ellipsisAfterLines: 1,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (trailing != null) ...[
                            const SizedBox(width: 12),
                            trailing!,
                          ],
                        ],
                      ),
                    ),
                    if (showHeaderDivider) const TdsBorder(),
                  ],
                ),
              ),
            ),
            ?header,
            Expanded(
              child: body != null
                  ? SafeArea(top: false, child: body!)
                  : SingleChildScrollView(
                      key: PageStorageKey(scrollKey ?? title),
                      reverse: reverse,
                      controller: scrollController,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: SafeArea(
                        top: false,
                        bottom: bottom == null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!compactHeader) const TdsSpacing(8),
                            if (subtitle != null) PageHeading(subtitle!),
                            ...children,
                            const TdsSpacing(24),
                          ],
                        ),
                      ),
                    ),
            ),
            if (bottom != null) SafeArea(top: false, child: bottom!),
          ],
        ),
      ),
    ),
  );
}

class Section extends StatelessWidget {
  const Section(
    this.title, {
    this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 8),
    this.typography = TdsTypography.t5,
    this.fontWeight = TdsFontWeight.semibold,
    this.count,
    this.countTypography,
    super.key,
  });
  final String title;
  final String? count;
  final TdsTypography? countTypography;
  final EdgeInsetsGeometry padding;
  final TdsTypography typography;
  final TdsFontWeight fontWeight;
  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: count == null
        ? TdsText(title, typography: typography, fontWeight: fontWeight)
        : Row(
            children: [
              Expanded(
                child: TdsText(
                  title,
                  typography: typography,
                  fontWeight: fontWeight,
                ),
              ),
              const TdsSpacing(8, direction: Axis.horizontal),
              TdsText(
                count!,
                typography: countTypography ?? typography,
                fontWeight: fontWeight,
                textAlign: TextAlign.right,
              ),
            ],
          ),
  );
}

class Inset extends StatelessWidget {
  const Inset({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
    super.key,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Padding(padding: padding, child: child);
}

/// TDS 기본 형태와 여백에 앱 공통 색상·글꼴을 적용한다.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    required this.placeholder,
    required this.onChanged,
    this.value,
    super.key,
  });
  final String placeholder;
  final ValueChanged<String> onChanged;
  final String? value;

  @override
  Widget build(BuildContext context) => ProfileInputTheme(
    child: TdsSearchField(
      placeholder: placeholder,
      value: value,
      onChanged: onChanged,
      onSubmitted: (_) => FocusScope.of(context).unfocus(),
    ),
  );
}

class Info extends StatelessWidget {
  const Info(this.text, {this.error = false, super.key});
  final String text;
  final bool error;
  @override
  Widget build(BuildContext context) => Inset(
    child: Semantics(
      liveRegion: error,
      child: TdsText(
        text,
        typography: TdsTypography.t6,
        color: error
            ? TdsPalette.red600
            : TdsTheme.of(context).color('grey600'),
      ),
    ),
  );
}

class Item extends StatelessWidget {
  const Item(
    this.title, {
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.verticalPadding = TdsListRowVerticalPadding.medium,
    super.key,
  });
  final String title;
  final String? subtitle;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final TdsListRowVerticalPadding verticalPadding;
  @override
  Widget build(BuildContext context) => TdsListRow(
    verticalPadding: verticalPadding,
    left: leading,
    contents: TdsListRowTexts(
      type: subtitle == null
          ? TdsListRowTextType.row1TypeA
          : TdsListRowTextType.row2TypeA,
      top: Text(title),
      bottom: subtitle == null ? null : Text(subtitle!),
      topProps: const TdsListRowTextStyle(
        typography: TdsTypography.t6,
        fontWeight: TdsFontWeight.semibold,
      ),
      bottomProps: const TdsListRowTextStyle(typography: TdsTypography.t7),
    ),
    right: trailing,
    onPressed: onTap,
    withArrow: onTap != null && trailing == null,
  );
}

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label, {this.attention = false, super.key});
  final String label;
  final bool attention;
  @override
  Widget build(BuildContext context) => TdsBadge(
    size: TdsBadgeSize.xsmall,
    color: attention ? TdsBadgeColor.red : TdsBadgeColor.blue,
    variant: TdsBadgeVariant.weak,
    child: Text(label),
  );
}

class ActionButton extends StatefulWidget {
  const ActionButton(
    this.label, {
    required this.onPressed,
    this.weak = false,
    this.danger = false,
    this.enabled = true,
    this.onError,
    this.bottom = false,
    this.hasPaddingBottom = true,
    this.compact = false,
    this.icon,
    super.key,
  });
  final String label;
  final String? icon;
  final FutureOr<void> Function() onPressed;
  final bool weak, danger, enabled, bottom, hasPaddingBottom, compact;
  final ValueChanged<Object>? onError;
  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool busy = false;
  String? error;
  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onPressed();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
      widget.onError?.call(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.danger
        ? TdsButtonColor.danger
        : TdsButtonColor.primary;
    final variant = widget.weak ? TdsButtonVariant.weak : TdsButtonVariant.fill;
    final label = widget.icon == null
        ? Text(widget.label)
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Builder(
                builder: (context) => FigmaIcon(
                  widget.icon!,
                  size: 20,
                  color: controlForeground(context),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(child: Text(widget.label)),
            ],
          );
    if (widget.bottom) {
      return TdsBottomCTA(
        background: false,
        hasSafeAreaPadding: false,
        hasPaddingBottom: widget.hasPaddingBottom,
        topAccessory: error == null ? null : Info(error!, error: true),
        color: color,
        variant: variant,
        loading: busy,
        disabled: busy || !widget.enabled,
        onPressed: submit,
        child: label,
      );
    }
    return Inset(
      padding: widget.compact
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) Info(error!, error: true),
          TdsButton(
            display: TdsButtonDisplay.block,
            size: widget.compact ? TdsButtonSize.medium : TdsButtonSize.xlarge,
            variant: variant,
            color: color,
            loading: busy,
            disabled: busy || !widget.enabled,
            onPressed: submit,
            child: label,
          ),
        ],
      ),
    );
  }
}

/// 사진 확인과 메시지 수정에서 실행과 취소를 동일한 순서로 제공한다.
class ConfirmOrCancel extends StatelessWidget {
  const ConfirmOrCancel(
    this.label, {
    required this.confirm,
    required this.cancel,
    this.enabled = true,
    super.key,
  });
  final String label;
  final FutureOr<void> Function() confirm, cancel;
  final bool enabled;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ActionButton(
        label,
        enabled: enabled,
        onPressed: confirm,
        bottom: true,
        hasPaddingBottom: false,
      ),
      SizedBox(
        height: 80,
        child: Center(
          child: TdsTextButton(
            size: TdsTextButtonSize.medium,
            disabled: !enabled,
            colorToken: 'grey600',
            onPressed: cancel,
            child: const Text('취소'),
          ),
        ),
      ),
    ],
  );
}

/// 목록이 비었을 때 검색·필터를 유지한 채 남은 영역의 중앙에 결과를 둔다.
class ListPlaceholder extends StatelessWidget {
  const ListPlaceholder(
    this.title, {
    this.description,
    this.action,
    this.onAction,
    this.icon = 'bag',
    this.space = 249,
    super.key,
  });
  final String title, icon;
  final String? description, action;
  final VoidCallback? onAction;
  final double space;
  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final room =
        media.size.height -
        media.padding.vertical -
        media.viewInsets.bottom -
        space;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        ((room - (action == null ? 142 : 200)) * .47).clamp(12.0, 245.0),
        20,
        16,
      ),
      child: Column(
        children: [
          ExcludeSemantics(child: FigmaIcon(icon, size: 56)),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Paperlogy',
              fontSize: 16,
              fontWeight: FontWeight.w700,
              height: 1.4,
              color: Color(0xff101010),
            ),
          ),
          if (description != null) ...[
            const SizedBox(height: 4),
            Text(
              description!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'Paperlogy',
                fontSize: 14,
                height: 1.4,
                color: Color(0xff575757),
              ),
            ),
          ],
          if (action != null && onAction != null) ...[
            const SizedBox(height: 16),
            TdsButton(
              size: TdsButtonSize.small,
              onPressed: onAction,
              child: Text(action!),
            ),
          ],
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(
    this.title,
    this.description, {
    this.action,
    this.onAction,
    this.icon = 'bag',
    super.key,
  });
  const EmptyState.titleOnly(
    this.title, {
    this.action,
    this.onAction,
    this.icon = 'bag',
    super.key,
  }) : description = null;

  final String title;
  final String? description;
  final String? action;
  final String icon;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => TdsResult(
    figure: ExcludeSemantics(child: FigmaIcon(icon, size: 60)),
    title: Text(title),
    description: description == null ? null : Text(description!),
    button: action == null
        ? null
        : TdsResultButton(onPressed: onAction, child: Text(action!)),
  );
}

class Field extends StatelessWidget {
  const Field(
    this.label, {
    required this.controller,
    this.onChanged,
    this.numeric = false,
    this.multiline = false,
    this.error,
    this.focusNode,
    this.format,
    this.keyboardType,
    this.placeholder,
    this.verticalPadding = 10,
    super.key,
  });
  final String label;
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;
  final bool numeric, multiline;
  final String? error;
  final FocusNode? focusNode;
  final TdsTextFieldFormat? format;
  final TextInputType? keyboardType;
  final String? placeholder;
  final double verticalPadding;
  @override
  Widget build(BuildContext context) => TdsTextField(
    variant: TdsTextFieldVariant.box,
    paddingTop: verticalPadding,
    paddingBottom: verticalPadding,
    label: label,
    labelOption: TdsTextFieldLabelOption.sustain,
    controller: controller,
    focusNode: focusNode,
    format: format,
    placeholder: placeholder,
    onChanged: onChanged,
    keyboardType:
        keyboardType ??
        (numeric
            ? TextInputType.number
            : multiline
            ? TextInputType.multiline
            : TextInputType.text),
    multiline: multiline,
    hasError: error != null,
    help: error == null ? null : Text(error!),
    semanticLabel: label,
  );
}

class Choices extends StatelessWidget {
  const Choices({
    required this.options,
    required this.value,
    required this.onChanged,
    this.stacked = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
    super.key,
  });
  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;
  final bool stacked;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Inset(
    padding: padding,
    child: stacked || TdsTheme.of(context).platform.fontScale > 130
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final option in options)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: TdsCheckbox(
                    inputType: TdsCheckboxInputType.radio,
                    checked: option == value,
                    onChanged: (_) => onChanged(option),
                    child: Text(option),
                  ),
                ),
            ],
          )
        : TdsChip(
            wrap: true,
            margin: TdsChipMargin.none,
            children: [
              for (final option in options)
                TdsChipItem(
                  text: option,
                  selected: option == value,
                  onPressed: () => onChanged(option),
                ),
            ],
          ),
  );
}

class Toggle extends StatelessWidget {
  const Toggle(
    this.label, {
    required this.value,
    required this.onChanged,
    super.key,
  });
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Item(
    label,
    trailing: TdsSwitch(
      checked: value,
      onChanged: onChanged,
      semanticLabel: label,
    ),
  );
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String description, {
  String confirmButton = '확인',
  TextStyle? titleStyle,
  Widget? summary,
}) async {
  // Each route owns its provider; the dialog is always inside its Navigator.
  final controller = TdsDialogController();
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => TdsDialogProvider(
      controller: controller,
      child: const SizedBox.shrink(),
    ),
  );
  overlay.insert(entry);
  ModalRoute<void>? dialogRoute;
  final result = await controller.openConfirm(
    title: Builder(
      builder: (context) {
        dialogRoute = ModalRoute.of<void>(context);
        return Text(title, style: titleStyle);
      },
    ),
    confirmButton: confirmButton,
    description: summary == null
        ? Text(description)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [Text(description), const TdsSpacing(16), summary],
          ),
  );
  // 다음 화면이 닫히는 중인 확인창을 교체하지 않도록 퇴장까지 기다린다.
  await dialogRoute?.completed;
  entry.remove();
  entry.dispose();
  controller.dispose();
  return result;
}

class AttachmentPreview extends StatefulWidget {
  const AttachmentPreview(this.id, {this.compact = false, super.key});
  final String id;
  final bool compact;
  @override
  State<AttachmentPreview> createState() => _AttachmentPreviewState();
}

class _AttachmentPreviewState extends State<AttachmentPreview> {
  Future<Uint8List>? future;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    future ??= AppScope.read(context).attachments.bytes(widget.id);
  }

  @override
  void didUpdateWidget(AttachmentPreview old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      future = AppScope.read(context).attachments.bytes(widget.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = AppScope.of(
      context,
    ).workspace.snapshot.get('attachments', widget.id);
    if (meta == null) return const Info('첨부파일을 찾을 수 없어요.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Item(
          meta.s('name'),
          subtitle:
              '${(meta.n('size') / 1024).ceil()}KB${meta.s('mime') == 'application/pdf' ? ' · PDF 서류' : ''}',
        ),
        if (meta.s('mime').startsWith('image/'))
          Inset(
            child: FutureBuilder<Uint8List>(
              future: future,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TdsText('사진을 열지 못했어요: ${snapshot.error}');
                }
                if (!snapshot.hasData) return const TdsLoader();
                return TdsAssetFrame(
                  shape: TdsAssetFrameShape(
                    width: widget.compact ? 120 : 280,
                    height: widget.compact ? 100 : 200,
                  ),
                  content: Image.memory(
                    snapshot.data!,
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stack) =>
                        const Text('사진 형식을 확인해 주세요.'),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class AttachmentField extends StatelessWidget {
  const AttachmentField({
    required this.label,
    required this.ids,
    required this.onChanged,
    this.document = false,
    this.multiple = false,
    this.preview,
    this.attachLabel,
    this.error,
    super.key,
  });
  final String label;
  final List<String> ids;
  final ValueChanged<List<String>> onChanged;
  final bool document, multiple;
  final Widget? preview;
  final String? attachLabel;
  final String? error;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Section(label),
      if (document) const Info('JPG, JPEG, PNG, PDF 파일 · 최대 10MB'),
      ?preview,
      if (error != null)
        Semantics(liveRegion: true, child: Info(error!, error: true)),
      for (final id in ids) ...[
        if (preview == null) AttachmentPreview(id, compact: true),
        Inset(
          child: TdsTextButton(
            size: TdsTextButtonSize.small,
            onPressed: () => onChanged(ids.where((e) => e != id).toList()),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FigmaIcon('x_circle', size: 20),
                  SizedBox(width: 8),
                  Text('첨부 삭제'),
                ],
              ),
            ),
          ),
        ),
      ],
      ActionButton(
        ids.isEmpty
            ? (attachLabel ?? '$label 첨부')
            : multiple
            ? '사진 추가'
            : '$label 교체',
        weak: true,
        icon: document ? 'upload' : 'camera',
        onPressed: () async {
          final id = await AppScope.read(
            context,
          ).attachments.pick(document: document);
          if (id != null && context.mounted) {
            onChanged(multiple ? [...ids, id] : [id]);
          }
        },
      ),
    ],
  );
}

class RequestCard extends StatelessWidget {
  const RequestCard(this.request, {required this.onTap, super.key});
  final RequestRecord request;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        peer = app.workspace.profile(
          request.s(
            app.session.current?.role == AppRole.retailer
                ? 'uncleId'
                : 'retailerId',
          ),
        );
    return FigmaSurface(
      children: [
        TdsListRow(
          left: FigmaIcon(
            isWholesalerOnlyRequest(request.data) ? 'store' : 'shirt',
          ),
          contents: TdsListRowTexts(
            type: TdsListRowTextType.row2TypeA,
            top: Text(
              isWholesalerOnlyRequest(request.data)
                  ? requestTitle(request.data)
                  : '${requestTitle(request.data)} · ${request.s('option')}',
            ),
            bottom: Text(
              isWholesalerOnlyRequest(request.data)
                  ? '${peer?.name ?? '거래처'} · 도매처 ${requestWholesalers(request.data).length}곳'
                  : '${peer?.name ?? '거래처'} · 요청 ${request.quantity}장',
            ),
          ),
          onPressed: onTap,
          withArrow: true,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusBadge(
                request.stageLabelFor(
                  app.session.current?.role ?? AppRole.retailer,
                ),
                attention: request.needsReply || request.n('openIssues') > 0,
              ),
              if (!isWholesalerOnlyRequest(request.data))
                TdsText(
                  '확보 ${request.acquired} · ${request.b('resultShared') ? '미송 ${request.backorder}' : '미확인 ${request.remaining}'} · 전달 ${request.delivered}',
                  typography: TdsTypography.t7,
                ),
            ],
          ),
        ),
        if (request.s('recheck').isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: TdsText(
              '${request.s('recheck')} 재확인',
              typography: TdsTypography.t7,
              color: TdsTheme.of(context).color('grey600'),
            ),
          ),
      ],
    );
  }
}

/// Serializes autosaves and retains failed input. Call flush before leaving.
class FormSaver extends ChangeNotifier {
  FormSaver(this.save);
  final Future<void> Function(Data) save;
  Data? pending;
  String? error;
  bool saving = false;
  Future<void>? _running;
  void change(Data values) {
    pending = {...values};
    unawaited(flush().catchError((Object _) {}));
  }

  Future<void> flush() async {
    if (_running != null) {
      await _running;
      if (pending != null) return flush();
      return;
    }
    final next = pending;
    if (next == null) return;
    pending = null;
    saving = true;
    notifyListeners();
    final completer = Completer<void>();
    _running = completer.future;
    try {
      await save(next);
      // 재시도 도중에는 오류를 유지해 입력할 때마다 안내가 깜빡이지 않게 한다.
      error = null;
      completer.complete();
    } catch (e) {
      pending ??= next;
      error = e.toString();
      completer.complete();
      rethrow;
    } finally {
      _running = null;
      saving = false;
      notifyListeners();
    }
    if (pending != null) await flush();
  }
}
