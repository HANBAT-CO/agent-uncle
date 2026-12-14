import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';
import '../../core/theme/app_theme.dart';
import '../../core/navigation/app_page_route.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'entry.dart';
import 'foreground_notices.dart';
import 'order_import.dart';
import 'retailer_home.dart';
import 'retailer_orders.dart';
import 'retailer_purchase.dart';
import 'requests.dart';
import 'social.dart';
import 'team_work.dart';
import 'uncle_home.dart';
import 'uncle_orders.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int selected = AppTab.home.index;
  bool changingTab = false;
  bool handlingSystemBack = false;
  bool ready = false;
  bool openingPush = false;
  Timer? timer;
  static const exitConfirmationDuration = Duration(seconds: 2);
  Timer? exitConfirmationTimer;
  TdsToastController? exitToast;
  final pages = PageController(keepPage: false);
  final navigators = List.generate(5, (_) => GlobalKey<NavigatorState>());
  final uncleOrdersKey = GlobalKey<UncleOrdersSectionState>();
  final retailerOrdersKey = GlobalKey<RetailerOrdersSectionState>();
  final guards = List.generate(5, (_) => TabSaveGuard());
  final detailOpen = List.filled(5, false);
  late final observers = List.generate(
    5,
    (index) => _TabRouteObserver((open) {
      void update() {
        if (mounted && detailOpen[index] != open) {
          if (open && index == selected) resetExitConfirmation();
          setState(() => detailOpen[index] = open);
          if (open && index == selected) showSelectedPage();
        }
      }

      if (WidgetsBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => update());
      } else {
        // 전환 완료 콜백은 마지막 프레임 이후에도 올 수 있으므로 바로 갱신한다.
        update();
      }
    }),
  );

  Future<bool> selectTab(int index) async {
    if (index < 0 || index >= navigators.length || changingTab) return false;
    if (index == selected) {
      showSelectedPage();
      return true;
    }
    resetExitConfirmation();
    final save = guards[selected].save;
    setState(() => changingTab = true);
    try {
      // 저장할 초안이 없으면 비동기 대기 없이 같은 호출에서 화면을 전환한다.
      if (save != null) await save();
      if (!mounted) return false;
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => selected = index);
      showSelectedPage();
      return true;
    } catch (_) {
      // 탭 터치와 스와이프 모두 저장 실패 시 원래 탭과 화면으로 돌아간다.
      if (mounted) showSelectedPage();
      return false;
    } finally {
      if (mounted) setState(() => changingTab = false);
    }
  }

  void resetExitConfirmation() {
    exitConfirmationTimer?.cancel();
    exitConfirmationTimer = null;
    exitToast?.closeToast();
    exitToast = null;
  }

  Future<void> handleSystemBack() async {
    if (handlingSystemBack || changingTab || openingPush) return;
    final currentTab = selected;
    final navigator = navigators[currentTab].currentState;
    if (navigator == null) return;
    handlingSystemBack = true;
    try {
      // 상세 화면의 뒤로가기·저장 보호를 먼저 처리한다.
      final handled = await navigator.maybePop();
      if (!mounted || selected != currentTab || changingTab || openingPush) {
        return;
      }
      if (handled || detailOpen[selected]) {
        resetExitConfirmation();
        return;
      }
      if (TdsTheme.of(context).platform.os != TdsOS.android) return;
      if (selected != AppTab.home.index) {
        await selectTab(AppTab.home.index);
        return;
      }
      if (exitConfirmationTimer?.isActive == true) {
        resetExitConfirmation();
        await SystemNavigator.pop();
        return;
      }
      exitToast = TdsToastProvider.of(navigator.context);
      exitToast!.openToast(
        '한번 더 누르면 사입삼촌이 종료됩니다',
        options: const TdsToastOptions(
          duration: exitConfirmationDuration,
          higherThanCTA: true,
        ),
      );
      exitConfirmationTimer = Timer(
        exitConfirmationDuration,
        resetExitConfirmation,
      );
    } finally {
      handlingSystemBack = false;
    }
  }

  void showSelectedPage() {
    if (!pages.hasClients) return;
    final order = AppScope.read(context).session.current!.role!.tabOrder;
    final page = order.indexOf(AppTab.values[selected]);
    if (!pages.position.hasViewportDimension || pages.page != page.toDouble()) {
      pages.jumpToPage(page);
    }
  }

  void onPageChanged(int page) {
    if (changingTab || openingPush || detailOpen[selected]) return;
    // 저장이 필요한 화면은 스크롤 종료 후 기존 가드에서 전환을 확정한다.
    if (guards[selected].save != null) return;
    final order = AppScope.read(context).session.current!.role!.tabOrder;
    final index = order[page].index;
    if (selected == index) return;
    resetExitConfirmation();
    FocusManager.instance.primaryFocus?.unfocus();
    // 페이지의 중심이 넘어가는 즉시 TDS/네이티브 유리 탭의 선택을 갱신한다.
    // jumpToPage를 호출하지 않아 드래그·되돌리기·기본 스냅 동작을 유지한다.
    setState(() => selected = index);
  }

  bool onPageScrollEnd(ScrollEndNotification notification) {
    // 주문 상태 탭 등 내부 스크롤은 하단 탭 선택에 영향을 주지 않는다.
    if (notification.depth != 0 || changingTab) return false;
    // 저장 가드와 최종 위치만 스냅 이후 확인한다. 일반 탭의 선택 표시는
    // onPageChanged에서 이미 반영해 스크롤 종료까지 기다리지 않는다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || changingTab || !pages.hasClients) return;
      if (pages.position.isScrollingNotifier.value) return;
      if (detailOpen[selected] || openingPush) {
        showSelectedPage();
        return;
      }
      final order = AppScope.read(context).session.current!.role!.tabOrder;
      final page = pages.page?.round();
      if (page != null && page >= 0 && page < order.length) {
        unawaited(selectTab(order[page].index));
      }
    });
    return false;
  }

  Future<void> openWorkOrders(UncleOrderFilter filter) async {
    final index = AppTab.business.index;
    if (!await selectTab(index) || !mounted) return;
    try {
      await guards[index].save?.call();
      if (!mounted) return;
      // 처음 방문한 페이지도 Navigator와 목록이 만들어진 뒤 필터를 적용한다.
      if (navigators[index].currentState == null) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || selected != index) return;
      }
      navigators[index].currentState?.popUntil((route) => route.isFirst);
      uncleOrdersKey.currentState?.showFilter(filter);
    } catch (_) {
      // 저장 실패 시 작성 중인 상세 화면을 유지한다.
    }
  }

  Future<void> openRetailerWorkOrders(RetailerOrderFilter filter) async {
    final index = AppTab.business.index;
    if (!await selectTab(index) || !mounted) return;
    try {
      await guards[index].save?.call();
      if (!mounted) return;
      if (navigators[index].currentState == null) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || selected != index) return;
      }
      navigators[index].currentState?.popUntil((route) => route.isFirst);
      retailerOrdersKey.currentState?.showFilter(filter);
    } catch (_) {
      // 저장 실패 시 작성 중인 상세 화면을 유지한다.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pending = AppScope.of(context).session.pendingDestination;
    if (ready && pending?.b('fromPush') == true && !openingPush) {
      openingPush = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => openPendingDestinations(),
      );
    }
    if (ready) return;
    ready = true;
    openingPush = true;
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => openPendingDestinations(initial: true),
    );
  }

  Future<void> openPendingDestinations({
    bool initial = false,
    bool draftSaved = false,
  }) async {
    try {
      // 알림 갱신의 네트워크 응답을 기다리느라 탭 전환을 잠그지 않는다.
      // openingPush는 실제 알림 목적지를 여는 동안에만 유지한다.
      if (initial) unawaited(refresh());
      while (true) {
        if (!mounted) return;
        final pending = AppScope.read(context).session.pendingDestination;
        if (pending == null || (!initial && !pending.b('fromPush'))) break;
        final attempted = jsonEncode(pending.data);
        try {
          if (!initial && !draftSaved) await guards[selected].save?.call();
          draftSaved = false;
          if (!mounted) return;
          final target = navigators[selected].currentState?.overlay?.context;
          if (target == null || !target.mounted) break;
          await openDestination(target, waitForPop: false);
        } catch (error) {
          if (mounted) await confirm(context, '알림을 열지 못했어요', error.toString());
        }
        if (!mounted) return;
        // 처리 중 도착한 다음 알림도 연다. 실패한 같은 목적지는 자동 반복하지 않는다.
        if (jsonEncode(
              AppScope.read(context).session.pendingDestination?.data,
            ) ==
            attempted) {
          break;
        }
        initial = false;
      }
    } finally {
      openingPush = false;
    }
  }

  Future<void> refresh() async {
    if (!mounted) return;
    try {
      await AppScope.read(context).workspace.refreshReminders();
    } catch (_) {}
  }

  Future<bool> openForegroundNotice(Record notice) async {
    if (openingPush || changingTab) return false;
    final app = AppScope.read(context);
    if (notice.s('ownerId') != app.session.current?.id) return false;
    openingPush = true;
    try {
      await guards[selected].save?.call();
      if (!mounted || notice.s('ownerId') != app.session.current?.id) {
        return false;
      }
      await app.session.setDestination({
        ...notice.data,
        'noticeId': notice.id,
        'fromPush': true,
      });
      await openPendingDestinations(draftSaved: true);
      return app.session.pendingDestination?.s('noticeId') != notice.id;
    } catch (error) {
      if (mounted) await confirm(context, '알림을 열지 못했어요', error.toString());
      return false;
    } finally {
      openingPush = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refresh();
    } else {
      resetExitConfirmation();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    resetExitConfirmation();
    pages.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        a = app.session.current!,
        order = a.role!.tabOrder;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    // iOS의 떠 있는 탭만 낮추고 Android 시스템 탐색 영역은 확보한다.
    final tabBottom =
        TdsTheme.of(context).platform.os == TdsOS.ios && bottomInset > 24
        ? bottomInset - 24
        : bottomInset;
    final requests = app.workspace
        .records('requests')
        .map((r) => RequestRecord(r.id, r.data));
    final unread = app.workspace
        .records('messages')
        .where((m) => m.s('recipientId') == a.id && !m.b('read'))
        .length;
    final attentionCount = requests
        .where(
          (r) => a.role == AppRole.retailer
              ? (r.needsReply ||
                    r.delivered > r.received ||
                    r.n('openIssues') > 0)
              : r.s('status') == 'pending' || r.overdue,
        )
        .length;
    final businessCount = a.role == AppRole.uncle
        ? app.workspace
              .records('deliveries')
              .where((d) => d.n('received') < d.n('quantity'))
              .length
        : 0;
    final badges = [
      businessCount,
      unread,
      attentionCount,
      app.workspace
          .records('connections')
          .where((c) => c.s('status') == 'pending' && c.s('to') == a.id)
          .length,
      0,
    ];
    return TdsToastProvider(
      child: TdsDialogProvider(
        child: ForegroundNoticeHost(
          onOpen: openForegroundNotice,
          child: PopScope(
            canPop:
                TdsTheme.of(context).platform.os != TdsOS.android &&
                !detailOpen[selected],
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) unawaited(handleSystemBack());
            },
            child: HomeBackdrop(
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    if (app.session.syncError != null)
                      Semantics(
                        liveRegion: true,
                        child: FigmaSurface(
                          tinted: true,
                          children: [
                            TdsListRow(
                              contents: TdsText(
                                app.session.syncError!,
                                typography: TdsTypography.t5,
                                fontWeight: TdsFontWeight.semibold,
                              ),
                              left: const ExcludeSemantics(
                                child: FigmaIcon('refresh', selected: true),
                              ),
                              onPressed: () async {
                                try {
                                  await app.session.retrySync();
                                } catch (_) {}
                              },
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            // 비활성 탭의 알림이 앱의 뒤로가기 상태를 바꾸지 않게
                            // 선택된 탭의 상태만 위 PopScope에서 전달한다.
                            child: NotificationListener<NavigationNotification>(
                              onNotification: (_) => true,
                              child: NotificationListener<ScrollEndNotification>(
                                onNotification: onPageScrollEnd,
                                child: IgnorePointer(
                                  ignoring: changingTab,
                                  child: PageView(
                                    key: const ValueKey('home-tab-pages'),
                                    controller: pages,
                                    onPageChanged: onPageChanged,
                                    physics: detailOpen[selected] || changingTab
                                        ? const NeverScrollableScrollPhysics()
                                        : null,
                                    children: [
                                      for (final tab in order)
                                        _RetainedTabPage(
                                          key: ValueKey(tab),
                                          child: ExcludeSemantics(
                                            excluding: selected != tab.index,
                                            child: ExcludeFocus(
                                              excluding: selected != tab.index,
                                              child: TickerMode(
                                                enabled: selected == tab.index,
                                                child: TabSaveScope(
                                                  guard: guards[tab.index],
                                                  child: Navigator(
                                                    key: navigators[tab.index],
                                                    observers: [
                                                      observers[tab.index],
                                                    ],
                                                    onGenerateRoute:
                                                        (
                                                          settings,
                                                        ) => appPageRoute<void>(
                                                          settings: settings,
                                                          builder: (context) => HomeTabPage(
                                                            index: tab.index,
                                                            onTab: selectTab,
                                                            onOpenRetailerOrders:
                                                                openRetailerWorkOrders,
                                                            onOpenOrders:
                                                                openWorkOrders,
                                                            uncleOrdersKey:
                                                                uncleOrdersKey,
                                                            retailerOrdersKey:
                                                                retailerOrdersKey,
                                                          ),
                                                        ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: tabBottom,
                            // Keep the native selection lens alive on detail pages.
                            // Hidden controls cannot paint, receive focus or taps,
                            // appear in semantics, or keep fallback tickers active.
                            child: Visibility(
                              visible: !detailOpen[selected],
                              maintainState: true,
                              child: TdsFontScaleLimit(
                                limit: MediaQuery.sizeOf(context).width < 360
                                    ? 100
                                    : 110,
                                child: TdsLiquidTabBar(
                                  selectedIndex: order.indexOf(
                                    AppTab.values[selected],
                                  ),
                                  onSelected: (index) =>
                                      selectTab(order[index].index),
                                  fontAsset:
                                      'assets/fonts/Paperlogy-5Medium.ttf',
                                  items: [
                                    for (final tab in order)
                                      TdsLiquidTab(
                                        label: a.role!.tabLabel(tab),
                                        symbol: const [
                                          'bag',
                                          'bubble.left.and.bubble.right',
                                          'house',
                                          'storefront',
                                          'person.crop.circle',
                                        ][tab.index],
                                        icon: FigmaIcon(
                                          const [
                                            'bag',
                                            'chat',
                                            'home',
                                            'store',
                                            'person',
                                          ][tab.index],
                                          selected: selected == tab.index,
                                        ),
                                        badge: badges[tab.index],
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// PageView에서 멀어진 탭도 상세 스택·입력·스크롤 위치를 그대로 보관한다.
class _RetainedTabPage extends StatefulWidget {
  const _RetainedTabPage({required this.child, super.key});
  final Widget child;

  @override
  State<_RetainedTabPage> createState() => _RetainedTabPageState();
}

class _RetainedTabPageState extends State<_RetainedTabPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class HomeTabPage extends StatelessWidget {
  const HomeTabPage({
    required this.index,
    required this.onTab,
    required this.onOpenRetailerOrders,
    required this.onOpenOrders,
    required this.uncleOrdersKey,
    required this.retailerOrdersKey,
    super.key,
  });
  final int index;
  final ValueChanged<int> onTab;
  final ValueChanged<RetailerOrderFilter> onOpenRetailerOrders;
  final ValueChanged<UncleOrderFilter> onOpenOrders;
  final GlobalKey<UncleOrdersSectionState> uncleOrdersKey;
  final GlobalKey<RetailerOrdersSectionState> retailerOrdersKey;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), a = app.session.current!;
    final isHome = index == AppTab.home.index;
    final notices = app.workspace
        .records('notices')
        .where(
          (n) =>
              !n.b('read') &&
              mapOf(a.data, 'notificationSettings')[n.s('kind')] != false,
        )
        .length;
    final page = switch (index) {
      0 =>
        a.role == AppRole.retailer
            ? RetailerPurchaseTab(ordersKey: retailerOrdersKey)
            : BusinessList(ordersKey: uncleOrdersKey),
      1 => const ChatList(),
      2 => BackdropGroup(
        child: Dashboard(
          onOpenRetailerOrders: onOpenRetailerOrders,
          onOpenOrders: onOpenOrders,
        ),
      ),
      3 => const ConnectionsList(),
      _ => const MyPage(),
    };
    return PageFrame(
      title: isHome ? '' : a.role!.tabLabel(AppTab.values[index]),
      back: false,
      showHeaderDivider: isHome,
      compactHeader: index == AppTab.business.index,
      navigationLeading: isHome
          ? const AppLogo(width: 62, compact: true)
          : null,

      trailing: isHome
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (app.summaryFor != null)
                  OrderImport(onProfile: () => onTab(AppTab.profile.index)),
                TdsGlassIconButton(
                  semanticLabel: '알림',
                  symbol: 'bell',
                  icon: const FigmaIcon('bell'),
                  unreadCount: notices,
                  onPressed: () => openPage(context, const NoticesPage()),
                ),
              ],
            )
          : index == AppTab.chat.index
          ? TdsTextButton(
              size: TdsTextButtonSize.small,
              semanticLabel: a.role == AppRole.uncle ? '사입 동료 추가' : '사입삼촌 추가',
              onPressed: () {
                if (a.role == AppRole.uncle) {
                  UncleTeamChats.addColleague(context);
                } else {
                  openPage(context, const AddConnectionPage());
                }
              },
              child: const Text('+ 추가'),
            )
          : a.role == AppRole.retailer && index == AppTab.business.index
          ? TdsButton(
              size: TdsButtonSize.large,
              onPressed: () => openPage(context, const RequestEditor()),
              child: const Text('사입하기'),
            )
          : null,
      scrollKey: '${a.id}-tab-$index',
      children: [if (isHome) _AccountHeader(a), page, const TdsSpacing(88)],
    );
  }
}

class _AccountHeader extends StatelessWidget {
  const _AccountHeader(this.account);
  final Account account;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final weekday = '월화수목금토일'[now.weekday - 1];
    final name =
        account.role == AppRole.uncle && !account.name.trim().endsWith('삼촌')
        ? '${account.name.trim()} 삼촌'
        : account.name;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  account.role!.label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'Paperlogy',
                    color: AppColors.primary,
                  ),
                ),
              ),
              Text(
                '${now.month}월 ${now.day}일 ($weekday)',
                style: const TextStyle(
                  fontFamily: 'Paperlogy',
                  fontSize: 16,
                  color: Color(0xff575757),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            name,
            style: const TextStyle(
              fontFamily: 'Paperlogy',
              fontSize: 32,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: AppColors.charcoal,
            ),
          ),
          const SizedBox(height: 22),
          const TdsBorder(),
        ],
      ),
    );
  }
}

class Dashboard extends StatelessWidget {
  const Dashboard({
    required this.onOpenRetailerOrders,
    required this.onOpenOrders,
    super.key,
  });
  final ValueChanged<RetailerOrderFilter> onOpenRetailerOrders;
  final ValueChanged<UncleOrderFilter> onOpenOrders;

  @override
  Widget build(BuildContext context) =>
      AppScope.of(context).session.current!.role == AppRole.retailer
      ? RetailerDashboard(onOpenOrders: onOpenRetailerOrders)
      : UncleDashboard(onOpenOrders: onOpenOrders);
}

class BusinessList extends StatelessWidget {
  const BusinessList({this.ordersKey, super.key});
  final GlobalKey<UncleOrdersSectionState>? ordersKey;

  @override
  Widget build(BuildContext context) => UncleWorkTab(ordersKey: ordersKey);
}

/// The Figma tab bar belongs to root screens. Each tab still owns its stack,
/// scroll position and save guard when a task temporarily covers the bar.
class _TabRouteObserver extends NavigatorObserver {
  _TabRouteObserver(this.changed);
  final ValueChanged<bool> changed;
  final List<Route<dynamic>> routes = [];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.add(route);
    changed(routes.length > 1);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.remove(route);
    if (routes.length <= 1 && route is TransitionRoute<dynamic>) {
      // 스와이프가 끝나기 전에 탭이 상세 화면 위로 나타나지 않게 한다.
      // 진행 중 새 화면이 열렸다면 완료 시점의 스택을 다시 확인한다.
      unawaited(route.completed.then((_) => changed(routes.length > 1)));
    } else {
      changed(routes.length > 1);
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.remove(route);
    changed(routes.length > 1);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = routes.indexOf(oldRoute!);
    if (index >= 0) {
      if (newRoute == null) {
        routes.removeAt(index);
      } else {
        routes[index] = newRoute;
      }
    }
    changed(routes.length > 1);
  }
}
