import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import 'retailer_orders.dart';
import 'order_import.dart';
import 'common.dart' show ActionButton, openPage;
import 'requests.dart' show RequestEditor;

class RetailerPurchaseTab extends StatelessWidget {
  const RetailerPurchaseTab({this.ordersKey, super.key});

  final GlobalKey<RetailerOrdersSectionState>? ordersKey;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RetailerOrdersSection(
        key: ordersKey,
        afterSearch: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const OrderImport(compact: true),
            ActionButton(
              '직접 사입 입력',
              weak: true,
              onPressed: () => openPage(context, const RequestEditor()),
            ),
          ],
        ),
      ),
      const TdsSpacing(32),
    ],
  );
}
