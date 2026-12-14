import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';

/// 가입한 역할에 맞춰 실제 업무에서 얻는 이점을 안내한다.
class RoleOnboardingPage extends StatefulWidget {
  const RoleOnboardingPage({required this.role, super.key});
  final AppRole role;

  @override
  State<RoleOnboardingPage> createState() => _RoleOnboardingPageState();
}

class _RoleOnboardingPageState extends State<RoleOnboardingPage> {
  int index = 0;
  bool saving = false;
  String? error;
  final scrollController = ScrollController();

  static const retailerPages = [
    (
      title: '도매처 위치를 정확하게 전달해요.',
      description: '주문한 도매처와 받을 곳을 함께 공유해\n사입 요청을 간편하게 전달해요.',
      icon: 'bag',
      rows: [
        (
          icon: 'shirt',
          title: '도매처와 위치를 한 번에',
          subtitle: '주문한 도매처를 사입삼촌과 공유해요.',
        ),
        (icon: 'pin', title: '받을 곳까지 정확하게', subtitle: '전달받을 매장/배송지 주소를 남겨요.'),
      ],
    ),
    (
      title: '챙겨야 할 대금이 한눈에 보여요.',
      description: '입금 전부터 확인 완료까지,\n대금 처리 현황을 확인해요.',
      icon: 'document',
      rows: [
        (
          icon: 'clock',
          title: '아직 입금하지 않은 건 확인',
          subtitle: '놓치기 쉬운 미수·입금 현황을 챙겨요.',
        ),
        (
          icon: 'check',
          title: '입금 후에도 진행 상황 확인',
          subtitle: '송금 신고와 운영자 확인 상태를 살펴봐요.',
        ),
      ],
    ),
    (
      title: '새로운 시장으로 사입을 넓혀요.',
      description: '다른 지역의 사입삼촌과 연결하고\n우리 매장에 맞는 거래처를 찾아보세요.',
      icon: 'store',
      rows: [
        (
          icon: 'search',
          title: '필요한 지역의 사입삼촌 찾기',
          subtitle: '사입 지역과 프로필을 확인해요.',
        ),
        (
          icon: 'link',
          title: '연결하고 새 사입 요청 보내기',
          subtitle: '연결이 수락되면 요청과 대화를 시작해요.',
        ),
      ],
    ),
  ];

  static const unclePages = [
    (
      title: '받을 대금과 지급 현황을\n놓치지 않아요',
      description: '입금 확인부터 지급 처리까지,\n어디까지 진행됐는지 확인해요.',
      icon: 'document',
      rows: [
        (
          icon: 'clock',
          title: '미입금·지급 대기 건 확인',
          subtitle: '아직 처리되지 않은 대금을 챙겨요.',
        ),
        (
          icon: 'check',
          title: '운영자 확인 후 지급 상태 확인',
          subtitle: '수령·입금 확인 후 운영자가 지급해요.',
        ),
      ],
    ),
    (
      title: '여러 거래처의 요청을\n한곳에서 관리해요',
      description: '흩어진 주문을 모아 보고\n진행 중인 사입을 차근차근 처리해요.',
      icon: 'bag',
      rows: [
        (
          icon: 'store',
          title: '거래처별 요청 모아보기',
          subtitle: '여러 소매업장의 주문을 앱에서 확인해요.',
        ),
        (
          icon: 'truck',
          title: '사입부터 수령까지 이어서',
          subtitle: '사입 완료와 소매업자 수령을 함께 확인해요.',
        ),
      ],
    ),
    (
      title: '오늘의 사입도,\n이번 달 실적도 한눈에',
      description: '쌓이는 사입 기록을 살펴보고\n내 업무 현황을 확인해요.',
      icon: 'home',
      rows: [
        (
          icon: 'check',
          title: '오늘 처리한 사입 확인',
          subtitle: '오늘의 진행 상황과 완료 내역을 살펴봐요.',
        ),
        (
          icon: 'document',
          title: '이번 달 실적 돌아보기',
          subtitle: '기간별 사입 현황을 모아 확인해요.',
        ),
      ],
    ),
  ];

  void move(int target) {
    if (saving) return;
    if (scrollController.hasClients) scrollController.jumpTo(0);
    setState(() => index = target);
  }

  Future<void> finish() async {
    if (saving) return;
    final session = AppScope.read(context).session;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await session.finishRoleOnboarding();
    } catch (_) {
      if (mounted) {
        setState(() => error = '안내 완료 상태를 저장하지 못했어요. 다시 시도해 주세요.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = widget.role == AppRole.retailer ? retailerPages : unclePages;
    final page = pages[index];
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && index > 0) move(index - 1);
      },
      child: PageFrame(
        title: '사입삼춘 시작 안내',
        back: false,
        scrollController: scrollController,
        trailing: TdsTextButton(
          size: TdsTextButtonSize.small,
          colorToken: 'grey600',
          disabled: saving,
          onPressed: finish,
          child: const Text('건너뛰기'),
        ),
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: '시작 안내 ${pages.length}단계 중 ${index + 1}단계',
              child: Text(
                '${index + 1} / ${pages.length}',
                style: const TextStyle(
                  fontFamily: 'Paperlogy',
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (error != null) Info(error!, error: true),
            ActionButton(
              index == pages.length - 1 ? '사입삼춘 시작하기' : '다음',
              enabled: !saving,
              bottom: true,
              hasPaddingBottom: false,
              onPressed: () async {
                if (index == pages.length - 1) {
                  await finish();
                } else {
                  move(index + 1);
                }
              },
            ),
            SizedBox(
              height: 76,
              child: index == 0
                  ? null
                  : Center(
                      child: TdsTextButton(
                        size: TdsTextButtonSize.medium,
                        colorToken: 'grey600',
                        disabled: saving,
                        onPressed: () => move(index - 1),
                        child: const Text('이전'),
                      ),
                    ),
            ),
          ],
        ),
        children: [
          TdsStaggerIn(
            key: ValueKey('${widget.role.name}:$index:$reducedMotion'),
            play: !reducedMotion,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: PageHeading(
                    page.title,
                    eyebrow: widget.role == AppRole.retailer
                        ? '소매업자를 위한 사입삼춘'
                        : '사입삼촌을 위한 사입삼춘',
                    description: page.description,
                  ),
                ),
                SizedBox(
                  height: (MediaQuery.sizeOf(context).height * .062).clamp(
                    12.0,
                    52.0,
                  ),
                ),
                FigmaSurface(
                  radius: 20,
                  children: [
                    for (final row in page.rows)
                      Item(
                        row.title,
                        subtitle: row.subtitle,
                        trailing: ExcludeSemantics(
                          child: FigmaIcon(row.icon, selected: true),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
