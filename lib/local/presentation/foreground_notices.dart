import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../app_services.dart';
import '../domain/models.dart';

/// 이미 읽은 스냅샷과 백그라운드에서 쌓인 알림을 다시 띄우지 않는다.
class ForegroundNoticeFeed {
  String? _owner;
  final _seen = <String>{};
  DateTime? _resumedAt;

  void resume(DateTime now) => _resumedAt = now;

  List<Record> update(Account? account, List<Record> notices, bool active) {
    if (_owner != account?.id) {
      _owner = account?.id;
      _seen
        ..clear()
        ..addAll(notices.map((notice) => notice.id));
      _resumedAt = null;
      return [];
    }
    if (account == null) return [];
    final settings = mapOf(account.data, 'notificationSettings');
    final incoming = <Record>[];
    for (final notice in notices) {
      if (!_seen.add(notice.id)) continue;
      if (!active ||
          notice.b('read') ||
          notice.s('ownerId') != account.id ||
          settings[notice.s('kind')] == false) {
        continue;
      }
      final created = DateTime.tryParse(notice.s('createdAt'));
      if (_resumedAt != null &&
          (created == null || created.isBefore(_resumedAt!))) {
        continue;
      }
      incoming.add(notice);
    }
    incoming.sort((a, b) => a.s('createdAt').compareTo(b.s('createdAt')));
    return incoming;
  }
}

String foregroundNoticeText(
  Record notice,
  Account account,
  WorkspaceRepository workspace,
) {
  var peerId = '';
  if (notice.s('kind') == 'chat') {
    peerId = notice.s('targetId');
  } else if (notice.s('kind') == 'connection') {
    final connection = workspace
        .records('connections')
        .where((record) => record.id == notice.s('targetId'))
        .firstOrNull;
    if (connection != null) {
      peerId = connection.s('from') == account.id
          ? connection.s('to')
          : connection.s('from');
    }
  } else {
    final request = workspace.request(
      notice.s('requestId').isEmpty
          ? notice.s('targetId')
          : notice.s('requestId'),
    );
    if (request != null) {
      peerId = request.s('retailerId') == account.id
          ? request.s('uncleId')
          : request.s('retailerId');
    }
  }
  final name = workspace.profile(peerId)?.name.trim() ?? '';
  final title = notice.s('title');
  if (name.isEmpty) return title;
  if (notice.s('kind') == 'chat') return '$name\n$title';
  if (title == '요청을 수락했어요') {
    final subject = name.endsWith('삼촌') ? '$name이' : '$name님이';
    return '$subject 사입 요청을 수락했어요';
  }
  return '$name\n$title';
}

/// 실시간 저장소 알림을 TDS의 상단 알림으로 표시한다.
class ForegroundNoticeHost extends StatefulWidget {
  const ForegroundNoticeHost({
    required this.child,
    required this.onOpen,
    super.key,
  });

  final Widget child;
  final Future<bool> Function(Record notice) onOpen;

  @override
  State<ForegroundNoticeHost> createState() => _ForegroundNoticeHostState();
}

class _ForegroundNoticeHostState extends State<ForegroundNoticeHost>
    with WidgetsBindingObserver {
  final feed = ForegroundNoticeFeed();
  final queue = <Record>[];
  String? owner;
  Record? current;
  bool open = false;
  bool opening = false;
  bool active = true;
  bool scheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    active = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (owner != app.session.current?.id) {
      owner = app.session.current?.id;
      queue.clear();
      current = null;
      open = false;
    }
    queue.addAll(
      feed.update(
        app.session.current,
        app.workspace.records('notices'),
        active,
      ),
    );
    scheduleNext();
  }

  void scheduleNext() {
    if (scheduled || !active || current != null || queue.isEmpty) return;
    scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduled = false;
      if (!mounted || !active || current != null) return;
      final app = AppScope.read(context);
      final account = app.session.current;
      final notices = app.workspace.records('notices');
      while (queue.isNotEmpty) {
        final candidate = queue.removeAt(0);
        final latest = notices.where((n) => n.id == candidate.id).firstOrNull;
        if (account == null ||
            latest == null ||
            latest.b('read') ||
            latest.s('ownerId') != account.id ||
            mapOf(account.data, 'notificationSettings')[latest.s('kind')] ==
                false) {
          continue;
        }
        setState(() {
          current = latest;
          open = true;
        });
        break;
      }
    });
  }

  void close() {
    if (mounted) setState(() => open = false);
  }

  Future<void> openNotice() async {
    final notice = current;
    if (opening || notice == null || !active) return;
    opening = true;
    try {
      if (await widget.onOpen(notice) && mounted && current == notice) close();
    } finally {
      opening = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) {
      feed.resume(DateTime.now());
    } else {
      queue.clear();
      // 백그라운드에서는 프레임이 멈추므로 종료 애니메이션을 기다리지 않는다.
      if (mounted) {
        setState(() {
          current = null;
          open = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final account = app.session.current;
    return Stack(
      children: [
        widget.child,
        if (current != null && account != null)
          TdsPointToast(
            key: ValueKey('foreground-${current!.id}'),
            open: open,
            text: foregroundNoticeText(current!, account, app.workspace),
            topOffset: MediaQuery.viewPaddingOf(context).top + 8,
            duration: const Duration(seconds: 5),
            onClick: openNotice,
            onClose: close,
            onExited: () {
              if (!mounted) return;
              setState(() => current = null);
              scheduleNext();
            },
          ),
      ],
    );
  }
}
