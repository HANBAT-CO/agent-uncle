import 'dart:async';
import 'dart:convert';

import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';
import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../app_services.dart';
import '../domain/billing_models.dart';
import '../domain/models.dart';
import '../domain/order_payment.dart';
import 'bank_account.dart';
import 'common.dart';
import 'order_history.dart';

enum BillingHistoryTab {
  retailerPendingTransfer,
  retailerTransferCompleted,
  unclePendingInvoice,
  uncleIssued,
  unclePaidIn,
}

const billingDraftGroupTitle = '청구 초안';
const _billingPendingRequestGroupTitle = '발행 가능한 주문';

extension BillingHistoryTabLabel on BillingHistoryTab {
  String get label => switch (this) {
    BillingHistoryTab.retailerPendingTransfer => '송금 전 청구서',
    BillingHistoryTab.retailerTransferCompleted => '송금 완료',
    BillingHistoryTab.unclePendingInvoice => '청구 전',
    BillingHistoryTab.uncleIssued => '청구 전송',
    BillingHistoryTab.unclePaidIn => '입금 완료',
  };
}

enum BillingHistoryEntryKind { invoice, request }

class BillingHistoryEntry {
  const BillingHistoryEntry.invoice(this.invoice)
    : kind = BillingHistoryEntryKind.invoice,
      request = null;

  const BillingHistoryEntry.request(this.request)
    : kind = BillingHistoryEntryKind.request,
      invoice = null;

  final BillingHistoryEntryKind kind;
  final InvoiceRecord? invoice;
  final RequestRecord? request;

  String get id => invoice?.id ?? request!.id;
}

class BillingHistoryGroup {
  const BillingHistoryGroup({this.title, required this.entries});

  final String? title;
  final List<BillingHistoryEntry> entries;
}

class BillingHistoryFilters extends StatelessWidget {
  const BillingHistoryFilters({
    required this.items,
    required this.selectedIndex,
    required this.onChanged,
    this.semanticLabel = '청구 내역 필터',
    super.key,
  });

  final List<({String label, int count})> items;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    explicitChildNodes: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: OutlinedChipTheme(
        child: TdsChip(
          shape: TdsChipShape.square,
          margin: TdsChipMargin.none,
          wrap: true,
          children: [
            for (var index = 0; index < items.length; index++)
              TdsChipItem(
                text: items[index].label,
                selected: index == selectedIndex,
                right: Padding(
                  padding: const EdgeInsets.only(left: 4, right: 12),
                  child: Builder(
                    builder: (context) => TdsText(
                      '${items[index].count}',
                      typography: TdsTypography.t7,
                      color: controlForeground(context),
                    ),
                  ),
                ),
                onPressed: () => onChanged(index),
              ),
          ],
        ),
      ),
    ),
  );
}

List<BillingHistoryTab> billingHistoryTabsForRole(AppRole role) =>
    switch (role) {
      AppRole.retailer => const [
        BillingHistoryTab.retailerPendingTransfer,
        BillingHistoryTab.retailerTransferCompleted,
      ],
      AppRole.uncle => const [
        BillingHistoryTab.unclePendingInvoice,
        BillingHistoryTab.uncleIssued,
        BillingHistoryTab.unclePaidIn,
      ],
    };

BillingHistoryTab defaultBillingHistoryTabForRole(AppRole role) =>
    billingHistoryTabsForRole(role).first;

BillingHistoryTab billingHistoryTabFromInvoiceStatus(
  AppRole role,
  String? status,
) {
  if (role == AppRole.retailer) {
    return switch (status) {
      'collected' => BillingHistoryTab.retailerTransferCompleted,
      _ => BillingHistoryTab.retailerPendingTransfer,
    };
  }
  return switch (status) {
    'draft' => BillingHistoryTab.unclePendingInvoice,
    'collected' => BillingHistoryTab.unclePaidIn,
    'sent' || 'partial' => BillingHistoryTab.uncleIssued,
    _ => BillingHistoryTab.unclePendingInvoice,
  };
}

bool billingInvoiceTransferCompleted(InvoiceRecord invoice) =>
    invoice.status != 'draft' &&
    invoice.reportedReceiptAmount >= invoice.adjustedTotalAmount;

bool billingInvoicePaymentConfirmed(InvoiceRecord invoice) =>
    invoice.status != 'draft' &&
    invoice.confirmedReceiptAmount >= invoice.adjustedTotalAmount;

bool billingInvoiceNeedsTransfer(InvoiceRecord invoice) =>
    invoice.status != 'draft' &&
    invoice.adjustedTotalAmount > invoice.reportedReceiptAmount;

List<BillingHistoryGroup> billingHistoryGroups(
  AppServices app,
  BillingHistoryTab tab,
) {
  final current = app.session.current;
  final role = current?.role;
  if (role == null || current == null) return const [];
  if (!billingHistoryTabsForRole(role).contains(tab)) return const [];

  List<InvoiceRecord> ownedInvoices() =>
      app.workspace.invoices
          .where((invoice) {
            return switch (role) {
              AppRole.retailer => invoice.retailerId == current.id,
              AppRole.uncle => stringsOf(
                invoice.data,
                'managerIds',
              ).contains(current.id),
            };
          })
          .toList(growable: false)
        ..sort(
          (left, right) => right.s('updatedAt').compareTo(left.s('updatedAt')),
        );

  final invoices = ownedInvoices();
  List<BillingHistoryEntry> invoiceEntries(Iterable<InvoiceRecord> rows) => [
    for (final invoice in rows) BillingHistoryEntry.invoice(invoice),
  ];

  switch (tab) {
    case BillingHistoryTab.retailerPendingTransfer:
      return [
        BillingHistoryGroup(
          entries: invoiceEntries(invoices.where(billingInvoiceNeedsTransfer)),
        ),
      ];
    case BillingHistoryTab.retailerTransferCompleted:
      return [
        BillingHistoryGroup(
          entries: invoiceEntries(
            invoices.where(billingInvoiceTransferCompleted),
          ),
        ),
      ];
    case BillingHistoryTab.unclePendingInvoice:
      final drafts = invoices
          .where((invoice) => invoice.status == 'draft')
          .toList(growable: false);
      final billedRequestIds = <String>{
        for (final invoice in invoices)
          ...invoiceRequestIds(app.workspace.snapshot, invoice),
      };
      final requests =
          app.workspace
              .records('requests')
              .map((record) => RequestRecord(record.id, record.data))
              .where(
                (request) =>
                    request.s('uncleId') == current.id &&
                    request.receiptComplete &&
                    !billedRequestIds.contains(request.id),
              )
              .toList(growable: false)
            ..sort(
              (left, right) =>
                  right.s('updatedAt').compareTo(left.s('updatedAt')),
            );
      return [
        if (drafts.isNotEmpty)
          BillingHistoryGroup(
            title: billingDraftGroupTitle,
            entries: invoiceEntries(drafts),
          ),
        if (requests.isNotEmpty)
          BillingHistoryGroup(
            title: _billingPendingRequestGroupTitle,
            entries: [
              for (final request in requests)
                BillingHistoryEntry.request(request),
            ],
          ),
      ];
    case BillingHistoryTab.uncleIssued:
      return [
        BillingHistoryGroup(
          entries: invoiceEntries(
            invoices.where(
              (invoice) =>
                  invoice.status != 'draft' &&
                  !billingInvoicePaymentConfirmed(invoice),
            ),
          ),
        ),
      ];
    case BillingHistoryTab.unclePaidIn:
      return [
        BillingHistoryGroup(
          entries: invoiceEntries(
            invoices.where(billingInvoicePaymentConfirmed),
          ),
        ),
      ];
  }
}

int billingHistoryCount(AppServices app, BillingHistoryTab tab) =>
    billingHistoryGroups(
      app,
      tab,
    ).fold<int>(0, (sum, group) => sum + group.entries.length);

Widget _billingInputs({required bool ignoring, required Widget child}) =>
    ExcludeFocus(
      excluding: ignoring,
      child: IgnorePointer(ignoring: ignoring, child: child),
    );

// 입력을 연 계정에 묶고, 타이핑 저장이 전송 완료 후의 삭제를 덮어쓰지 않게 한다.
mixin _BillingInputOwner<T extends StatefulWidget> on State<T> {
  AppServices? _inputApp;
  String? _inputActorId;
  Future<void> _inputWrites = Future.value();
  bool _inputSaveFailed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_inputApp == null) {
      _inputApp = AppScope.of(context);
      _inputActorId = _inputApp!.session.current?.id;
    }
  }

  bool _sameInputAccount(AppServices app) =>
      identical(_inputApp, app) &&
      _inputActorId != null &&
      _inputActorId == app.session.current?.id;

  void _requireInputAccount(AppServices app) {
    if (!_sameInputAccount(app)) {
      throw const AppFailure('계정이 변경되었어요. 현재 계정에서 화면을 다시 열어 주세요.');
    }
  }

  Future<void> _saveOwnedInput(AppServices app, String key, Data values) {
    final snapshot = Map<String, Object?>.from(
      jsonDecode(jsonEncode(values)) as Map,
    );
    final write = _inputWrites.then((_) {
      _requireInputAccount(app);
      return app.workspace.saveWorkflowInput(key, snapshot);
    });
    _inputWrites = write.catchError((Object _) {});
    return write;
  }

  void _saveInBackground(Future<void> write) {
    unawaited(
      write
          .then((_) {
            if (mounted && _inputSaveFailed) {
              setState(() => _inputSaveFailed = false);
            }
          })
          .catchError((Object _) {
            if (mounted) setState(() => _inputSaveFailed = true);
          }),
    );
  }
}

bool _hasRejectedWorkflow(WorkspaceRepository workspace, String operationId) =>
    workspace
        .records('workflowPending')
        .any(
          (row) =>
              row.s('operationId') == operationId &&
              row.s('status') == 'rejected',
        );

bool _hasLiveWorkflow(WorkspaceRepository workspace, String operationId) =>
    workspace
        .records('workflowPending')
        .any(
          (row) =>
              row.s('operationId') == operationId &&
              row.s('status') != 'rejected',
        );

Data? _restoreSubmitted(
  WorkspaceRepository workspace,
  Data saved,
  String operationId,
) {
  if (saved['submitted'] is! Map) return null;
  final submitted = mapOf(saved, 'submitted');
  if (submitted.isEmpty) return null;
  // 전송 직전이나 서버 응답 직후에도 저장한 작업번호와 내용을 그대로 재사용한다.
  if (operationId.isEmpty || _hasRejectedWorkflow(workspace, operationId)) {
    return null;
  }
  return submitted;
}

int? _parseOptionalAmount(String text, String label) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final value = int.tryParse(trimmed);
  if (value == null || value < 0) {
    throw AppFailure('$label 값을 다시 확인해 주세요.');
  }
  return value;
}

String _dueAtLabel(String value, {required bool overdue}) {
  if (value.isEmpty) return '미정';
  final parts = value.split('-');
  if (parts.length != 3) return value;
  final label =
      '${int.tryParse(parts[1]) ?? parts[1]}월 ${int.tryParse(parts[2]) ?? parts[2]}일';
  return overdue ? '$label · 기한 지남' : label;
}

String _amountTextOrMissing(int value, {required bool missing}) =>
    missing ? '미입력' : billingMoney(value);

Map<String, Object?> _entryIfPresent(String key, Object? value) =>
    value == null ? const {} : {key: value};

class InvoiceListPage extends StatefulWidget {
  const InvoiceListPage({this.initialStatus, this.initialTab, super.key});

  final String? initialStatus;
  final BillingHistoryTab? initialTab;

  @override
  State<InvoiceListPage> createState() => _InvoiceListPageState();
}

class _InvoiceListPageState extends State<InvoiceListPage>
    with _BillingInputOwner<InvoiceListPage> {
  late BillingHistoryTab tabFilter;
  final _selectedDraftIds = <String>{};
  String _sendOperationId = newId();
  Data? _sendSubmitted;
  bool _selectionRestored = false;
  bool _tabInitialized = false;

  String get _sendKey => 'billing-send-drafts';

  @override
  void initState() {
    super.initState();
    tabFilter = widget.initialTab ?? BillingHistoryTab.unclePendingInvoice;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final role = app.session.current?.role;
    if (!_tabInitialized && role != null) {
      _tabInitialized = true;
      tabFilter =
          widget.initialTab ??
          billingHistoryTabFromInvoiceStatus(role, widget.initialStatus);
    }
    if (_selectionRestored) return;
    _selectionRestored = true;
    final saved = app.workspace.workflowInput(_sendKey);
    if (_sameInputAccount(app)) {
      _selectedDraftIds.addAll(stringsOf(saved, 'invoiceIds'));
      _sendOperationId = textOf(saved, 'operationId', _sendOperationId);
      _sendSubmitted = _restoreSubmitted(
        app.workspace,
        saved,
        _sendOperationId,
      );
    }
  }

  Future<void> _saveDraftSelection(AppServices app) =>
      _saveOwnedInput(app, _sendKey, {
        'invoiceIds': _selectedDraftIds.toList()..sort(),
        'operationId': _sendOperationId,
        if (_sendSubmitted != null) 'submitted': _sendSubmitted,
      });

  Future<void> _sendSelected(AppServices app) async {
    _requireInputAccount(app);
    final drafts = app.workspace.invoices
        .where(
          (row) => _selectedDraftIds.contains(row.id) && row.status == 'draft',
        )
        .toList(growable: false);
    if (_sendSubmitted == null && drafts.isEmpty) {
      throw const AppFailure('발행할 청구 초안을 먼저 선택해 주세요.');
    }
    _sendSubmitted ??= {
      'items': [
        for (final invoice in drafts)
          {'invoiceId': invoice.id, 'version': invoice.version},
      ],
    };
    setState(() {});
    await _saveDraftSelection(app);
    _requireInputAccount(app);
    try {
      await app.workspace.sendInvoices([
        for (final item in _dataRows(_sendSubmitted!, 'items'))
          {
            'invoiceId': textOf(item, 'invoiceId'),
            'version': numberOf(item, 'version'),
          },
      ], operationId: _sendOperationId);
    } catch (_) {
      if (!_sameInputAccount(app)) rethrow;
      final rejected = _hasRejectedWorkflow(app.workspace, _sendOperationId);
      if (rejected) {
        await app.workspace.discardRejectedWorkflow(_sendOperationId);
      }
      if (rejected || !_hasLiveWorkflow(app.workspace, _sendOperationId)) {
        _sendSubmitted = null;
        _sendOperationId = newId();
        await _saveDraftSelection(app);
        if (mounted) setState(() {});
      }
      rethrow;
    }
    await _saveOwnedInput(app, _sendKey, {});
    _requireInputAccount(app);
    if (!mounted) return;
    setState(() {
      _selectedDraftIds.clear();
      _sendSubmitted = null;
      _sendOperationId = newId();
    });
  }

  @override
  void didUpdateWidget(covariant InvoiceListPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab &&
        widget.initialTab != null) {
      tabFilter = widget.initialTab!;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!_sameInputAccount(app)) {
      return const PageFrame(
        title: '청구',
        children: [EmptyState.titleOnly('현재 계정에서 화면을 다시 열어 주세요')],
      );
    }
    final current = app.session.current;
    final role = current?.role;
    if (role == null) {
      return const PageFrame(
        title: '청구',
        children: [EmptyState.titleOnly('현재 계정에서 화면을 다시 열어 주세요')],
      );
    }
    final currentId = current!.id;
    final tabs = billingHistoryTabsForRole(role);
    if (!tabs.contains(tabFilter)) {
      tabFilter = defaultBillingHistoryTabForRole(role);
    }
    final groups = billingHistoryGroups(app, tabFilter);
    final draftInvoices =
        role == AppRole.uncle &&
            tabFilter == BillingHistoryTab.unclePendingInvoice
        ? (app.workspace.invoices
              .where(
                (invoice) =>
                    invoice.status == 'draft' &&
                    stringsOf(invoice.data, 'managerIds').contains(currentId),
              )
              .toList(growable: false)
            ..sort(
              (left, right) =>
                  right.s('updatedAt').compareTo(left.s('updatedAt')),
            ))
        : const <InvoiceRecord>[];
    final visibleGroups =
        role == AppRole.uncle &&
            tabFilter == BillingHistoryTab.unclePendingInvoice &&
            draftInvoices.isNotEmpty
        ? groups
              .where((group) => group.title != billingDraftGroupTitle)
              .toList(growable: false)
        : groups;
    final entryCount = groups.fold<int>(
      0,
      (sum, group) => sum + group.entries.length,
    );

    return PageFrame(
      title: '청구 내역',
      header: BillingHistoryFilters(
        items: [
          for (final tab in tabs)
            (label: tab.label, count: billingHistoryCount(app, tab)),
        ],
        selectedIndex: tabs.indexOf(tabFilter),
        onChanged: (index) => setState(() => tabFilter = tabs[index]),
      ),
      children: [
        if (_inputSaveFailed)
          const Inset(child: Info('입력을 저장하지 못했어요. 다시 시도해 주세요.')),
        if ((draftInvoices.isNotEmpty || _sendSubmitted != null) &&
            role == AppRole.uncle) ...[
          const Section('청구 초안'),
          Inset(
            child: Info(
              _selectedDraftIds.isEmpty
                  ? '청구서를 눌러 검토하거나, 선택해 함께 발행할 수 있어요.'
                  : '${_selectedDraftIds.length}개 선택',
            ),
          ),
          for (final invoice in draftInvoices)
            BillingInvoiceCard(
              invoice: invoice,
              compact: true,
              selectionControl: TdsCheckbox(
                checked: _selectedDraftIds.contains(invoice.id),
                disabled: _sendSubmitted != null,
                semanticLabel:
                    '${_invoiceRetailerName(app, invoice.retailerId)} 청구 초안 선택',
                onChanged: (selected) {
                  setState(() {
                    if (selected) {
                      _selectedDraftIds.add(invoice.id);
                    } else {
                      _selectedDraftIds.remove(invoice.id);
                    }
                  });
                  _saveInBackground(_saveDraftSelection(app));
                },
              ),
              onTap: () => openPage<void>(
                context,
                InvoiceDetailPage(invoiceId: invoice.id),
              ),
            ),
          ActionButton(
            _sendSubmitted != null ? '청구 발행 다시 확인' : '선택한 초안 최종 발행',
            icon: 'send',
            enabled: _selectedDraftIds.isNotEmpty,
            onPressed: () async {
              await _saveDraftSelection(app);
              await _sendSelected(app);
            },
          ),
        ],
        if (entryCount == 0)
          ListPlaceholder(
            switch (tabFilter) {
              BillingHistoryTab.retailerPendingTransfer => '송금 전 청구서가 없어요',
              BillingHistoryTab.retailerTransferCompleted => '송금 완료한 청구서가 없어요',
              BillingHistoryTab.unclePendingInvoice => '청구 전 내역이 없어요',
              BillingHistoryTab.uncleIssued => '청구 전송 내역이 없어요',
              BillingHistoryTab.unclePaidIn => '입금 완료 내역이 없어요',
            },
            description: role == AppRole.retailer
                ? '삼촌이 청구서를 보내면 여기에서 회수·환급 상태를 확인할 수 있어요.'
                : '현장 지급과 배분을 마치면 여기에서 청구 상태를 추적할 수 있어요.',
            icon: 'document',
          )
        else
          for (final group in visibleGroups) ...[
            if (group.title case final title?)
              Section(
                title,
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
                typography: TdsTypography.t6,
              ),
            for (final entry in group.entries)
              switch (entry.kind) {
                BillingHistoryEntryKind.invoice => BillingInvoiceCard(
                  invoice: entry.invoice!,
                  compact: true,
                  onTap: () => openPage<void>(
                    context,
                    InvoiceDetailPage(invoiceId: entry.invoice!.id),
                  ),
                ),
                BillingHistoryEntryKind.request => BillingInvoiceRequestCard(
                  request: entry.request!,
                  compact: true,
                  onTap: () => openPage<void>(
                    context,
                    OrderInvoicePage(requestId: entry.request!.id),
                  ),
                ),
              },
          ],
      ],
    );
  }
}

class BillingInvoiceCard extends StatelessWidget {
  const BillingInvoiceCard({
    required this.invoice,
    required this.onTap,
    this.compact = false,
    this.selectionControl,
    super.key,
  });

  final InvoiceRecord invoice;
  final VoidCallback onTap;
  final bool compact;
  final Widget? selectionControl;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (compact) {
      final parties = _invoiceHistoryParties(app, invoice);
      return _compactBillingRow(
        wholesalers: parties.wholesalers,
        uncle: parties.uncle,
        retailer: app.session.current?.role == AppRole.uncle
            ? _invoiceRetailerName(app, invoice.retailerId)
            : null,
        amount: billingMoney(invoice.adjustedTotalAmount),
        date: _billingHistoryDate(
          invoice.s('sentAt').isNotEmpty
              ? invoice.s('sentAt')
              : invoice.s('createdAt'),
          invoice.status == 'draft' ? '작성' : '발행',
        ),
        selectionControl: selectionControl,
        onTap: onTap,
      );
    }
    return FigmaSurface(
      children: [
        Item(
          '총 청구 ${billingMoney(invoice.adjustedTotalAmount)}',
          subtitle: _invoiceSubtitle(app, invoice),
          leading: const FigmaIcon('document'),
          trailing: StatusBadge(
            invoice.inquiryOpenCount > 0
                ? '문의 ${invoice.inquiryOpenCount}건'
                : invoice.isOverdue
                ? '기한 지남'
                : invoice.refundRequiredAmount > 0
                ? '환급 ${billingMoney(invoice.refundRequiredAmount)}'
                : invoice.statusLabel,
            attention:
                invoice.inquiryOpenCount > 0 ||
                invoice.refundRequiredAmount > 0 ||
                invoice.isOverdue,
          ),
          onTap: onTap,
        ),
        Inset(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (invoice.status == 'draft') ...[
                QuantityRow('청구 예정', billingMoney(invoice.adjustedTotalAmount)),
                QuantityRow('남은 확인', billingMoney(invoice.remainingDueAmount)),
              ] else ...[
                QuantityRow(
                  '회수 확인',
                  billingMoney(invoice.confirmedReceiptAmount),
                ),
                QuantityRow('남은 금액', billingMoney(invoice.remainingDueAmount)),
                if (invoice.pendingReceiptCount > 0)
                  QuantityRow(
                    '확인 대기',
                    '${invoice.pendingReceiptCount}건 · ${billingMoney(invoice.pendingReceiptAmount)}',
                  ),
                if (invoice.dueAt.isNotEmpty)
                  QuantityRow(
                    '입금 기한',
                    _dueAtLabel(invoice.dueAt, overdue: invoice.isOverdue),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class BillingInvoiceRequestCard extends StatelessWidget {
  const BillingInvoiceRequestCard({
    required this.request,
    required this.onTap,
    this.compact = false,
    super.key,
  });

  final RequestRecord request;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final retailer = app.workspace.profile(request.s('retailerId'));
    final payments = app.workspace.fieldPayments
        .where((row) => row.requestId == request.id)
        .toList(growable: false);
    final principal = payments.fold<int>(
      0,
      (sum, row) => sum + row.billableAmount,
    );
    final confirmedAt = request.s('receiptConfirmedAt').isNotEmpty
        ? request.s('receiptConfirmedAt')
        : request.s('receivedAt', request.s('updatedAt'));
    final badgeLabel = payments.isEmpty ? '금액 입력' : '청구서 작성';
    final wholesalers = orderHistoryWholesalers(request)
        .map(orderHistoryWholesalerLabel)
        .where((label) => label.isNotEmpty)
        .toSet();
    if (compact) {
      final receivedAt = request.s('receiptConfirmedAt').isNotEmpty
          ? request.s('receiptConfirmedAt')
          : request.s('receivedAt');
      return _compactBillingRow(
        wholesalers: orderHistoryWholesalers(request)
            .map((row) => textOf(row, 'wholesaler'))
            .where((name) => name.isNotEmpty)
            .toSet()
            .join(', '),
        uncle: app.workspace.profile(request.s('uncleId'))?.name ?? '담당 삼촌',
        retailer: _invoiceRetailerName(app, request.s('retailerId')),
        amount: principal > 0 ? billingMoney(principal) : '금액 입력 필요',
        amountCaption: principal > 0 ? '기록 금액' : null,
        date: _billingHistoryDate(
          receivedAt.isNotEmpty ? receivedAt : request.s('createdAt'),
          receivedAt.isNotEmpty ? '수령' : '요청',
        ),
        onTap: onTap,
      );
    }
    return FigmaSurface(
      children: [
        Item(
          wholesalers.isEmpty ? '도매처 미지정' : wholesalers.join('\n'),
          subtitle: [
            retailer?.displayName ?? '소매업자',
            if (confirmedAt.isNotEmpty) '수령 확인 ${displayTime(confirmedAt)}',
          ].join(' · '),
          leading: const FigmaIcon('document'),
          trailing: StatusBadge(badgeLabel, attention: payments.isEmpty),
          onTap: onTap,
        ),
        Inset(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              QuantityRow(
                '기록한 도매처 금액',
                principal > 0 ? billingMoney(principal) : '금액 입력 필요',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Widget _compactBillingRow({
  required String wholesalers,
  required String uncle,
  required String amount,
  required String date,
  required VoidCallback onTap,
  String? retailer,
  String? amountCaption,
  Widget? selectionControl,
}) {
  final title = retailer?.trim().isNotEmpty == true
      ? retailer!
      : (wholesalers.isEmpty ? '도매처 정보 없음' : wholesalers);
  final subtitleLines = [
    if (retailer?.trim().isNotEmpty == true && wholesalers.isNotEmpty)
      wholesalers,
    uncle,
    date,
  ].where((value) => value.trim().isNotEmpty).join('\n');
  return FigmaSurface(
    children: [
      Item(
        title,
        subtitle: subtitleLines.isEmpty ? null : subtitleLines,
        leading: selectionControl ?? const FigmaIcon('document'),
        trailing: TdsListRowTexts(
          type: amountCaption == null
              ? TdsListRowTextType.row1TypeA
              : TdsListRowTextType.row2TypeA,
          top: Text(amount),
          bottom: amountCaption == null ? null : Text(amountCaption),
          topProps: const TdsListRowTextStyle(
            typography: TdsTypography.t6,
            fontWeight: TdsFontWeight.semibold,
          ),
          bottomProps: const TdsListRowTextStyle(typography: TdsTypography.t7),
        ),
        verticalPadding: TdsListRowVerticalPadding.small,
        onTap: onTap,
      ),
    ],
  );
}

String _billingHistoryDate(String value, String label) {
  final date = DateTime.tryParse(value)?.toLocal();
  if (date == null) return '$label 일시 정보 없음';
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '$label ${dateOnly(date)} $hour:$minute';
}

({String wholesalers, String uncle}) _invoiceHistoryParties(
  AppServices app,
  InvoiceRecord invoice,
) {
  final allocations = app.workspace.records('supplierPaymentAllocations');
  final payments = {for (final row in app.workspace.fieldPayments) row.id: row};
  final sources = <({String requestId, String uncleId, String wholesaler})>[
    for (final row in allocations)
      if (row.s('invoiceId') == invoice.id &&
          row.s('retailerId') == invoice.retailerId)
        (
          requestId: row.s('requestId'),
          uncleId: row.s('uncleId'),
          wholesaler: payments[row.s('paymentId')]?.wholesaler ?? '',
        ),
    // 배분 없는 기존 청구서만 원 지급 기록에서 거래처를 찾는다.
    for (final id in invoice.fieldPaymentIds)
      if (payments[id] case final payment?)
        if (payment.retailerId == invoice.retailerId &&
            !allocations.any(
              (row) =>
                  row.s('invoiceId') == invoice.id && row.s('paymentId') == id,
            ))
          (
            requestId: payment.requestId,
            uncleId: payment.uncleId,
            wholesaler: payment.wholesaler,
          ),
  ];
  // 소매업자에게 비공개인 지급·배분 기록 대신 서버가 연결한 주문을 사용한다.
  final sourcedRequestIds = sources.map((source) => source.requestId).toSet();
  for (final id in invoice.list('requestIds')) {
    if (sourcedRequestIds.contains(id)) continue;
    final request = app.workspace.request(id);
    if (request == null || request.s('retailerId') != invoice.retailerId) {
      continue;
    }
    sources.add((requestId: id, uncleId: request.s('uncleId'), wholesaler: ''));
  }
  final wholesalers = <String>{};
  final uncleIds = <String>{};
  for (final source in sources) {
    final request = app.workspace.request(source.requestId);
    if (source.wholesaler.trim().isNotEmpty) {
      wholesalers.add(source.wholesaler.trim());
    } else if (request != null) {
      wholesalers.addAll(
        orderHistoryWholesalers(
          request,
        ).map((row) => textOf(row, 'wholesaler')),
      );
    }
    uncleIds.add(
      source.uncleId.isNotEmpty ? source.uncleId : request?.s('uncleId') ?? '',
    );
  }
  if (uncleIds.every((id) => id.isEmpty)) {
    uncleIds.addAll(stringsOf(invoice.data, 'managerIds'));
  }
  final names = <String>{
    for (final id in uncleIds)
      if (app.workspace.profile(id) case final profile?)
        if (profile.role == AppRole.uncle) profile.name,
  };
  return (
    wholesalers: wholesalers.where((name) => name.isNotEmpty).join(', '),
    uncle: names.isEmpty ? '담당자 정보 없음' : names.join(', '),
  );
}

Widget _orderInvoiceInformation(AppServices app, RequestRecord request) {
  final retailer = app.workspace.profile(request.s('retailerId'));
  final shopName = [
    retailer?.s('businessName') ?? '',
    request.s('receivingShop'),
    retailer?.name ?? '',
  ].map((value) => value.trim()).where((value) => value.isNotEmpty).firstOrNull;
  final contact = [
    retailer?.s('contact') ?? '',
    retailer?.s('phone') ?? '',
  ].where((value) => value.trim().isNotEmpty).join(' · ');
  final address = [
    request.s('address'),
    request.s('addressDetail'),
  ].map((value) => value.trim()).where((value) => value.isNotEmpty).join(' ');
  final wholesalers = requestWholesalers(request.data);
  // 수령 확인 시각을 우선한다. 양측 완료 시각이나 청구 후 수정 시각과 다르다.
  var receivedAt =
      DateTime.tryParse(request.s('receiptConfirmedAt')) ??
      DateTime.tryParse(request.s('receivedAt'));
  if (receivedAt == null && request.retailerReceiptConfirmed) {
    final receipts =
        app.workspace
            .records('receipts')
            .where((row) => row.s('requestId') == request.id)
            .map((row) => DateTime.tryParse(row.s('createdAt')))
            .whereType<DateTime>()
            .toList()
          ..sort();
    receivedAt = receipts.lastOrNull;
  }
  final localReceivedAt = receivedAt?.toLocal();
  final wholesalerRows = [
    for (final row in wholesalers)
      [
        textOf(row, 'wholesaler').trim(),
        textOf(row, 'location').trim(),
      ].where((value) => value.isNotEmpty).join(' · '),
  ].where((value) => value.isNotEmpty).toList(growable: false);
  final primaryWholesaler = wholesalerRows.isEmpty
      ? '도매처 정보 없음'
      : wholesalerRows.length == 1
      ? wholesalerRows.first
      : '${wholesalerRows.first} 외 ${wholesalerRows.length - 1}곳';
  final receivedLabel = localReceivedAt != null
      ? '${localReceivedAt.year}년 ${displayTime(localReceivedAt.toIso8601String())}'
      : request.retailerReceiptConfirmed
      ? '수령 시각 정보 없음'
      : '소매업자 수령 확인 대기';
  return FigmaSurface(
    key: ValueKey('invoice-order-info:${request.id}'),
    children: [
      Item(
        shopName ?? '소매처 정보 없음',
        leading: const FigmaIcon('store'),
        subtitle: primaryWholesaler,
      ),
      if (wholesalerRows.length > 1)
        for (var index = 0; index < wholesalerRows.length; index++)
          QuantityRow('도매처 ${index + 1}', wholesalerRows[index], leftRatio: 32),
      if (contact.isNotEmpty) QuantityRow('담당자', contact, leftRatio: 32),
      if (request.s('receivingShop').isNotEmpty &&
          request.s('receivingShop') != shopName)
        QuantityRow('수령 상호', request.s('receivingShop'), leftRatio: 32),
      if (address.isNotEmpty) QuantityRow('수령지', address, leftRatio: 32),
      QuantityRow('수령 일시', receivedLabel, leftRatio: 32),
    ],
  );
}

String _invoiceRetailerName(AppServices app, String retailerId) {
  final retailer = app.workspace.profile(retailerId);
  return [retailer?.s('businessName') ?? '', retailer?.name ?? '']
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .firstOrNull ??
      '소매업자';
}

// 받는 사람은 실제 청구의 소매업자다. 도매처명과 혼동하지 않게 분리한다.
Future<bool> _confirmInvoiceSend(
  BuildContext context,
  String recipient,
  int total,
) => confirm(
  context,
  '청구서를 발송하시겠어요?',
  '발행 전 정보를 한 번 더 확인해주세요.',
  confirmButton: '발송',
  titleStyle: TdsTheme.of(
    context,
  ).textStyle(typography: TdsTypography.st6, fontWeight: TdsFontWeight.bold),
  summary: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final label in [
        '받는 사람: $recipient',
        '총 청구 금액: ${billingMoney(total)}',
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TdsText(
            label,
            typography: TdsTypography.t4,
            fontWeight: TdsFontWeight.bold,
          ),
        ),
    ],
  ),
);

class _OrderInvoicePreviewPage extends StatelessWidget {
  const _OrderInvoicePreviewPage({
    required this.request,
    required this.actorId,
    required this.principal,
    required this.deliveryFee,
    required this.onIssue,
  });

  final RequestRecord request;
  final String actorId;
  final int principal, deliveryFee;
  final Future<void> Function(BuildContext) onIssue;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.session.current?.id != actorId) {
      return const PageFrame(
        title: '청구 상세',
        children: [Info('계정이 변경되었어요. 현재 계정에서 화면을 다시 열어 주세요.')],
      );
    }
    return PageFrame(
      title: '청구 상세',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ActionButton(
            '청구서 발행',
            bottom: true,
            onPressed: () async {
              await onIssue(context);
            },
          ),
          TdsTextButton(
            size: TdsTextButtonSize.medium,
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('이전'),
          ),
          const TdsSpacing(12),
        ],
      ),
      children: [
        _orderInvoiceInformation(app, request),
        const Section('청구 요약'),
        FigmaSurface(
          children: [
            QuantityRow('상품값', billingMoney(principal)),
            QuantityRow('배송비', billingMoney(deliveryFee)),
            QuantityRow('총 청구 금액', billingMoney(principal + deliveryFee)),
          ],
        ),
      ],
    );
  }
}

/// 사입 완료 후 금액을 준비하고 양측 완료 확인 후 발행하는 경로.
class OrderInvoicePage extends StatefulWidget {
  const OrderInvoicePage({required this.requestId, super.key});

  final String requestId;

  @override
  State<OrderInvoicePage> createState() => _OrderInvoicePageState();
}

class _OrderInvoicePageState extends State<OrderInvoicePage>
    with _BillingInputOwner<OrderInvoicePage> {
  final _goods = <String, TextEditingController>{};
  final _deliveryFee = TextEditingController();
  final _errors = <String, String>{};
  bool _restored = false;
  bool _finished = false;
  String _operationId = newId();
  Data? _submitted;
  String? _invoiceId;

  String get _inputKey => 'billing-order:${widget.requestId}';

  Data _input() => {
    'goods': {for (final row in _goods.entries) row.key: row.value.text},
    'deliveryFeeAmount': _deliveryFee.text,
    'operationId': _operationId,
    if (_submitted != null) 'submitted': _submitted,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = _inputApp!;
    final request = app.workspace.request(widget.requestId);
    if (_restored || request == null || !_sameInputAccount(app)) return;
    _restored = true;
    final saved = app.workspace.workflowInput(_inputKey);
    final amounts = mapOf(saved, 'goods');
    final wholesalers = <String>{
      for (final row in requestWholesalers(request.data))
        textOf(row, 'wholesaler').trim(),
    };
    if (wholesalers.isEmpty) wholesalers.add(request.s('wholesaler').trim());
    for (final name in wholesalers) {
      _goods[name] = TextEditingController(text: textOf(amounts, name))
        ..addListener(_changed);
    }
    _deliveryFee.text = textOf(saved, 'deliveryFeeAmount', '0');
    _deliveryFee.addListener(_changed);
    _operationId = textOf(saved, 'operationId', _operationId);
    _submitted = _restoreSubmitted(app.workspace, saved, _operationId);
  }

  void _changed() {
    final app = _inputApp!;
    if (_finished || !_sameInputAccount(app)) return;
    setState(_errors.clear);
    _saveInBackground(_saveOwnedInput(app, _inputKey, _input()));
  }

  @override
  void dispose() {
    for (final controller in _goods.values) {
      controller.dispose();
    }
    _deliveryFee.dispose();
    super.dispose();
  }

  int? _amount(String value) {
    if (!RegExp(r'^\d+$').hasMatch(value.trim())) return null;
    final amount = int.tryParse(value.trim());
    return amount != null && amount <= 0x7fffffff ? amount : null;
  }

  void _addAmount(
    String field,
    TextEditingController controller,
    int increment,
  ) {
    if (_submitted != null || _finished || !_sameInputAccount(_inputApp!)) {
      return;
    }
    final current = controller.text.trim().isEmpty
        ? 0
        : _amount(controller.text);
    if (current == null || current + increment > 0x7fffffff) {
      setState(() {
        _errors[field] = current == null
            ? '금액을 0 이상의 정수로 입력해 주세요.'
            : '금액은 ${billingMoney(0x7fffffff)}까지 입력할 수 있어요.';
      });
      return;
    }
    final text = (current + increment).toString();
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Widget _amountField({
    required String field,
    required String label,
    required TextEditingController controller,
    required List<int> increments,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Field(
        label,
        controller: controller,
        numeric: true,
        error: _errors[field],
      ),
      TdsChip(
        kind: TdsChipKind.action,
        size: TdsChipSize.small,
        variant: TdsChipVariant.weak,
        margin: TdsChipMargin.none,
        wrap: true,
        children: [
          for (final increment in increments)
            Semantics(
              label: '$label ${billingMoney(increment)} 추가',
              child: TdsChipItem(
                key: ValueKey('invoice-add:$field:$increment'),
                text: '+${billingMoney(increment).replaceFirst('원', '')}',
                disabled: _submitted != null,
                onPressed: () => _addAmount(field, controller, increment),
              ),
            ),
        ],
      ),
      const TdsSpacing(12),
    ],
  );

  Future<void> _review(
    AppServices app,
    RequestRecord request,
    List<FieldPaymentRecord> payments,
  ) async {
    _requireInputAccount(app);
    if (!request.receiptComplete) {
      throw const AppFailure('양쪽의 완료 확인 후 청구서를 발행할 수 있어요.');
    }
    Data? prepared = _submitted;
    var principal = 0;
    if (prepared == null) {
      _errors.clear();
      final goods = <Data>[];
      if (payments.isEmpty) {
        for (final row in _goods.entries) {
          final amount = _amount(row.value.text);
          if (amount == null) {
            _errors[row.key] = '상품값을 0 이상의 정수로 입력해 주세요.';
          } else {
            goods.add({'wholesaler': row.key, 'amount': amount});
          }
        }
      }
      final fee = _amount(_deliveryFee.text);
      if (fee == null) _errors['deliveryFee'] = '배송비를 0 이상의 정수로 입력해 주세요.';
      if (_errors.isNotEmpty) {
        setState(() {});
        throw const AppFailure('금액 입력란을 확인해 주세요.');
      }
      principal = payments.isEmpty
          ? goods.fold<int>(0, (sum, row) => sum + numberOf(row, 'amount'))
          : payments.fold<int>(0, (sum, row) => sum + row.billableAmount);
      if (principal + fee! <= 0 || principal + fee > 0x7fffffff) {
        throw const AppFailure('총 청구 금액을 확인해 주세요.');
      }
      prepared = {
        'requestId': request.id,
        'version': request.version,
        'goods': goods,
        'deliveryFeeAmount': fee,
        'paymentIds': [for (final row in payments) row.id],
        'paymentVersions': {for (final row in payments) row.id: row.version},
      };
    } else {
      principal = _dataRows(prepared, 'goods').isNotEmpty
          ? _dataRows(
              prepared,
              'goods',
            ).fold<int>(0, (sum, row) => sum + numberOf(row, 'amount'))
          : payments.fold<int>(0, (sum, row) => sum + row.billableAmount);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final payload = prepared;
    await openPage<void>(
      context,
      _OrderInvoicePreviewPage(
        request: request,
        actorId: _inputActorId!,
        principal: principal,
        deliveryFee: numberOf(payload, 'deliveryFeeAmount'),
        onIssue: (previewContext) =>
            _issue(previewContext, app, request, payload, principal),
      ),
    );
  }

  Future<void> _issue(
    BuildContext previewContext,
    AppServices app,
    RequestRecord request,
    Data payload,
    int principal,
  ) async {
    _requireInputAccount(app);
    if (_submitted == null) {
      final approved = await _confirmInvoiceSend(
        previewContext,
        _invoiceRetailerName(app, request.s('retailerId')),
        principal + numberOf(payload, 'deliveryFeeAmount'),
      );
      if (!approved || !mounted || !previewContext.mounted) return;
      _requireInputAccount(app);
      _submitted = payload;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {});
    await _saveOwnedInput(app, _inputKey, _input());
    _requireInputAccount(app);
    String result;
    try {
      result = await app.workspace.workflow(
        'wf.billing.issueOrderInvoice',
        _submitted!,
        _operationId,
      );
    } catch (_) {
      if (!_sameInputAccount(app)) rethrow;
      final rejected = _hasRejectedWorkflow(app.workspace, _operationId);
      if (rejected) await app.workspace.discardRejectedWorkflow(_operationId);
      if (rejected || !_hasLiveWorkflow(app.workspace, _operationId)) {
        _submitted = null;
        _operationId = newId();
        await _saveOwnedInput(app, _inputKey, _input());
        if (mounted) setState(() {});
      }
      rethrow;
    }
    _finished = true;
    await _saveOwnedInput(app, _inputKey, {});
    if (mounted) setState(() => _invoiceId = result);
    if (previewContext.mounted &&
        ModalRoute.of(previewContext)?.isCurrent == true) {
      Navigator.of(previewContext).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final request = app.workspace.request(widget.requestId);
    if (request == null || !_sameInputAccount(app)) {
      return const PageFrame(
        title: '주문 청구',
        children: [EmptyState.titleOnly('요청을 찾을 수 없어요')],
      );
    }
    final invoices = app.workspace.invoices
        .where(
          (row) => invoiceRequestIds(
            app.workspace.snapshot,
            row,
          ).contains(request.id),
        )
        .toList();
    if (_invoiceId != null || invoices.length == 1) {
      return InvoiceDetailPage(invoiceId: _invoiceId ?? invoices.single.id);
    }
    if (invoices.isNotEmpty) {
      return PageFrame(
        title: '주문 청구',
        children: [
          for (final invoice in invoices)
            Item(
              billingMoney(invoice.adjustedTotalAmount),
              subtitle: invoice.statusLabel,
              onTap: () =>
                  openPage(context, InvoiceDetailPage(invoiceId: invoice.id)),
            ),
        ],
      );
    }
    if (app.session.current?.id == request.s('retailerId') &&
        request.retailerReceiptConfirmed) {
      return PageFrame(
        title: '청구서 대기',
        children: [
          _orderInvoiceInformation(app, request),
          const Info('수령 확인이 완료됐어요. 사입삼촌의 청구서를 기다려 주세요.'),
        ],
      );
    }
    if (app.session.current?.id != request.s('uncleId') ||
        !request.unclePurchaseComplete) {
      return const PageFrame(
        title: '주문 청구',
        children: [Info('사입삼촌의 사입 완료와 소매업자의 수령 완료가 모두 확인되면 청구서를 발행할 수 있어요.')],
      );
    }
    if (!isWholesalerOnlyRequest(request.data)) {
      return FieldPaymentPage(requestId: request.id);
    }
    final payments = app.workspace.fieldPayments
        .where((row) => row.requestId == request.id)
        .toList();
    final principal = payments.isEmpty
        ? _goods.values.fold<int>(
            0,
            (sum, row) => sum + (_amount(row.text) ?? 0),
          )
        : payments.fold<int>(0, (sum, row) => sum + row.billableAmount);
    final fee = _amount(_deliveryFee.text) ?? 0;
    return PageFrame(
      title: '청구서 작성',
      bottom: ActionButton(
        !request.receiptComplete
            ? '소매업자 수령 확인 대기'
            : _submitted == null
            ? '청구서 확인'
            : '청구서 발행 확인',
        bottom: true,
        enabled: request.receiptComplete,
        onPressed: () => _review(app, request, payments),
      ),
      children: [
        _orderInvoiceInformation(app, request),
        if (!request.receiptComplete)
          const Info('소매업자의 수령 완료를 기다려요. 금액을 미리 입력해 두면 수령 확인 후 발행할 수 있어요.'),
        if (_submitted != null)
          const Info('발행 결과를 확인 중이에요. 다시 누르면 같은 청구서의 발행 여부를 확인해요.'),
        if (_inputSaveFailed)
          const Info('입력을 저장하지 못했어요. 연결 상태를 확인해 주세요.', error: true),
        const Section('상품값·배송비'),
        FigmaSurface(
          children: [
            Inset(
              child: _billingInputs(
                ignoring: _submitted != null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (payments.isEmpty)
                      for (final row in _goods.entries)
                        _amountField(
                          field: row.key,
                          label: row.key.isEmpty ? '상품값' : '${row.key} 상품값',
                          controller: row.value,
                          increments: const [1000, 5000, 10000, 100000],
                        )
                    else ...[
                      const Info('이미 기록한 지급 금액을 청구서에 반영해요.'),
                      for (final payment in payments)
                        QuantityRow(
                          payment.wholesaler.isEmpty
                              ? '상품값'
                              : payment.wholesaler,
                          billingMoney(payment.billableAmount),
                        ),
                    ],
                    _amountField(
                      field: 'deliveryFee',
                      label: '배송비',
                      controller: _deliveryFee,
                      increments: const [100, 500, 1000],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (payments.isNotEmpty)
          Item(
            '기존 지급 내역 확인',
            onTap: () =>
                openPage(context, FieldPaymentPage(requestId: request.id)),
          ),
        const Section('청구 금액'),
        FigmaSurface(
          children: [
            QuantityRow('상품값', billingMoney(principal)),
            QuantityRow('배송비', billingMoney(fee)),
            QuantityRow('총 청구 금액', billingMoney(principal + fee)),
          ],
        ),
      ],
    );
  }
}

class InvoiceDetailPage extends StatefulWidget {
  const InvoiceDetailPage({required this.invoiceId, super.key});

  final String invoiceId;

  @override
  State<InvoiceDetailPage> createState() => _InvoiceDetailPageState();
}

class _InvoiceDetailPageState extends State<InvoiceDetailPage>
    with _BillingInputOwner<InvoiceDetailPage> {
  final receiptAmount = TextEditingController();
  final receiptNote = TextEditingController();
  final _draftFee = TextEditingController();
  bool _formsRestored = false;
  bool _resettingForms = false;
  bool _editingDraft = false;
  int _draftVersion = 0;
  String _receiptOperationId = newId();
  Data? _receiptSubmitted;
  String _sendOperationId = newId();
  Data? _sendSubmitted;
  String _draftOperationId = newId();
  Data? _draftSubmitted;

  String get _receiptKey => 'billing-receipt:${widget.invoiceId}';
  String get _sendKey => 'billing-send:${widget.invoiceId}';
  String get _draftKey => 'billing-draft-edit:${widget.invoiceId}';

  Data _receiptInput() => {
    'amount': receiptAmount.text,
    'note': receiptNote.text,
    'paidToId': platformPayeeId,
    'operationId': _receiptOperationId,
    if (_receiptSubmitted != null) 'submitted': _receiptSubmitted,
  };

  Data _sendInput() => {
    'operationId': _sendOperationId,
    if (_sendSubmitted != null) 'submitted': _sendSubmitted,
  };

  Data _draftInput() => {
    'deliveryFeeAmount': _draftFee.text,
    'invoiceVersion': _draftVersion,
    'operationId': _draftOperationId,
    if (_draftSubmitted != null) 'submitted': _draftSubmitted,
  };

  void _persistForm(String key, Data Function() values) {
    final app = _inputApp!;
    if (_resettingForms || !_sameInputAccount(app)) return;
    _saveInBackground(_saveOwnedInput(app, key, values()));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final invoice = app.workspace.invoices
        .where((row) => row.id == widget.invoiceId)
        .firstOrNull;
    if (_formsRestored || invoice == null || !_sameInputAccount(app)) return;
    _formsRestored = true;
    final receipt = app.workspace.workflowInput(_receiptKey);
    receiptAmount.text = textOf(receipt, 'amount');
    receiptNote.text = textOf(receipt, 'note');
    _receiptOperationId = textOf(receipt, 'operationId', _receiptOperationId);
    _receiptSubmitted = _restoreSubmitted(
      app.workspace,
      receipt,
      _receiptOperationId,
    );
    for (final controller in [receiptAmount, receiptNote]) {
      controller.addListener(() => _persistForm(_receiptKey, _receiptInput));
    }
    final send = app.workspace.workflowInput(_sendKey);
    _sendOperationId = textOf(send, 'operationId', _sendOperationId);
    _sendSubmitted = _restoreSubmitted(app.workspace, send, _sendOperationId);
    final draft = app.workspace.workflowInput(_draftKey);
    _draftFee.text = textOf(
      draft,
      'deliveryFeeAmount',
      '${invoice.deliveryFeeAmount}',
    );
    _draftVersion =
        nullableNumberOf(draft, 'invoiceVersion') ?? invoice.version;
    _draftOperationId = textOf(draft, 'operationId', _draftOperationId);
    _draftSubmitted = _restoreSubmitted(
      app.workspace,
      draft,
      _draftOperationId,
    );
    _editingDraft = invoice.status == 'draft' && draft.isNotEmpty;
    _draftFee.addListener(() => _persistForm(_draftKey, _draftInput));
  }

  @override
  void dispose() {
    receiptAmount.dispose();
    receiptNote.dispose();
    _draftFee.dispose();
    super.dispose();
  }

  int _parseRequiredAmount(
    String text,
    String label, {
    bool allowZero = false,
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) throw AppFailure('$label 값을 입력해 주세요.');
    final value = int.tryParse(trimmed);
    if (value == null || value < 0 || value > 0x7fffffff) {
      throw AppFailure('$label 값을 다시 확인해 주세요.');
    }
    if (!allowZero && value == 0) {
      throw AppFailure('$label 값은 0보다 커야 해요.');
    }
    return value;
  }

  Future<void> _submitWithPersistence({
    required AppServices app,
    required String key,
    required String operationId,
    required Data Function() draftBuilder,
    required Future<void> Function() invoke,
    required VoidCallback onSuccess,
    required VoidCallback resetSubmitted,
  }) async {
    _requireInputAccount(app);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {});
    await _saveOwnedInput(app, key, draftBuilder());
    _requireInputAccount(app);
    try {
      await invoke();
    } catch (_) {
      if (!_sameInputAccount(app)) rethrow;
      final rejected = _hasRejectedWorkflow(app.workspace, operationId);
      if (rejected) await app.workspace.discardRejectedWorkflow(operationId);
      if (rejected || !_hasLiveWorkflow(app.workspace, operationId)) {
        resetSubmitted();
        await _saveOwnedInput(app, key, draftBuilder());
        if (mounted) setState(() {});
      }
      rethrow;
    }
    await _saveOwnedInput(app, key, {});
    _requireInputAccount(app);
    if (!mounted) return;
    _resettingForms = true;
    try {
      setState(onSuccess);
    } finally {
      _resettingForms = false;
    }
  }

  Future<void> _send(AppServices app, InvoiceRecord invoice) async {
    _requireInputAccount(app);
    if (_sendSubmitted == null) {
      final approved = await _confirmInvoiceSend(
        context,
        _invoiceRetailerName(app, invoice.retailerId),
        invoice.adjustedTotalAmount,
      );
      if (!approved || !mounted) return;
      _requireInputAccount(app);
      _sendSubmitted = {'invoiceId': invoice.id, 'version': invoice.version};
    }
    await _submitWithPersistence(
      app: app,
      key: _sendKey,
      operationId: _sendOperationId,
      draftBuilder: _sendInput,
      invoke: () => app.workspace.sendInvoice(
        textOf(_sendSubmitted!, 'invoiceId'),
        numberOf(_sendSubmitted!, 'version'),
        operationId: _sendOperationId,
      ),
      resetSubmitted: () {
        _sendSubmitted = null;
        _sendOperationId = newId();
      },
      onSuccess: () {
        _sendSubmitted = null;
        _sendOperationId = newId();
      },
    );
  }

  Widget _draftEditor(
    AppServices app,
    InvoiceRecord invoice,
    List<String> requestIds,
  ) {
    return PageFrame(
      title: '청구서 수정',
      bottom: ActionButton(
        '청구서 확인',
        bottom: true,
        onPressed: () async {
          _requireInputAccount(app);
          _draftSubmitted ??= {
            'invoiceId': invoice.id,
            'invoiceVersion': _draftVersion,
            'deliveryFeeAmount': _parseRequiredAmount(
              _draftFee.text,
              '배송비',
              allowZero: true,
            ),
          };
          await _submitWithPersistence(
            app: app,
            key: _draftKey,
            operationId: _draftOperationId,
            draftBuilder: _draftInput,
            invoke: () => app.workspace.createInvoiceDraft(
              _draftSubmitted!,
              operationId: _draftOperationId,
            ),
            resetSubmitted: () {
              _draftSubmitted = null;
              _draftOperationId = newId();
              _draftVersion = app.workspace.invoices
                  .firstWhere((row) => row.id == invoice.id)
                  .version;
            },
            onSuccess: () {
              _draftSubmitted = null;
              _draftOperationId = newId();
              _editingDraft = false;
            },
          );
        },
      ),
      children: [
        for (final requestId in requestIds)
          if (app.workspace.request(requestId) case final request?)
            _orderInvoiceInformation(app, request),
        const Section('청구 금액 수정'),
        if (_draftSubmitted != null)
          const Info('수정 결과를 확인 중이에요. 다시 누르면 같은 내용으로 확인해요.'),
        if (_inputSaveFailed)
          const Info('입력을 저장하지 못했어요. 다시 시도해 주세요.', error: true),
        _billingInputs(
          ignoring: _draftSubmitted != null,
          child: FigmaSurface(
            children: [
              for (final requestId in requestIds)
                Item(
                  '도매처 지급 금액 수정',
                  subtitle: app.workspace.request(requestId) == null
                      ? ''
                      : requestTitle(app.workspace.request(requestId)!.data),
                  onTap: () async {
                    _requireInputAccount(app);
                    await openPage<void>(
                      context,
                      FieldPaymentPage(requestId: requestId),
                    );
                    if (!mounted || !_sameInputAccount(app)) return;
                    setState(() {
                      _draftVersion = app.workspace.invoices
                          .firstWhere((row) => row.id == invoice.id)
                          .version;
                    });
                    _persistForm(_draftKey, _draftInput);
                  },
                ),
              Inset(child: Field('배송비', controller: _draftFee, numeric: true)),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final current = app.session.current;
    final invoice = app.workspace.invoices
        .where((row) => row.id == widget.invoiceId)
        .firstOrNull;
    if (invoice == null || !_sameInputAccount(app)) {
      return const PageFrame(
        title: '청구 상세',
        children: [EmptyState.titleOnly('청구서를 찾을 수 없어요')],
      );
    }
    final isRetailer =
        current?.role == AppRole.retailer && current?.id == invoice.retailerId;
    final canManageInvoice =
        current != null &&
        stringsOf(invoice.data, 'managerIds').contains(current.id);
    final requestIds = invoiceRequestIds(app.workspace.snapshot, invoice);
    final allReceived =
        requestIds.isNotEmpty &&
        requestIds.every(
          (id) => app.workspace.request(id)?.receiptComplete == true,
        );
    final unreported =
        invoice.adjustedTotalAmount - invoice.reportedReceiptAmount;
    final paymentReady =
        !invoice.b('requiresReconciliation') && invoice.missingAmountCount == 0;
    final isDraft = invoice.status == 'draft';
    if (isDraft &&
        canManageInvoice &&
        _editingDraft &&
        _sendSubmitted == null) {
      return _draftEditor(app, invoice, requestIds);
    }
    return PageFrame(
      title: '청구 상세',
      bottom: canManageInvoice && (isDraft || _sendSubmitted != null)
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ActionButton(
                  _sendSubmitted == null ? '청구서 발행' : '청구서 발행 확인',
                  bottom: true,
                  onPressed: () => _send(app, invoice),
                ),
                if (_sendSubmitted == null)
                  TdsTextButton(
                    size: TdsTextButtonSize.medium,
                    onPressed: () {
                      _draftVersion = invoice.version;
                      _draftFee.text = '${invoice.deliveryFeeAmount}';
                      setState(() => _editingDraft = true);
                    },
                    child: const Text('이전'),
                  ),
                const TdsSpacing(12),
              ],
            )
          : null,
      children: [
        if (!isDraft && paymentReady)
          Inset(
            child: TdsText(
              billingMoney(invoice.adjustedTotalAmount),
              typography: TdsTypography.t1,
              fontWeight: TdsFontWeight.bold,
            ),
          ),
        for (final requestId in requestIds)
          if (app.workspace.request(requestId) case final request?)
            _orderInvoiceInformation(app, request),
        if (_inputSaveFailed)
          const Inset(child: Info('입력을 저장하지 못했어요. 다시 시도해 주세요.')),
        const Section('청구 요약'),
        FigmaSurface(
          children: [
            Item(
              '총 청구 ${billingMoney(invoice.adjustedTotalAmount)}',
              leading: const FigmaIcon('document'),
              trailing: StatusBadge(invoice.statusLabel),
            ),
            QuantityRow('상품값', billingMoney(invoice.principalAmount)),
            QuantityRow('배송비', billingMoney(invoice.deliveryFeeAmount)),
            if (invoice.adjustmentTotalAmount != 0)
              QuantityRow('조정 합계', billingMoney(invoice.adjustmentTotalAmount)),
            if (!isDraft) ...[
              if (invoice.dueAt.isNotEmpty)
                QuantityRow(
                  '입금 기한',
                  _dueAtLabel(invoice.dueAt, overdue: invoice.isOverdue),
                ),
              QuantityRow(
                '입금 확인액',
                billingMoney(invoice.confirmedReceiptAmount),
              ),
              QuantityRow('남은 금액', billingMoney(invoice.remainingDueAmount)),
              if (invoice.pendingReceiptCount > 0)
                QuantityRow(
                  '확인 대기',
                  '${invoice.pendingReceiptCount}건 · ${billingMoney(invoice.pendingReceiptAmount)}',
                ),
              if (invoice.adjustedTotalAmount == 0)
                const Info('정산할 금액이 없어요')
              else if (invoice.b('platformPayoutComplete'))
                const Info('사입삼촌 지급 완료')
              else if (invoice.confirmedReceiptAmount >=
                  invoice.adjustedTotalAmount)
                const Info('입금 확인 완료 · 사입삼촌 지급 대기')
              else if (invoice.pendingReceiptCount > 0)
                const Info('송금 알림을 남겼어요 · 운영 확인 대기'),
            ],
          ],
        ),
        if (isRetailer && !isDraft) ...[
          const Section('운영 계좌 입금'),
          FigmaSurface(
            children: [
              const QuantityRow('은행', platformBankName),
              const PlatformBankAccount(),
              const QuantityRow('예금주', platformBankHolder),
              if (allReceived && paymentReady && unreported > 0)
                QuantityRow('송금할 금액', billingMoney(unreported)),
              if (!allReceived)
                const Info('청구서에 포함된 상품을 모두 수령 확인한 후 입금해 주세요.')
              else if (!paymentReady)
                const Info('청구 금액을 다시 확인 중이에요. 정리가 끝난 후 입금해 주세요.')
              else if (unreported <= 0)
                const Info('청구 금액의 송금 알림을 모두 남겼어요. 중복 입금하지 않도록 확인해 주세요.')
              else
                const Info('위 계좌로 이체를 마친 뒤 송금 알림을 남겨 주세요. 운영자가 입금을 확인해요.'),
            ],
          ),
          if ((allReceived && paymentReady && unreported > 0) ||
              _receiptSubmitted != null)
            FigmaSurface(
              children: [
                if (_receiptSubmitted != null)
                  const Info('이 송금 알림은 전송 확인 중이에요. 다시 누르면 같은 작업번호로 재시도해요.'),
                Inset(
                  child: _billingInputs(
                    ignoring: _receiptSubmitted != null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Field(
                          '송금 금액',
                          controller: receiptAmount,
                          numeric: true,
                        ),
                        Field('메모', controller: receiptNote, multiline: true),
                      ],
                    ),
                  ),
                ),
                ActionButton(
                  '송금 알림 남기기',
                  icon: 'send',
                  onPressed: () async {
                    _requireInputAccount(app);
                    _receiptSubmitted ??= {
                      'invoiceId': invoice.id,
                      'amount': _parseRequiredAmount(
                        receiptAmount.text,
                        '송금 금액',
                      ),
                      'paidToId': platformPayeeId,
                      'note': receiptNote.text.trim(),
                    };
                    await _submitWithPersistence(
                      app: app,
                      key: _receiptKey,
                      operationId: _receiptOperationId,
                      draftBuilder: _receiptInput,
                      invoke: () => app.workspace.reportInvoiceReceipt(
                        _receiptSubmitted!,
                        operationId: _receiptOperationId,
                      ),
                      resetSubmitted: () {
                        _receiptSubmitted = null;
                        _receiptOperationId = newId();
                      },
                      onSuccess: () {
                        receiptAmount.clear();
                        receiptNote.clear();
                        _receiptSubmitted = null;
                        _receiptOperationId = newId();
                      },
                    );
                  },
                ),
              ],
            ),
        ],
      ],
    );
  }
}

class FieldPaymentPage extends StatefulWidget {
  const FieldPaymentPage({required this.requestId, super.key});

  final String requestId;

  @override
  State<FieldPaymentPage> createState() => _FieldPaymentPageState();
}

class _FieldPaymentPageState extends State<FieldPaymentPage>
    with _BillingInputOwner<FieldPaymentPage> {
  final wholesaler = TextEditingController();
  final actualPaidAmount = TextEditingController();
  final cashAllocatedAmount = TextEditingController();
  final customerChargeAmount = TextEditingController();
  final directPaidAmount = TextEditingController();
  final supplierFeeAmount = TextEditingController();
  final note = TextEditingController();
  final allocationCashAllocatedAmount = TextEditingController();
  final allocationCustomerCharge = TextEditingController();
  final allocationDirectPaid = TextEditingController();
  final allocationSupplierFee = TextEditingController();
  final allocationNote = TextEditingController();

  String fundingSource = fieldPaymentFundingSources.first;
  String settlementKind = fieldPaymentSettlementKinds.first;
  String _selectedPayeeId = '';
  String _editingPaymentId = '';
  String _selectedPaymentId = '';
  String _editingAllocationId = '';
  String _recordOperationId = newId();
  Data? _recordSubmitted;
  String _allocationOperationId = newId();
  Data? _allocationSubmitted;
  String? lastRecordedId;
  bool _recordRestored = false;
  bool _allocationRestored = false;

  String get _inputKey => 'billing-field-payment:${widget.requestId}';
  String get _allocationKey => 'billing-allocation:${widget.requestId}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final workspace = AppScope.of(context).workspace;
    if (!_recordRestored) {
      final saved = workspace.workflowInput(_inputKey);
      wholesaler.text = textOf(saved, 'wholesaler');
      actualPaidAmount.text = textOf(saved, 'actualPaidAmount');
      cashAllocatedAmount.text = textOf(saved, 'cashAllocatedAmount');
      customerChargeAmount.text = textOf(saved, 'customerChargeAmount');
      directPaidAmount.text = textOf(saved, 'directPaidAmount');
      supplierFeeAmount.text = textOf(saved, 'supplierFeeAmount');
      note.text = textOf(saved, 'note');
      fundingSource = textOf(saved, 'fundingSource', fundingSource);
      settlementKind = textOf(saved, 'settlementKind', settlementKind);
      _selectedPayeeId = textOf(saved, 'payeeId');
      _editingPaymentId = textOf(saved, 'editingPaymentId');
      _recordOperationId = textOf(saved, 'operationId', _recordOperationId);
      _recordSubmitted = _restoreSubmitted(
        workspace,
        saved,
        _recordOperationId,
      );
      _recordRestored = true;
    }
    if (!_allocationRestored) {
      final saved = workspace.workflowInput(_allocationKey);
      allocationCashAllocatedAmount.text = textOf(saved, 'cashAllocatedAmount');
      allocationCustomerCharge.text = textOf(saved, 'customerChargeAmount');
      allocationDirectPaid.text = textOf(saved, 'directPaidAmount');
      allocationSupplierFee.text = textOf(saved, 'supplierFeeAmount');
      allocationNote.text = textOf(saved, 'note');
      _selectedPaymentId = textOf(saved, 'paymentId');
      _editingAllocationId = textOf(saved, 'allocationId');
      _allocationOperationId = textOf(
        saved,
        'operationId',
        _allocationOperationId,
      );
      _allocationSubmitted = _restoreSubmitted(
        workspace,
        saved,
        _allocationOperationId,
      );
      _allocationRestored = true;
    }
  }

  @override
  void dispose() {
    wholesaler.dispose();
    actualPaidAmount.dispose();
    cashAllocatedAmount.dispose();
    customerChargeAmount.dispose();
    directPaidAmount.dispose();
    supplierFeeAmount.dispose();
    note.dispose();
    allocationCashAllocatedAmount.dispose();
    allocationCustomerCharge.dispose();
    allocationDirectPaid.dispose();
    allocationSupplierFee.dispose();
    allocationNote.dispose();
    super.dispose();
  }

  int _parseAmount(
    String text,
    String label, {
    bool required = true,
    bool allowZero = false,
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      if (!required) return 0;
      throw AppFailure('$label 값을 입력해 주세요.');
    }
    final value = int.tryParse(trimmed);
    if (value == null || value < 0) {
      throw AppFailure('$label 값을 다시 확인해 주세요.');
    }
    if (required && !allowZero && value == 0) {
      throw AppFailure('$label 값은 0보다 커야 해요.');
    }
    return value;
  }

  Future<void> _saveRecordInput(AppServices app) =>
      _saveOwnedInput(app, _inputKey, {
        'wholesaler': wholesaler.text,
        'actualPaidAmount': actualPaidAmount.text,
        'cashAllocatedAmount': cashAllocatedAmount.text,
        'customerChargeAmount': customerChargeAmount.text,
        'directPaidAmount': directPaidAmount.text,
        'supplierFeeAmount': supplierFeeAmount.text,
        'note': note.text,
        'fundingSource': fundingSource,
        'settlementKind': settlementKind,
        'payeeId': _selectedPayeeId,
        'editingPaymentId': _editingPaymentId,
        'operationId': _recordOperationId,
        if (_recordSubmitted != null) 'submitted': _recordSubmitted,
      });

  Future<void> _saveAllocationInput(AppServices app) =>
      _saveOwnedInput(app, _allocationKey, {
        'paymentId': _selectedPaymentId,
        'cashAllocatedAmount': allocationCashAllocatedAmount.text,
        'customerChargeAmount': allocationCustomerCharge.text,
        'directPaidAmount': allocationDirectPaid.text,
        'supplierFeeAmount': allocationSupplierFee.text,
        'note': allocationNote.text,
        'allocationId': _editingAllocationId,
        'operationId': _allocationOperationId,
        if (_allocationSubmitted != null) 'submitted': _allocationSubmitted,
      });

  void _loadPaymentForEdit(FieldPaymentRecord payment) {
    wholesaler.text = payment.wholesaler;
    actualPaidAmount.text = '${payment.actualPaidAmount}';
    final canEditAggregateAmounts = payment.allocationIds.length <= 1;
    cashAllocatedAmount.text =
        canEditAggregateAmounts && !payment.cashAllocatedAmountMissing
        ? '${payment.cashAllocatedAmount}'
        : '';
    customerChargeAmount.text =
        canEditAggregateAmounts && !payment.customerChargeAmountMissing
        ? '${payment.customerChargeAmount}'
        : '';
    directPaidAmount.text =
        canEditAggregateAmounts && !payment.directPaidAmountMissing
        ? '${payment.directPaidAmount}'
        : '';
    supplierFeeAmount.text =
        canEditAggregateAmounts && !payment.supplierFeeAmountMissing
        ? '${payment.supplierFeeAmount}'
        : '';
    note.text = payment.note;
    fundingSource = payment.fundingSource;
    settlementKind = payment.settlementKind;
    _selectedPayeeId = payment.payeeId;
    _editingPaymentId = payment.id;
    _recordSubmitted = null;
    _recordOperationId = newId();
  }

  void _loadAllocationForEdit(SupplierPaymentAllocationRecord allocation) {
    _selectedPaymentId = allocation.paymentId;
    _editingAllocationId = allocation.id;
    allocationCashAllocatedAmount.text = '${allocation.cashAllocatedAmount}';
    allocationCustomerCharge.text = '${allocation.customerChargeAmount}';
    allocationDirectPaid.text = '${allocation.directPaidAmount}';
    allocationSupplierFee.text = '${allocation.supplierFeeAmount}';
    allocationNote.text = allocation.note;
    _allocationSubmitted = null;
    _allocationOperationId = newId();
  }

  void _resetRecordForm() {
    wholesaler.clear();
    actualPaidAmount.clear();
    cashAllocatedAmount.clear();
    customerChargeAmount.clear();
    directPaidAmount.clear();
    supplierFeeAmount.clear();
    note.clear();
    fundingSource = fieldPaymentFundingSources.first;
    settlementKind = fieldPaymentSettlementKinds.first;
    _selectedPayeeId = '';
    _editingPaymentId = '';
    _recordSubmitted = null;
    _recordOperationId = newId();
  }

  void _resetAllocationForm() {
    allocationCashAllocatedAmount.clear();
    allocationCustomerCharge.clear();
    allocationDirectPaid.clear();
    allocationSupplierFee.clear();
    allocationNote.clear();
    _editingAllocationId = '';
    _allocationSubmitted = null;
    _allocationOperationId = newId();
  }

  int _missingAmountCount(FieldPaymentRecord payment) => [
    payment.cashAllocatedAmountMissing,
    payment.customerChargeAmountMissing,
    payment.directPaidAmountMissing,
    payment.supplierFeeAmountMissing,
  ].where((flag) => flag).length;

  List<_LabeledValue> _payeeOptions(
    AppServices app,
    RequestRecord request,
    Data? scope,
  ) {
    final seen = <String>{};
    final result = <_LabeledValue>[];

    void addTarget(String id, String suffix) {
      if (id.isEmpty || !seen.add(id)) return;
      final label = suffix.isEmpty
          ? _displayName(app, id)
          : '${_displayName(app, id)} · $suffix';
      result.add(_LabeledValue(id: id, label: label));
    }

    final requestUncleId = textOf(request.data, 'uncleId');
    addTarget(requestUncleId, '요청 담당');
    final teamId = textOf(scope ?? const {}, 'teamId');
    if (teamId.isEmpty) return result;
    final team = app.workspace
        .records('teams')
        .where((row) => row.id == teamId)
        .firstOrNull;
    for (final memberId in stringsOf(team?.data ?? const {}, 'memberIds')) {
      addTarget(memberId, '팀 멤버');
    }
    return result;
  }

  Data? _requestScope(
    AppServices app,
    RequestRecord request,
    String wholesalerName,
  ) {
    final jobs = app.workspace
        .records('teamJobs')
        .where((row) => row.s('requestId') == request.id);
    Record? matched;
    final normalized = wholesalerName.trim();
    for (final job in jobs) {
      if (normalized.isEmpty || job.s('wholesalerName') == normalized) {
        matched = job;
        break;
      }
    }
    if (matched == null) return null;
    return {
      'teamId': matched.s('teamId'),
      'roundId': matched.s('roundId'),
      'wholesaler': matched.s('wholesalerName').isEmpty
          ? normalized
          : matched.s('wholesalerName'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final current = app.session.current;
    final request = app.workspace.request(widget.requestId);
    if (request == null || !_sameInputAccount(app)) {
      return PageFrame(
        title: '현장 지급',
        children: const [EmptyState.titleOnly('요청을 찾을 수 없어요')],
      );
    }
    final requestPayments =
        app.workspace.fieldPayments
            .where((row) => row.requestId == widget.requestId)
            .toList(growable: false)
          ..sort(
            (left, right) =>
                right.s('createdAt').compareTo(left.s('createdAt')),
          );
    final editingPayment = _editingPaymentId.isEmpty
        ? null
        : requestPayments
              .where((row) => row.id == _editingPaymentId)
              .firstOrNull;
    final inferredWholesaler = wholesaler.text.trim().isNotEmpty
        ? wholesaler.text.trim()
        : editingPayment?.wholesaler ?? textOf(request.data, 'wholesaler');
    final scope = _requestScope(app, request, inferredWholesaler);
    final payeeOptions = _payeeOptions(app, request, scope);
    final defaultPayeeId = textOf(request.data, 'uncleId', current?.id ?? '');
    if (editingPayment != null) {
      _selectedPayeeId = editingPayment.payeeId;
    } else if (payeeOptions.every((row) => row.id != _selectedPayeeId)) {
      _selectedPayeeId = payeeOptions
          .firstWhere(
            (row) => row.id == defaultPayeeId,
            orElse: () =>
                payeeOptions.firstOrNull ??
                _LabeledValue(id: defaultPayeeId, label: ''),
          )
          .id;
    }
    final scopedPayments =
        app.workspace.fieldPayments
            .where((row) {
              if (scope != null &&
                  textOf(scope, 'teamId').isNotEmpty &&
                  textOf(scope, 'roundId').isNotEmpty &&
                  textOf(scope, 'wholesaler').isNotEmpty) {
                return row.teamId == textOf(scope, 'teamId') &&
                    row.roundId == textOf(scope, 'roundId') &&
                    row.wholesaler == textOf(scope, 'wholesaler');
              }
              return row.requestId == widget.requestId;
            })
            .toList(growable: false)
          ..sort(
            (left, right) =>
                right.s('createdAt').compareTo(left.s('createdAt')),
          );
    final scopedPaymentById = {
      for (final payment in scopedPayments) payment.id: payment,
    };
    final allocationCandidates = scopedPayments
        .where((row) => row.unallocatedAmount > 0)
        .toList(growable: false);
    final requestAllocations =
        app.workspace.supplierPaymentAllocations
            .where(
              (row) =>
                  row.requestId == widget.requestId &&
                  scopedPaymentById.containsKey(row.paymentId),
            )
            .toList(growable: false)
          ..sort(
            (left, right) =>
                right.s('updatedAt').compareTo(left.s('updatedAt')),
          );
    final editingAllocation = _editingAllocationId.isEmpty
        ? null
        : requestAllocations
              .where((row) => row.id == _editingAllocationId)
              .firstOrNull;
    final editingAllocationPayment = editingAllocation == null
        ? null
        : scopedPaymentById[editingAllocation.paymentId];
    if (editingAllocation != null) {
      _selectedPaymentId = editingAllocation.paymentId;
    } else if (allocationCandidates.every(
      (row) => row.id != _selectedPaymentId,
    )) {
      _selectedPaymentId = allocationCandidates.firstOrNull?.id ?? '';
    }
    final canEditAggregateAmounts =
        editingPayment == null || editingPayment.allocationIds.length <= 1;
    final hasPendingSubmission =
        _recordSubmitted != null || _allocationSubmitted != null;

    final actual = int.tryParse(actualPaidAmount.text.trim());
    final cash = int.tryParse(cashAllocatedAmount.text.trim());
    final charge = int.tryParse(customerChargeAmount.text.trim());
    final direct = int.tryParse(directPaidAmount.text.trim());
    final fee = int.tryParse(supplierFeeAmount.text.trim());
    final billable = charge == null || direct == null
        ? null
        : (charge - direct).clamp(0, 0x7fffffff);
    final hasAnyOptionalRecordAmount = [
      cash,
      charge,
      direct,
      fee,
    ].any((value) => value != null);

    return PageFrame(
      title: '현장 지급',
      navigationSubtitle: requestTitle(request.data),
      children: [
        if (_inputSaveFailed)
          const Inset(child: Info('입력을 저장하지 못했어요. 다시 시도해 주세요.')),
        Section('지급 기록'),
        FigmaSurface(
          children: [
            if (_recordSubmitted != null)
              const Inset(
                child: Info('이 지급 기록은 전송 확인 중이에요. 다시 누르면 같은 작업번호로 재시도해요.'),
              ),
            Inset(
              child: _billingInputs(
                ignoring: hasPendingSubmission,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _billingInputs(
                      ignoring: editingPayment != null,
                      child: Field(
                        '도매처',
                        controller: wholesaler,
                        onChanged: (_) =>
                            _saveInBackground(_saveRecordInput(app)),
                      ),
                    ),
                    if (payeeOptions.length > 1 && editingPayment == null)
                      Choices(
                        stacked: true,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        options: [
                          for (final value in payeeOptions) value.label,
                        ],
                        value: payeeOptions
                            .firstWhere(
                              (row) => row.id == _selectedPayeeId,
                              orElse: () => payeeOptions.first,
                            )
                            .label,
                        onChanged: (label) {
                          final target = payeeOptions.firstWhere(
                            (row) => row.label == label,
                          );
                          setState(() => _selectedPayeeId = target.id);
                          _saveInBackground(_saveRecordInput(app));
                        },
                      ),
                    const TdsText(
                      '지급 자금',
                      typography: TdsTypography.t7,
                      fontWeight: TdsFontWeight.semibold,
                    ),
                    Choices(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      options: [
                        for (final value in fieldPaymentFundingSources)
                          _fieldPaymentFundingLabel(value),
                      ],
                      value: _fieldPaymentFundingLabel(fundingSource),
                      onChanged: (label) {
                        setState(
                          () =>
                              fundingSource = _fieldPaymentFundingValue(label),
                        );
                        _saveInBackground(_saveRecordInput(app));
                      },
                    ),
                    const TdsText(
                      '결제 방식',
                      typography: TdsTypography.t7,
                      fontWeight: TdsFontWeight.semibold,
                    ),
                    Choices(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      options: [
                        for (final value in fieldPaymentSettlementKinds)
                          _fieldPaymentSettlementLabel(value),
                      ],
                      value: _fieldPaymentSettlementLabel(settlementKind),
                      onChanged: (label) {
                        setState(
                          () => settlementKind = _fieldPaymentSettlementValue(
                            label,
                          ),
                        );
                        _saveInBackground(_saveRecordInput(app));
                      },
                    ),
                    Field(
                      '실제 지급액',
                      controller: actualPaidAmount,
                      numeric: true,
                      onChanged: (_) =>
                          _saveInBackground(_saveRecordInput(app)),
                    ),
                    if (!canEditAggregateAmounts)
                      const Info(
                        '여러 고객으로 배분된 지급이라 총액·메모만 수정할 수 있어요. 배분 금액은 아래 개별 배분에서 수정해 주세요.',
                      ),
                    if (canEditAggregateAmounts)
                      Field(
                        '배분할 실제 현금',
                        controller: cashAllocatedAmount,
                        numeric: true,
                        placeholder: '미입력으로 남기려면 비워 두세요',
                        onChanged: (_) =>
                            _saveInBackground(_saveRecordInput(app)),
                      ),
                    if (canEditAggregateAmounts)
                      Field(
                        '고객 부담액',
                        controller: customerChargeAmount,
                        numeric: true,
                        placeholder: '미입력으로 남기려면 비워 두세요',
                        onChanged: (_) =>
                            _saveInBackground(_saveRecordInput(app)),
                      ),
                    if (canEditAggregateAmounts)
                      Field(
                        '고객 직접 결제액',
                        controller: directPaidAmount,
                        numeric: true,
                        placeholder: '미입력으로 남기려면 비워 두세요',
                        onChanged: (_) =>
                            _saveInBackground(_saveRecordInput(app)),
                      ),
                    if (canEditAggregateAmounts)
                      Field(
                        '도매처 수수료·차액',
                        controller: supplierFeeAmount,
                        numeric: true,
                        placeholder: '미입력으로 남기려면 비워 두세요',
                        onChanged: (_) =>
                            _saveInBackground(_saveRecordInput(app)),
                      ),
                    Field(
                      '메모',
                      controller: note,
                      multiline: true,
                      onChanged: (_) =>
                          _saveInBackground(_saveRecordInput(app)),
                    ),
                  ],
                ),
              ),
            ),
            if (actual != null || hasAnyOptionalRecordAmount)
              Inset(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (actual != null)
                      QuantityRow('실제 지급액', billingMoney(actual)),
                    QuantityRow(
                      '배분할 실제 현금',
                      cash == null ? '미입력' : billingMoney(cash),
                    ),
                    QuantityRow(
                      '고객 부담액',
                      charge == null ? '미입력' : billingMoney(charge),
                    ),
                    QuantityRow(
                      '고객 직접 결제',
                      direct == null ? '미입력' : billingMoney(direct),
                    ),
                    QuantityRow(
                      '청구 반영 원금',
                      billable == null ? '미입력' : billingMoney(billable),
                    ),
                    QuantityRow(
                      '수수료·차액',
                      fee == null ? '미입력' : billingMoney(fee),
                    ),
                  ],
                ),
              ),
            ActionButton(
              _editingPaymentId.isEmpty ? '현장 지급 기록' : '현장 지급 수정 저장',
              icon: _editingPaymentId.isEmpty ? 'plus' : 'pencil',
              enabled: _allocationSubmitted == null,
              onPressed: () async {
                _requireInputAccount(app);
                FocusManager.instance.primaryFocus?.unfocus();
                final currentPayment = editingPayment;
                _recordSubmitted ??= () {
                  final actualAmount = _parseAmount(
                    actualPaidAmount.text,
                    '실제 지급액',
                    allowZero: true,
                  );
                  final cashAmount = canEditAggregateAmounts
                      ? _parseOptionalAmount(
                          cashAllocatedAmount.text,
                          '배분할 실제 현금',
                        )
                      : null;
                  final chargeAmount = canEditAggregateAmounts
                      ? _parseOptionalAmount(
                          customerChargeAmount.text,
                          '고객 부담액',
                        )
                      : null;
                  final directAmount = canEditAggregateAmounts
                      ? _parseOptionalAmount(directPaidAmount.text, '고객 직접 결제액')
                      : null;
                  final feeAmount = canEditAggregateAmounts
                      ? _parseOptionalAmount(
                          supplierFeeAmount.text,
                          '도매처 수수료·차액',
                        )
                      : null;
                  final hasAnyOptionalAmount = [
                    cashAmount,
                    chargeAmount,
                    directAmount,
                    feeAmount,
                  ].any((value) => value != null);
                  if (hasAnyOptionalAmount &&
                      [
                        cashAmount,
                        chargeAmount,
                        directAmount,
                        feeAmount,
                      ].any((value) => value == null)) {
                    throw const AppFailure(
                      '배분할 실제 현금, 고객 부담액, 직접 결제액, 수수료·차액은 모두 입력하거나 모두 비워 두세요.',
                    );
                  }
                  if (cashAmount != null && cashAmount > actualAmount) {
                    throw const AppFailure('배분할 실제 현금이 총 지급액보다 클 수 없어요.');
                  }
                  if (chargeAmount != null &&
                      directAmount != null &&
                      directAmount > chargeAmount) {
                    throw const AppFailure('고객 직접 결제액이 고객 부담액보다 클 수 없어요.');
                  }
                  return {
                    'requestId': currentPayment?.requestId ?? request.id,
                    'payerId': currentPayment?.payerId ?? current!.id,
                    'payeeId': currentPayment?.payeeId ?? _selectedPayeeId,
                    if (currentPayment != null) 'id': currentPayment.id,
                    if (currentPayment != null)
                      'version': currentPayment.version,
                    'wholesaler':
                        currentPayment?.wholesaler ?? wholesaler.text.trim(),
                    'fundingSource': fundingSource,
                    'settlementKind': settlementKind,
                    'actualPaidAmount': actualAmount,
                    if (currentPayment == null &&
                        scope != null &&
                        textOf(scope, 'teamId').isNotEmpty)
                      'teamId': textOf(scope, 'teamId'),
                    if (currentPayment == null &&
                        scope != null &&
                        textOf(scope, 'roundId').isNotEmpty)
                      'roundId': textOf(scope, 'roundId'),
                    ..._entryIfPresent('cashAllocatedAmount', cashAmount),
                    ..._entryIfPresent('customerChargeAmount', chargeAmount),
                    ..._entryIfPresent('directPaidAmount', directAmount),
                    ..._entryIfPresent('supplierFeeAmount', feeAmount),
                    'note': note.text.trim(),
                  };
                }();
                setState(() {});
                await _saveRecordInput(app);
                _requireInputAccount(app);
                try {
                  final id = await app.workspace.recordFieldPayment(
                    _recordSubmitted!,
                    operationId: _recordOperationId,
                  );
                  await _saveOwnedInput(app, _inputKey, {});
                  _requireInputAccount(app);
                  if (!mounted) return;
                  setState(() {
                    lastRecordedId = id;
                    _resetRecordForm();
                  });
                } catch (_) {
                  if (!_sameInputAccount(app)) rethrow;
                  final rejected = _hasRejectedWorkflow(
                    app.workspace,
                    _recordOperationId,
                  );
                  if (rejected) {
                    await app.workspace.discardRejectedWorkflow(
                      _recordOperationId,
                    );
                  }
                  if (rejected ||
                      !_hasLiveWorkflow(app.workspace, _recordOperationId)) {
                    _recordSubmitted = null;
                    _recordOperationId = newId();
                    await _saveRecordInput(app);
                  }
                  rethrow;
                }
              },
            ),
            if (_editingPaymentId.isNotEmpty)
              ActionButton(
                '수정 취소',
                icon: 'close',
                weak: true,
                enabled: !hasPendingSubmission,
                onPressed: () async {
                  setState(_resetRecordForm);
                  await _saveRecordInput(app);
                },
              ),
          ],
        ),
        if (requestAllocations.isNotEmpty) ...[
          Section('기존 배분'),
          for (final allocation in requestAllocations)
            if (scopedPaymentById[allocation.paymentId] case final payment?)
              FigmaSurface(
                children: [
                  Item(
                    payment.wholesaler.isEmpty ? '배분 기록' : payment.wholesaler,
                    subtitle: allocation.note.isEmpty
                        ? _paymentChoiceLabel(app, payment)
                        : allocation.note,
                    leading: const FigmaIcon('document'),
                    trailing: StatusBadge(
                      allocation.invoiceId.isEmpty ? '미청구' : '청구 포함',
                      attention: allocation.invoiceId.isEmpty,
                    ),
                    onTap: hasPendingSubmission
                        ? null
                        : () => setState(
                            () => _loadAllocationForEdit(allocation),
                          ),
                  ),
                  Inset(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        QuantityRow(
                          '배분한 실제 현금',
                          billingMoney(allocation.cashAllocatedAmount),
                        ),
                        QuantityRow(
                          '고객 부담',
                          billingMoney(allocation.customerChargeAmount),
                        ),
                        QuantityRow(
                          '직접 결제',
                          billingMoney(allocation.directPaidAmount),
                        ),
                        QuantityRow(
                          '청구 반영',
                          billingMoney(allocation.billableAmount),
                        ),
                        QuantityRow(
                          '수수료·차액',
                          billingMoney(allocation.supplierFeeAmount),
                        ),
                      ],
                    ),
                  ),
                  ActionButton(
                    '이 배분 수정',
                    icon: 'pencil',
                    weak: true,
                    enabled: !hasPendingSubmission,
                    onPressed: () async {
                      setState(() => _loadAllocationForEdit(allocation));
                      await _saveAllocationInput(app);
                    },
                  ),
                ],
              ),
        ],
        if (allocationCandidates.isNotEmpty ||
            editingAllocation != null ||
            _allocationSubmitted != null) ...[
          Section('미배분 지급 배분'),
          FigmaSurface(
            children: [
              if (_allocationSubmitted != null)
                const Inset(
                  child: Info('이 배분 기록은 전송 확인 중이에요. 다시 누르면 같은 작업번호로 재시도해요.'),
                ),
              Inset(
                child: _billingInputs(
                  ignoring: hasPendingSubmission,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (editingAllocationPayment != null)
                        Item(
                          '수정 대상 지급',
                          subtitle:
                              '${app.workspace.profile(editingAllocationPayment.retailerId)?.displayName ?? '소매업자'} · ${_paymentChoiceLabel(app, editingAllocationPayment)}',
                          leading: const FigmaIcon('document'),
                        ),
                      if (editingAllocation == null &&
                          allocationCandidates.length > 1)
                        Choices(
                          stacked: true,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          options: [
                            for (final row in allocationCandidates)
                              '${app.workspace.profile(row.s('retailerId'))?.displayName ?? '소매업자'} · ${_paymentChoiceLabel(app, row)}',
                          ],
                          value:
                              '${app.workspace.profile(allocationCandidates.firstWhere((row) => row.id == _selectedPaymentId, orElse: () => allocationCandidates.first).s('retailerId'))?.displayName ?? '소매업자'} · ${_paymentChoiceLabel(app, allocationCandidates.firstWhere((row) => row.id == _selectedPaymentId, orElse: () => allocationCandidates.first))}',
                          onChanged: (label) {
                            final target = allocationCandidates.firstWhere(
                              (row) =>
                                  '${app.workspace.profile(row.s('retailerId'))?.displayName ?? '소매업자'} · ${_paymentChoiceLabel(app, row)}' ==
                                  label,
                            );
                            setState(() => _selectedPaymentId = target.id);
                            _saveInBackground(_saveAllocationInput(app));
                          },
                        ),
                      Field(
                        '배분할 실제 현금',
                        controller: allocationCashAllocatedAmount,
                        numeric: true,
                        onChanged: (_) =>
                            _saveInBackground(_saveAllocationInput(app)),
                      ),
                      Field(
                        '배분할 고객 부담액',
                        controller: allocationCustomerCharge,
                        numeric: true,
                        onChanged: (_) =>
                            _saveInBackground(_saveAllocationInput(app)),
                      ),
                      Field(
                        '배분할 직접 결제액',
                        controller: allocationDirectPaid,
                        numeric: true,
                        onChanged: (_) =>
                            _saveInBackground(_saveAllocationInput(app)),
                      ),
                      Field(
                        '배분할 수수료·차액',
                        controller: allocationSupplierFee,
                        numeric: true,
                        onChanged: (_) =>
                            _saveInBackground(_saveAllocationInput(app)),
                      ),
                      Field(
                        '배분 메모',
                        controller: allocationNote,
                        multiline: true,
                        onChanged: (_) =>
                            _saveInBackground(_saveAllocationInput(app)),
                      ),
                    ],
                  ),
                ),
              ),
              ActionButton(
                editingAllocation == null ? '배분 기록' : '배분 수정 저장',
                icon: editingAllocation == null ? 'plus' : 'pencil',
                enabled: _recordSubmitted == null,
                onPressed: () async {
                  _requireInputAccount(app);
                  FocusManager.instance.primaryFocus?.unfocus();
                  _allocationSubmitted ??= () {
                    final payment =
                        editingAllocationPayment ??
                        allocationCandidates.firstWhere(
                          (row) => row.id == _selectedPaymentId,
                          orElse: () => allocationCandidates.first,
                        );
                    final cashAmount = _parseAmount(
                      allocationCashAllocatedAmount.text,
                      '배분할 실제 현금',
                      allowZero: true,
                    );
                    final chargeAmount = _parseAmount(
                      allocationCustomerCharge.text,
                      '배분할 고객 부담액',
                      allowZero: true,
                    );
                    final directAmount = _parseAmount(
                      allocationDirectPaid.text,
                      '배분할 직접 결제액',
                      allowZero: true,
                    );
                    final feeAmount = _parseAmount(
                      allocationSupplierFee.text,
                      '배분할 수수료·차액',
                      allowZero: true,
                    );
                    final remainingAllowance =
                        payment.unallocatedAmount +
                        (editingAllocation?.allocatedAmount ?? 0);
                    if (cashAmount > remainingAllowance) {
                      throw const AppFailure('배분할 실제 현금이 아직 남은 금액보다 클 수 없어요.');
                    }
                    if (directAmount > chargeAmount) {
                      throw const AppFailure('배분할 직접 결제액이 고객 부담액보다 클 수 없어요.');
                    }
                    return {
                      'paymentId': payment.id,
                      'requestId': editingAllocation?.requestId ?? request.id,
                      'version': payment.version,
                      if (editingAllocation != null)
                        'allocationId': editingAllocation.id,
                      if (editingAllocation != null)
                        'allocationVersion': editingAllocation.version,
                      'cashAllocatedAmount': cashAmount,
                      'customerChargeAmount': chargeAmount,
                      'directPaidAmount': directAmount,
                      'supplierFeeAmount': feeAmount,
                      'note': allocationNote.text.trim(),
                    };
                  }();
                  setState(() {});
                  await _saveAllocationInput(app);
                  _requireInputAccount(app);
                  try {
                    await app.workspace.allocateSupplierPayment(
                      _allocationSubmitted!,
                      operationId: _allocationOperationId,
                    );
                    await _saveOwnedInput(app, _allocationKey, {});
                    _requireInputAccount(app);
                    if (!mounted) return;
                    setState(() {
                      _resetAllocationForm();
                    });
                  } catch (_) {
                    if (!_sameInputAccount(app)) rethrow;
                    final rejected = _hasRejectedWorkflow(
                      app.workspace,
                      _allocationOperationId,
                    );
                    if (rejected) {
                      await app.workspace.discardRejectedWorkflow(
                        _allocationOperationId,
                      );
                    }
                    if (rejected ||
                        !_hasLiveWorkflow(
                          app.workspace,
                          _allocationOperationId,
                        )) {
                      _allocationSubmitted = null;
                      _allocationOperationId = newId();
                      await _saveAllocationInput(app);
                    }
                    rethrow;
                  }
                },
              ),
              if (_editingAllocationId.isNotEmpty)
                ActionButton(
                  '수정 취소',
                  icon: 'close',
                  weak: true,
                  enabled: !hasPendingSubmission,
                  onPressed: () async {
                    setState(_resetAllocationForm);
                    await _saveAllocationInput(app);
                  },
                ),
            ],
          ),
        ],
        if (requestPayments.isNotEmpty) ...[
          Section('이미 기록한 지급'),
          for (final payment in requestPayments)
            FigmaSurface(
              children: [
                Item(
                  payment.wholesaler.isEmpty ? '현장 지급' : payment.wholesaler,
                  subtitle: payment.note.isEmpty
                      ? requestTitle(request.data)
                      : payment.note,
                  leading: const FigmaIcon('document'),
                  trailing: StatusBadge(
                    payment.settlementKind == 'review'
                        ? '현장 확인 필요'
                        : payment.hasMissingAmounts
                        ? '미입력 ${_missingAmountCount(payment)}건'
                        : payment.unallocatedAmount > 0
                        ? '미배분 ${billingMoney(payment.unallocatedAmount)}'
                        : '배분 완료',
                    attention:
                        payment.settlementKind == 'review' ||
                        payment.hasMissingAmounts ||
                        payment.unallocatedAmount > 0,
                  ),
                  onTap: hasPendingSubmission
                      ? null
                      : () => setState(() => _loadPaymentForEdit(payment)),
                ),
                Inset(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      QuantityRow(
                        '총 지급액',
                        billingMoney(payment.actualPaidAmount),
                      ),
                      QuantityRow(
                        '배분한 실제 현금',
                        _amountTextOrMissing(
                          payment.cashAllocatedAmount,
                          missing: payment.cashAllocatedAmountMissing,
                        ),
                      ),
                      QuantityRow(
                        '고객 부담',
                        _amountTextOrMissing(
                          payment.customerChargeAmount,
                          missing: payment.customerChargeAmountMissing,
                        ),
                      ),
                      QuantityRow(
                        '직접 결제',
                        _amountTextOrMissing(
                          payment.directPaidAmount,
                          missing: payment.directPaidAmountMissing,
                        ),
                      ),
                      QuantityRow(
                        '청구 반영',
                        payment.customerChargeAmountMissing ||
                                payment.directPaidAmountMissing
                            ? '미입력'
                            : billingMoney(payment.billableAmount),
                      ),
                      QuantityRow(
                        '수수료·차액',
                        _amountTextOrMissing(
                          payment.supplierFeeAmount,
                          missing: payment.supplierFeeAmountMissing,
                        ),
                      ),
                    ],
                  ),
                ),
                ActionButton(
                  '이 지급 수정',
                  icon: 'pencil',
                  weak: true,
                  enabled: !hasPendingSubmission,
                  onPressed: () async {
                    setState(() => _loadPaymentForEdit(payment));
                    await _saveRecordInput(app);
                  },
                ),
              ],
            ),
        ],
        if (lastRecordedId != null)
          Inset(
            child: Info('현장 지급을 기록했어요. 필요하면 같은 요청 안에서 미배분 금액을 이어서 배분해 주세요.'),
          ),
      ],
    );
  }
}

class _LabeledValue {
  const _LabeledValue({required this.id, required this.label});

  final String id;
  final String label;
}

List<Data> _dataRows(Data data, String key) => [
  for (final value in (data[key] as List? ?? const []))
    if (value is Map) Map<String, Object?>.from(value),
];

String _invoiceSubtitle(AppServices app, InvoiceRecord invoice) {
  final retailer =
      app.workspace.profile(invoice.retailerId)?.displayName ?? '소매업자';
  final payee = app.workspace.profile(invoice.payeeId)?.displayName ?? '수취 담당';
  return [
    retailer,
    payee,
    if (invoice.label.isNotEmpty) invoice.label,
  ].join(' · ');
}

String _displayName(AppServices app, String userId) => userId == platformPayeeId
    ? '운영 계좌'
    : app.workspace.profile(userId)?.displayName ?? userId;

String _paymentChoiceLabel(AppServices app, FieldPaymentRecord payment) {
  final request = app.workspace.request(payment.requestId);
  final title = request == null ? '현장 지급' : requestTitle(request.data);
  return '$title · ${billingMoney(payment.unallocatedAmount)} 남음';
}

String _fieldPaymentFundingLabel(String value) => switch (value) {
  'personal' => '개인 자금',
  'team_fund' => '팀 공금',
  'unknown' => '출처 미확인',
  _ => '출처 확인 필요',
};

String _fieldPaymentFundingValue(String label) => switch (label) {
  '개인 자금' => 'personal',
  '팀 공금' => 'team_fund',
  '출처 미확인' => 'unknown',
  _ => 'unknown',
};

String _fieldPaymentSettlementLabel(String value) => switch (value) {
  'advance' => '삼촌 대납',
  'direct' => '소매처 직접 결제',
  'review' => '확인 필요',
  _ => '확인 필요',
};

String _fieldPaymentSettlementValue(String label) => switch (label) {
  '삼촌 대납' => 'advance',
  '소매처 직접 결제' => 'direct',
  '확인 필요' => 'review',
  _ => 'review',
};

extension<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
