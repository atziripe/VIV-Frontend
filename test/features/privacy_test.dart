import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:viv/core/theme/viv_theme.dart';
import 'package:viv/core/widgets/widgets.dart';
import 'package:viv/data/api/viv_api.dart';
import 'package:viv/data/models/account.dart';
import 'package:viv/data/models/catalog.dart';
import 'package:viv/data/models/me.dart';
import 'package:viv/data/models/onboarding.dart';
import 'package:viv/features/onboarding/onboarding_draft.dart';
import 'package:viv/features/onboarding/onboarding_screens.dart';
import 'package:viv/features/profile/pending_deletion_banner.dart';
import 'package:viv/features/profile/privacy_screen.dart';
import 'package:viv/features/profile/profile_screen.dart';
import 'package:viv/features/auth/auth_repository.dart';

import '../helpers/fakes.dart';

class _MockVivApi extends Mock implements VivApi {}

final _pendingMe = Me.fromJson({
  'id': 'u1',
  'name': 'Atziri',
  'onboarding_completed': true,
  'pending_deletion_at': '2026-11-18T10:00:00Z',
});

void main() {
  late MockAuthRepository auth;
  late _MockVivApi api;

  setUpAll(() {
    registerFallbackValue(ConsentPurpose.aiProcessing);
    registerFallbackValue(IneligibilityReason.notSure);
    registerFallbackValue(_completeDraft.toRequest());
  });

  setUp(() {
    auth = MockAuthRepository();
    api = _MockVivApi();
    when(() => auth.authStateChanges()).thenAnswer((_) => Stream.value(null));
    when(() => auth.signOut()).thenAnswer((_) async {});
    when(() => api.scheduleAccountDeletion())
        .thenAnswer((_) async => DeletionSchedule(pendingDeletionAt: DateTime(2026, 11, 18)));
    when(() => api.cancelAccountDeletion()).thenAnswer((_) async {});
    when(() => api.setConsent(any(), granted: any(named: 'granted')))
        .thenAnswer((_) async => false);
  });

  Future<void> pumpPrivacy(WidgetTester tester, {Me? me}) => pumpScreen(
    tester,
    const PrivacyScreen(),
    auth: auth,
    me: me,
    extra: [vivApiProvider.overrideWithValue(api)],
  );

  /// Taps [button], then the sheet's [confirm].
  Future<void> confirm(WidgetTester tester, String button, String confirm) async {
    await tester.ensureVisible(find.text(button));
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
    await tester.tap(find.text(confirm));
    // Buttons may keep spinning (the real app navigates away).
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  group('Delete account from You (App Review 5.1.1(v))', () {
    testWidgets('one tap from You, same confirm and schedule', (tester) async {
      await pumpScreen(
        tester,
        const ProfileScreen(),
        auth: auth,
        extra: [vivApiProvider.overrideWithValue(api)],
      );
      await confirm(tester, 'Delete account', 'Delete in 30 days');
      verify(() => api.scheduleAccountDeletion()).called(1);
      verify(() => auth.signOut()).called(1);
    });

    testWidgets('once scheduled it shows the date', (tester) async {
      await pumpScreen(tester, const ProfileScreen(), auth: auth, me: _pendingMe);
      await tester.ensureVisible(find.text('Delete account'));
      expect(find.textContaining('Scheduled for'), findsOneWidget);
    });
  });

  group('Sign in with Apple (App Review 4)', () {
    testWidgets('About you never asks for the name', (tester) async {
      await pumpScreen(
        tester,
        const AboutYouScreen(),
        auth: auth,
        extra: [
          signInProfileProvider.overrideWithValue(
            () => const SignInProfile(apple: true, name: 'Atziri'),
          ),
        ],
      );
      expect(find.text('What should we call you?'), findsNothing);
      expect(find.text('Date of birth'), findsOneWidget);
    });

    testWidgets('email sign-ups still get the name field', (tester) async {
      await pumpScreen(tester, const AboutYouScreen(), auth: auth);
      expect(find.text('What should we call you?'), findsOneWidget);
    });
  });

  group('Delete account (30-day grace period)', () {
    testWidgets('schedules deletion, signs out and says how to keep it', (tester) async {
      await pumpPrivacy(tester);
      await confirm(tester, 'Delete my account', 'Delete in 30 days');
      verify(() => api.scheduleAccountDeletion()).called(1);
      verify(() => auth.signOut()).called(1);
      expect(find.textContaining('Sign in before then to keep it.'), findsOneWidget);
    });

    testWidgets('a pending deletion offers to keep the account', (tester) async {
      await pumpPrivacy(tester, me: _pendingMe);
      expect(find.text('Deletion scheduled'), findsOneWidget);
      await tester.ensureVisible(find.text('Keep my account'));
      await tester.tap(find.text('Keep my account'));
      await tester.pump();
      verify(() => api.cancelAccountDeletion()).called(1);
    });
  });

  testWidgets('Withdraw consent revokes health data and signs out', (tester) async {
    await pumpPrivacy(tester);
    await confirm(tester, 'Withdraw and delete', 'Withdraw and delete now');
    verify(() => api.setConsent(ConsentPurpose.healthDataProcessing, granted: false)).called(1);
    verify(() => auth.signOut()).called(1);
    verifyNever(() => api.scheduleAccountDeletion());
  });

  testWidgets('optional consents toggle through POST /me/consents', (tester) async {
    await pumpPrivacy(tester);
    await tester.tap(find.byType(PillToggle).first);
    await tester.pumpAndSettle();
    verify(() => api.setConsent(ConsentPurpose.aiProcessing, granted: true)).called(1);
  });

  testWidgets('signing back in keeps the account on its own', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await appOverrides(auth: auth, me: _pendingMe),
          vivApiProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: VivTheme.light(),
          home: const Scaffold(body: PendingDeletionBanner(child: Text('tab'))),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    verify(() => api.cancelAccountDeletion()).called(1);
    expect(find.text('Welcome back. Your account won\'t be deleted.'), findsOneWidget);
  });

  testWidgets('if keeping it fails, the banner stays with Cancel', (tester) async {
    when(() => api.cancelAccountDeletion()).thenThrow(Exception('offline'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await appOverrides(auth: auth, me: _pendingMe),
          vivApiProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: VivTheme.light(),
          home: const Scaffold(body: PendingDeletionBanner(child: Text('tab'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    verify(() => api.cancelAccountDeletion()).called(1);
    expect(find.text('Your account will be deleted on 18 Nov.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    verify(() => api.cancelAccountDeletion()).called(1);
  });

  testWidgets('Not a fit: closing reports the reason and signs out', (tester) async {
    when(() => api.reportIneligibility(any())).thenAnswer((_) async {});
    await pumpScreen(
      tester,
      const NotAFitScreen(),
      auth: auth,
      extra: [
        vivApiProvider.overrideWithValue(api),
        onboardingDraftProvider.overrideWith(
          () => _DraftWith(const OnboardingDraft(situation: CycleSituation.menopause)),
        ),
      ],
    );
    await tester.tap(find.text('Close my account'));
    await tester.pump(const Duration(milliseconds: 500));
    verify(() => api.reportIneligibility(IneligibilityReason.perimenopauseOrMenopause)).called(1);
    verify(() => auth.signOut()).called(1);
  });

  for (final optIn in [true, false]) {
    testWidgets('Consent records health data, then analytics opt-in = $optIn', (tester) async {
      when(() => api.completeOnboarding(any())).thenAnswer(
        (_) async => const OnboardingResponse(onboardingCompleted: true, weeklyPlanJobId: 'job'),
      );
      await pumpScreen(
        tester,
        const ConsentScreen(),
        auth: auth,
        extra: [
          vivApiProvider.overrideWithValue(api),
          onboardingDraftProvider.overrideWith(() => _DraftWith(_completeDraft)),
        ],
      );
      if (optIn) {
        await tester.ensureVisible(find.textContaining('help improve VIV'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('help improve VIV'));
      }
      await tester.pump();
      await tester.tap(find.text('Build my week'));
      await tester.pump(const Duration(milliseconds: 500));
      verifyInOrder([
        () => api.setConsent(ConsentPurpose.healthDataProcessing, granted: true),
        () => api.setConsent(ConsentPurpose.researchProductImprovement, granted: optIn),
        () => api.completeOnboarding(any()),
      ]);
    });
  }

  for (final ai in [true, false]) {
    testWidgets('Consent sends the optional AI choice in the onboarding body: $ai', (tester) async {
      when(() => api.completeOnboarding(any())).thenAnswer(
        (_) async => const OnboardingResponse(onboardingCompleted: true, weeklyPlanJobId: 'job'),
      );
      await pumpScreen(
        tester,
        const ConsentScreen(),
        auth: auth,
        extra: [
          vivApiProvider.overrideWithValue(api),
          onboardingDraftProvider.overrideWith(() => _DraftWith(_completeDraft)),
        ],
      );
      if (ai) {
        await tester.ensureVisible(find.textContaining('AI model'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('AI model'));
      }
      await tester.pump();
      await tester.tap(find.text('Build my week'));
      await tester.pump(const Duration(milliseconds: 500));
      final req =
          verify(() => api.completeOnboarding(captureAny())).captured.single as OnboardingRequest;
      expect(req.toJson()['consents'], {'health_data_processing': true, 'ai_processing': ai});
    });
  }
}

final _completeDraft = OnboardingDraft(
  situation: CycleSituation.natural,
  name: 'Atziri',
  dob: DateTime(1996, 4, 12),
  activities: const [ActivityChoice.strength],
  goal: Goal.strengthMuscle,
  daysPerWeek: DaysPerWeek.threeFour,
  activityLevel: ActivityLevel.deskBound,
  lastPeriod: LastPeriod.aboutAWeek,
  cycleLength: CycleLength.typical,
  periodLength: 5,
  consent: true,
);

class _DraftWith extends OnboardingDraftNotifier {
  _DraftWith(this.initial);
  final OnboardingDraft initial;

  @override
  OnboardingDraft build() => initial;
}
