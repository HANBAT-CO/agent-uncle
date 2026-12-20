import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../core/address/address_models.dart';
import '../../core/legal/legal_documents.dart';
import '../../core/theme/app_theme.dart';
import '../../core/navigation/app_page_route.dart';
import '../../core/presentation/app_splash.dart';
import '../../features/auth/presentation/social_login_buttons.dart';
import '../../features/order_summary/personal_term_editor.dart';
import '../app_services.dart';
import '../domain/models.dart';
import '../domain/profile_validation.dart';
import '../domain/service_regions.dart';

import 'address_search.dart';
import 'account_deletion.dart';
import 'common.dart';
import 'home.dart';
import 'payment_management.dart';
import 'profile_avatar.dart';
import 'profile_time_field.dart';
import 'region_selection.dart';
import 'role_onboarding.dart';
import 'welcome.dart';

export 'welcome.dart';

class SessionGate extends StatefulWidget {
  const SessionGate({super.key});

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  String? accountId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final account = AppScope.of(context).session.current;
    final nextAccountId = account == null
        ? null
        : '${account.id}:${account.b('deletionPending')}';
    if (nextAccountId != accountId) {
      accountId = nextAccountId;
      navigatorKey = GlobalKey<NavigatorState>();
    }
  }

  @override
  Widget build(BuildContext context) {
    return NavigatorPopHandler<Object?>(
      onPopWithResult: (_) => navigatorKey.currentState?.maybePop(),
      child: Navigator(
        key: navigatorKey,
        onGenerateRoute: (settings) => appPageRoute<void>(
          settings: settings,
          builder: (context) => const AccountLanding(),
        ),
      ),
    );
  }
}

class AccountLanding extends StatelessWidget {
  const AccountLanding({super.key});
  @override
  Widget build(BuildContext context) {
    final session = AppScope.of(context).session;
    if (session.loading) return const AppSplashScreen();
    if (session.authenticated && session.current == null) {
      return PageFrame(
        title: '계정 확인',
        back: false,
        children: [
          Info(session.syncError ?? '계정 정보를 확인하지 못했어요.', error: true),
          ActionButton('다시 시도', onPressed: session.retrySync),
        ],
      );
    }
    if (session.current == null) {
      return session.isRemote
          ? const SocialLoginPage()
          : const LocalLoginPage();
    }
    if (session.current!.b('deletionPending')) {
      return const AccountDeletionPage();
    }
    if (session.current!.role == null) return const RolePage();
    if (!session.current!.complete) {
      return ProfileForm(key: ValueKey(session.current!.id), signup: true);
    }
    if (session.roleOnboardingPending) {
      return RoleOnboardingPage(
        key: ValueKey('role-onboarding:${session.current!.id}'),
        role: session.current!.role!,
      );
    }
    return HomeShell(key: ValueKey(session.current!.id));
  }
}

class SocialLoginPage extends StatelessWidget {
  const SocialLoginPage({super.key});
  @override
  Widget build(BuildContext context) {
    final session = AppScope.of(context).session;
    return PageFrame(
      title: '사입삼춘',
      back: false,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SocialLoginButtons(
            onSignIn: (provider) => session.signInWithSocial(provider.name),
          ),
          const TdsSpacing(12),
        ],
      ),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: AppLogo(width: 100, compact: true),
          ),
        ),
        const PageHeading(
          '사입의 시작부터 수령까지',
          description: '도매처 위치를 보내고,\n사입·수령·청구 흐름을 함께 확인해요.',
        ),
        const TdsSpacing(8),
        const FigmaSurface(
          radius: 20,
          padding: EdgeInsets.symmetric(vertical: 8),
          children: [
            Section(
              '로그인 후 바로',
              padding: EdgeInsets.fromLTRB(20, 10, 20, 8),
              fontWeight: TdsFontWeight.regular,
            ),
            Item(
              '도매처 위치 전달',
              subtitle: '받을 곳까지 한 번에 남겨요',
              trailing: FigmaIcon('bag'),
            ),
            Item(
              '사입 진행 확인',
              subtitle: '확보·전달 상태를 같은 흐름에서 봐요',
              trailing: FigmaIcon('check'),
            ),
            Item(
              '수령·청구 정리',
              subtitle: '거래처와 확인 내용을 이어서 남겨요',
              trailing: FigmaIcon('document'),
            ),
          ],
        ),
        if (session.syncError != null) Info(session.syncError!, error: true),
      ],
    );
  }
}

class LocalLoginPage extends StatefulWidget {
  const LocalLoginPage({super.key});
  @override
  State<LocalLoginPage> createState() => _LocalLoginPageState();
}

class _LocalLoginPageState extends State<LocalLoginPage> {
  final label = TextEditingController();
  @override
  void dispose() {
    label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = AppScope.of(context).session;
    return PageFrame(
      title: '사입삼춘',
      back: false,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 24, 24, 8),
          child: Align(alignment: Alignment.centerLeft, child: AppLogo()),
        ),
        const PageHeading(
          '사입의 시작부터 수령까지',
          description: '체험용 로컬 계정을 만들어\n소매업자와 사입삼촌 화면을 번갈아 확인해요.',
        ),
        const FigmaSurface(
          children: [
            Section('소셜 로그인'),
            Inset(
              child: SocialLoginButton(
                provider: SocialLoginProvider.google,
                disabled: true,
              ),
            ),
            Info('Google 계정 연결은 준비 중이에요.'),
          ],
        ),
        // TODO(auth): Enable only after Kakao Biz App registration and backend integration.
        // ActionButton('카카오로 로그인', onPressed: () => authRepository.signInWithKakao()),
        FigmaSurface(
          children: [
            const Section('새 로컬 계정'),
            Field('계정 이름', controller: label),
            const Info('이 기기에 계정을 나누어 저장해 두 역할을 바로 확인할 수 있어요.'),
          ],
        ),
        ActionButton(
          '로컬 계정 만들기',
          onPressed: () async {
            await session.createAccount(label.text);
          },
        ),
        if (session.accounts.isNotEmpty) ...[
          FigmaSurface(
            children: [
              const Section('이 기기의 계정'),
              for (final account in session.accounts)
                Item(
                  account.name,
                  subtitle:
                      '${account.role?.label ?? '역할 선택 전'} · ${account.complete ? '가입 완료' : '가입 이어 하기'}',
                  onTap: () async {
                    try {
                      await session.signIn(account.id);
                    } catch (e) {
                      if (context.mounted) {
                        await confirm(context, '로그인하지 못했어요', e.toString());
                      }
                    }
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class SignupProgress extends StatelessWidget {
  const SignupProgress({super.key, required this.current, required this.total});
  final int current, total;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
    child: Row(
      children: [
        Text(
          '$current / $total',
          semanticsLabel: '가입 · $current / $total',
          style: const TextStyle(
            fontFamily: 'Paperlogy',
            fontWeight: FontWeight.w700,
            fontSize: 14,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 8,
              child: ColoredBox(
                color: const Color(0xffffffff),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: current / total,
                  child: const ColoredBox(color: AppColors.primary),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class ProfileForm extends StatefulWidget {
  const ProfileForm({this.signup = false, super.key});
  final bool signup;
  @override
  State<ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<ProfileForm> {
  static const retailerMarketOptions = ['동대문', '남대문'];
  static const bankOptions = [
    '우리은행',
    '토스뱅크',
    '국민은행',
    '신한은행',
    '하나은행',
    '기업은행',
    '농협은행',
    '카카오뱅크',
    '케이뱅크',
    'SC제일은행',
    '부산은행',
    'iM뱅크',
    '광주은행',
    '전북은행',
    '경남은행',
    '수협은행',
    '새마을금고',
    '우체국',
    '신협',
    '산업은행',
  ];
  static const activityHourPresets = {
    '주간 09–18': ('09:00', '18:00'),
    '야간 22–06': ('22:00', '06:00'),
  };

  final fields = <String, TextEditingController>{};
  final focusNodes = <String, FocusNode>{};
  final anchors = <String, GlobalKey>{};
  final scrollController = ScrollController();
  final bankSheet = TdsBottomSheetController();
  Map<String, String> errors = {};
  bool submitting = false;
  bool navigatingBack = false;
  bool ready = false,
      terms = false,
      privacy = false,
      working = true,
      leaving = false;
  String document = '',
      photo = '',
      salesChannel = '',
      transport = '',
      activityHours = '';
  String scheduleChoice = '';
  List<String> markets = [], activityDays = [], otherMarkets = [];
  bool marketOtherSelected = false, marketOtherDirty = false;
  int step = 0;
  int? reviewReturnStep;
  FormSaver? saver;

  static final phoneNumberFormat = TdsTextFieldFormat(
    reset: (value) {
      final text = value.trim();
      final domestic = text.startsWith('+82') ? '0${text.substring(3)}' : text;
      return TdsTextFieldFormat.phoneNumber.reset!(domestic);
    },
    transform: (value) {
      final limit = value.startsWith('02') ? 10 : 11;
      final formatted = TdsTextFieldFormat.phoneNumber.transform(value);
      // 초과 입력을 잘라 유효한 다른 번호로 저장하지 않고, 제출 시 오류로 안내한다.
      return value.length > limit
          ? '$formatted${value.substring(limit)}'
          : formatted;
    },
  );

  static final businessNumberFormat = TdsTextFieldFormat(
    reset: (value) => value.replaceAll(RegExp(r'\D'), ''),
    transform: (value) {
      final digits = value.replaceAll(RegExp(r'\D'), '');
      if (digits.length <= 3) return digits;
      if (digits.length <= 5) {
        return '${digits.substring(0, 3)}-${digits.substring(3)}';
      }
      return '${digits.substring(0, 3)}-${digits.substring(3, 5)}-${digits.substring(5)}';
    },
  );

  static final feeFormat = TdsTextFieldFormat(
    reset: (value) => value.replaceAll(',', '').trim(),
    transform: (value) {
      final digits = value.replaceAll(',', '').trim();
      if (!RegExp(r'^\d+$').hasMatch(digits)) return digits;
      return digits.replaceAllMapped(
        RegExp(r'(\d)(?=(\d\d\d)+(?!\d))'),
        (match) => '${match[1]},',
      );
    },
  );

  bool get retailer =>
      AppScope.read(context).session.current!.role == AppRole.retailer;
  bool get editingUncle => !widget.signup && !retailer;
  // 기존 입력·검토 키를 유지한다. 정산 계좌는 역할에 따라 다른 순서에
  // 표시하고, 이용 동의와 선택 사진은 마지막 번호를 공유한다.
  static const bankStep = 6, photoStep = 7;
  List<int> get steps => retailer
      ? const [0, 1, 2, bankStep, 3, 4, 5, photoStep]
      : const [0, bankStep, 2, 3, 4, 5, photoStep];
  bool get reviewing => step == 4 || step == 5 || step == photoStep;
  GlobalKey anchor(String key) => anchors.putIfAbsent(key, GlobalKey.new);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ready) return;
    ready = true;
    final app = AppScope.read(context), a = app.session.current!;
    for (final key in [
      'name',
      'nickname',
      'contact',
      'phone',
      'bankName',
      'bankAccount',
      'bankHolder',
      'fee',
      'businessName',
      'businessNumber',
      'address',
      'postcode',
      'addressSource',
      'addressRoad',
      'addressJibun',
      'addressDetail',
      'deliveryNote',
      'pickupArea',
      'deliveryArea',
      'deadline',
      'holiday',
      'intro',
      'activityStart',
      'activityEnd',
      'marketOther',
    ]) {
      final stored = key == 'fee' ? a.fee?.toString() ?? '' : a.s(key);
      fields[key] = TextEditingController(
        text: key == 'phone'
            ? phoneNumberFormat.transform(phoneNumberFormat.reset!(stored))
            : key == 'businessNumber'
            ? businessNumberFormat.transform(stored)
            : key == 'fee'
            ? feeFormat.transform(stored)
            : stored,
      );
      focusNodes[key] = FocusNode();
    }
    salesChannel = a.s('salesChannel');
    transport = a.s('transport');
    activityHours = a.s('activityHours');
    if (!retailer) {
      if (fields['activityStart']!.text.isEmpty &&
          fields['activityEnd']!.text.isEmpty) {
        final preset = activityHourPresets[activityHours];
        if (preset != null) {
          fields['activityStart']!.text = preset.$1;
          fields['activityEnd']!.text = preset.$2;
        }
      } else {
        activityHours = activityTimeChoice;
      }
    }
    final storedMarkets = [
      for (final market
          in a.list('markets').map((value) => value.toString().trim()))
        if (market.isNotEmpty) market,
    ];
    markets = [
      for (final market in storedMarkets)
        if (retailerMarketOptions.contains(market)) market,
    ];
    otherMarkets = [
      for (final market in storedMarkets)
        if (!retailerMarketOptions.contains(market)) market,
    ];
    marketOtherSelected = otherMarkets.isNotEmpty;
    fields['marketOther']!.text = otherMarkets.join(' · ');
    activityDays = List.of(a.list('activityDays'));
    if (activityDays.isNotEmpty ||
        activityHours.isNotEmpty ||
        fields['activityStart']!.text.isNotEmpty ||
        fields['activityEnd']!.text.isNotEmpty) {
      scheduleChoice =
          activityDays.length == 5 &&
              weekdays.take(5).every(activityDays.contains) &&
              activityHourPresets.containsKey(activityHours)
          ? activityHours
          : 'custom';
    }
    document = a.s('documentId');
    photo = a.s('photoId');
    terms = a.b('terms');
    privacy = a.b('privacy');
    working = a.b('working');
    saver = FormSaver((values) => app.session.saveProfile(values));
    saver!.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  List<String> selectedMarkets() {
    final selected = [
      for (final option in retailerMarketOptions)
        if (markets.contains(option)) option,
    ];
    if (!marketOtherSelected) return selected;
    if (!marketOtherDirty && otherMarkets.isNotEmpty) {
      selected.addAll(otherMarkets.where((market) => market.trim().isNotEmpty));
      return selected.toSet().toList();
    }
    final custom = fields['marketOther']!.text.trim();
    if (custom.isNotEmpty) selected.add(custom);
    return selected.toSet().toList();
  }

  void toggleRetailerMarket(String option) {
    if (markets.contains(option)) {
      markets.remove(option);
    } else {
      markets.add(option);
    }
    changed();
  }

  void toggleOtherMarket() {
    marketOtherSelected = !marketOtherSelected;
    if (marketOtherSelected) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        focusNodes['marketOther']?.requestFocus();
        final target = anchors['marketOther']?.currentContext;
        if (target == null) return;
        await Scrollable.ensureVisible(
          target,
          alignment: .12,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 300),
          curve: TdsMotion.quick,
        );
      });
    }
    changed();
  }

  Data values() => {
    for (final e in fields.entries)
      if (e.key != 'marketOther') e.key: e.value.text.trim(),
    'nickname': fields['nickname']!.text.trim().isEmpty
        ? null
        : fields['nickname']!.text.trim(),
    'fee': feeFormat.reset!(fields['fee']!.text).isEmpty
        ? null
        : feeFormat.reset!(fields['fee']!.text),
    if (!retailer) 'name': fields['contact']!.text.trim(),
    'documentId': document,
    'photoId': photo,
    'terms': terms,
    'privacy': privacy,
    'working': working,
    'salesChannel': salesChannel,
    'markets': selectedMarkets(),
    'transport': transport,
    'activityHours': activityHours,
    'activityStart': fields['activityStart']!.text,
    'activityEnd': fields['activityEnd']!.text,
    'activityDays': List.of(activityDays),
  };
  void changed() {
    if (errors.isNotEmpty) {
      final current = fieldErrors();
      errors = {
        for (final key in errors.keys)
          if (current.containsKey(key)) key: current[key]!,
      };
    }
    if (widget.signup) saver!.change(values());
    setState(() {});
  }

  Widget field(
    String key,
    String title, {
    bool numeric = false,
    bool multiline = false,
    String? placeholder,
    double verticalPadding = 10,
    ValueChanged<String>? onChanged,
  }) => ProfileInputTheme(
    key: anchor(key),
    child: Field(
      title,
      controller: fields[key]!,
      focusNode: focusNodes[key],
      format: key == 'phone'
          ? phoneNumberFormat
          : key == 'businessNumber'
          ? businessNumberFormat
          : key == 'fee'
          ? feeFormat
          : null,
      keyboardType: key == 'phone' ? TextInputType.phone : null,
      numeric: numeric,
      multiline: multiline,
      placeholder: placeholder,
      verticalPadding: verticalPadding,
      error: errors[key],
      onChanged: (value) {
        onChanged?.call(value);
        changed();
      },
    ),
  );

  Widget timeField(
    String key,
    String title, {
    required int initialHour,
    bool optional = false,
  }) => ProfileInputTheme(
    key: anchor(key),
    child: ProfileTimeField(
      label: title,
      value: fields[key]!.text,
      initialHour: initialHour,
      optional: optional,
      error: errors[key],
      onChanged: (value) {
        fields[key]!.text = value;
        if (key == 'activityStart' || key == 'activityEnd') {
          activityHours = activityTimeChoice;
        }
        changed();
      },
    ),
  );

  Future<void> selectRegion(String key, String title) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await openPage<String>(
      context,
      RegionSelectionPage(title: title, value: fields[key]!.text),
    );
    if (!mounted || result == null) return;
    fields[key]!.text = result;
    changed();
  }

  Future<void> selectOtherMarketRegions() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await openPage<String>(
      context,
      RegionSelectionPage(title: '사입 지역', value: otherMarkets.join(' · ')),
    );
    if (!mounted || result == null) return;
    otherMarkets = parseServiceAreas(result).toList();
    marketOtherSelected = otherMarkets.isNotEmpty;
    marketOtherDirty = false;
    fields['marketOther']!.text = otherMarkets.join(' · ');
    changed();
  }

  Widget profilePhoto(Account account) => AttachmentField(
    label: '프로필 사진 (선택)',
    attachLabel: widget.signup ? '프로필 사진 등록하기' : null,
    ids: photo.isEmpty ? [] : [photo],
    preview: Inset(
      child: Align(
        alignment: widget.signup ? Alignment.center : Alignment.centerLeft,
        child: ProfileAvatar(account, photoId: photo, large: true),
      ),
    ),
    onChanged: (ids) {
      photo = ids.firstOrNull ?? '';
      changed();
    },
  );

  Widget regionField(String key, String title) => ProfileInputTheme(
    key: anchor(key),
    child: TdsTextFieldButton(
      key: ValueKey('$key-selector'),
      variant: TdsTextFieldVariant.box,
      label: title,
      labelOption: TdsTextFieldLabelOption.sustain,
      value: fields[key]!.text,
      placeholder: '지역 선택',
      paddingTop: 10,
      paddingBottom: 10,
      hasError: errors[key] != null,
      help: errors[key] == null ? null : Text(errors[key]!),
      onPressed: () => selectRegion(key, title),
    ),
  );

  List<String> get selectableBanks {
    final selected = fields['bankName']!.text.trim();
    if (selected.isEmpty || bankOptions.contains(selected)) return bankOptions;
    return [selected, ...bankOptions];
  }

  Future<void> openBankSheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    bankSheet.open(
      TdsBottomSheetOptions(
        header: '은행을 선택해요',
        headerDescription: const TdsBottomSheetHeaderDescription(
          '정산 계좌에 사용할 은행을 선택해 주세요.',
        ),
        child: TdsBottomSheetSelect(
          animation: false,
          value: fields['bankName']!.text.trim().isEmpty
              ? null
              : fields['bankName']!.text.trim(),
          onChange: (value) {
            fields['bankName']!.text = value;
            changed();
            bankSheet.close();
          },
          options: [
            for (final bank in selectableBanks)
              TdsBottomSheetSelectOption(name: bank, value: bank),
          ],
        ),
      ),
    );
  }

  Widget bankField() => ProfileInputTheme(
    key: anchor('bankName'),
    child: TdsTextFieldButton(
      key: const ValueKey('bank-selector'),
      variant: TdsTextFieldVariant.box,
      label: '은행명',
      labelOption: TdsTextFieldLabelOption.sustain,
      value: fields['bankName']!.text.trim().isEmpty
          ? null
          : fields['bankName']!.text.trim(),
      placeholder: '은행 선택',
      paddingTop: editingUncle ? 6 : 10,
      paddingBottom: editingUncle ? 6 : 10,
      hasError: errors['bankName'] != null,
      help: errors['bankName'] == null ? null : Text(errors['bankName']!),
      onPressed: openBankSheet,
    ),
  );

  static const weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  String get activityTimeChoice {
    final times = (fields['activityStart']!.text, fields['activityEnd']!.text);
    if (times == ('', '')) return '';
    for (final preset in activityHourPresets.entries) {
      if (preset.value == times) return preset.key;
    }
    return '직접 설정';
  }

  String get scheduleSummary {
    final days = [
      for (final day in weekdays)
        if (activityDays.contains(day)) day,
    ];
    final dayText = days.length == 7
        ? '매일'
        : days.isEmpty
        ? '요일 미선택'
        : '${days.join('·')}요일';
    final start = fields['activityStart']!.text;
    final end = fields['activityEnd']!.text;
    final timeText = start.isNotEmpty && end.isNotEmpty
        ? '$start – ${end.compareTo(start) < 0 ? '다음 날 ' : ''}$end'
        : activityHours == '일정에 따라 달라요'
        ? activityHours
        : start.isNotEmpty
        ? '$start부터 · 종료 미선택'
        : end.isNotEmpty
        ? '시작 미선택 · $end까지'
        : activityHours.isNotEmpty
        ? activityHours
        : '시간 미선택';
    return '$dayText · $timeText';
  }

  void selectActivityHours(String value) {
    activityHours = value;
    final (start, end) = activityHourPresets[value] ?? ('', '');
    fields['activityStart']!.text = start;
    fields['activityEnd']!.text = end;
    changed();
  }

  void chooseSchedule(String choice) {
    if (choice == 'custom') {
      setState(() => scheduleChoice = choice);
      return;
    }
    // 시안의 두 시간표는 요일과 시간만 지정한다. 선택한 시장은 유지한다.
    scheduleChoice = scheduleChoice == choice ? '' : choice;
    activityDays = scheduleChoice.isEmpty ? [] : weekdays.take(5).toList();
    selectActivityHours(scheduleChoice);
  }

  Widget scheduleOption(String choice, String title, [String? details]) {
    final checked = scheduleChoice == choice;
    final theme = TdsTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: TdsPalette.white,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Semantics(
          checked: checked,
          inMutuallyExclusiveGroup: true,
          child: Item(
            title,
            subtitle: details,
            trailing: const SizedBox.shrink(),
            leading: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: theme.color('grey400')),
              ),
              padding: const EdgeInsets.all(3),
              child: checked
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.color('blue600'),
                        shape: BoxShape.circle,
                      ),
                    )
                  : null,
            ),
            onTap: () => chooseSchedule(choice),
          ),
        ),
      ),
    );
  }

  Widget activitySchedule() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Section(editingUncle ? '활동 일정' : '활동 일정 (선택)'),
      const Info('활동하는 요일과 시간을 함께 정해 주세요.'),
      if (widget.signup) ...[
        scheduleOption('야간 22–06', '동대문 야간 사입', '월 ~ 금요일 · 22:00 ~ 06:00'),
        scheduleOption('주간 09–18', '주간 / 남대문 사입', '월 ~ 금요일 · 09:00 ~ 18:00'),
        scheduleOption('custom', '요일 / 시간 직접 지정하기'),
      ],
      if (!widget.signup || scheduleChoice == 'custom') ...[
        Inset(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
          child: TdsChip(
            size: TdsChipSize.small,
            wrap: false,
            variant: TdsChipVariant.weak,
            margin: TdsChipMargin.none,
            children: [
              for (final preset in {
                '평일': weekdays.take(5).toList(),
                '주말': weekdays.skip(5).toList(),
                '매일': weekdays,
              }.entries)
                TdsChipItem(
                  text: preset.key,
                  selected:
                      activityDays.length == preset.value.length &&
                      preset.value.every(activityDays.contains),
                  onPressed: () {
                    activityDays =
                        activityDays.length == preset.value.length &&
                            preset.value.every(activityDays.contains)
                        ? []
                        : List.of(preset.value);
                    changed();
                  },
                ),
            ],
          ),
        ),
        Inset(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              const gap = 2.0;
              const size = TdsButtonSize.small;
              final labelWidth = TdsTheme.of(
                context,
              ).platform.size(TdsTypography.t7);
              // 높이 44의 버튼을 42보다 좁게 강제하면 로딩 효과의 최대
              // 높이가 최소 높이보다 작아진다. 좁은 폭에서는 다음 줄로 보낸다.
              final minWidth = (labelWidth + size.padding * 2).clamp(
                42.0,
                double.infinity,
              );
              final fits =
                  constraints.maxWidth >=
                  weekdays.length * minWidth + (weekdays.length - 1) * gap;
              final buttons = [
                for (final day
                    in widget.signup
                        ? [weekdays.last, ...weekdays.take(6)]
                        : weekdays)
                  Semantics(
                    selected: activityDays.contains(day),
                    child: SizedBox(
                      height: fits ? 44 : null,
                      child: TdsButton(
                        key: ValueKey('activity-day-$day'),
                        size: size,
                        color: activityDays.contains(day)
                            ? TdsButtonColor.primary
                            : TdsButtonColor.dark,
                        variant: activityDays.contains(day)
                            ? TdsButtonVariant.fill
                            : TdsButtonVariant.weak,
                        semanticLabel: '$day요일',
                        onPressed: () {
                          if (activityDays.contains(day)) {
                            activityDays.remove(day);
                          } else {
                            activityDays.add(day);
                          }
                          changed();
                        },
                        child: Text(day),
                      ),
                    ),
                  ),
              ];
              if (!fits) {
                return Wrap(spacing: gap, runSpacing: gap, children: buttons);
              }
              return Row(
                children: [
                  for (var i = 0; i < buttons.length; i++) ...[
                    if (i > 0) const SizedBox(width: gap),
                    Expanded(child: buttons[i]),
                  ],
                ],
              );
            },
          ),
        ),
        Choices(
          options: const ['주간 09–18', '야간 22–06', '일정에 따라 달라요'],
          value: activityHours,
          onChanged: selectActivityHours,
        ),
        timeField('activityStart', '활동 시작', initialHour: 22, optional: true),
        timeField('activityEnd', '활동 종료', initialHour: 6, optional: true),
        Info(scheduleSummary),
        const Info('종료가 시작보다 이르면 다음 날 종료예요.'),
      ],
    ],
  );
  @override
  void dispose() {
    saver?.removeListener(_refresh);
    bankSheet.dispose();
    for (final c in fields.values) {
      c.dispose();
    }
    for (final focus in focusNodes.values) {
      focus.dispose();
    }
    scrollController.dispose();
    super.dispose();
  }

  Future<void> leave({bool selectRole = false}) async {
    if (submitting || navigatingBack) return;
    setState(() => navigatingBack = true);
    try {
      if (widget.signup) await saver!.flush();
      if (!mounted) return;
      if (widget.signup && !selectRole && reviewReturnStep != null) {
        final target = reviewReturnStep!;
        reviewReturnStep = null;
        goToStep(target);
        return;
      }
      if (widget.signup && !selectRole && step > 0) {
        goToStep(steps[steps.indexOf(step) - 1]);
        return;
      }
      if (widget.signup) {
        await openPage(context, const RolePage(closeOnSelect: true));
        if (mounted) {
          errors.clear();
          reviewReturnStep = null;
          goToStep(0);
        }
        return;
      }
      setState(() => leaving = true);
      Navigator.maybePop(context);
    } catch (_) {
      /* Saver displays the failure and retains the form. */
    } finally {
      if (mounted) setState(() => navigatingBack = false);
    }
  }

  Future<void> chooseRole() => leave(selectRole: true);

  void goToStep(int next) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => step = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scrollController.hasClients) scrollController.jumpTo(0);
    });
  }

  Map<String, String> fieldErrors() => profileFieldErrors(
    values(),
    role: AppScope.read(context).session.current!.role!,
    requireSalesChannel: widget.signup && retailer,
    requireBankAccount: widget.signup,
  );

  List<String> keysForStep(int n) => switch (n) {
    0 => [
      if (retailer) 'name',
      'contact',
      'phone',
      'nickname',
      if (retailer) 'salesChannel',
    ],
    bankStep => ['bankName', 'bankAccount', 'bankHolder'],
    1 => ['businessName', 'businessNumber', 'documentId'],
    2 =>
      retailer
          ? ['address', 'addressDetail']
          : ['pickupArea', 'deliveryArea', 'fee', 'deadline'],
    3 => retailer ? [] : ['activityStart', 'activityEnd'],
    5 => ['terms', 'privacy'],
    _ => [],
  };

  void focusFailure(String first) {
    if (widget.signup) {
      final targetStep = steps.firstWhere(
        (n) => keysForStep(n).contains(first),
        orElse: () => step,
      );
      if (step != targetStep) {
        if (reviewing) reviewReturnStep = step;
        goToStep(targetStep);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final target = anchors[first]?.currentContext;
      if (target == null) return;
      final focus = focusNodes[first];
      if (focus?.context != null) {
        focus!.requestFocus();
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      // 입력창의 기본 포커스 스크롤이 끝난 뒤 오류 필드 전체를 배치한다.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !target.mounted) return;
      await Scrollable.ensureVisible(
        target,
        alignment: .12,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        curve: TdsMotion.quick,
      );
    });
  }

  void applyFailures(Map<String, String> failures) {
    setState(() => errors = failures);
    if (failures.isEmpty) return;
    focusFailure(failures.keys.first);
  }

  bool validate() {
    final current = fieldErrors();
    final keys = !widget.signup || reviewing
        ? [
            for (final n in steps)
              if (step == 5 || step == photoStep || !widget.signup || n != 5)
                ...keysForStep(n),
          ]
        : keysForStep(step);
    final failures = {
      for (final key in keys)
        if (current.containsKey(key)) key: current[key]!,
    };
    applyFailures(failures);
    if (failures.isEmpty) return true;
    return false;
  }

  String phoneAvailabilityMessage(Object error) {
    if (error is AppFailure) return error.message;
    return '연락처 중복 여부를 확인하지 못했어요. 잠시 후 다시 시도해 주세요.';
  }

  Future<bool> ensurePhoneAvailable() async {
    final session = AppScope.read(context).session;
    while (mounted) {
      final phone = fields['phone']!.text.trim();
      if (!isValidKoreanPhone(phone)) {
        applyFailures({'phone': '연락처를 010-1234-5678 형식으로 입력해 주세요.'});
        return false;
      }
      final normalized = normalizeKoreanPhone(phone);
      try {
        final available = await session.checkPhoneAvailable(normalized);
        if (!mounted) return false;
        if (normalizeKoreanPhone(fields['phone']!.text) != normalized) continue;
        if (available) return true;
        applyFailures({'phone': '이미 가입된 연락처예요.'});
        return false;
      } catch (error) {
        if (!mounted) return false;
        if (normalizeKoreanPhone(fields['phone']!.text) != normalized) continue;
        applyFailures({'phone': phoneAvailabilityMessage(error)});
        return false;
      }
    }
    return false;
  }

  Future<void> openAddressSearch() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await openPage<AddressSearchResult>(
      context,
      const AddressSearchPage(),
    );
    if (!mounted || result == null) return;
    if (fields['address']!.text.trim() != result.displayAddress) {
      fields['addressDetail']!.clear();
    }
    fields['address']!.text = result.displayAddress;
    fields['postcode']!.text = result.postcode;
    fields['addressSource']!.text = result.source;
    fields['addressRoad']!.text = result.roadAddress;
    fields['addressJibun']!.text = result.jibunAddress;
    changed();
  }

  Future<void> submit() async {
    if (submitting || navigatingBack || !validate()) return;
    final needsPhoneAvailability =
        !widget.signup || step == 0 || step == photoStep;
    final app = AppScope.read(context);
    setState(() => submitting = true);
    try {
      if (needsPhoneAvailability && !await ensurePhoneAvailable()) return;
      if (!mounted || !validate()) return;
      final checkedPhone = normalizeKoreanPhone(fields['phone']!.text);
      if (widget.signup) await saver!.flush();
      if (!mounted) return;
      if (needsPhoneAvailability &&
          checkedPhone != normalizeKoreanPhone(fields['phone']!.text) &&
          !await ensurePhoneAvailable()) {
        return;
      }
      if (!mounted || !validate()) return;
      if (widget.signup && step != photoStep) {
        final target = reviewReturnStep ?? steps[steps.indexOf(step) + 1];
        reviewReturnStep = null;
        goToStep(target);
        return;
      }
      if (widget.signup) await app.session.prepareRoleOnboarding();
      if (!mounted) return;
      await app.session.saveProfile(values(), complete: true);
      if (!widget.signup && mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      final message = error.toString();
      if (message.contains('연락처') &&
          (message.contains('이미') || message.contains('중복'))) {
        applyFailures({'phone': '이미 가입된 연락처예요.'});
        return;
      }
      rethrow;
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  Widget addressField() => ProfileInputTheme(
    key: anchor('address'),
    child: TdsTextFieldButton(
      key: const ValueKey('address-selector'),
      variant: TdsTextFieldVariant.box,
      label: '주소',
      labelOption: TdsTextFieldLabelOption.sustain,
      value: fields['address']!.text.trim().isEmpty
          ? null
          : fields['address']!.text.trim(),
      placeholder: '주소 검색',
      paddingTop: 10,
      paddingBottom: 10,
      hasError: errors['address'] != null,
      help: errors['address'] == null ? null : Text(errors['address']!),
      onPressed: openAddressSearch,
    ),
  );

  Widget otherMarketField() => field(
    'marketOther',
    '사입 시장 직접 입력',
    placeholder: '예: 평화시장',
    onChanged: (_) => marketOtherDirty = true,
  );

  Widget marketChoice() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Section(editingUncle ? '사입 시장' : '사입 시장 / 사입처 (선택)'),
      Inset(
        child: TdsChip(
          wrap: false,
          variant: TdsChipVariant.weak,
          margin: TdsChipMargin.none,
          children: [
            for (final option in retailerMarketOptions)
              TdsChipItem(
                text: option,
                selected: markets.contains(option),
                onPressed: () => toggleRetailerMarket(option),
              ),
            TdsChipItem(
              text: '그 외',
              selected: marketOtherSelected,
              onPressed: editingUncle
                  ? () {
                      marketOtherSelected = !marketOtherSelected;
                      changed();
                    }
                  : toggleOtherMarket,
            ),
          ],
        ),
      ),
      if (marketOtherSelected)
        if (editingUncle)
          ProfileInputTheme(
            child: TdsTextFieldButton(
              key: const ValueKey('marketOther-selector'),
              variant: TdsTextFieldVariant.box,
              label: '사입 지역',
              labelOption: TdsTextFieldLabelOption.sustain,
              value: otherMarkets.join(' · '),
              placeholder: '지역 선택',
              paddingTop: 10,
              paddingBottom: 10,
              onPressed: selectOtherMarketRegions,
            ),
          )
        else
          otherMarketField(),
    ],
  );

  Widget reviewSection(String title, int target, List<Widget> children) =>
      FigmaSurface(
        children: [
          TdsListRow(
            contents: TdsListRowTexts(
              type: TdsListRowTextType.row1TypeA,
              top: Text(title),
            ),
            right: TdsTextButton(
              key: ValueKey('review-edit-$target'),
              size: TdsTextButtonSize.small,
              onPressed: () {
                reviewReturnStep = 4;
                goToStep(target);
              },
              child: const Text('수정'),
            ),
          ),
          ...children,
        ],
      );

  Widget uncleReview() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      reviewSection('연락처 정보', 0, [
        QuantityRow('이름', fields['contact']!.text, leftRatio: 34),
        QuantityRow('연락처', fields['phone']!.text, leftRatio: 34),
      ]),
      reviewSection('활동 지역·운영 정보', 2, [
        QuantityRow('도매 픽업 지역', fields['pickupArea']!.text, leftRatio: 42),
        QuantityRow('소매 배송 지역', fields['deliveryArea']!.text, leftRatio: 42),
        QuantityRow('요청 마감시간', fields['deadline']!.text),
        if (fields['fee']!.text.trim().isNotEmpty)
          QuantityRow('거래 수수료', '${fields['fee']!.text.trim()}원/건'),
        QuantityRow('업무 상태', working ? '업무 중' : '휴무'),
        if (fields['holiday']!.text.trim().isNotEmpty)
          Item('휴무·안내사항', subtitle: fields['holiday']!.text),
        if (fields['intro']!.text.trim().isNotEmpty)
          Item('소개', subtitle: fields['intro']!.text),
      ]),
      reviewSection('정산 계좌', bankStep, [
        QuantityRow(
          fields['bankName']!.text,
          fields['bankAccount']!.text,
          leftRatio: 34,
        ),
        QuantityRow('예금주명', fields['bankHolder']!.text),
      ]),
      reviewSection('사입 시장·활동 일정', 3, [
        QuantityRow(
          '사입 시장',
          selectedMarkets().isEmpty ? '미선택' : selectedMarkets().join(' · '),
        ),
        QuantityRow('활동 일정', scheduleSummary, leftRatio: 30),
      ]),
    ],
  );

  Widget uncleConsent() => FigmaSurface(
    children: [
      TdsAgreementV3SingleCheckboxField(
        '필수 항목 전체 동의',
        key: const ValueKey('uncle-consent-all'),
        type: TdsAgreementV3Size.big,
        checked: terms && privacy,
        withBorder: true,
        onCheckedChange: (value) {
          terms = privacy = value;
          changed();
        },
      ),
      const TdsSpacing(12),
      TdsAgreementV3SingleCheckboxField(
        '서비스 이용 동의 확인',
        key: anchor('terms'),
        type: TdsAgreementV3Size.medium,
        checked: terms,
        necessity: TdsAgreementV3Necessity.mandatory,
        arrowType: TdsAgreementV3Arrow.link,
        onArrowPressEnd: () => openLegalDocument(context, LegalDocument.terms),
        onCheckedChange: (value) {
          terms = value;
          changed();
        },
      ),
      if (errors['terms'] != null)
        Semantics(liveRegion: true, child: Info(errors['terms']!, error: true)),
      TdsAgreementV3SingleCheckboxField(
        '개인정보 처리 동의 확인',
        key: anchor('privacy'),
        type: TdsAgreementV3Size.medium,
        checked: privacy,
        necessity: TdsAgreementV3Necessity.mandatory,
        arrowType: TdsAgreementV3Arrow.link,
        onArrowPressEnd: () =>
            openLegalDocument(context, LegalDocument.privacy),
        onCheckedChange: (value) {
          privacy = value;
          changed();
        },
      ),
      if (errors['privacy'] != null)
        Semantics(
          liveRegion: true,
          child: Info(errors['privacy']!, error: true),
        ),
      const TdsSpacing(12),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), a = app.session.current!;
    final retailer = a.role == AppRole.retailer;
    bool show(int n) => !widget.signup || step == n;
    final headings = [
      '연락받을 정보를 알려주세요',
      '사업자 정보를 확인해 주세요',
      retailer ? '상품을 받을 곳을 알려주세요' : '활동 지역을 알려주세요',
      retailer ? '어디에서 사입하시나요?' : '사입 시장과 일정을 알려주세요',
      retailer ? '입력한 정보를 확인해 주세요' : '가입 정보를 확인해 주세요',
      '이용에 필요한 동의를 확인해요',
      '정산받을 계좌를 알려주세요',
      '사입삼춘에 오신 것을 환영해요!',
    ];
    return TdsBottomSheetProvider(
      controller: bankSheet,
      child: PopScope(
        canPop: leaving || !widget.signup,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) leave();
        },
        child: PageFrame(
          title: widget.signup ? '${a.role!.label} 가입' : '내 정보 수정',
          scrollKey: 'profile-${widget.signup ? step : 'edit'}',
          scrollController: scrollController,
          back: !widget.signup,
          bottom: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ActionButton(
                !widget.signup
                    ? '저장하기'
                    : step == photoStep
                    ? '사입삼춘 시작하기'
                    : reviewReturnStep != null
                    ? '수정 완료'
                    : '다음',
                bottom: true,
                hasPaddingBottom: true,
                key: ValueKey('profile-submit-$step'),
                onPressed: submit,
              ),
              if (widget.signup)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 8,
                  ),
                  child: TdsTextButton(
                    size: TdsTextButtonSize.small,
                    colorToken: 'grey600',
                    disabled: submitting || navigatingBack,
                    onPressed: leave,
                    child: const SizedBox(
                      height: 44,
                      child: Center(child: Text('이전')),
                    ),
                  ),
                ),
            ],
          ),
          children: [
            if (widget.signup) ...[
              SignupProgress(
                current: step == photoStep
                    ? steps.length - 1
                    : steps.indexOf(step) + 1,
                total: steps.length - 1,
              ),
              PageHeading(
                headings[step],
                description: switch (step) {
                  0 => '사입 요청과 물건 전달을 위해서만 안전하게 사용해요',
                  1 => '제출해주신 서류는 사업자 확인을 위해 사용해요',
                  2 =>
                    retailer
                        ? '사입삼촌이 사입을 마친 후 물건을 전달할 곳이에요'
                        : '주로 사입하고 배송하는 지역을 알려주세요',
                  3 =>
                    retailer ? '사장님의 주 거래 시장을 알려주세요' : '주로 활동하시는 시장과 시간을 알려주세요',
                  4 => '작성하신 정보가 맞는지 확인해 주세요',
                  bankStep => '정산·환불에 사용할 본인 계좌를 입력해 주세요. 거래처에는 공개되지 않아요.',
                  photoStep => '지금 올리지 않아도 괜찮아요. 나중에 언제든 등록할 수 있어요.',
                  _ => '안전한 서비스 이용을 위해 동의가 필요해요',
                },
              ),
            ],
            if (editingUncle) FigmaSurface(children: [profilePhoto(a)]),
            if (show(0))
              FigmaSurface(
                radius: 20,
                children: [
                  if (!widget.signup) const Section('담당자 정보'),
                  if (retailer) field('name', '매장명'),
                  field('contact', retailer ? '담당자명' : '이름(실명)'),
                  field('phone', '연락처', placeholder: '010-1234-5678'),
                  if (retailer)
                    Column(
                      key: anchor('salesChannel'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Section('판매 채널'),
                        const Info('온라인과 오프라인을 함께 선택할 수 있어요.'),
                        Inset(
                          child: TdsChip(
                            wrap: true,
                            variant: TdsChipVariant.weak,
                            margin: TdsChipMargin.none,
                            children: [
                              for (final channel in const ['온라인', '오프라인'])
                                TdsChipItem(
                                  text: channel,
                                  selected: salesChannel.contains(channel),
                                  onPressed: () {
                                    final selected = <String>{
                                      if (salesChannel.contains('온라인')) '온라인',
                                      if (salesChannel.contains('오프라인')) '오프라인',
                                    };
                                    if (!selected.add(channel)) {
                                      selected.remove(channel);
                                    }
                                    salesChannel = selected.length == 2
                                        ? '온라인·오프라인 병행'
                                        : selected.firstOrNull ?? '';
                                    changed();
                                  },
                                ),
                            ],
                          ),
                        ),
                        if (errors['salesChannel'] != null)
                          Semantics(
                            liveRegion: true,
                            child: Info(errors['salesChannel']!, error: true),
                          ),
                      ],
                    ),
                ],
              ),
            if (show(bankStep))
              FigmaSurface(
                radius: 20,
                children: [
                  if (!widget.signup) ...[
                    const Section('정산 계좌'),
                    if (!editingUncle)
                      const Inset(
                        child: Info(
                          '정산·환불에 사용할 본인 계좌를 입력해 주세요. 거래처에는 공개되지 않아요.',
                        ),
                      ),
                  ],
                  bankField(),
                  field(
                    'bankAccount',
                    '계좌번호',
                    numeric: true,
                    verticalPadding: editingUncle ? 6 : 10,
                  ),
                  field(
                    'bankHolder',
                    '예금주명',
                    verticalPadding: editingUncle ? 6 : 10,
                  ),
                ],
              ),
            if ((widget.signup && step == photoStep) ||
                (!widget.signup && !editingUncle))
              FigmaSurface(radius: 20, children: [profilePhoto(a)]),
            if (retailer && show(1))
              FigmaSurface(
                radius: 20,
                children: [
                  if (!widget.signup) const Section('사업자 정보'),
                  AttachmentField(
                    key: anchor('documentId'),
                    label: '사업자등록증 (필수)',
                    document: true,
                    error: errors['documentId'],
                    ids: document.isEmpty ? [] : [document],
                    onChanged: (ids) {
                      document = ids.firstOrNull ?? '';
                      changed();
                    },
                  ),
                  field('businessName', '사업자명'),
                  field(
                    'businessNumber',
                    '사업자등록번호',
                    numeric: true,
                    placeholder: '111-11-11111',
                  ),
                  const Info('서류 제출과 사업자 검증은 별개예요.'),
                ],
              ),
            if (show(2))
              FigmaSurface(
                radius: 20,
                children: [
                  if (retailer) ...[
                    if (!widget.signup) const Section('기본 배송지'),
                    addressField(),
                    if (fields['postcode']!.text.trim().isNotEmpty)
                      Info('우편번호 ${fields['postcode']!.text.trim()}'),
                    field('addressDetail', '상세주소'),
                    if (!widget.signup)
                      field('deliveryNote', '배송 참고사항', multiline: true),
                    if (!widget.signup) const Info('변경한 기본 배송지는 새 요청부터 적용돼요.'),
                  ] else ...[
                    if (!widget.signup) const Section('활동·운영 정보'),
                    if (editingUncle)
                      marketChoice()
                    else
                      regionField('pickupArea', '도매 픽업 지역'),
                    regionField('deliveryArea', '소매 배송 지역'),
                    if (!editingUncle) ...[
                      field(
                        'fee',
                        '거래 수수료 (원/건, 선택)',
                        numeric: true,
                        placeholder: '예: 3000',
                      ),
                      timeField('deadline', '요청 마감시간', initialHour: 23),
                      field('holiday', '휴무·안내사항', multiline: true),
                    ],
                    field('intro', '소개', multiline: true),
                    Toggle(
                      '업무 중',
                      value: working,
                      onChanged: (v) {
                        working = v;
                        changed();
                      },
                    ),
                    const Info('휴무로 바꾸어도 이미 수락한 요청은 유지돼요.'),
                  ],
                ],
              ),
            if (show(3) && !editingUncle)
              FigmaSurface(
                children: [marketChoice(), if (!retailer) activitySchedule()],
              ),
            if (widget.signup && step == 4 && !retailer) uncleReview(),
            if (widget.signup && step == 4 && retailer) ...[
              reviewSection('연락처 정보', 0, [
                QuantityRow('매장명', fields['name']!.text, leftRatio: 34),
                QuantityRow('담당자명', fields['contact']!.text, leftRatio: 34),
                QuantityRow('연락처', fields['phone']!.text, leftRatio: 34),
                QuantityRow('역할', a.role!.label),
              ]),
              reviewSection('정산 계좌', bankStep, [
                QuantityRow(
                  fields['bankName']!.text,
                  fields['bankAccount']!.text,
                  leftRatio: 34,
                ),
                QuantityRow('예금주명', fields['bankHolder']!.text),
              ]),
              reviewSection('사업자 정보', 1, [
                QuantityRow('판매 채널', salesChannel, leftRatio: 32),
                QuantityRow(
                  '사업자명',
                  fields['businessName']!.text,
                  leftRatio: 34,
                ),
                QuantityRow(
                  '사업자등록번호',
                  fields['businessNumber']!.text,
                  leftRatio: 44,
                ),
                QuantityRow('사업자 서류', document.isEmpty ? '미첨부' : '첨부 완료'),
              ]),
              reviewSection('기본 배송지', 2, [
                if (fields['postcode']!.text.trim().isNotEmpty)
                  QuantityRow('우편번호', fields['postcode']!.text.trim()),
                Item(
                  '기본 배송지',
                  subtitle: [
                    fields['address']!.text.trim(),
                    fields['addressDetail']!.text.trim(),
                  ].where((value) => value.isNotEmpty).join(' '),
                ),
              ]),
              reviewSection('사입 시장', 3, [
                QuantityRow(
                  '사입 시장',
                  selectedMarkets().isEmpty
                      ? '미선택'
                      : selectedMarkets().join(' · '),
                ),
              ]),
            ],
            if (widget.signup && step == 5 && !retailer) uncleConsent(),
            if (widget.signup && step == 5 && retailer) ...[
              Inset(
                child: TdsAgreementV3SingleCheckboxField(
                  '필수 항목 전체 동의',
                  type: TdsAgreementV3Size.big,
                  checked: terms && privacy,
                  withBorder: true,
                  onCheckedChange: (value) {
                    terms = privacy = value;
                    changed();
                  },
                ),
              ),
              FigmaSurface(
                children: [
                  const Section('필수 동의'),
                  Inset(
                    key: anchor('terms'),
                    child: TdsCheckbox(
                      checked: terms,
                      onChanged: (v) {
                        terms = v;
                        changed();
                      },
                      child: const Text('[필수] 서비스 이용 동의 확인'),
                    ),
                  ),
                  if (errors['terms'] != null)
                    Semantics(
                      liveRegion: true,
                      child: Info(errors['terms']!, error: true),
                    ),
                  Inset(
                    key: anchor('privacy'),
                    child: TdsCheckbox(
                      checked: privacy,
                      onChanged: (v) {
                        privacy = v;
                        changed();
                      },
                      child: const Text('[필수] 개인정보 처리 동의 확인'),
                    ),
                  ),
                  if (errors['privacy'] != null)
                    Semantics(
                      liveRegion: true,
                      child: Info(errors['privacy']!, error: true),
                    ),
                ],
              ),
              FigmaSurface(
                children: [
                  const Section('약관 전문 보기'),
                  for (final document in LegalDocument.values)
                    Item(
                      '${document.title} 전문 보기',
                      onTap: () => openLegalDocument(context, document),
                    ),
                ],
              ),
            ],
            // 자동 저장 결과가 입력칸 위에 끼어들면 키보드가 열린 상태에서
            // 폼과 터치 위치가 이동한다. 안내는 현재 단계의 입력 뒤에 둔다.
            if (saver!.error != null) ...[
              Semantics(
                liveRegion: true,
                child: Info(saver!.error!, error: true),
              ),
              ActionButton(
                '저장 다시 시도',
                weak: true,
                onPressed: () => saver!.flush(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<void> openLegalDocument(
  BuildContext context,
  LegalDocument document,
) async {
  final opened = await document.open();
  if (!context.mounted || opened) return;
  await openPage<void>(
    context,
    PolicyPage(
      document.title,
      '브라우저를 열지 못했어요. 다시 시도하거나 아래 주소를 브라우저에서 열어 주세요.\n${document.url}',
    ),
  );
}

class PolicyPage extends StatelessWidget {
  const PolicyPage(this.title, this.description, {super.key});
  final String title, description;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: title,
    children: [
      FigmaSurface(children: [Info(description)]),
    ],
  );
}

class NotificationSettingsPage extends StatelessWidget {
  const NotificationSettingsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        settings = mapOf(app.session.current!.data, 'notificationSettings');
    return PageFrame(
      title: '알림 설정',
      children: [
        FigmaSurface(
          children: [
            for (final e in {
              'connection': '거래처 연결',
              'request': '사입 요청·처리·미송',
              'delivery': '전달·수령·문제',
              'chat': '새 메시지',
            }.entries)
              Toggle(
                e.value,
                value: settings[e.key] != false,
                onChanged: (v) async {
                  try {
                    await app.session.saveProfile({
                      'notificationSettings': {...settings, e.key: v},
                    });
                  } catch (error) {
                    if (context.mounted) {
                      await confirm(context, '저장하지 못했어요', error.toString());
                    }
                  }
                },
              ),
          ],
        ),
        const Info('받고 싶은 알림을 선택해요. 설정과 관계없이 알림함에서 전체 이력을 확인할 수 있어요.'),
        if (app.push case final push?)
          FigmaSurface(
            children: [
              Info(
                push.enabled
                    ? '이 기기의 알림이 켜져 있어요.'
                    : '새 소식을 바로 받으려면 기기 알림을 허용해 주세요.',
              ),
              if (!push.configured) const Info('알림 서비스 설정이 아직 준비되지 않았어요.'),
              if (push.error case final error?) Info(error),
              ActionButton('알림 허용', onPressed: push.requestPermission),
              ActionButton('기기 알림 설정', onPressed: push.openSettings),
              if (push.liveSupported) ...[
                Toggle(
                  '잠금화면에서 사입 진행 보기',
                  value: push.liveEnabled,
                  onChanged: push.setLiveEnabled,
                ),
                const Info(
                  '주문 상세에서 진행 알림을 시작할 수 있어요. 지원하는 iPhone에서는 Dynamic Island에도 표시돼요.',
                ),
              ],
            ],
          ),
      ],
    );
  }
}

class MyPage extends StatelessWidget {
  const MyPage({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), a = app.session.current!;
    final theme = TdsTheme.of(context);
    final retailer = a.role == AppRole.retailer;
    final address = [
      a.s('address').trim(),
      a.s('addressDetail').trim(),
    ].where((value) => value.isNotEmpty).join('\n');
    final markets = [
      for (final market
          in a.list('markets').map((value) => value.toString().trim()))
        if (market.isNotEmpty) market,
    ];
    final notifications = mapOf(a.data, 'notificationSettings');
    final enabledNotifications = [
      'connection',
      'request',
      'delivery',
      'chat',
    ].where((key) => notifications[key] != false).length;
    Widget divider() => const Padding(
      padding: EdgeInsets.symmetric(horizontal: 24),
      child: TdsBorder(),
    );
    Widget infoRow(String label, String value) => TdsListRow(
      contents: TdsListRowTexts(
        type: TdsListRowTextType.row2TypeA,
        top: Text(label),
        bottom: Text(value),
        topProps: TdsListRowTextStyle(
          typography: TdsTypography.t7,
          color: theme.color('grey600'),
        ),
        bottomProps: const TdsListRowTextStyle(
          typography: TdsTypography.t6,
          fontWeight: TdsFontWeight.semibold,
        ),
      ),
    );
    void editProfile() => openPage(context, const ProfileForm());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TdsBorder(),
        const TdsSpacing(12),
        FigmaSurface(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TdsBadge(
                          size: TdsBadgeSize.small,
                          color: TdsBadgeColor.blue,
                          variant: TdsBadgeVariant.weak,
                          child: Text(a.role!.label),
                        ),
                        const TdsSpacing(12),
                        TdsText(
                          a.name,
                          typography: TdsTypography.t2,
                          fontWeight: TdsFontWeight.bold,
                        ),
                        if (retailer && a.s('contact').isNotEmpty) ...[
                          const TdsSpacing(4),
                          TdsText(
                            '${a.s('contact')} · 담당자',
                            typography: TdsTypography.t6,
                            color: theme.color('grey600'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  ProfileAvatar(a, large: true),
                ],
              ),
            ),
            divider(),
            if (retailer) ...[
              infoRow('기본 배송지', address.isEmpty ? '배송지를 등록해 주세요' : address),
              divider(),
              infoRow('사입 시장', markets.isEmpty ? '등록 전' : markets.join(' · ')),
            ] else ...[
              infoRow('사입 시장', markets.isEmpty ? '등록 전' : markets.join(' · ')),
              divider(),
              infoRow(
                '소매 배송 지역',
                a.s('deliveryArea').trim().isEmpty
                    ? '배송 지역을 등록해 주세요'
                    : a.s('deliveryArea').trim(),
              ),
              divider(),
              TdsListRow(
                contents: const TdsListRowTexts(
                  type: TdsListRowTextType.row1TypeA,
                  top: Text('업무 상태'),
                ),
                right: TdsBadge(
                  size: TdsBadgeSize.small,
                  color: a.b('working')
                      ? TdsBadgeColor.green
                      : TdsBadgeColor.yellow,
                  variant: TdsBadgeVariant.weak,
                  child: Text(a.b('working') ? '업무 중' : '휴무 중'),
                ),
              ),
            ],
            const TdsSpacing(8),
            Inset(
              child: TdsButton(
                display: TdsButtonDisplay.block,
                size: TdsButtonSize.large,
                variant: TdsButtonVariant.weak,
                onPressed: editProfile,
                child: const Text('프로필 수정'),
              ),
            ),
          ],
        ),
        const Section('결제'),
        FigmaSurface(
          children: [
            Item(
              '결제 관리',
              leading: const FigmaIcon('document'),
              subtitle: retailer ? '청구서 · 결제 수단 · 송금 내역' : '청구서 · 입금 내역',
              onTap: () => openPage(context, const PaymentManagementPage()),
            ),
          ],
        ),
        const Section('설정'),
        FigmaSurface(
          children: [
            if (app.personalTerms case final terms?)
              Item(
                '내 주문서 사전',
                leading: const FigmaIcon('document'),
                subtitle: '상가·도매처 별칭과 인사말 관리',
                onTap: () => openPage(context, PersonalTermsPage(terms)),
              ),
            Item(
              '사업자 서류',
              leading: const FigmaIcon('document'),
              subtitle: a.s('documentId').isEmpty ? '미등록' : '제출됨 · 검증 전',
              onTap: () => openPage(
                context,
                PageFrame(
                  title: '사업자 서류',
                  children: [
                    const Info('서류 제출 상태예요. 실제 사업자 검증은 연결되지 않았어요.'),
                    if (a.s('documentId').isNotEmpty)
                      AttachmentPreview(a.s('documentId')),
                  ],
                ),
              ),
            ),
            Item(
              '알림 설정',
              leading: const FigmaIcon('bell'),
              subtitle: enabledNotifications == 4
                  ? '모든 알림 켜짐'
                  : enabledNotifications == 0
                  ? '모든 알림 꺼짐'
                  : '4개 중 $enabledNotifications개 알림 켜짐',
              onTap: () => openPage(context, const NotificationSettingsPage()),
            ),
            Item(
              '계정 연결 정보',
              leading: const FigmaIcon('person'),
              subtitle: app.session.isRemote
                  ? '${a.s('provider')} · ${a.s('email', a.s('label'))}'
                  : '로컬 계정 · ${a.s('label')}',
              onTap: () => openPage(
                context,
                PolicyPage(
                  '계정 연결 정보',
                  app.session.isRemote
                      ? '소셜 계정으로 로그인했어요. 가입정보와 거래 기록은 서버에 저장되며 같은 계정으로 다른 기기에서도 확인할 수 있어요. 가입 후 역할 변경은 제공하지 않아요.'
                      : '현재 이 기기에 저장되는 로컬 계정으로 이용 중이에요. 가입 후 역할 변경은 제공하지 않아요.',
                ),
              ),
            ),
          ],
        ),
        FigmaSurface(
          children: [
            for (final document in LegalDocument.values)
              Item(
                document.title,
                onTap: () => openLegalDocument(context, document),
              ),
          ],
        ),
        const TdsSpacing(24),
        ActionButton(
          '로그아웃',
          weak: true,
          onPressed: () async {
            if (await confirm(
              context,
              '로그아웃할까요?',
              app.session.isRemote
                  ? '서버에 저장된 거래 기록은 유지돼요. 같은 소셜 계정으로 다시 로그인하면 이어서 이용할 수 있어요.'
                  : '이 기기에 저장한 거래 기록은 유지돼요. 다른 계정을 선택하면 상대방 화면을 확인할 수 있어요.',
            )) {
              await app.session.signOut();
            }
          },
        ),
        Center(
          child: SizedBox(
            height: 48,
            child: TdsTextButton(
              size: TdsTextButtonSize.small,
              colorToken: 'grey600',
              onPressed: () => openPage(context, const AccountDeletionPage()),
              child: const Text('회원 탈퇴'),
            ),
          ),
        ),
      ],
    );
  }
}
