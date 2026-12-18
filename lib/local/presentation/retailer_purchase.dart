import 'package:flutter/widgets.dart';
import 'package:agent_uncle/core/ui/app_ui.dart';

import 'retailer_orders.dart';

class RetailerPurchaseTab extends StatelessWidget {
  const RetailerPurchaseTab({this.ordersKey, super.key});

  final GlobalKey<RetailerOrdersSectionState>? ordersKey;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RetailerOrdersSection(key: ordersKey),
      const TdsSpacing(32),
    ],
  );
}
