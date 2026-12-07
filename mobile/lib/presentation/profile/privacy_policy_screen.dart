import 'package:flutter/material.dart';

// Offline copy of docs/play-readiness/public/privacy/index.html.
// Refresh alongside the public policy when the wording changes.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy Policy')),
      body: SafeArea(
        child: SelectionArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            children: [
              for (final section in _sections)
                Padding(
                  padding: EdgeInsets.only(top: section.key ? 20 : 8),
                  child: Text(section.value,
                      style: section.key ? theme.titleMedium : theme.bodyMedium),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

const _sections = [
  MapEntry(false, "VI2AI develops TurfScore for people who play, score and organize cricket. This policy covers the app, its cloud services and requests sent to our support address."),
  MapEntry(true, "When you score as a guest"),
  MapEntry(false, "Teams, player details, match events, scorecards and statistics are stored in a local SQLite database. A guest scorer can enter another player’s name, mobile number, playing preferences and squad role. Saving a guest match does not upload those cricket records to Supabase. Local guest records remain on the device until you delete them in TurfScore or clear the app’s storage; device loss or app removal may make records unavailable. If the scorer later signs in and chooses to back up guest data, eligible records are synchronized to Supabase. Guest mode does not sign you in anonymously to Supabase or Firebase Auth, though standard Firebase app telemetry and messaging services (described below) may still initialize on the device."),
  MapEntry(true, "When you sign in"),
  MapEntry(false, "Firebase Authentication processes your mobile phone number via SMS verification to authenticate your account. TurfScore links your Firebase identifier to a cloud profile and canonical player record in Supabase. These can include your display name, normalized mobile number, playing role, batting hand, bowling style and jersey number. An authenticated scorer can also look up a registered player by phone number to add them to a team."),
  MapEntry(true, "Scorecards and player history"),
  MapEntry(false, "Supabase stores synchronized rosters, match dates, venues, innings, deliveries, results and participation. TurfScore uses verified phone associations to connect eligible past appearances to a registered player. A scorer may have entered your details before you joined. Other authorized participants can view shared scorecards, including recorded player names and match performances. Contact us if an appearance or number was attributed to you incorrectly."),
  MapEntry(true, "Notifications, analytics and diagnostics"),
  MapEntry(false, "TurfScore is currently advertisement-free. Android release builds disable Firebase Analytics Advertising ID collection, disable advertising personalization signals and remove Advertising ID and Play Install Referrer permissions from the application manifest. Removing the Advertising ID does not make app telemetry completely anonymous, because Firebase SDKs still process technical device or installation identifiers:"),
  MapEntry(false, "Firebase Cloud Messaging & Firebase Installations: Generates a Firebase Installation ID and an FCM registration token so push notifications can be delivered. When signed in with notification permission, TurfScore can store your device token, platform, notification preferences and notification inbox in Supabase. Denying notification permissions does not restrict scoring."),
  MapEntry(true, "Service providers and data sharing"),
  MapEntry(false, "Google Firebase provides phone authentication and messaging. Optional Analytics and Crashlytics reporting are disabled by default. Firebase services may process technical identifiers and connection information. Supabase hosts the synchronized database and server functions. Service providers may process data outside your country under service-provider terms. TurfScore enforces authenticated requests and database row-level security policies to restrict cloud access. Shared scorecards are visible to other authorized match participants. Keep access to your device and mobile number secure, especially when scoring offline."),
  MapEntry(true, "Your controls, retention and account deletion"),
  MapEntry(false, "You can use local guest scoring without creating an account, choose whether to back up guest data when signing in, control notification preferences and OS notification permissions, and hide your profile details from PDF scorecard exports in Profile settings."),
  MapEntry(false, "Account information supports your profile, backup and history while your account is active. You can request permanent deletion by email at hello.vi2ai@gmail.com or use the in-app deletion flow. The app requires a recent phone re-verification before it queues deletion. Account deletion removes the Firebase sign-in identity, Supabase profile, phone links, playing preferences, jersey details, notification inbox, preferences and device registrations, and clears telemetry identity state on the device. This local identity reset does not itself erase telemetry already sent to Google; Analytics and Crashlytics data are handled under the providers’ applicable retention and deletion controls, which are separate from the TurfScore account deletion job."),
  MapEntry(false, "For a completed shared match that another verified playing participant needs for their history, the recorded player name may remain visible in that scorecard. The stable player reference and scoring events are retained only to preserve the historical scorecard and statistics; the retained record is detached from the deleted account and has no phone number or current profile link. This retention applies only to eligible completed matches needed for another verified participant’s history, with no fixed automatic expiry date. Only authorized match participants can retrieve shared scorecard details. Drafts, incomplete matches and completed matches without another verified playing participant are removed. A new account using the same number starts with a separate identity and does not automatically reclaim previously deleted account records."),
  MapEntry(false, "A separate scorer may still hold an offline record or a previously exported scorecard. Deleting a cloud account cannot erase independent copies on other devices. Contact us about a copy that appears later in TurfScore."),
  MapEntry(true, "Age, supervision and player privacy"),
  MapEntry(false, "TurfScore is designed primarily for adult cricketers and scorers. Where local law permits, younger players may use offline scoring under a parent’s or legal guardian’s supervision. An adult should manage the account and cloud features. Supervision alone does not establish parental consent. Where verified consent is required, do not use a minor’s details for sign-in, lookup or backup."),
  MapEntry(false, "Only enter another person’s details with their permission and any legally required authorization. For younger players, use neutral labels, omit phone numbers and avoid identifying details in team names, notes and shared scorecards. Match context can still identify someone. Keep these matches local. Check guest records before requesting backup."),
  MapEntry(false, "Children and guardians can request access, correction, removal or account deletion at hello.vi2ai@gmail.com. We may need to check identity or authority. Never send passwords or verification codes."),
  MapEntry(true, "Your requests and policy updates"),
  MapEntry(false, "To request access, correction or deletion, email hello.vi2ai@gmail.com. Tell us which information concerns you. We may ask for identity or guardian verification. We will publish changes to this policy here."),
];
