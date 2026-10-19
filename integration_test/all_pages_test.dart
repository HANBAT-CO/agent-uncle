import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'all_pages_supplement_test.dart' as supplement_pages;
import 'design_review_app_test.dart' as main_pages;
import 'design_review_extra_test.dart' as extra_pages;
import 'design_review_media_test.dart' as media_pages;
import 'design_review_signup_test.dart' as signup_pages;
import 'design_review_states_test.dart' as state_pages;
import 'design_review_team_test.dart' as team_pages;

void main() {
  // 바인딩의 tearDownAll이 첫 그룹이 아닌 전체 촬영 뒤에 실행되게 한다.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (!const bool.fromEnvironment('SKIP_MAIN_CAPTURE')) {
    group('주요 페이지', main_pages.main);
  }
  group('가입 전체 단계', signup_pages.main);
  group('세부 상태 페이지', state_pages.main);
  group('부가 페이지', extra_pages.main);
  group('사진 및 안내 페이지', media_pages.main);
  group('팀 업무 페이지', team_pages.main);
  group('누락 페이지와 상태', supplement_pages.main);
}
