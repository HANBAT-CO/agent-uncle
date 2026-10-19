import 'billing_models.dart';
import 'models.dart';

/// 서버가 청구서 버전과 금액을 재검증한 뒤 결제 주문을 만드는 경계.
/// [operationId]는 동일 시도의 재요청에서도 유지한다.
class PaymentOrder {
  const PaymentOrder({
    required this.invoiceId,
    required this.invoiceVersion,
    required this.amount,
    required this.operationId,
  });

  final String invoiceId;
  final int invoiceVersion;
  final int amount;
  final String operationId;
  String get currency => 'KRW';
}

/// 결제창 준비 결과이며 결제 성공이나 입금 확인을 의미하지 않는다.
class PaymentCheckout {
  const PaymentCheckout({
    required this.orderId,
    required this.invoiceId,
    required this.amount,
    required this.url,
    required this.expiresAt,
  });

  final String orderId;
  final String invoiceId;
  final int amount;
  final Uri url;
  final DateTime expiresAt;
}

abstract interface class PaymentGateway {
  bool get cardPaymentsAvailable;
  Future<PaymentCheckout> prepareCheckout(PaymentOrder order);
}

/// 운영·로컬 모두 기본값은 미연동이다. 키나 결제사 요청을 사용하지 않는다.
class UnconnectedPaymentGateway implements PaymentGateway {
  const UnconnectedPaymentGateway();

  @override
  bool get cardPaymentsAvailable => false;

  @override
  Future<PaymentCheckout> prepareCheckout(PaymentOrder order) async {
    throw const AppFailure('카드 결제는 준비 중이에요. 계좌이체를 이용해 주세요.');
  }
}

class PaymentService {
  PaymentService({
    required this.session,
    required this.workspace,
    PaymentGateway? gateway,
  }) : _gateway = gateway ?? const UnconnectedPaymentGateway();

  final SessionRepository session;
  final WorkspaceRepository workspace;
  final PaymentGateway _gateway;

  bool get cardPaymentsAvailable => _gateway.cardPaymentsAvailable;

  InvoiceRecord _payableInvoice(String invoiceId) {
    final account = session.current;
    if (account == null || !account.complete) {
      throw const AppFailure('가입을 완료한 뒤 결제해 주세요.');
    }
    final invoice = workspace.invoices
        .where((row) => row.id == invoiceId)
        .firstOrNull;
    if (account.role != AppRole.retailer ||
        invoice == null ||
        invoice.retailerId != account.id) {
      throw const AppFailure('내 청구서만 결제할 수 있어요.');
    }
    if (!const ['sent', 'partial'].contains(invoice.status)) {
      throw const AppFailure('결제할 수 있는 청구서가 아니에요.');
    }
    // 소매업자에게 내부 지급·배분 원장은 공개되지 않는다. 로컬 저장소와
    // 서버 snapshot이 청구서에 투영한 주문 연결을 사용한다.
    final ids = invoice.list('requestIds');
    final requests = ids.map(workspace.request).toList();
    if (ids.isEmpty ||
        requests.any(
          (request) =>
              request == null ||
              request.s('retailerId') != account.id ||
              !request.receiptComplete,
        )) {
      throw const AppFailure('청구서에 포함된 사입의 수령 확인을 완료해 주세요.');
    }
    if (invoice.s('demoBatch').isNotEmpty ||
        requests.any((request) => request!.s('demoBatch').isNotEmpty)) {
      throw const AppFailure('테스트 청구서는 실제 결제할 수 없어요.');
    }
    if (invoice.b('requiresReconciliation') ||
        invoice.missingAmountCount != 0 ||
        invoice.inquiryOpenCount != 0 ||
        invoice.refundRequiredAmount != 0) {
      throw const AppFailure('청구 금액을 확인 중이에요. 정리가 끝난 후 결제해 주세요.');
    }
    if (invoice.pendingReceiptCount > 0 ||
        invoice.pendingReceiptAmount > 0 ||
        invoice.reportedReceiptAmount != invoice.confirmedReceiptAmount ||
        workspace.invoiceReceipts.any(
          (receipt) =>
              receipt.invoiceId == invoice.id && receipt.status == 'reported',
        )) {
      throw const AppFailure('이미 보낸 송금 알림을 확인 중이에요. 중복 결제를 피하도록 기다려 주세요.');
    }
    if (invoice.adjustedTotalAmount <= 0 ||
        invoice.confirmedReceiptAmount < 0 ||
        invoice.remainingDueAmount <= 0 ||
        invoice.remainingDueAmount !=
            invoice.adjustedTotalAmount - invoice.confirmedReceiptAmount ||
        invoice.b('platformPayoutComplete')) {
      throw const AppFailure('결제할 금액이 없거나 청구 금액을 다시 확인해야 해요.');
    }
    return invoice;
  }

  Future<PaymentCheckout> prepareCardCheckout(
    String invoiceId, {
    required String operationId,
  }) async {
    final invoice = _payableInvoice(invoiceId);
    if (!cardPaymentsAvailable) {
      throw const AppFailure('카드 결제는 준비 중이에요. 계좌이체를 이용해 주세요.');
    }
    if (operationId.trim().isEmpty) {
      throw const AppFailure('결제 작업번호를 확인해 주세요.');
    }
    final checkout = await _gateway.prepareCheckout(
      PaymentOrder(
        invoiceId: invoice.id,
        invoiceVersion: invoice.version,
        amount: invoice.remainingDueAmount,
        operationId: operationId,
      ),
    );
    // 계정 전환·금액 변경·다른 기기의 송금 신고 이후에는 오래된 결제창을 열지 않는다.
    final latest = _payableInvoice(invoiceId);
    if (latest.version != invoice.version ||
        latest.remainingDueAmount != invoice.remainingDueAmount ||
        checkout.invoiceId != invoice.id ||
        checkout.amount != invoice.remainingDueAmount ||
        checkout.orderId.isEmpty ||
        checkout.url.scheme != 'https' ||
        checkout.url.host.isEmpty ||
        checkout.url.userInfo.isNotEmpty ||
        !checkout.expiresAt.isAfter(DateTime.now())) {
      throw const AppFailure('청구서 또는 결제 정보가 바뀌었어요. 최신 상태를 확인해 주세요.');
    }
    return checkout;
  }
}
