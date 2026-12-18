import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:agent_uncle/core/ui/app_ui.dart';
import '../../core/address/address_models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/navigation/app_page_route.dart';
import '../../features/order_summary/order_candidate.dart';
import '../app_services.dart';
import '../domain/convenience_models.dart';
import '../domain/models.dart';
import '../domain/order_payment.dart';
import 'bank_account.dart';
import 'billing.dart';
import 'common.dart';
import 'address_search.dart';
import 'social.dart';
import 'delivery.dart';
import 'favorite_wholesaler_picker.dart';
import 'request_partner_picker.dart';
import 'profile_avatar.dart';
import 'team_work.dart';

class _WholesalerFields {
  _WholesalerFields({
    String wholesaler = '',
    String location = '',
    this.paymentMode = convenienceDefaultPaymentMode,
    this.favoriteId = '',
  }) : wholesaler = TextEditingController(text: wholesaler),
       location = TextEditingController(text: location);

  final TextEditingController wholesaler;
  final TextEditingController location;
  String paymentMode;
  String favoriteId;

  Data toData() => {
    'wholesaler': wholesaler.text.trim(),
    'location': location.text.trim(),
    'paymentMode': normalizeConveniencePaymentMode(paymentMode),
    if (favoriteId.trim().isNotEmpty) 'favoriteId': favoriteId.trim(),
  };

  void clearFavorite() => favoriteId = '';

  void dispose() {
    wholesaler.dispose();
    location.dispose();
  }
}

bool _hasWholesalerValue(Data row) =>
    textOf(row, 'wholesaler').trim().isNotEmpty ||
    textOf(row, 'location').trim().isNotEmpty;

bool _isBlankWholesalerRow(Data row) => !_hasWholesalerValue(row);

String _editablePaymentModeLabel(String value) =>
    switch (normalizeConveniencePaymentMode(value)) {
      conveniencePaymentModeAdvance => '대납 요청',
      conveniencePaymentModeDirect => '직접 결제',
      _ => '',
    };

String _summaryPaymentModeLabel(String value) =>
    switch (normalizeConveniencePaymentMode(value)) {
      conveniencePaymentModeAdvance => '대납 요청',
      conveniencePaymentModeDirect => '직접 결제',
      _ => '결제 방식 선택 필요',
    };

String? _wholesalerPaymentModeError(Iterable<Data> rows) {
  if (rows.any(
    (row) =>
        _hasWholesalerValue(row) &&
        normalizeConveniencePaymentMode(textOf(row, 'paymentMode')) ==
            conveniencePaymentModeReview,
  )) {
    return '도매처별 결제 방식을 대납 요청 또는 직접 결제로 선택해 주세요.';
  }
  return null;
}

List<Data> _mergeFavoriteWholesalers({
  required List<Data> currentRows,
  required List<Data> selectedRows,
}) {
  final existingRows = currentRows
      .where((row) => !_isBlankWholesalerRow(row))
      .map(convenienceWholesalerRowOf)
      .toList(growable: false);
  final additions = dedupeConvenienceWholesalers(selectedRows)
      .where(
        (row) => !existingRows.any(
          (existing) => sameConvenienceWholesaler(existing, row),
        ),
      )
      .toList(growable: false);
  final merged = <Data>[];
  var additionIndex = 0;
  for (final row in currentRows.take(maxRequestWholesalers)) {
    if (_isBlankWholesalerRow(row) && additionIndex < additions.length) {
      merged.add(additions[additionIndex++]);
      continue;
    }
    merged.add(Map<String, Object?>.from(row));
  }
  while (additionIndex < additions.length &&
      merged.length < maxRequestWholesalers) {
    merged.add(additions[additionIndex++]);
  }
  return merged.isEmpty ? [<String, Object?>{}] : merged;
}

List<Data> _proposalWholesalerRows(Data values) => convenienceWholesalerRows(
  values,
  preserveEmpty: false,
).where(_hasWholesalerValue).toList(growable: false);

List<String> _proposalWholesalerNames(Data values) {
  final rows = _proposalWholesalerRows(values);
  if (rows.isNotEmpty) {
    return rows
        .map((row) => textOf(row, 'wholesaler', '도매처'))
        .toList(growable: false);
  }
  final raw = values['wholesalerNames'];
  if (raw is List) {
    return raw
        .map((entry) => '$entry'.trim())
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);
  }
  final legacy = _wholesalerLabel(values, fallback: '').trim();
  return legacy.isEmpty ? const [] : [legacy];
}

String? _proposalWholesalerSummary(Data values) {
  final names = _proposalWholesalerNames(values);
  if (names.isEmpty) return null;
  return names.length == 1
      ? names.first
      : '${names.first} 외 ${names.length - 1}곳';
}

// 자동 선택된 삼촌·배송지·기본 수량은 주문서 작성 내용에 포함하지 않는다.
// 이전 형식의 초안에 남아 있는 상품·사진 등은 보존한다.
bool _hasDraftContent(Data values) =>
    requestWholesalers(values).any(_hasWholesalerValue) ||
    textOf(values, 'product').trim().isNotEmpty ||
    textOf(values, 'option').trim().isNotEmpty ||
    stringsOf(values, 'photos').isNotEmpty ||
    (nullableNumberOf(values, 'quantity') ?? 1) != 1;

String _wholesalerLabel(Data row, {String fallback = '도매처 요청'}) {
  final wholesaler = textOf(row, 'wholesaler').trim();
  final location = textOf(row, 'location').trim();
  if (wholesaler.isNotEmpty && location.isNotEmpty) {
    return '$wholesaler · $location';
  }
  if (wholesaler.isNotEmpty) return wholesaler;
  if (location.isNotEmpty) return location;
  return fallback;
}

String _wholesalerSubtitle(Data row) {
  final location = textOf(row, 'location').trim();
  final payment = conveniencePaymentModeLabel(textOf(row, 'paymentMode'));
  return location.isEmpty ? '결제 방식 · $payment' : '$location · 결제 방식 $payment';
}

String _detailAddress(String primary, String detail) {
  final left = primary.trim(), right = detail.trim();
  if (left.isEmpty) return right;
  if (right.isEmpty) return left;
  return '$left $right';
}

String _retailerShopName(Account? profile, RequestRecord request) {
  final businessName = profile?.s('businessName').trim() ?? '';
  if (businessName.isNotEmpty) return businessName;
  final receivingShop = request.s('receivingShop').trim();
  if (receivingShop.isNotEmpty) return receivingShop;
  final name = profile?.name.trim() ?? '';
  return name.isEmpty ? '소매업자' : name;
}

String _retailerContactName(Account? profile) {
  final contact = profile?.s('contact').trim() ?? '';
  if (contact.isNotEmpty) return contact;
  final name = profile?.name.trim() ?? '';
  return name.isEmpty ? '담당자 정보 없음' : name;
}

String? _requestAcceptedAt(
  AppServices app,
  String requestId,
  RequestRecord request,
) {
  final acceptedAt = request.s('acceptedAt').trim();
  if (acceptedAt.isNotEmpty) return acceptedAt;
  final events =
      app.workspace
          .records('events')
          .where(
            (event) =>
                event.s('requestId') == requestId &&
                event.s('title').startsWith('요청을 수락했어요'),
          )
          .toList()
        ..sort(
          (left, right) => left.s('createdAt').compareTo(right.s('createdAt')),
        );
  return events.firstOrNull?.s('createdAt');
}

bool _sameRetailerAddress(Account? profile, RequestRecord request) {
  final profileAddress = _detailAddress(
    profile?.s('address') ?? '',
    profile?.s('addressDetail') ?? '',
  );
  final requestAddress = _detailAddress(
    request.s('address'),
    request.s('addressDetail'),
  );
  return profileAddress == requestAddress;
}

ActionButton _waitingPrimary(String label) =>
    ActionButton(label, bottom: true, enabled: false, onPressed: () async {});

String _wholesalerDetailSubtitle(Data row) {
  final location = textOf(row, 'location').trim();
  final payment = _summaryPaymentModeLabel(textOf(row, 'paymentMode'));
  if (location.isEmpty) return payment;
  return '$location · $payment';
}

List<Widget> _summaryRows(List<({String label, String value})> rows) {
  final visible = rows
      .where((row) => row.value.trim().isNotEmpty)
      .toList(growable: false);
  if (visible.isEmpty) return const [];
  return [
    for (final row in visible)
      QuantityRow(row.label, row.value.trim(), leftRatio: 32),
  ];
}

List<Widget> _retailerDetailItems({
  required Account? profile,
  required RequestRecord request,
  required String timestampLabel,
  required String timestampValue,
}) {
  final shopName = _retailerShopName(profile, request);
  final contactName = _retailerContactName(profile);
  final phone = profile?.s('phone').trim() ?? '';
  final profileAddress = _detailAddress(
    profile?.s('address') ?? '',
    profile?.s('addressDetail') ?? '',
  );
  final requestAddress = _detailAddress(
    request.s('address'),
    request.s('addressDetail'),
  );
  final receivingShop = request.s('receivingShop').trim();
  final subtitle = [
    contactName,
    if (phone.isNotEmpty) phone,
  ].where((value) => value.trim().isNotEmpty).join(' · ');
  return [
    Item(shopName, subtitle: subtitle.isEmpty ? null : subtitle),
    ..._summaryRows([
      if (profileAddress.isNotEmpty) (label: '기본 주소', value: profileAddress),
      if (!_sameRetailerAddress(profile, request) && requestAddress.isNotEmpty)
        (label: '이번 요청 수령지', value: requestAddress),
      if (receivingShop.isNotEmpty && receivingShop != shopName)
        (label: '수령 상호', value: receivingShop),
      (label: timestampLabel, value: displayTime(timestampValue)),
    ]),
  ];
}

List<Widget> _wholesalerDetailItems(
  List<Data> wholesalers,
  RequestRecord request,
) {
  final items = <Widget>[
    for (var i = 0; i < wholesalers.length; i++)
      Item(
        textOf(wholesalers[i], 'wholesaler').trim().isEmpty
            ? '도매처 ${i + 1}'
            : textOf(wholesalers[i], 'wholesaler').trim(),
        subtitle: _wholesalerDetailSubtitle(wholesalers[i]),
      ),
  ];
  final note = request.s('note').trim();
  if (note.isNotEmpty) {
    items.add(Item('요청 메모', subtitle: note));
  }
  return items;
}

// 과거에 저장한 상품별 요청을 다시 열 때만 사용한다.
int _productQuantity(String input) {
  final value = int.tryParse(input.trim(), radix: 10);
  if (value == null || value < 1 || value > 2147483647) {
    throw const AppFailure('수량은 1개 이상 2,147,483,647개 이하의 정수로 입력해 주세요.');
  }
  return value;
}

class RequestEditor extends StatefulWidget {
  const RequestEditor({
    this.draftId,
    this.requestId,
    this.peerId,
    this.candidate,
    super.key,
  }) : assert(candidate == null || (requestId == null && draftId == null));
  final String? draftId, requestId, peerId;
  final OrderCandidate? candidate;
  @override
  State<RequestEditor> createState() => _RequestEditorState();
}

class _RequestEditorState extends State<RequestEditor> {
  final fields = <String, TextEditingController>{};
  final wholesalerFields = <_WholesalerFields>[];
  late String id;
  late Data initialData;
  String peer = '', operation = newId();
  List<String> photos = [];
  FormSaver? saver;
  TabSaveGuard? tabGuard;
  int version = 0;
  bool ready = false, leaving = false, savingToLeave = false;
  bool draftExists = false;
  bool get editing => widget.requestId != null;
  bool get imported => widget.candidate != null;
  bool get itemized => !imported && initialData['requestType'] == 'product';
  bool get manualWholesalers => !imported && !itemized;
  bool get autoSave => !editing && manualWholesalers;
  late final String owner;
  bool sending = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ready) return;
    ready = true;
    final app = AppScope.read(context);
    owner = app.session.current!.id;
    final candidate = widget.candidate;
    id = widget.requestId ?? widget.draftId ?? candidate?.id ?? newId();
    if (candidate != null) operation = candidate.operation;
    final data = editing
        ? app.workspace.request(id)?.data
        : app.workspace
              .records('drafts')
              .where((r) => r.id == id)
              .firstOrNull
              ?.data;
    // AI 검토는 원본이나 서버 초안으로 진행 중인 수정을 덮어쓰지 않는다.
    initialData = {...?(candidate?.pickup ?? data)};
    draftExists = !editing && data != null;
    peer = textOf(initialData, 'uncleId', widget.peerId ?? '');
    if (peer.isEmpty && app.workspace.partners.length == 1) {
      peer = app.workspace.partners.first.id;
    }
    photos = stringsOf(initialData, 'photos');
    version = numberOf(initialData, 'version');
    for (final e in {
      if (imported) 'market': '',
      if (!imported) ...{
        'product': '',
        'option': '',
        'quantity': itemized ? '' : '1',
      },
      if (itemized) ...{'address': '', 'addressDetail': '', 'note': ''},
    }.entries) {
      fields[e.key] = TextEditingController(
        text: initialData.containsKey(e.key)
            ? '${initialData[e.key]}'
            : e.value,
      );
    }
    final wholesalers =
        (editing
                ? resolvedRequestWholesalers(app.workspace, id, initialData)
                : resolvedDraftWholesalers(app.workspace, id, initialData))
            .take(maxRequestWholesalers)
            .toList();
    if (wholesalers.isEmpty) {
      wholesalerFields.add(_WholesalerFields());
    } else {
      for (final row in wholesalers) {
        wholesalerFields.add(
          _WholesalerFields(
            wholesaler: textOf(row, 'wholesaler'),
            location: textOf(row, 'location'),
            paymentMode: normalizeConveniencePaymentMode(
              textOf(row, 'paymentMode'),
            ),
            favoriteId: textOf(row, 'favoriteId'),
          ),
        );
      }
    }
    saver = FormSaver((values) async {
      // 저장과 비우기를 같은 큐에서 처리해야 진행 중인 저장이 빈 초안을
      // 다시 만들지 않는다. 실패 시 FormSaver의 재시도와 뒤로가기 보호를 쓴다.
      if (_hasDraftContent(values)) {
        await app.workspace.saveDraft(id, values);
        draftExists = true;
      } else if (draftExists) {
        await app.workspace.deleteDraft(id);
        draftExists = false;
      }
    });
    saver!.addListener(refresh);
    if (autoSave) {
      tabGuard = TabSaveScope.of(context);
      tabGuard?.save = flush;
    }
  }

  void refresh() {
    if (mounted) setState(() {});
  }

  FavoriteWholesalerRecord? favoriteForIndex(int index) {
    final app = AppScope.read(context);
    final favoriteId = wholesalerFields[index].favoriteId.trim();
    if (favoriteId.isNotEmpty) {
      return app.workspace.favoriteWholesalers
          .where((favorite) => favorite.id == favoriteId)
          .firstOrNull;
    }
    return app.workspace.favoriteWholesalerFor(
      wholesalerFields[index].toData(),
    );
  }

  void replaceWholesalerFields(List<Data> rows) {
    final previous = [...wholesalerFields];
    wholesalerFields
      ..clear()
      ..addAll(
        rows.isEmpty
            ? [_WholesalerFields()]
            : [
                for (final row in rows.take(maxRequestWholesalers))
                  _WholesalerFields(
                    wholesaler: textOf(row, 'wholesaler'),
                    location: textOf(row, 'location'),
                    paymentMode: normalizeConveniencePaymentMode(
                      textOf(row, 'paymentMode'),
                    ),
                    favoriteId: textOf(row, 'favoriteId'),
                  ),
              ],
      );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final row in previous) {
        row.dispose();
      }
    });
  }

  Future<void> chooseFavoriteWholesalers() async {
    final result = await openPage<List<Data>>(
      context,
      FavoriteWholesalerPicker(
        initialRows: wholesalerValues(preserveEmpty: false),
      ),
    );
    if (result == null || !mounted) return;
    final merged = _mergeFavoriteWholesalers(
      currentRows: wholesalerValues(preserveEmpty: true),
      selectedRows: result,
    );
    setState(() => replaceWholesalerFields(merged));
    changed();
  }

  Future<void> toggleFavorite(AppServices app, int index) async {
    final row = wholesalerFields[index];
    final data = row.toData();
    if (textOf(data, 'wholesaler').trim().isEmpty ||
        textOf(data, 'location').trim().isEmpty) {
      throw const AppFailure('도매처 이름과 위치를 먼저 입력해 주세요.');
    }
    final existing = favoriteForIndex(index);
    if (existing != null) {
      await app.workspace.deleteFavoriteWholesaler(existing.id);
      row.clearFavorite();
    } else {
      row.favoriteId = await app.workspace.upsertFavoriteWholesaler(data);
    }
    await app.workspace.saveFavoriteWholesalerCache(
      convenienceFavoriteCachePayload(
        app.workspace.favoriteWholesalers.map(
          (favorite) => favorite.toWholesalerData(),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  List<Data> wholesalerValues({required bool preserveEmpty}) {
    final rows = wholesalerFields
        .map((row) => row.toData())
        .take(maxRequestWholesalers)
        .toList();
    if (preserveEmpty) {
      return rows.isEmpty ? [<String, Object?>{}] : rows;
    }
    final filtered = rows.where(_hasWholesalerValue).toList();
    return filtered.isEmpty ? [<String, Object?>{}] : filtered;
  }

  Data values({bool preserveEmptyWholesalers = true}) {
    final current = AppScope.read(context).session.current!;
    final wholesalers = wholesalerValues(
      preserveEmpty: preserveEmptyWholesalers,
    );
    final first = wholesalers.firstOrNull ?? <String, Object?>{};
    String input(String key) => fields[key]!.text.trim();
    if (imported && input('market').isNotEmpty) {
      final location = textOf(first, 'location');
      if (!location.startsWith(input('market'))) {
        first['location'] = "${input('market')} $location";
      }
    }
    final destinationOverride = initialData['destinationOverride'] == true;
    final payload = <String, Object?>{
      'wholesalers': wholesalers,
      'wholesaler': textOf(first, 'wholesaler').trim(),
      'location': textOf(first, 'location').trim(),
      if (!imported) ...{
        'product': fields['product']!.text.trim(),
        'option': fields['option']!.text.trim(),
        'quantity': itemized
            ? _productQuantity(input('quantity'))
            : int.tryParse(fields['quantity']!.text) ?? 1,
      },
      'uncleId': peer,
      'photos': photos,
      'address': itemized
          ? input('address')
          : destinationOverride
          ? textOf(initialData, 'address', current.s('address'))
          : current.s('address'),
      'addressDetail': itemized
          ? input('addressDetail')
          : destinationOverride
          ? textOf(initialData, 'addressDetail', current.s('addressDetail'))
          : current.s('addressDetail'),
      'note': itemized ? input('note') : current.s('deliveryNote'),
    };
    for (final key in const [
      'receivingShop',
      'destinationOverride',
      'roundLabel',
    ]) {
      if (initialData.containsKey(key)) {
        payload[key] = initialData[key];
      }
    }
    if (itemized || (editing && !isWholesalerOnlyRequest(initialData))) {
      if (initialData.containsKey('requestType')) {
        payload['requestType'] = initialData['requestType'];
      }
    } else {
      payload['requestType'] = 'wholesaler';
    }
    return payload;
  }

  void changed() {
    // AI 주문서는 확인 전까지 초안으로 저장하지 않는다. 목록을 다시 열어도
    // 같은 원본 행의 입력 내용과 담당자 선택만 세션 안에서 복원한다.
    if (widget.candidate case final candidate?) {
      candidate.pickup.addAll({
        ...wholesalerFields.first.toData(),
        'market': fields['market']!.text.trim(),
        'uncleId': peer,
      });
    } else if (autoSave) {
      saver!.change(values());
    }
    setState(() {});
  }

  void addWholesaler() {
    if (wholesalerFields.length >= maxRequestWholesalers) return;
    wholesalerFields.add(_WholesalerFields());
    changed();
  }

  void removeWholesaler(int index) {
    if (wholesalerFields.length <= 1) return;
    final removed = wholesalerFields.removeAt(index);
    changed();
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
  }

  Future<void> leave() async {
    if (leaving || savingToLeave || sending) return;
    savingToLeave = true;
    try {
      if (autoSave) {
        try {
          await flush();
        } catch (_) {
          return;
        }
      }
      if (mounted) {
        setState(() => leaving = true);
        Navigator.pop(context);
      }
    } finally {
      savingToLeave = false;
    }
  }

  Future<void> flush() async {
    saver!.change(values());
    await saver!.flush();
  }

  @override
  void dispose() {
    if (tabGuard?.save == flush) tabGuard?.save = null;
    saver?.removeListener(refresh);
    for (final c in fields.values) {
      c.dispose();
    }
    for (final row in wholesalerFields) {
      row.dispose();
    }
    super.dispose();
  }

  String? draftStatusText() =>
      saver!.error ??
      (saver!.saving ? '저장 중…' : (draftExists ? '초안 저장됨' : null));

  String requestSummary(Account? selected, Data payload) {
    final lines = <String>['담당: ${selected?.name ?? '미선택'}'];
    final wholesalers = requestWholesalers(
      payload,
    ).where(_hasWholesalerValue).toList();
    for (var i = 0; i < wholesalers.length; i++) {
      lines.add(
        '도매처 ${i + 1}: ${_wholesalerLabel(wholesalers[i], fallback: '미입력')} (${_summaryPaymentModeLabel(textOf(wholesalers[i], 'paymentMode'))})',
      );
    }
    if (widget.candidate?.overlaps == true) {
      lines.add('다른 행과 겹칠 수 있어요. 이미 요청한 도매처인지 확인해 주세요.');
    }
    if (itemized) {
      lines.addAll([
        "${payload['product']} · ${payload['option']} · ${payload['quantity']}개",
        "수령지: ${payload['address']} ${payload['addressDetail']}",
        if (textOf(payload, 'note').isNotEmpty) textOf(payload, 'note'),
      ]);
    }
    return lines.join('\n');
  }

  String? get wholesalerError {
    final rows = wholesalerValues(
      preserveEmpty: false,
    ).where(_hasWholesalerValue).toList();
    if (rows.isEmpty) return '도매처를 한 곳 이상 입력해 주세요.';
    if (rows.any((row) => textOf(row, 'wholesaler').trim().isEmpty)) {
      return '도매처 이름을 입력해 주세요.';
    }
    if (rows.any((row) => textOf(row, 'location').trim().isEmpty)) {
      return '도매처 위치를 입력해 주세요.';
    }
    final paymentError = _wholesalerPaymentModeError(rows);
    if (paymentError != null) return paymentError;
    return null;
  }

  Future<void> submit(AppServices app, Account? selected) async {
    if (sending || leaving) return;
    if (itemized) {
      for (final entry in const {
        'product': '상품명',
        'option': '옵션',
        'address': '수령지',
        'addressDetail': '상세주소',
      }.entries) {
        if (fields[entry.key]!.text.trim().isEmpty) {
          throw AppFailure('${entry.value} 항목을 입력해 주세요.');
        }
      }
    }
    if (selected == null || peer.isEmpty) {
      throw const AppFailure('담당 사입삼촌을 선택해 주세요.');
    }
    if (wholesalerError != null) throw AppFailure(wholesalerError!);
    if (autoSave) {
      saver!.change(values());
      await saver!.flush();
    }
    if (!mounted) return;
    final payload = values(preserveEmptyWholesalers: false);
    final warnedOverlap = widget.candidate?.overlaps == true;
    final confirmed = await confirm(
      context,
      editing ? '이 내용으로 수정할까요?' : '요청을 보낼까요?',
      requestSummary(selected, payload),
    );
    if (!confirmed || !mounted) return;
    if (!warnedOverlap && widget.candidate?.overlaps == true) {
      throw const AppFailure('확인 중에 겹치는 도매처가 발견됐어요. 원본을 다시 확인해 주세요.');
    }
    void checkOwner() {
      final current = app.session.current;
      if (current == null ||
          current.id != owner ||
          current.role != AppRole.retailer ||
          !current.complete ||
          current.b('deletionPending')) {
        throw const AppFailure('계정이 변경됐어요. 다시 로그인해 주세요.');
      }
    }

    checkOwner();
    setState(() => sending = true);
    try {
      if (editing) {
        await app.workspace.updateRequest(id, payload, version, operation);
      } else {
        if (imported || itemized) {
          // AI 검토와 과거 상품 요청은 최종 확인한 내용만 저장한다.
          await app.workspace.saveDraft(id, payload);
        } else {
          saver!.change(payload);
          await saver!.flush();
        }
        if (!mounted) return;
        checkOwner();
        await app.workspace.sendDraft(id, operation);
        widget.candidate?.sent = true;
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
    if (!mounted) return;
    setState(() => leaving = true);
    Navigator.of(context).pushReplacement(
      appPageRoute<void>(builder: (context) => RequestDetailPage(id)),
    );
  }

  Future<void> choosePeer() async {
    final result = await openPage<String>(
      context,
      RequestPartnerPicker(selectedId: peer),
    );
    if (result != null && mounted) {
      peer = result;
      changed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final selected = app.workspace.partners
        .where((a) => a.id == peer)
        .firstOrNull;
    final draftStatus = draftStatusText();
    return PopScope(
      // iOS는 canPop이 false이면 제스처 콜백도 호출하지 않는다.
      // 자동저장이 끝난 초안은 바로 돌아가고, 미저장/실패 상태는 보존한다.
      canPop:
          !sending &&
          (leaving ||
              !autoSave ||
              (!saver!.saving &&
                  saver!.pending == null &&
                  saver!.error == null)),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) leave();
      },
      child: PageFrame(
        title: editing
            ? '요청 내용 수정'
            : imported
            ? '도매처 요청 검토'
            : itemized
            ? '상품 요청 검토'
            : '새 사입 요청',
        showHeaderDivider: false,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ActionButton(
              editing ? '수정 내용 확인' : '요청 내용 확인',
              bottom: true,
              hasPaddingBottom: false,
              onPressed: () => submit(app, selected),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: TdsTextButton(
                size: TdsTextButtonSize.small,
                colorToken: 'grey700',
                onPressed: leave,
                child: Text(
                  !autoSave || !_hasDraftContent(values())
                      ? '닫기'
                      : '초안 저장 후 닫기',
                ),
              ),
            ),
          ],
        ),
        children: [
          if (widget.candidate case final candidate?) ...[
            Info(candidate.evidence),
            ListenableBuilder(
              listenable: app.summaryHistory,
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final reason in candidate.reasons)
                    Info(reason, error: true),
                ],
              ),
            ),
          ],
          if (itemized) ...[
            const Section('상품 정보'),
            Field('상품명', controller: fields['product']!),
            Field(
              '옵션',
              controller: fields['option']!,
              placeholder: '색상 / 사이즈 또는 옵션 없음',
            ),
            Field('요청 수량', controller: fields['quantity']!, numeric: true),
            const Section('수령 정보'),
            Field('수령지', controller: fields['address']!),
            Field('상세주소', controller: fields['addressDetail']!),
            Field('요청 메모', controller: fields['note']!, multiline: true),
          ],
          const Section('담당 사입삼촌'),
          if (selected == null)
            FigmaSurface(
              children: [
                Item(
                  '사입삼촌을 선택해 주세요',
                  leading: const FigmaIcon('person'),
                  onTap: editing ? null : choosePeer,
                ),
              ],
            )
          else
            RequestPartnerCard(
              account: selected,
              selected: true,
              onPressed: editing ? null : choosePeer,
            ),
          if (selected != null && !editing)
            Inset(
              child: TdsTextButton(
                size: TdsTextButtonSize.small,
                onPressed: choosePeer,
                child: const Text('담당 삼촌 변경'),
              ),
            ),
          const Section('도매처'),
          if (imported)
            Field(
              '시장',
              controller: fields['market']!,
              onChanged: (_) => changed(),
            ),
          if (manualWholesalers)
            ProfileInputTheme(
              child: FigmaSurface(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  Item(
                    '즐겨찾기 도매처 불러오기',
                    leading: const FigmaIcon('favorite'),
                    subtitle: '입력한 내용은 유지하고, 빈 칸만 채워요.',
                    onTap: chooseFavoriteWholesalers,
                  ),
                ],
              ),
            ),
          ProfileInputTheme(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < wholesalerFields.length; i++)
                  Builder(
                    builder: (context) {
                      final favorite = favoriteForIndex(i);
                      final paymentLabel = _editablePaymentModeLabel(
                        wholesalerFields[i].paymentMode,
                      );
                      final headerSubtitle = [
                        if (favorite != null) '즐겨찾기 저장됨',
                        if (paymentLabel.isNotEmpty) paymentLabel,
                      ].join(' · ');
                      return FigmaSurface(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        children: [
                          Item(
                            '도매처 ${i + 1}',
                            subtitle: headerSubtitle.isEmpty
                                ? null
                                : headerSubtitle,
                            verticalPadding: TdsListRowVerticalPadding.small,
                          ),
                          Field(
                            '도매처 이름',
                            key: ValueKey(wholesalerFields[i].wholesaler),
                            controller: wholesalerFields[i].wholesaler,
                            verticalPadding: 4,
                            onChanged: (_) {
                              wholesalerFields[i].clearFavorite();
                              changed();
                            },
                          ),
                          Field(
                            '위치',
                            key: ValueKey(wholesalerFields[i].location),
                            controller: wholesalerFields[i].location,
                            verticalPadding: 4,
                            placeholder: imported
                                ? '예: 2층 A-18'
                                : '예: 디오트 2층 A-18',
                            onChanged: (_) {
                              wholesalerFields[i].clearFavorite();
                              changed();
                            },
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                            child: Builder(
                              builder: (context) => TdsText(
                                '도매처별 결제 방식',
                                typography: TdsTypography.t7,
                                color: TdsTheme.of(context).color('grey600'),
                              ),
                            ),
                          ),
                          Choices(
                            options: const ['대납 요청', '직접 결제'],
                            value: paymentLabel,
                            onChanged: (next) {
                              wholesalerFields[i]
                                ..paymentMode =
                                    conveniencePaymentModeValueFromLabel(next)
                                ..clearFavorite();
                              changed();
                            },
                            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                          ),
                          if (manualWholesalers)
                            ActionButton(
                              favorite == null ? '이 도매처 즐겨찾기 저장' : '즐겨찾기에서 삭제',
                              key: ValueKey(wholesalerFields[i]),
                              icon: favorite == null
                                  ? 'unfavorite'
                                  : 'favorite',
                              weak: true,
                              onPressed: () => toggleFavorite(app, i),
                            ),
                          if (wholesalerFields.length > 1)
                            Inset(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 4,
                              ),
                              child: TdsTextButton(
                                size: TdsTextButtonSize.small,
                                colorToken: 'red400',
                                onPressed: () => removeWholesaler(i),
                                child: const Text('이 도매처 삭제'),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
          if (manualWholesalers &&
              wholesalerFields.length < maxRequestWholesalers)
            ActionButton(
              '도매처 추가 (${wholesalerFields.length}/$maxRequestWholesalers)',
              icon: 'plus',
              weak: true,
              onPressed: addWholesaler,
            )
          else if (manualWholesalers)
            const Info('도매처는 최대 10곳까지 입력할 수 있어요.'),
          if (autoSave && draftStatus != null)
            Info(draftStatus, error: saver!.error != null),
          if (saver!.error != null)
            ActionButton(
              '초안 저장 다시 시도',
              weak: true,
              onPressed: () => saver!.flush(),
            ),
        ],
      ),
    );
  }
}

class RequestHub extends StatelessWidget {
  const RequestHub({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        drafts = app.workspace.records('drafts'),
        recent = app.workspace.records('requests').take(10);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ActionButton(
          '새로 작성',
          icon: 'plus',
          onPressed: () => openPage(context, const RequestEditor()),
        ),
        const Section('작성 중'),
        if (drafts.isEmpty) const EmptyState.titleOnly('작성 중인 요청이 없어요'),
        for (final d in drafts) ...[
          Item(
            requestTitle(d.data),
            leading: FigmaIcon(
              isWholesalerOnlyRequest(d.data) ? 'store' : 'shirt',
            ),
            subtitle: displayTime(d.s('updatedAt')),
            onTap: () => openPage(context, RequestEditor(draftId: d.id)),
          ),
          TdsTheme(
            data: TdsTheme.of(
              context,
            ).copyWith(primary: TdsTheme.of(context).color('red400')),
            child: ActionButton(
              '초안 삭제',
              weak: true,
              onPressed: () async {
                if (await confirm(
                  context,
                  '초안을 삭제할까요?',
                  '아직 전송하지 않은 요청이에요. 상대방에게는 영향이 없어요.',
                )) {
                  await app.workspace.deleteDraft(d.id);
                }
              },
            ),
          ),
        ],
        if (recent.isNotEmpty) const Section('이전 요청으로 다시 작성'),
        for (final r in recent) ...[
          RequestCard(
            RequestRecord(r.id, r.data),
            onTap: () => openPage(context, RequestDetailPage(r.id)),
          ),
          ActionButton(
            '다시 작성',
            icon: 'copy',
            weak: true,
            onPressed: () async {
              final id = await app.workspace.repeatRequest(r.id);
              if (context.mounted) {
                await openPage(context, RequestEditor(draftId: id));
              }
            },
          ),
        ],
      ],
    );
  }
}

class RequestDetailPage extends StatelessWidget {
  const RequestDetailPage(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), r = app.workspace.request(id);
    if (r == null) {
      return const PageFrame(
        title: '요청 상세',
        children: [EmptyState('요청을 열 수 없어요', '현재 계정이 참여한 요청인지 확인해 주세요.')],
      );
    }
    final wholesalerOnly = isWholesalerOnlyRequest(r.data);
    final currentId = app.session.current?.id;
    // 본인 완료 확인 이후에는 모든 진입 경로에서 청구 단계로 바로 이어진다.
    if (wholesalerOnly &&
        ['accepted', 'completed'].contains(r.s('status')) &&
        ((currentId == r.s('uncleId') && r.unclePurchaseComplete) ||
            (currentId == r.s('retailerId') && r.retailerReceiptConfirmed))) {
      return OrderInvoicePage(requestId: id);
    }
    final wholesalers = resolvedRequestWholesalers(
      app.workspace,
      id,
      r.data,
    ).where(_hasWholesalerValue).toList();
    final retailer = app.session.current!.id == r.s('retailerId'),
        peer = r.s(retailer ? 'uncleId' : 'retailerId');
    final role = retailer ? AppRole.retailer : AppRole.uncle;
    final stageLabel = r.stageLabelFor(role);
    final invoiceIds = r.list('paymentInvoiceIds');
    final deliveries = app.workspace
        .records('deliveries')
        .where((d) => d.s('requestId') == id);
    final proposals = app.workspace
        .records('proposals')
        .where((p) => p.s('requestId') == id);
    // 받은 변경 제안만 앞으로 옮긴다. 과거 제안과 본인이 보낸 제안은
    // 기존 이력 및 철회 동작을 그대로 사용한다.
    final partner = app.workspace.profile(peer);
    final incomingChange =
        retailer && wholesalerOnly && r.s('status') == 'accepted'
        ? proposals
              .where(
                (p) =>
                    p.id == r.s('proposalId') &&
                    p.s('proposerId') == peer &&
                    p.s('kind') == 'change' &&
                    p.s('status') == 'pending',
              )
              .firstOrNull
        : null;
    final issues = app.workspace
        .records('issues')
        .where((i) => i.s('requestId') == id);
    final awaiting = deliveries
        .where((d) => !d.b('receiptRecorded'))
        .firstOrNull;
    final completionComplete = r.receiptComplete;
    final canConfirmCompletion =
        wholesalerOnly &&
        r.s('status') == 'accepted' &&
        !r.needsReply &&
        r.n('held') == 0 &&
        r.n('openIssues') == 0 &&
        r.s('proposalId').isEmpty;
    final actorHasConfirmed = switch (role) {
      AppRole.retailer => r.retailerReceiptConfirmed,
      AppRole.uncle => r.unclePurchaseComplete,
    };
    final completionHint = r.completionHintFor(role);
    final uncleWholesalerDetail =
        wholesalerOnly &&
        !retailer &&
        ['pending', 'accepted'].contains(r.s('status'));
    final retailerProfile = app.workspace.profile(r.s('retailerId'));
    final retailerShopName = _retailerShopName(retailerProfile, r);
    final acceptedAt = _requestAcceptedAt(app, id, r);
    final primary =
        completionComplete &&
            ((!retailer && wholesalerOnly) || invoiceIds.isNotEmpty)
        ? ActionButton(
            retailer
                ? '청구서 확인·입금하기'
                : invoiceIds.isEmpty
                ? '청구서 작성'
                : '청구서 보기',
            bottom: true,
            onPressed: () => openPage(context, OrderInvoicePage(requestId: id)),
          )
        : canConfirmCompletion && actorHasConfirmed
        ? _waitingPrimary(completionHint)
        : canConfirmCompletion && !retailer
        ? ActionButton(
            '사입 완료',
            bottom: true,
            onPressed: () async {
              if (!await confirm(
                context,
                '사입을 모두 마치셨나요?',
                '도매처 결제와 전달 준비가 끝났다면 사입 완료로 기록해 주세요. 바로 청구서를 작성하고, 소매업자가 수령 완료를 확인하면 발행할 수 있어요.',
              )) {
                return;
              }
              await app.workspace.workflow('wf.billing.completeOrderPurchase', {
                'requestId': id,
                'version': r.version,
              }, 'order-purchase:$id:${r.version}');
            },
          )
        : canConfirmCompletion && retailer
        ? ActionButton(
            '수령 완료',
            bottom: true,
            onPressed: () async {
              if (!await confirm(
                context,
                '상품을 모두 수령하셨나요?',
                '이 주문의 상품을 모두 받았다면 수령을 완료해 주세요. 이후에는 사입삼촌의 청구서를 기다리면 돼요.',
              )) {
                return;
              }
              await app.workspace.workflow('wf.billing.completeOrderReceipt', {
                'requestId': id,
                'version': r.version,
              }, 'order-receipt:$id:${r.version}');
            },
          )
        : wholesalerOnly && r.s('status') == 'accepted'
        ? _waitingPrimary('재확인 내용을 먼저 처리해 주세요')
        : !r.ended && !retailer && r.s('status') == 'pending'
        ? ActionButton(
            '요청 수락',
            bottom: true,
            onPressed: () async {
              if (await confirm(
                context,
                '요청을 수락할까요?',
                wholesalerOnly ? '도매처와 담당 정보를 확인했어요.' : '상품·수량·도매처·배송지를 확인했어요.',
              )) {
                await app.workspace.act(id, 'accept', {}, r.version, newId());
              }
            },
          )
        : !r.ended && !retailer && r.s('status') == 'accepted'
        ? ActionButton(
            '이번 추가 확보 입력',
            bottom: true,
            onPressed: () => openPage(context, RequestActionPage(id, 'result')),
          )
        : !r.ended && retailer && r.needsReply
        ? ActionButton(
            '미송 ${r.backorder}장 답변하기',
            bottom: true,
            onPressed: () => openPage(context, BackorderReplyPage(id)),
          )
        : retailer && awaiting != null
        ? ActionButton(
            '이번 전달분 수령 확인',
            bottom: true,
            onPressed: () => openPage(
              context,
              RequestActionPage(id, 'receive', deliveryId: awaiting.id),
            ),
          )
        : null;

    final detailInfo = completionHint.isNotEmpty
        ? completionHint
        : retailer && r.needsReply
        ? '남은 미송 ${r.backorder}장을 결정해 주세요'
        : canConfirmCompletion && !completionComplete
        ? (retailer ? '상품을 모두 받았다면 수령 완료를 눌러 주세요.' : '사입을 마쳤다면 사입 완료를 눌러 주세요.')
        : r.s('status') == 'pending'
        ? (retailer ? '사입삼촌의 확인을 기다려요' : '새 사입 요청을 확인해 주세요')
        : r.delivered > r.received
        ? '받은 상품을 확인해 주세요'
        : completionComplete
        ? (r.paymentComplete
              ? r.paymentLabel
              : invoiceIds.isNotEmpty
              ? '청구서에서 금액과 입금 정보를 확인해 주세요.'
              : retailer
              ? '사입 완료와 수령 완료가 확인됐어요. 사입삼촌의 청구서를 기다려 주세요.'
              : '사입 완료와 수령 완료가 확인됐어요. 상품값과 배송비를 청구해 주세요.')
        : r.ended
        ? '요청 처리를 마쳤어요'
        : '사입 진행 상황을 확인해요';

    if (uncleWholesalerDetail) {
      final retailerItems = _retailerDetailItems(
        profile: retailerProfile,
        request: r,
        timestampLabel: r.s('status') == 'pending' ? '요청 시각' : '수락 시각',
        timestampValue: r.s('status') == 'pending'
            ? r.s('createdAt')
            : (acceptedAt ?? '수락 기록을 확인할 수 없어요'),
      );
      final wholesalerItems = _wholesalerDetailItems(wholesalers, r);
      return PageFrame(
        title:
            '$retailerShopName님의 ${r.s('status') == 'pending' ? '사입 요청' : '사입'}',
        navigationSubtitle: stageLabel,
        bottom: primary,
        children: [
          if (r.s('status') == 'pending') ...[
            const Section('소매업자 정보'),
            FigmaSurface(children: retailerItems),
            Info(detailInfo),
            const Section('도매처 정보'),
            FigmaSurface(children: wholesalerItems),
          ] else ...[
            const Section('도매처 정보'),
            FigmaSurface(children: wholesalerItems),
            const Section('소매업자 정보'),
            FigmaSurface(children: retailerItems),
            Info(detailInfo),
          ],
          if (completionComplete) ...[
            const Section('입금·정산'),
            FigmaSurface(
              children: [
                const QuantityRow('입금 은행', platformBankName),
                const PlatformBankAccount(),
                const QuantityRow('예금주', platformBankHolder),
                Info(
                  r.b('platformPayoutComplete')
                      ? '사입삼촌 지급 완료'
                      : r.b('paymentConfirmed')
                      ? '운영 입금 확인 · 사입삼촌 지급 대기'
                      : r.paymentComplete
                      ? '송금 신고 완료 · 운영 확인 대기'
                      : invoiceIds.isEmpty
                      ? '수령한 주문의 상품값과 배송비를 입력해 청구서를 발행해 주세요.'
                      : '청구서에서 금액을 확인하고 입금 후 송금 알림을 남겨 주세요.',
                ),
                if (invoiceIds.isEmpty)
                  Item(
                    '청구서 작성',
                    onTap: () =>
                        openPage(context, OrderInvoicePage(requestId: id)),
                  ),
                for (final invoiceId in invoiceIds)
                  Item(
                    '청구·입금 현황 보기',
                    onTap: () => openPage(
                      context,
                      InvoiceDetailPage(invoiceId: invoiceId),
                    ),
                  ),
              ],
            ),
          ],
          const Section('요청 관리'),
          FigmaSurface(
            children: [
              Item(
                '채팅 열기',
                leading: const FigmaIcon('chat'),
                onTap: () => openPage(context, ChatPage(peer, requestId: id)),
              ),
              if (!r.ended && r.s('status') == 'pending')
                Item(
                  '요청 거절',
                  leading: const FigmaIcon('x_circle'),
                  onTap: () =>
                      openPage(context, RequestActionPage(id, 'reject')),
                ),
              if (!r.ended && r.s('status') == 'accepted') ...[
                Item(
                  '상품수량배송지 변경 협의',
                  leading: const FigmaIcon('pencil'),
                  subtitle: r.s('proposalId').isEmpty
                      ? null
                      : '진행 중인 협의를 먼저 확인해 주세요',
                  onTap: r.s('proposalId').isEmpty
                      ? () => openPage(context, ProposalPage(id, 'change'))
                      : null,
                ),
                Item(
                  '취소 협의',
                  leading: const FigmaIcon('x_circle'),
                  subtitle: r.s('proposalId').isEmpty
                      ? null
                      : '진행 중인 협의를 먼저 확인해 주세요',
                  onTap: r.s('proposalId').isEmpty
                      ? () => openPage(context, ProposalPage(id, 'cancel'))
                      : null,
                ),
              ],
            ],
          ),
          if (proposals.isNotEmpty) const Section('변경·취소·정정'),
          for (final p in proposals) ProposalCard(p),
          if (issues.isNotEmpty) const Section('문제와 조치'),
          for (final issue in issues) IssueCard(issue),
        ],
      );
    }
    final cardPadding = EdgeInsets.symmetric(
      vertical: incomingChange == null ? 12 : 6,
    );
    Widget section(String title) => incomingChange == null
        ? Section(title)
        : Section(title, padding: const EdgeInsets.fromLTRB(20, 12, 20, 2));

    return PageFrame(
      title: '사입 요청 상세',
      navigationSubtitle: incomingChange == null ? stageLabel : null,
      bottom: incomingChange == null ? primary : null,
      children: [
        if (incomingChange != null) ...[
          PageHeading(
            '삼촌이 변경을 요청했어요',
            eyebrow: displayTime(r.s('createdAt')),
            description: '재확인 내용을 먼저 처리해주세요.',
          ),
          const Section('변경·취소·정정', padding: EdgeInsets.fromLTRB(20, 0, 20, 2)),
          ProposalCard(incomingChange, highlightChange: true),
          section('삼촌 정보'),
          FigmaSurface(
            padding: cardPadding,
            children: [
              Item(
                partner?.name ?? '담당 사입삼촌',
                leading: partner == null
                    ? const FigmaIcon('person', size: 40)
                    : ProfileAvatar(partner),
                subtitle: '사입삼촌',
                onTap: () => openPage(context, PartnerPage(peer)),
              ),
            ],
          ),
        ] else ...[
          FigmaSurface(
            children: [
              Inset(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusBadge(
                      stageLabel,
                      attention: r.needsReply || r.n('openIssues') > 0,
                    ),
                    TdsText(
                      displayTime(r.s('createdAt')),
                      typography: TdsTypography.t7,
                      color: TdsTheme.of(context).color('grey600'),
                    ),
                  ],
                ),
              ),
              Item(
                app.workspace.profile(peer)?.name ?? '거래처',
                leading: const FigmaIcon('store'),
                subtitle: retailer ? '담당 사입삼촌' : '요청한 소매업자',
                onTap: () => openPage(context, PartnerPage(peer)),
              ),
            ],
          ),
          Info(detailInfo),
        ],
        if (r.s('requestType') == 'product')
          FigmaSurface(
            children: [
              Item(
                r.s('product'),
                subtitle: "${r.s('option')} · ${r.quantity}개",
              ),
              if (wholesalers.isNotEmpty)
                Item(
                  '결제 방식',
                  subtitle: _summaryPaymentModeLabel(
                    textOf(wholesalers.first, 'paymentMode'),
                  ),
                ),
            ],
          ),
        if (completionComplete) ...[
          const Section('입금·정산'),
          FigmaSurface(
            children: [
              const QuantityRow('입금 은행', platformBankName),
              const PlatformBankAccount(),
              const QuantityRow('예금주', platformBankHolder),
              Info(
                r.b('platformPayoutComplete')
                    ? '사입삼촌 지급 완료'
                    : r.b('paymentConfirmed')
                    ? '운영 입금 확인 · 사입삼촌 지급 대기'
                    : r.paymentComplete
                    ? '송금 신고 완료 · 운영 확인 대기'
                    : invoiceIds.isEmpty
                    ? retailer
                          ? '청구서 발행을 기다리고 있어요. 청구 금액 확인 후 입금해 주세요.'
                          : '수령한 주문의 상품값과 배송비를 입력해 청구서를 발행해 주세요.'
                    : '청구서에서 금액을 확인하고 입금 후 송금 알림을 남겨 주세요.',
              ),
              if (!retailer && wholesalerOnly && invoiceIds.isEmpty)
                Item(
                  '청구서 작성',
                  onTap: () =>
                      openPage(context, OrderInvoicePage(requestId: id)),
                ),
              for (final invoiceId in invoiceIds)
                Item(
                  retailer ? '청구 금액 확인·입금하기' : '청구·입금 현황 보기',
                  onTap: () => openPage(
                    context,
                    InvoiceDetailPage(invoiceId: invoiceId),
                  ),
                ),
            ],
          ),
        ],
        if (!wholesalerOnly)
          FigmaSurface(
            children: [
              LayoutBuilder(
                builder: (context, constraints) => Wrap(
                  children: [
                    for (final metric in {
                      '누적 확보': r.acquired,
                      '전달 대기': r.available,
                      '누적 전달': r.delivered,
                      r.b('resultShared') ? '남은 미송' : '미확인 수량': r.remaining,
                    }.entries)
                      SizedBox(
                        width: constraints.maxWidth / 2,
                        child: TdsListRow(
                          contents: TdsListRowTexts(
                            type: TdsListRowTextType.row2TypeD,
                            top: Text(metric.key),
                            bottom: Text('${metric.value}장'),
                            topProps: const TdsListRowTextStyle(
                              typography: TdsTypography.t7,
                            ),
                            bottomProps: TdsListRowTextStyle(
                              typography: TdsTypography.t3,
                              fontWeight: TdsFontWeight.bold,
                              color: TdsTheme.of(context).color('grey900'),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (r.cancelled > 0) QuantityRow('취소', '${r.cancelled}장'),
              if (r.n('held') > 0) QuantityRow('처리 보류', '${r.n('held')}장'),
            ],
          ),
        if (r.s('recheck').isNotEmpty && r.backorder > 0)
          FigmaSurface(
            tinted: true,
            children: [
              Item(
                '${r.s('recheck')} 미송 재확인',
                subtitle: r.needsReply
                    ? '확보한 상품은 먼저 전달할 수 있어요. 남은 미송의 처리 방법을 답변해 주세요.'
                    : '남은 미송은 재확인일에 다시 확인해요.',
              ),
            ],
          ),
        section('도매처 정보'),
        FigmaSurface(
          padding: cardPadding,
          children: [
            if (wholesalerOnly)
              for (var i = 0; i < wholesalers.length; i++)
                Item(
                  textOf(wholesalers[i], 'wholesaler').trim().isEmpty
                      ? '도매처 ${i + 1}'
                      : textOf(wholesalers[i], 'wholesaler').trim(),
                  leading: incomingChange == null
                      ? null
                      : const FigmaIcon('store', size: 36),
                  subtitle: _wholesalerSubtitle(wholesalers[i]),
                  onTap: incomingChange == null
                      ? null
                      : () => openPage(
                          context,
                          PageFrame(
                            title: '도매처 정보',
                            children: [
                              FigmaSurface(
                                children: _wholesalerDetailItems([
                                  wholesalers[i],
                                ], r),
                              ),
                            ],
                          ),
                        ),
                )
            else ...[
              Item(
                r.s('wholesaler').trim().isEmpty ? '사입할 곳' : r.s('wholesaler'),
                subtitle: r.s('location').trim().isEmpty
                    ? null
                    : r.s('location'),
              ),
              ..._summaryRows([
                (
                  label: '이번 요청 수령지',
                  value: '${r.s('address')} ${r.s('addressDetail')}'.trim(),
                ),
                if (r.s('receivingShop').isNotEmpty)
                  (label: '수령 상호', value: r.s('receivingShop')),
                if (r.b('destinationOverride'))
                  (label: '수령지 변경', value: '기본 배송지 대신 요청서에 입력한 수령지를 사용해요.'),
                if (r.s('roundLabel').isNotEmpty)
                  (label: '영업 회차', value: r.s('roundLabel')),
              ]),
            ],
            if (r.s('note').isNotEmpty) Item('요청사항', subtitle: r.s('note')),
          ],
        ),
        section('요청 관리'),
        FigmaSurface(
          padding: cardPadding,
          children: [
            Item(
              '관련 채팅 열기',
              leading: const FigmaIcon('chat'),
              onTap: () => openPage(context, ChatPage(peer, requestId: id)),
            ),
            if (!r.ended) ...[
              if (!retailer && r.s('status') == 'pending') ...[
                Item(
                  '요청 거절',
                  leading: const FigmaIcon('x_circle'),
                  onTap: () =>
                      openPage(context, RequestActionPage(id, 'reject')),
                ),
              ],
              if (retailer && r.s('status') == 'pending') ...[
                Item(
                  '내용 수정',
                  leading: const FigmaIcon('pencil'),
                  onTap: () => openPage(context, RequestEditor(requestId: id)),
                ),
                ActionButton(
                  '요청 취소',
                  weak: true,
                  danger: true,
                  onPressed: () async {
                    if (await confirm(
                      context,
                      '요청을 취소할까요?',
                      '취소하면 상대방이 수락할 수 없어요.',
                    )) {
                      await app.workspace.act(
                        id,
                        'cancel',
                        {},
                        r.version,
                        newId(),
                      );
                    }
                  },
                ),
              ],
              if (r.s('status') == 'accepted') ...[
                if (!retailer && r.s('proposalId').isEmpty)
                  Item(
                    '확보 수량 정정',
                    leading: const FigmaIcon('refresh'),
                    onTap: () =>
                        openPage(context, ProposalPage(id, 'correction')),
                  ),
                if (r.s('proposalId').isEmpty) ...[
                  Item(
                    '도매처·수령지 변경 협의',
                    leading: const FigmaIcon('pencil'),
                    onTap: () => openPage(context, ProposalPage(id, 'change')),
                  ),
                  Item(
                    '취소 협의',
                    leading: const FigmaIcon('x_circle'),
                    onTap: () => openPage(context, ProposalPage(id, 'cancel')),
                  ),
                ],
              ],
            ],
            if (retailer &&
                !['pending', 'cancelled', 'rejected'].contains(r.s('status')))
              Item(
                '문제 알리기',
                leading: const FigmaIcon('bell'),
                onTap: () => openPage(context, RequestActionPage(id, 'issue')),
              ),
            if (!retailer && r.s('status') == 'accepted')
              Item(
                '상품 전달하기',
                leading: const FigmaIcon('truck'),
                subtitle: '실제로 전달한 수량을 기록해요',
                onTap: () => openPage(context, DeliveryBatchPage([id])),
              ),
            if (!retailer &&
                !['pending', 'rejected', 'cancelled'].contains(r.s('status')))
              Item(
                '현장 지급 기록',
                leading: const FigmaIcon('refresh'),
                subtitle: '도매처별 실제 지급과 고객 부담액을 이어서 기록해요.',
                onTap: () => openPage(context, FieldPaymentPage(requestId: id)),
              ),
            if (!retailer &&
                !['pending', 'rejected', 'cancelled'].contains(r.s('status')))
              Item(
                '팀 업무 보기',
                leading: const FigmaIcon('chat'),
                subtitle: '포장·인계·전달 현황은 팀 업무 화면에서 이어서 확인해요.',
                onTap: () =>
                    openPage(context, PickupRequestWorkPage(requestId: id)),
              ),
          ],
        ),
        if (proposals.any((p) => p.id != incomingChange?.id))
          Section(incomingChange == null ? '변경·취소·정정' : '이전 협의 내역'),
        for (final p in proposals)
          if (p.id != incomingChange?.id) ProposalCard(p),
        if (deliveries.isNotEmpty) const Section('전달·수령 내역'),
        for (final d in deliveries) DeliveryCard(d),
        if (issues.isNotEmpty) const Section('문제와 조치'),
        for (final issue in issues) IssueCard(issue),
        if (!wholesalerOnly) const Section('처리 이력'),
        if (!wholesalerOnly)
          FigmaSurface(
            children: [
              for (final e
                  in app.workspace
                      .records('events')
                      .where((e) => e.s('requestId') == id))
                Item(
                  e.s('title'),
                  subtitle: displayTime(e.s('createdAt')),
                  onTap: () => openPage(context, EventPage(e)),
                ),
            ],
          ),
      ],
    );
  }
}

class EventPage extends StatelessWidget {
  const EventPage(this.record, {super.key});
  final Record record;
  @override
  Widget build(BuildContext context) {
    final before = mapOf(record.data, 'before'),
        after = mapOf(record.data, 'after');
    return PageFrame(
      title: '처리 이력',
      subtitle: displayTime(record.s('createdAt')),
      children: [
        PageHeading(record.s('title')),
        FigmaSurface(
          children: [
            for (final e in {
              'product': '상품',
              'option': '옵션',
              'quantity': record.s('deliveryId').isEmpty ? '요청 수량' : '이번 전달 수량',
              'acquired': '확보 수량',
              'delivered': '전달 수량',
              'received': '수령 수량',
              'cancelled': '취소 수량',
              'address': '배송지',
              'addressDetail': '상세주소',
              'recheck': '재확인일',
              'status': '처리 상태',
            }.entries)
              if (before[e.key] != after[e.key])
                Item(
                  e.value,
                  subtitle:
                      '${before[e.key] ?? '없음'} → ${after[e.key] ?? '없음'}',
                ),
          ],
        ),
      ],
    );
  }
}

class RequestActionPage extends StatefulWidget {
  const RequestActionPage(
    this.id,
    this.action, {
    this.deliveryId,
    this.issueId,
    super.key,
  });
  final String id, action;
  final String? deliveryId, issueId;
  @override
  State<RequestActionPage> createState() => _RequestActionPageState();
}

class _RequestActionPageState extends State<RequestActionPage> {
  final reason = TextEditingController(),
      quantity = TextEditingController(),
      backorder = TextEditingController(),
      held = TextEditingController(text: '0');
  String date = '', op = newId();
  String issueDelivery = '', issueType = '상품·옵션이 달라요';
  bool needsReply = true, ready = false;
  late int version;
  late RequestRecord initial;
  int additional = 0;
  bool mismatch = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ready) return;
    ready = true;
    final app = AppScope.read(context), r = app.workspace.request(widget.id)!;
    initial = r;
    version = r.version;
    if (widget.deliveryId != null) {
      final d = app.workspace
          .records('deliveries')
          .firstWhere((d) => d.id == widget.deliveryId);
      version = d.version;
      quantity.text = '${d.n('quantity')}';
    } else {
      quantity.text = '${r.acquired}';
      backorder.text = '${r.remaining}';
    }
    if (widget.issueId != null) {
      version = app.workspace
          .records('issues')
          .firstWhere((i) => i.id == widget.issueId)
          .version;
    }
    date = r.s('recheck').isEmpty
        ? dateOnly(DateTime.now().add(const Duration(days: 1)))
        : r.s('recheck');
  }

  @override
  void dispose() {
    reason.dispose();
    quantity.dispose();
    backorder.dispose();
    held.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), r = app.workspace.request(widget.id)!;
    final wholesalerOnly = isWholesalerOnlyRequest(r.data);
    if (widget.action == 'result') return acquisition(context, r);
    if (widget.action == 'receive') return receipt(context, r);
    final title = switch (widget.action) {
      'result' => '확보·미송 결과',
      'receive' => '수령 확인',
      'issue' => '문제 알리기',
      'action' => '문제 조치 기록',
      _ => '요청 거절',
    };
    return PageFrame(
      title: title,
      subtitle: wholesalerOnly
          ? requestTitle(r.data)
          : '${requestTitle(r.data)} · 요청 ${r.quantity}개',
      bottom: ActionButton(
        switch (widget.action) {
          'result' => '결과 공유',
          'receive' => '수령 확인',
          'issue' => '문제 신고',
          'action' => '조치 기록',
          _ => '사유와 함께 거절',
        },
        bottom: true,
        onPressed: () async {
          if (widget.action == 'receive') {
            await app.workspace.receive(
              widget.deliveryId!,
              int.tryParse(quantity.text) ?? -1,
              reason.text,
              version,
              op,
            );
          } else if (widget.action == 'issue') {
            if (reason.text.trim().isEmpty) {
              throw const AppFailure('문제 상황을 입력해 주세요.');
            }
            await app.workspace.reportIssue(
              widget.id,
              {
                'reason': '$issueType\n${reason.text.trim()}',
                'held': int.tryParse(held.text) ?? -1,
                if (issueDelivery.isNotEmpty) 'deliveryId': issueDelivery,
              },
              version,
              op,
            );
          } else if (widget.action == 'action') {
            await app.workspace.actOnIssue(
              widget.issueId!,
              'action',
              reason.text,
              version,
              op,
            );
          } else {
            await app.workspace.act(
              widget.id,
              widget.action,
              {
                'reason': reason.text,
                'acquired': int.tryParse(quantity.text) ?? -1,
                'backorder': int.tryParse(backorder.text) ?? -1,
                'recheck': date,
                'needsReply': needsReply,
              },
              version,
              op,
            );
          }
          if (context.mounted) Navigator.pop(context);
        },
      ),
      children: [
        if (widget.action == 'issue') ...[
          const PageHeading('받은 상품이 다른 점'),
          FigmaSurface(
            children: [
              for (final label in const [
                '상품·옵션이 달라요',
                '수량이 부족해요',
                '오염·파손이 있어요',
              ])
                Inset(
                  child: TdsCheckbox(
                    inputType: TdsCheckboxInputType.radio,
                    checked: issueType == label,
                    onChanged: (_) => setState(() => issueType = label),
                    child: Text(label),
                  ),
                ),
            ],
          ),
          const Section('문제가 있는 전달 회차'),
          FigmaSurface(
            children: [
              Choices(
                options: const ['요청 전체', '전달 회차 선택'],
                value: issueDelivery.isEmpty ? '요청 전체' : '전달 회차 선택',
                onChanged: (value) async {
                  if (value == '요청 전체') {
                    setState(() => issueDelivery = '');
                    return;
                  }
                  final selected = await openPage<String>(
                    context,
                    PageFrame(
                      title: '전달 회차 선택',
                      children: [
                        for (final d
                            in app.workspace
                                .records('deliveries')
                                .where((d) => d.s('requestId') == widget.id))
                          Builder(
                            builder: (context) => Item(
                              '${displayTime(d.s('createdAt'))} · ${d.n('quantity')}개',
                              subtitle: isWholesalerOnlyRequest(r.data)
                                  ? requestTitle(r.data)
                                  : '${d.s('product')} · ${d.s('option')}',
                              onTap: () => Navigator.pop(context, d.id),
                            ),
                          ),
                        if (!app.workspace
                            .records('deliveries')
                            .any((d) => d.s('requestId') == widget.id))
                          const EmptyState('전달 내역이 없어요', '요청 전체의 문제로 알려 주세요.'),
                      ],
                    ),
                  );
                  if (mounted && selected != null) {
                    setState(() => issueDelivery = selected);
                  }
                },
              ),
              Field('보류할 미전달 확보 수량', controller: held, numeric: true),
              Info('현재 전달 가능 ${r.available}개예요. 해당 물량만 다음 처리를 보류해요.'),
              Item(
                '문제 상품 사진 보내기',
                subtitle: '이 요청에 연결된 채팅에 사진을 남겨요',
                onTap: () => openPage(
                  context,
                  ChatPage(r.s('uncleId'), requestId: r.id),
                ),
              ),
            ],
          ),
        ],
        FigmaSurface(
          children: [
            Field(
              widget.action == 'receive' ? '수량 차이 설명 (일치하면 선택)' : '사유·설명·조치 내용',
              controller: reason,
              multiline: true,
            ),
          ],
        ),
      ],
    );
  }

  Widget acquisition(BuildContext context, RequestRecord current) {
    final app = AppScope.of(context),
        remaining = initial.remaining - additional;
    final unit = isWholesalerOnlyRequest(initial.data) ? '건' : '장';
    return PageFrame(
      title: '확보 결과 입력',
      bottom: ActionButton(
        '추가 확보 $additional$unit 공유',
        bottom: true,
        onPressed: () async {
          await app.workspace.act(
            widget.id,
            'result',
            {
              'acquired': initial.acquired + additional,
              'backorder': remaining,
              'recheck': date,
              'needsReply': remaining > 0 && needsReply,
              'reason': reason.text,
            },
            version,
            op,
          );
          if (context.mounted) Navigator.pop(context);
        },
      ),
      children: [
        PageHeading(
          '이번에 추가로 확보한 수량',
          eyebrow: app.workspace.profile(initial.s('retailerId'))?.name,
        ),
        FigmaSurface(
          children: [
            Item(
              requestTitle(initial.data),
              subtitle: isWholesalerOnlyRequest(initial.data)
                  ? '이전 누적 확보 ${initial.acquired}건 · 이전 전달 ${initial.delivered}건'
                  : '${initial.s('option')} · 요청 ${initial.quantity}장\n이전 누적 확보 ${initial.acquired}장 · 이전 전달 ${initial.delivered}장',
            ),
          ],
        ),
        const Section('이번 추가 확보'),
        FigmaSurface(
          children: [
            const TdsSpacing(12),
            Center(
              child: TdsNumericSpinner(
                size: TdsNumericSpinnerSize.large,
                number: additional,
                minNumber: 0,
                maxNumber: initial.remaining,
                semanticLabel: '이번 추가 확보 수량',
                onNumberChange: (n) => setState(() => additional = n),
              ),
            ),
          ],
        ),
        Info('추가 가능한 수량 0–${initial.remaining}$unit'),
        const Section('저장 후 진행 상황'),
        FigmaSurface(
          children: [
            QuantityRow('기존 확보', '${initial.acquired}$unit'),
            QuantityRow('저장 후 누적 확보', '${initial.acquired + additional}$unit'),
            QuantityRow('확보 후 전달 대기', '${initial.available + additional}$unit'),
            QuantityRow('남은 미송', '$remaining$unit'),
          ],
        ),
        if (remaining > 0) ...[
          const Section('남은 미송'),
          FigmaSurface(
            children: [
              Item(
                '재확인일',
                subtitle: date,
                onTap: () async {
                  final value = await openPage<String>(context, DatePage(date));
                  if (value != null && mounted) setState(() => date = value);
                },
              ),
              Field('미송 사유', controller: reason, multiline: true),
              Toggle(
                '소매업자 응답 요청',
                value: needsReply,
                onChanged: (v) => setState(() => needsReply = v),
              ),
            ],
          ),
        ],
        if (current.version != version)
          const Info('다른 작업으로 요청이 변경됐어요. 뒤로 돌아가 최신 수량을 확인해 주세요.', error: true),
        Item(
          '이전 기록이 틀렸나요? 기록 수정',
          onTap: () => openPage(context, ProposalPage(widget.id, 'correction')),
        ),
      ],
    );
  }

  Widget receipt(BuildContext context, RequestRecord r) {
    final app = AppScope.of(context);
    final wholesalerOnly = isWholesalerOnlyRequest(r.data);
    final unit = wholesalerOnly ? '건' : '장';
    final batches =
        app.workspace
            .records('deliveries')
            .where((d) => d.s('requestId') == widget.id)
            .toList()
          ..sort((a, b) => a.s('createdAt').compareTo(b.s('createdAt')));
    final current = batches.firstWhere((d) => d.id == widget.deliveryId);
    final actual = int.tryParse(quantity.text) ?? -1;
    final completes =
        actual == current.n('quantity') &&
        r.n('openIssues') == 0 &&
        r.s('proposalId').isEmpty &&
        r.backorder == 0 &&
        r.received + actual == r.quantity - r.cancelled &&
        r.delivered == r.quantity - r.cancelled;
    return PageFrame(
      title: wholesalerOnly ? '수령 확인' : '상품 수령 확인',
      bottom: ActionButton(
        wholesalerOnly ? '수령 확인' : '$actual장 수령 확인',
        bottom: true,
        onPressed: () async {
          await app.workspace.receive(
            widget.deliveryId!,
            actual,
            reason.text,
            version,
            op,
          );
          if (context.mounted) Navigator.pop(context);
        },
      ),
      children: [
        if (!wholesalerOnly)
          PageHeading('이번에 받은 ${current.n('quantity')}장이 맞나요?'),
        FigmaSurface(
          children: [
            Item(
              '${app.workspace.profile(r.s('uncleId'))?.name ?? '사입삼촌'} · ${requestTitle(r.data)}',
              subtitle: wholesalerOnly
                  ? '이번 전달 내용을 확인해 주세요.'
                  : '${current.s('option')} · 전체 받을 수량 ${r.quantity - r.cancelled}장',
            ),
          ],
        ),
        const Section('전달 회차'),
        FigmaSurface(
          children: [
            for (var i = 0; i < batches.length; i++)
              QuantityRow(
                '${i + 1}차 · ${displayTime(batches[i].s('createdAt'))}',
                '${batches[i].n('quantity')}$unit · ${batches[i].id == current.id
                    ? '이번 확인'
                    : batches[i].b('receiptRecorded')
                    ? '수령 확인됨'
                    : '확인 대기'}',
              ),
            const TdsBorder(),
            QuantityRow('누적 전달', '${r.delivered}$unit'),
            QuantityRow('남은 미송', '${r.backorder}$unit'),
          ],
        ),
        FigmaSurface(
          tinted: true,
          children: [
            Item(
              wholesalerOnly ? '전달 내용을 확인해 주세요' : '상품·옵션·수량을 비교해 주세요',
              subtitle: completes
                  ? '수령 확인 후 운영 계좌에 입금하고 송금 알림을 남겨 주세요.'
                  : '이번 전달분만 확인해요. 남은 미송과 다른 전달분은 계속 확인할 수 있어요.',
            ),
          ],
        ),
        FigmaSurface(
          children: [
            Item(
              wholesalerOnly ? '전달 내용에 문제가 있어요' : '상품이나 수량이 달라요',
              onTap: () => setState(() => mismatch = !mismatch),
            ),
            if (mismatch) ...[
              Field(
                wholesalerOnly ? '실제 받은 요청 수' : '실제 받은 수량',
                controller: quantity,
                numeric: true,
                onChanged: (_) => setState(() {}),
              ),
              Field('수량 차이 설명 (일치하면 선택)', controller: reason, multiline: true),
              Item(
                wholesalerOnly ? '전달 문제 알리기' : '상품·옵션 문제 알리기',
                onTap: () =>
                    openPage(context, RequestActionPage(widget.id, 'issue')),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class DatePage extends StatefulWidget {
  const DatePage(this.initial, {super.key});
  final String initial;
  @override
  State<DatePage> createState() => _DatePageState();
}

class _DatePageState extends State<DatePage> {
  late DateTime selected = DateTime.tryParse(widget.initial) ?? DateTime.now();
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '재확인일 선택',
    children: [
      SizedBox(
        height: 420,
        child: TdsDatePicker(
          selectedDate: selected,
          initialMonth: selected,
          controlled: true,
          onDateChange: (date) {
            if (date != null) setState(() => selected = date);
          },
        ),
      ),
      ActionButton(
        '${dateOnly(selected)} 선택',
        onPressed: () => Navigator.pop(context, dateOnly(selected)),
      ),
    ],
  );
}

class ProposalPage extends StatefulWidget {
  const ProposalPage(this.id, this.kind, {this.deliveryId, super.key});
  final String id, kind;
  final String? deliveryId;
  @override
  State<ProposalPage> createState() => _ProposalPageState();
}

class _ProposalPageState extends State<ProposalPage> {
  final fields = <String, TextEditingController>{};
  final wholesalerFields = <_WholesalerFields>[];
  final selectedWholesalerIndexes = <int>{};
  bool ready = false;
  late int version;
  String op = newId();
  String recheck = dateOnly(DateTime.now().add(const Duration(days: 1)));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ready) return;
    ready = true;
    final app = AppScope.read(context), r = app.workspace.request(widget.id)!;
    version = r.version;
    if (r.s('recheck').isNotEmpty) recheck = r.s('recheck');
    for (final key in [
      'product',
      'option',
      'wholesaler',
      'location',
      'address',
      'addressDetail',
      'note',
    ]) {
      fields[key] = TextEditingController(text: r.s(key));
    }
    if (widget.kind == 'change') {
      final wholesalers = resolvedRequestWholesalers(
        app.workspace,
        widget.id,
        r.data,
      ).take(maxRequestWholesalers).toList();
      if (wholesalers.isEmpty) {
        wholesalerFields.add(_WholesalerFields());
      } else {
        for (final row in wholesalers) {
          wholesalerFields.add(
            _WholesalerFields(
              wholesaler: textOf(row, 'wholesaler'),
              location: textOf(row, 'location'),
              paymentMode: normalizeConveniencePaymentMode(
                textOf(row, 'paymentMode'),
              ),
              favoriteId: textOf(row, 'favoriteId'),
            ),
          );
        }
      }
    }
    final d = app.workspace
        .records('deliveries')
        .where((d) => d.id == widget.deliveryId)
        .firstOrNull;
    for (final e in {
      'quantity': widget.kind == 'cancel'
          ? r.remaining
          : d?.n('quantity') ?? r.quantity,
      'acquired': r.acquired,
      'received': d?.n('received') ?? r.received,
      'acquiredCancelled': 0,
    }.entries) {
      fields[e.key] = TextEditingController(text: '${e.value}');
    }
    fields['reason'] = TextEditingController();
  }

  @override
  void dispose() {
    for (final f in fields.values) {
      f.dispose();
    }
    for (final row in wholesalerFields) {
      row.dispose();
    }
    super.dispose();
  }

  void replaceWholesalerFields(List<Data> rows) {
    final previous = [...wholesalerFields];
    wholesalerFields
      ..clear()
      ..addAll(
        rows.isEmpty
            ? [_WholesalerFields()]
            : [
                for (final row in rows.take(maxRequestWholesalers))
                  _WholesalerFields(
                    wholesaler: textOf(row, 'wholesaler'),
                    location: textOf(row, 'location'),
                    paymentMode: normalizeConveniencePaymentMode(
                      textOf(row, 'paymentMode'),
                    ),
                    favoriteId: textOf(row, 'favoriteId'),
                  ),
              ],
      );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final row in previous) {
        row.dispose();
      }
    });
  }

  List<Data> wholesalerValues({required bool preserveEmpty}) {
    final rows = wholesalerFields
        .map((row) => row.toData())
        .take(maxRequestWholesalers)
        .toList();
    if (preserveEmpty) {
      return rows.isEmpty ? [<String, Object?>{}] : rows;
    }
    final filtered = rows.where(_hasWholesalerValue).toList(growable: false);
    return filtered.isEmpty ? [<String, Object?>{}] : filtered;
  }

  String? get wholesalerError {
    final rows = wholesalerValues(
      preserveEmpty: false,
    ).where(_hasWholesalerValue).toList(growable: false);
    if (rows.isEmpty) return '도매처를 한 곳 이상 입력해 주세요.';
    if (rows.any((row) => textOf(row, 'wholesaler').trim().isEmpty)) {
      return '도매처 이름을 입력해 주세요.';
    }
    if (rows.any((row) => textOf(row, 'location').trim().isEmpty)) {
      return '도매처 위치를 입력해 주세요.';
    }
    return _wholesalerPaymentModeError(rows);
  }

  Future<void> chooseFavoriteWholesalers() async {
    final result = await openPage<List<Data>>(
      context,
      FavoriteWholesalerPicker(
        initialRows: wholesalerValues(preserveEmpty: false),
      ),
    );
    if (result == null || !mounted) return;
    setState(
      () => replaceWholesalerFields(
        _mergeFavoriteWholesalers(
          currentRows: wholesalerValues(preserveEmpty: true),
          selectedRows: result,
        ),
      ),
    );
  }

  void addWholesaler() {
    if (wholesalerFields.length >= maxRequestWholesalers) return;
    setState(() => wholesalerFields.add(_WholesalerFields()));
  }

  void removeWholesaler(int index) {
    if (wholesalerFields.length <= 1) return;
    final removed = wholesalerFields.removeAt(index);
    setState(() {
      final shifted = selectedWholesalerIndexes
          .where((selectedIndex) => selectedIndex != index)
          .map(
            (selectedIndex) =>
                selectedIndex > index ? selectedIndex - 1 : selectedIndex,
          )
          .toSet();
      selectedWholesalerIndexes
        ..clear()
        ..addAll(shifted);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
  }

  Future<void> chooseAddress() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await openPage<AddressSearchResult>(
      context,
      const AddressSearchPage(),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (fields['address']!.text.trim() != result.displayAddress) {
        fields['addressDetail']!.clear();
      }
      fields['address']!.text = result.displayAddress;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), r = app.workspace.request(widget.id)!;
    return PageFrame(
      title: switch (widget.kind) {
        'change' => '변경안 작성',
        'cancel' => '취소 협의',
        _ => widget.deliveryId == null ? '확보 수량 정정' : '전달 기록 정정',
      },
      bottom: ActionButton(
        '상대방에게 확인 요청',
        bottom: true,
        onPressed: () async {
          final requestWholesalers = resolvedRequestWholesalers(
            app.workspace,
            widget.id,
            r.data,
          ).where(_hasWholesalerValue).toList(growable: false);
          final selectedIndexes = selectedWholesalerIndexes.toList()..sort();
          final wholesalerOnly = isWholesalerOnlyRequest(r.data);
          final values = <String, Object?>{
            if (widget.kind == 'change') ...{
              if (wholesalerOnly)
                'requestType': 'wholesaler'
              else ...{
                if (r.data.containsKey('requestType'))
                  'requestType': r.data['requestType'],
                'product': r.s('product'),
                'option': r.s('option'),
                'quantity': r.quantity,
                'photos': r.list('photos'),
              },
              'wholesalers': wholesalerValues(
                preserveEmpty: false,
              ).where(_hasWholesalerValue).toList(growable: false),
              'address': fields['address']!.text.trim(),
              'addressDetail': fields['addressDetail']!.text.trim(),
              'note': fields['note']!.text.trim(),
              'reason': fields['reason']!.text.trim(),
            } else if (widget.kind == 'cancel') ...{
              if (wholesalerOnly)
                'wholesalerIndexes': selectedIndexes
              else ...{
                'quantity': r.quantity - r.cancelled - r.delivered,
                'acquiredCancelled': r.available,
              },
              'wholesalers': [
                for (final index in selectedIndexes)
                  if (index < requestWholesalers.length)
                    Map<String, Object?>.from(requestWholesalers[index]),
              ],
              'wholesalerNames': [
                for (final index in selectedIndexes)
                  if (index < requestWholesalers.length)
                    _wholesalerLabel(
                      requestWholesalers[index],
                      fallback: '도매처 ${index + 1}',
                    ),
              ],
              'reason': fields['reason']!.text.trim(),
            } else
              for (final e in fields.entries)
                e.key:
                    [
                      'quantity',
                      'acquired',
                      'received',
                      'acquiredCancelled',
                    ].contains(e.key)
                    ? int.tryParse(e.value.text) ?? -1
                    : e.value.text.trim(),
            if (widget.deliveryId != null) 'deliveryId': widget.deliveryId,
            if (widget.kind == 'correction') 'recheck': recheck,
            if (!wholesalerOnly || widget.kind == 'correction') ...{
              'uncleId': r.s('uncleId'),
              'photos': r.list('photos'),
            },
          };
          if (widget.kind == 'change') {
            if (wholesalerError != null) throw AppFailure(wholesalerError!);
            if (fields['address']!.text.trim().isEmpty) {
              throw const AppFailure('배송지를 입력해 주세요.');
            }
            if (fields['addressDetail']!.text.trim().isEmpty) {
              throw const AppFailure('상세주소를 입력해 주세요.');
            }
          }
          if (widget.kind == 'cancel' && selectedIndexes.isEmpty) {
            throw const AppFailure('취소할 도매처를 한 곳 이상 선택해 주세요.');
          }
          if (widget.kind == 'cancel' &&
              !wholesalerOnly &&
              selectedIndexes.length != requestWholesalers.length) {
            throw const AppFailure('이전 형식의 요청은 도매처 전체를 선택해 취소해 주세요.');
          }
          await app.workspace.propose(
            widget.id,
            widget.kind,
            values,
            version,
            op,
          );
          if (context.mounted) Navigator.pop(context);
        },
      ),
      children: [
        if (widget.kind == 'change' || widget.kind == 'cancel')
          Info(
            '현재 요청에 도매처 ${resolvedRequestWholesalers(app.workspace, widget.id, r.data).length}곳이 있어요.',
          )
        else
          Info(
            '요청 ${r.quantity} · 확보 ${r.acquired} · 전달 ${r.delivered} · 수령 ${r.received} · 취소 ${r.cancelled}',
          ),
        FigmaSurface(
          children: [
            if (widget.kind == 'change') ...[
              const Section('도매처', padding: EdgeInsets.fromLTRB(24, 8, 24, 4)),
              Item(
                '즐겨찾기 도매처 불러오기',
                leading: const FigmaIcon('store'),
                subtitle: '입력한 내용은 유지하고, 빈 칸만 채워요.',
                onTap: chooseFavoriteWholesalers,
              ),
              for (var i = 0; i < wholesalerFields.length; i++) ...[
                if (i > 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4),
                    child: TdsBorder(),
                  ),
                Item(
                  '도매처 ${i + 1}',
                  verticalPadding: TdsListRowVerticalPadding.small,
                ),
                Field(
                  '도매처 이름',
                  key: ValueKey(wholesalerFields[i].wholesaler),
                  controller: wholesalerFields[i].wholesaler,
                  verticalPadding: 4,
                  onChanged: (_) {
                    wholesalerFields[i].clearFavorite();
                    setState(() {});
                  },
                ),
                Field(
                  '위치',
                  key: ValueKey(wholesalerFields[i].location),
                  controller: wholesalerFields[i].location,
                  verticalPadding: 4,
                  placeholder: '예: 디오트 2층 A-18',
                  onChanged: (_) {
                    wholesalerFields[i].clearFavorite();
                    setState(() {});
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                  child: Builder(
                    builder: (context) => TdsText(
                      '도매처별 결제 방식',
                      typography: TdsTypography.t7,
                      color: TdsTheme.of(context).color('grey600'),
                    ),
                  ),
                ),
                Choices(
                  options: const ['대납 요청', '직접 결제'],
                  value: _editablePaymentModeLabel(
                    wholesalerFields[i].paymentMode,
                  ),
                  onChanged: (next) {
                    setState(() {
                      wholesalerFields[i].paymentMode =
                          conveniencePaymentModeValueFromLabel(next);
                      wholesalerFields[i].clearFavorite();
                    });
                  },
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                ),
                if (wholesalerFields.length > 1)
                  Inset(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 4,
                    ),
                    child: TdsTextButton(
                      size: TdsTextButtonSize.small,
                      colorToken: 'red400',
                      onPressed: () => removeWholesaler(i),
                      child: const Text('이 도매처 삭제'),
                    ),
                  ),
              ],
              if (wholesalerFields.length < maxRequestWholesalers)
                ActionButton(
                  '도매처 추가 (${wholesalerFields.length}/$maxRequestWholesalers)',
                  icon: 'plus',
                  weak: true,
                  onPressed: addWholesaler,
                )
              else
                const Info('도매처는 최대 10곳까지 입력할 수 있어요.'),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4),
                child: TdsBorder(),
              ),
              TdsTextFieldButton(
                key: const ValueKey('proposal-address-selector'),
                variant: TdsTextFieldVariant.box,
                label: '배송지',
                labelOption: TdsTextFieldLabelOption.sustain,
                value: fields['address']!.text,
                placeholder: '주소 검색',
                paddingTop: 10,
                paddingBottom: 10,
                onPressed: chooseAddress,
              ),
              Field('상세주소', controller: fields['addressDetail']!),
              Field('요청사항', controller: fields['note']!, multiline: true),
            ],
            if (widget.kind == 'cancel') ...[
              const Section(
                '취소할 도매처',
                padding: EdgeInsets.fromLTRB(24, 8, 24, 4),
              ),
              for (final (index, wholesaler) in resolvedRequestWholesalers(
                app.workspace,
                widget.id,
                r.data,
              ).where(_hasWholesalerValue).toList().indexed)
                Inset(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                  child: TdsCheckbox(
                    checked: selectedWholesalerIndexes.contains(index),
                    onChanged: (checked) {
                      setState(() {
                        if (checked) {
                          selectedWholesalerIndexes.add(index);
                        } else {
                          selectedWholesalerIndexes.remove(index);
                        }
                      });
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TdsText(
                          textOf(wholesaler, 'wholesaler', '도매처 ${index + 1}'),
                          typography: TdsTypography.t6,
                          fontWeight: TdsFontWeight.semibold,
                        ),
                        const TdsSpacing(4),
                        TdsText(
                          _wholesalerSubtitle(wholesaler),
                          typography: TdsTypography.t7,
                          color: TdsTheme.of(context).color('grey600'),
                        ),
                      ],
                    ),
                  ),
                ),
              const Info('선택한 도매처만 취소 협의해요. 이미 진행한 후속 처리는 사유에 함께 적어 주세요.'),
            ],
            if (widget.kind == 'correction') ...[
              if (widget.deliveryId != null)
                Field(
                  '정정 후 이번 전달 수량',
                  controller: fields['quantity']!,
                  numeric: true,
                ),
              Field(
                '정정 후 누적 확보 수량',
                controller: fields['acquired']!,
                numeric: true,
              ),
              if (widget.deliveryId != null)
                Field(
                  '정정 후 이번 수령 확인 수량',
                  controller: fields['received']!,
                  numeric: true,
                ),
              const Info('원래 기록과 정정 사유를 남기고 상대방이 확인한 뒤 반영해요.'),
              Item(
                '정정 후 미송이 남으면 재확인할 날짜',
                subtitle: recheck,
                onTap: () async {
                  final value = await openPage<String>(
                    context,
                    DatePage(recheck),
                  );
                  if (value != null && mounted) setState(() => recheck = value);
                },
              ),
            ],
            Field(
              '사유·협의할 처리 방법',
              controller: fields['reason']!,
              multiline: true,
            ),
          ],
        ),
      ],
    );
  }
}

class ProposalCard extends StatelessWidget {
  const ProposalCard(this.p, {this.highlightChange = false, super.key});
  final Record p;
  final bool highlightChange;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        v = mapOf(p.data, 'values'),
        own = p.s('proposerId') == app.session.current!.id;
    final snapshot = <String, Object?>{
      ...v,
      for (final key in ['wholesalers', 'wholesalerNames'])
        if (p.data.containsKey(key)) key: p.data[key],
    };
    final wholesalerRows = _proposalWholesalerRows(snapshot);
    final wholesalerSummary = _proposalWholesalerSummary(snapshot);
    final label = switch (p.s('kind')) {
      'cancel' => '취소',
      'change' => '변경',
      _ => '정정',
    };
    final highlighted =
        highlightChange &&
        !own &&
        p.s('kind') == 'change' &&
        p.s('status') == 'pending';
    Future<void> approve() async {
      if (await confirm(
        context,
        '협의한 내용을 확정할까요?',
        p.s('kind') == 'correction'
            ? '정정 전후 수량과 전달 기록을 확인해 주세요. 확정 후 최신 기록에 반영돼요.'
            : '선택한 도매처와 처리 내용을 확인해 주세요. 확정 후 최신 기록에 반영돼요.',
        summary: highlighted
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in wholesalerRows)
                    Text(
                      [
                        textOf(row, 'wholesaler'),
                        _wholesalerSubtitle(row),
                      ].join(' · '),
                    ),
                  if (wholesalerRows.isEmpty && wholesalerSummary != null)
                    Text(wholesalerSummary),
                  if (textOf(v, 'address').isNotEmpty)
                    Text(
                      _detailAddress(
                        textOf(v, 'address'),
                        textOf(v, 'addressDetail'),
                      ),
                    ),
                  if (textOf(v, 'note').isNotEmpty) Text(textOf(v, 'note')),
                ],
              )
            : null,
      )) {
        await app.workspace.respondProposal(p.id, true, p.version, newId());
      }
    }

    Future<void> dismiss() async {
      await app.workspace.respondProposal(p.id, false, p.version, newId());
    }

    return FigmaSurface(
      padding: EdgeInsets.symmetric(vertical: highlighted ? 10 : 12),
      children: [
        Item(
          highlighted
              ? '변경 대기중'
              : '$label · ${switch (p.s('status')) {
                  'pending' => '상대 확인 대기',
                  'approved' => '확정',
                  'withdrawn' => '철회',
                  _ => '거절',
                }}',
          subtitle:
              [
                    if (!highlighted) wholesalerSummary,
                    if (highlighted && textOf(v, 'reason').trim().isNotEmpty)
                      '사유 · ${textOf(v, 'reason')}'
                    else
                      textOf(v, 'reason'),
                    displayTime(p.s('createdAt')),
                  ]
                  .whereType<String>()
                  .where((line) => line.trim().isNotEmpty)
                  .join('\n'),
          onTap: () => openPage(
            context,
            PageFrame(
              title: '$label 내용',
              children: [
                if (wholesalerRows.isNotEmpty)
                  for (var i = 0; i < wholesalerRows.length; i++)
                    Item(
                      textOf(wholesalerRows[i], 'wholesaler', '도매처 ${i + 1}'),
                      subtitle: _wholesalerSubtitle(wholesalerRows[i]),
                    )
                else if (wholesalerSummary != null)
                  Item(
                    p.s('kind') == 'cancel' ? '취소 도매처' : '도매처',
                    subtitle: wholesalerSummary,
                  ),
                for (final e in {
                  if (wholesalerSummary == null) ...{
                    'product': '상품',
                    'option': '옵션',
                    'quantity': '수량',
                  },
                  'acquired': '누적 확보',
                  'received': '이번 수령 확인',
                  'acquiredCancelled': '확보분 취소',
                  'address': '배송지',
                  'addressDetail': '상세주소',
                  'note': '요청사항',
                  'reason': '사유',
                  'recheck': '미송 재확인일',
                }.entries)
                  if (v.containsKey(e.key))
                    Item(e.value, subtitle: '${v[e.key]}'),
              ],
            ),
          ),
        ),
        if (highlighted)
          Inset(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final reject = ActionButton(
                  '제안 거절',
                  weak: true,
                  compact: true,
                  onPressed: dismiss,
                );
                final accept = ActionButton(
                  '변경 내용 확정',
                  compact: true,
                  onPressed: approve,
                );
                final labelSize = TdsTheme.of(
                  context,
                ).platform.size(TdsTypography.t6);
                if (constraints.maxWidth < labelSize * 15 + 40) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [reject, const TdsSpacing(8), accept],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: reject),
                    const SizedBox(width: 12),
                    Expanded(child: accept),
                  ],
                );
              },
            ),
          )
        else if (p.s('status') == 'pending') ...[
          if (!own) ActionButton('$label 내용 확인·확정', onPressed: approve),
          ActionButton(own ? '제안 철회' : '제안 거절', weak: true, onPressed: dismiss),
        ],
      ],
    );
  }
}

class DeliveryCard extends StatelessWidget {
  const DeliveryCard(this.d, {super.key});
  final Record d;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final current = app.workspace
        .records('deliveries')
        .where((row) => row.id == this.d.id)
        .firstOrNull;
    if (current == null) return const Info('전달 기록을 찾을 수 없어요.');
    final d = current, r = app.workspace.request(d.s('requestId'))!;
    final retailer = app.session.current!.role == AppRole.retailer;
    return FigmaSurface(
      children: [
        Inset(
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusBadge(
                d.b('receiptRecorded')
                    ? (d.n('received') == d.n('quantity') ? '수령 확인' : '수량 차이')
                    : '수령 대기',
                attention:
                    d.b('receiptRecorded') &&
                    d.n('received') != d.n('quantity'),
              ),
              TdsText(
                displayTime(d.s('createdAt')),
                typography: TdsTypography.t7,
                color: TdsTheme.of(context).color('grey600'),
              ),
            ],
          ),
        ),
        Item(
          requestTitle(r.data),
          subtitle: isWholesalerOnlyRequest(r.data) ? null : d.s('option'),
          onTap: () => openPage(context, RequestDetailPage(r.id)),
        ),
        ..._summaryRows([
          (
            label: '수령지',
            value: '${d.s('address')} ${d.s('addressDetail')}'.trim(),
          ),
          (label: '이번 전달', value: '${d.n('quantity')}장'),
          (label: '확인한 수량', value: '${d.n('received')}장'),
          if (d.data.containsKey('actual'))
            (label: '실제 받은 수량', value: '${d.n('actual')}장'),
        ]),
        Item(
          '관련 채팅',
          leading: const FigmaIcon('chat'),
          onTap: () => openPage(
            context,
            ChatPage(r.s(retailer ? 'uncleId' : 'retailerId'), requestId: r.id),
          ),
        ),
        if (retailer && !d.b('receiptRecorded'))
          ActionButton(
            '이번 전달분 수령 확인',
            onPressed: () => openPage(
              context,
              RequestActionPage(r.id, 'receive', deliveryId: d.id),
            ),
          ),
        if (!retailer && r.s('proposalId').isEmpty)
          Item(
            '전달 기록 정정',
            onTap: () => openPage(
              context,
              ProposalPage(r.id, 'correction', deliveryId: d.id),
            ),
          ),
      ],
    );
  }
}

class IssueCard extends StatelessWidget {
  const IssueCard(this.issue, {super.key});
  final Record issue;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        retailer = app.session.current!.role == AppRole.retailer;
    return FigmaSurface(
      children: [
        Item(
          issue.s('reason'),
          subtitle:
              '${issue.s('status') == 'resolved'
                  ? '해결 확인'
                  : issue.s('status') == 'actionTaken'
                  ? '조치 완료 · 해결 확인 대기'
                  : '문제 확인 중'}\n보류 ${issue.n('held')}개${issue.data.containsKey('actual') ? ' · 실제 받은 수량 ${issue.n('actual')}개' : ''}\n${issue.s('action')}',
        ),
        if (issue.s('status') != 'resolved')
          ActionButton(
            retailer ? '문제 해결 확인' : '조치 내용 기록',
            weak: true,
            onPressed: () async {
              if (retailer) {
                if (await confirm(
                  context,
                  '문제가 해결됐나요?',
                  '실제 물품과 수량을 확인한 뒤 해결을 확정해 주세요.',
                )) {
                  await app.workspace.actOnIssue(
                    issue.id,
                    'resolve',
                    '',
                    issue.version,
                    newId(),
                  );
                }
              } else if (context.mounted) {
                await openPage(
                  context,
                  RequestActionPage(
                    issue.s('requestId'),
                    'action',
                    issueId: issue.id,
                  ),
                );
              }
            },
          ),
      ],
    );
  }
}

class BackorderReplyPage extends StatelessWidget {
  const BackorderReplyPage(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), r = app.workspace.request(id);
    if (r == null) {
      return const PageFrame(title: '미송 답변', children: [Info('요청을 찾을 수 없어요.')]);
    }
    return PageFrame(
      title: '미송 답변',
      bottom: ActionButton(
        '미송 ${r.backorder}장 기다리기 확정',
        bottom: true,
        onPressed: () async {
          await app.workspace.act(id, 'wait', {}, r.version, newId());
          if (context.mounted) Navigator.pop(context);
        },
      ),
      children: [
        PageHeading('남은 미송 ${r.backorder}장을 어떻게 할까요?'),
        FigmaSurface(
          children: [
            Item(
              requestTitle(r.data),
              subtitle: isWholesalerOnlyRequest(r.data)
                  ? '${r.s('recheck')} 재확인'
                  : '${r.s('option')} · ${r.s('recheck')} 재확인',
            ),
            QuantityRow('확보 완료', '${r.acquired}장'),
            QuantityRow('남은 미송', '${r.backorder}장'),
          ],
        ),
        const Info('기다리기를 확정하면 사입삼촌에게 답변이 전달돼요. 취소는 상대방과 협의 후 확정돼요.'),
        ActionButton(
          '미송 취소 요청',
          weak: true,
          enabled: r.s('proposalId').isEmpty,
          onPressed: () => openPage(context, ProposalPage(id, 'cancel')),
        ),
      ],
    );
  }
}
