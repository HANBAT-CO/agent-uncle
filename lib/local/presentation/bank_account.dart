import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../domain/order_payment.dart';
import 'common.dart';

/// 주문·청구 상세에서 공통으로 사용하는 운영 계좌 표시와 복사 동작.
class PlatformBankAccount extends StatelessWidget {
  const PlatformBankAccount({super.key});

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(
        ClipboardData(text: platformBankAccount.replaceAll('-', '')),
      );
      if (context.mounted) {
        TdsToastProvider.of(context).openToast('계좌번호를 복사했어요.');
      }
    } on PlatformException {
      if (context.mounted) {
        TdsToastProvider.of(context).openToast('복사하지 못했어요. 다시 시도해 주세요.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Inset(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TdsText(
                '계좌번호',
                color: TdsTheme.of(context).color('grey700'),
              ),
            ),
            TdsTextButton(
              size: TdsTextButtonSize.small,
              semanticLabel: '계좌번호 복사',
              onPressed: () => _copy(context),
              child: const Text('복사'),
            ),
          ],
        ),
        const TdsSpacing(4),
        // 좁은 화면·큰 글자에서도 전체 번호를 한 줄로 읽도록 폭을 확보한다.
        const TdsFontScaleLimit(
          limit: 135,
          child: TdsText(
            platformBankAccount,
            typography: TdsTypography.t5,
            fontWeight: TdsFontWeight.semibold,
          ),
        ),
      ],
    ),
  );
}
