import 'dart:async';

import 'package:agent_uncle/app.dart';
import 'package:agent_uncle/local/app_services.dart';
import 'package:agent_uncle/local/data/team_commands.dart';
import 'package:agent_uncle/local/domain/convenience_models.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:agent_uncle/local/presentation/common.dart';
import 'package:agent_uncle/local/presentation/favorite_wholesaler_picker.dart';
import 'package:agent_uncle/local/presentation/home.dart';
import 'package:agent_uncle/local/presentation/pickup_progress.dart';
import 'package:agent_uncle/local/presentation/team_work.dart';
import 'package:agent_uncle/local/presentation/workflow_sync.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../test/local/workspace_test.dart' show Fixture;
import 'all_pages_capture.dart';

Future<String> _createUncle(
  Fixture fixture,
  String label,
  String nickname,
) async {
  final id = await fixture.account(label, AppRole.uncle);
  await fixture.session.saveProfile({'nickname': nickname});
  return id;
}

Future<String> _runTeam(
  Fixture fixture,
  String actor,
  String command,
  Data args,
) {
  return fixture.store.write(
    actor,
    newId(),
    (state) => applyTeam(state, actor, command, args),
  );
}

Future<void> _connectAccepted(
  Fixture fixture,
  String owner,
  String peer,
) async {
  final id = await _runTeam(fixture, owner, 'connectColleague', {
    'peerId': peer,
  });
  await _runTeam(fixture, peer, 'respondColleagueConnection', {
    'id': id,
    'status': 'accepted',
    'version': 1,
  });
}

Future<void> _seedAcceptedRequest(
  Fixture fixture, {
  required String id,
  required String uncleId,
  required String retailerName,
  required String wholesalerName,
  required String location,
}) {
  return fixture.store.write(uncleId, newId(), (state) {
    state.put('requests', id, {
      'retailerId': fixture.retailer,
      'uncleId': uncleId,
      'status': 'accepted',
      'businessName': retailerName,
      'name': retailerName,
      'wholesaler': wholesalerName,
      'location': location,
      'wholesalers': [
        {
          'wholesaler': wholesalerName,
          'location': location,
          'paymentMode': 'review',
        },
      ],
      'createdAt': '2026-10-15T00:00:00Z',
      'updatedAt': '2026-10-15T00:00:00Z',
      'version': 0,
    });
    return id;
  });
}

Map<String, int> _packageVersions(Fixture fixture, Iterable<String> ids) => {
  for (final id in ids)
    id: fixture.store.snapshot.get('teamPackages', id)!.n('version'),
};

int _jobVersion(Fixture fixture, String id) =>
    fixture.store.snapshot.get('teamJobs', id)!.n('version');

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
}

Future<void> _capture(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding,
  String platform,
  String name,
  ValueNotifier<bool> converted,
) async {
  if (platform == 'android' && !converted.value) {
    await binding.convertFlutterSurfaceToImage();
    converted.value = true;
    await _settle(tester);
  }
  expect(tester.takeException(), isNull, reason: name);
  await captureAllPageContent(tester, binding, 'design-$platform-$name');
}

Future<void> _openFromHome(WidgetTester tester, Widget page) async {
  unawaited(openPage(tester.element(find.byType(HomeTabPage).first), page));
  await _settle(tester);
}

Future<void> _back(WidgetTester tester) async {
  await tester.tap(find.byType(TdsTopNavigationBackButton).hitTestable());
  await _settle(tester);
}

Future<Map<String, String>> _seedTeamReviewState(Fixture fixture) async {
  await fixture.start();
  final owner = fixture.uncle;
  final picker = await _createUncle(fixture, '팀 동료 계정', '팀 동료');
  final outside = await _createUncle(fixture, '외부 동료 계정', '외부 동료');
  final invited = await _createUncle(fixture, '초대 대기 계정', '초대 대기');
  await _connectAccepted(fixture, owner, picker);
  await _connectAccepted(fixture, owner, outside);
  await _connectAccepted(fixture, owner, invited);

  final teamId = await _runTeam(fixture, owner, 'createTeam', {
    'name': '동대문 A팀',
  });
  final invitePicker = await _runTeam(fixture, owner, 'inviteTeamMember', {
    'teamId': teamId,
    'inviteeId': picker,
  });
  await _runTeam(fixture, picker, 'respondTeamInvite', {
    'id': invitePicker,
    'status': 'accepted',
    'version': 1,
  });
  await _runTeam(fixture, owner, 'inviteTeamMember', {
    'teamId': teamId,
    'inviteeId': invited,
    'note': '야간 회차 같이 맡아요',
  });

  await _runTeam(fixture, picker, 'sendTeamMessage', {
    'teamId': teamId,
    'body': '동대문 A팀 단체방 메모',
  });
  await _runTeam(fixture, outside, 'sendColleagueMessage', {
    'peerId': owner,
    'body': '외부 동료 메모',
  });

  final areaId = await _runTeam(fixture, owner, 'assignTeamArea', {
    'teamId': teamId,
    'name': '청평화',
    'primaryMemberId': picker,
    'backupMemberId': owner,
  });
  final roundId = await _runTeam(fixture, owner, 'createTeamRound', {
    'teamId': teamId,
    'label': '새벽 1회차',
  });

  await _seedAcceptedRequest(
    fixture,
    id: 'req-give',
    uncleId: owner,
    retailerName: '가게 A',
    wholesalerName: '청평화 1층',
    location: '청평화 1층 A열',
  );
  await _seedAcceptedRequest(
    fixture,
    id: 'req-receive',
    uncleId: owner,
    retailerName: '가게 B',
    wholesalerName: '청평화 2층',
    location: '청평화 2층 B열',
  );
  await _seedAcceptedRequest(
    fixture,
    id: 'req-deliver',
    uncleId: owner,
    retailerName: '가게 C',
    wholesalerName: '청평화 3층',
    location: '청평화 3층 C열',
  );

  final giveJob = await _runTeam(fixture, owner, 'createPickupJob', {
    'teamId': teamId,
    'requestId': 'req-give',
    'areaId': areaId,
    'roundId': roundId,
    'wholesalerIndex': 0,
  });
  await _runTeam(fixture, owner, 'assignPickupJob', {
    'id': giveJob,
    'version': 0,
    'pickupAssigneeId': owner,
    'finalAssigneeId': picker,
    'assignmentReason': '팀장이 먼저 확보해 전달해요',
  });
  final pickedPackageId =
      await _runTeam(fixture, owner, 'recordPackageCustody', {
        'id': 'pkg-give',
        'jobId': giveJob,
        'packageLabel': '봉투 A',
        'quantity': 1,
        'finalAssigneeId': picker,
      });
  await _runTeam(fixture, owner, 'updatePickupScope', {
    'id': giveJob,
    'version': _jobVersion(fixture, giveJob),
    'expectedPackageCount': 1,
    'scopeConfirmed': true,
    'hasBackorder': false,
  });

  final receiveJob = await _runTeam(fixture, owner, 'createPickupJob', {
    'teamId': teamId,
    'requestId': 'req-receive',
    'wholesalerIndex': 0,
  });
  await _runTeam(fixture, owner, 'assignPickupJob', {
    'id': receiveJob,
    'version': 0,
    'pickupAssigneeId': picker,
    'finalAssigneeId': owner,
    'assignmentReason': '구역 담당이 픽업 후 전달해요',
  });
  final handoffPackageId =
      await _runTeam(fixture, picker, 'recordPackageCustody', {
        'id': 'pkg-receive',
        'jobId': receiveJob,
        'packageLabel': '봉투 B',
        'quantity': 1,
        'finalAssigneeId': owner,
      });
  final handoffId = await _runTeam(fixture, picker, 'requestPackageHandoff', {
    'teamId': teamId,
    'toId': owner,
    'packageIds': [handoffPackageId],
    'note': '팀장에게 넘길 예정',
  });
  await _runTeam(fixture, owner, 'updatePickupScope', {
    'id': receiveJob,
    'version': _jobVersion(fixture, receiveJob),
    'expectedPackageCount': 1,
    'scopeConfirmed': true,
    'hasBackorder': false,
  });

  final deliverJob = await _runTeam(fixture, owner, 'createPickupJob', {
    'teamId': teamId,
    'requestId': 'req-deliver',
    'wholesalerIndex': 0,
  });
  await _runTeam(fixture, owner, 'assignPickupJob', {
    'id': deliverJob,
    'version': 0,
    'pickupAssigneeId': picker,
    'finalAssigneeId': owner,
  });
  final deliveredPackageId =
      await _runTeam(fixture, picker, 'recordPackageCustody', {
        'id': 'pkg-deliver',
        'jobId': deliverJob,
        'packageLabel': '봉투 C',
        'quantity': 1,
        'finalAssigneeId': owner,
      });
  final deliveredHandoffId = await _runTeam(
    fixture,
    picker,
    'requestPackageHandoff',
    {
      'teamId': teamId,
      'toId': owner,
      'packageIds': [deliveredPackageId],
    },
  );
  await _runTeam(fixture, owner, 'confirmPackageHandoff', {
    'id': deliveredHandoffId,
    'version': 0,
    'packageIds': [deliveredPackageId],
    'versions': _packageVersions(fixture, [deliveredPackageId]),
  });
  await _runTeam(fixture, owner, 'updatePickupScope', {
    'id': deliverJob,
    'version': _jobVersion(fixture, deliverJob),
    'expectedPackageCount': 1,
    'scopeConfirmed': true,
    'hasBackorder': false,
  });

  await fixture.session.signIn(owner);
  await fixture.session.finishOnboarding();
  return {
    'teamId': teamId,
    'requestGive': 'req-give',
    'requestDeliver': 'req-deliver',
    'pickedPackageId': pickedPackageId,
    'handoffId': handoffId,
    'handoffPackageId': handoffPackageId,
    'deliveredPackageId': deliveredPackageId,
  };
}

Future<void> _seedRetailerReviewState(Fixture fixture) async {
  await fixture.session.signIn(fixture.retailer);
  await fixture.workspace.upsertFavoriteWholesaler({
    'favoriteId': 'favorite-1',
    'wholesaler': '남평화',
    'location': 'A열',
    'paymentMode': 'advance',
  });
  await fixture.workspace.upsertFavoriteWholesaler({
    'favoriteId': 'favorite-2',
    'wholesaler': '디자이너클럽',
    'location': '3층',
    'paymentMode': 'direct',
  });
  await fixture.session.signIn(fixture.retailer);
  await fixture.session.finishOnboarding();
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final platform = defaultTargetPlatform == TargetPlatform.iOS
      ? 'ios'
      : 'android';
  late ValueNotifier<bool> converted;
  setUp(() {
    converted = ValueNotifier<bool>(false);
  });

  testWidgets('팀 연결과 업무 관련 화면을 캡처한다', (tester) async {
    final fixture = Fixture();
    AppServices? services;
    late Map<String, String> ids;
    try {
      await tester.runAsync(() async {
        ids = await _seedTeamReviewState(fixture);
      });
      expect(tester.takeException(), isNull, reason: '팀 검수 데이터 준비');
      services = AppServices(
        session: fixture.session,
        workspace: fixture.workspace,
        attachments: fixture.attachments,
      );
      await tester.pumpWidget(AgentUncleApp(services: services));
      await _settle(tester);

      await _openFromHome(
        tester,
        const PageFrame(title: '팀 연결', children: [UncleTeamConnections()]),
      );
      await _capture(tester, binding, platform, 'team-connections', converted);
      await _back(tester);

      await _openFromHome(
        tester,
        const PageFrame(
          title: '팀 관리',
          children: [UncleTeamConnections.teamManagement()],
        ),
      );
      await _capture(tester, binding, platform, 'team-management', converted);
      await _back(tester);

      await _openFromHome(
        tester,
        const PageFrame(title: '팀 대화', children: [UncleTeamChats()]),
      );
      await _capture(tester, binding, platform, 'team-chats', converted);
      await tester.ensureVisible(
        find.byWidgetPredicate(
          (w) => w is TdsChipItem && w.text.startsWith('1:1 대화 '),
        ),
      );
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is TdsChipItem && w.text.startsWith('1:1 대화 '),
        ),
      );
      await _settle(tester);
      await _capture(tester, binding, platform, 'team-chats-direct', converted);
      await _back(tester);

      await _openFromHome(tester, const TeamWorkPage());
      await _capture(
        tester,
        binding,
        platform,
        'team-work-dashboard',
        converted,
      );
      await _back(tester);

      await _openFromHome(
        tester,
        PickupRequestWorkPage(requestId: ids['requestGive']!),
      );
      await _capture(tester, binding, platform, 'team-request-work', converted);
      await _back(tester);

      await _openFromHome(
        tester,
        TeamWorkPage(sourceType: 'handoff', sourceId: ids['handoffId']!),
      );
      await _capture(
        tester,
        binding,
        platform,
        'team-handoff-detail',
        converted,
      );
      await _back(tester);

      await _openFromHome(
        tester,
        TeamWorkPage(sourceType: 'package', sourceId: ids['pickedPackageId']!),
      );
      await _capture(
        tester,
        binding,
        platform,
        'team-package-detail',
        converted,
      );
    } finally {
      await tester.pumpWidget(const SizedBox());
      services?.dispose();
      await fixture.store.close();
    }
  });

  testWidgets('소매 픽업과 부가 팀 화면을 캡처한다', (tester) async {
    final fixture = Fixture();
    AppServices? services;
    try {
      await tester.runAsync(() async {
        await _seedTeamReviewState(fixture);
        await _seedRetailerReviewState(fixture);
      });
      expect(tester.takeException(), isNull, reason: '소매 픽업 검수 데이터 준비');
      services = AppServices(
        session: fixture.session,
        workspace: fixture.workspace,
        attachments: fixture.attachments,
      );
      await tester.pumpWidget(AgentUncleApp(services: services));
      await _settle(tester);

      await _openFromHome(
        tester,
        const RetailerPickupListPage(status: 'picked'),
      );
      await _capture(
        tester,
        binding,
        platform,
        'team-retailer-pickup-list',
        converted,
      );
      await _back(tester);

      await _openFromHome(
        tester,
        const RetailerPickupDetailPage(progressId: 'req-deliver:0'),
      );
      await _capture(
        tester,
        binding,
        platform,
        'team-retailer-pickup-detail',
        converted,
      );
      await _back(tester);

      await _openFromHome(
        tester,
        const FavoriteWholesalerPicker(initialRows: <Data>[]),
      );
      await _capture(
        tester,
        binding,
        platform,
        'team-favorite-wholesaler-picker',
        converted,
      );
      await _back(tester);

      await _openFromHome(tester, const WorkflowSyncPage());
      await _capture(
        tester,
        binding,
        platform,
        'team-workflow-sync',
        converted,
      );
    } finally {
      await tester.pumpWidget(const SizedBox());
      services?.dispose();
      await fixture.store.close();
    }
  });
}
