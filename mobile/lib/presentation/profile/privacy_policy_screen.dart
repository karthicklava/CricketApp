import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

// Offline copy of docs/play-readiness/public/privacy/index.html.
// Refresh alongside the public policy when the wording changes.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key}) : _terms = false;
  const PrivacyPolicyScreen.terms({super.key}) : _terms = true;

  final bool _terms;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(_terms ? 'Terms and Conditions' : 'Privacy Policy')),
      body: SafeArea(
        child: SelectionArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () async {
                    final url = Uri.parse(_terms
                        ? 'https://karthicklava.github.io/turfscore-support/terms/'
                        : 'https://karthicklava.github.io/turfscore-support/privacy/');
                    try {
                      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
                    } catch (_) {
                      // The local copy is available even if the browser cannot open.
                    }
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Could not open the website. You can read the policy here.'),
                    ));
                  },
                  child: const Text('View online'),
                ),
              ),
              for (final section in (_terms ? _termSections : _sections))
                Padding(
                  padding: EdgeInsets.only(top: section.key ? 20 : 8),
                  child: Text(section.value,
                      style:
                          section.key ? theme.titleMedium : theme.bodyMedium),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

const _sections = [
  MapEntry(false, "Last updated: 18 December 2026."),
  MapEntry(false, "TurfScore is developed and operated by Karthick Ragunathan, an individual developer using the personal brand VI2AI. This policy covers the app, its cloud services and requests sent to our support address."),
  MapEntry(true, "When you score as a guest"),
  MapEntry(false, "Teams, player details, match events, scorecards and statistics are stored in a local SQLite database. The normal player form accepts a name, optional mobile number and jersey number, plus playing details; it does not ask for every player’s age or date of birth. Guest scoring stays on this device while using guest mode. When you sign in from guest mode, eligible guest records can be queued for authenticated backup. During backup, normal player and match records may be synchronized to Supabase, including records whose participant age is unknown. Only enter another person’s details when you have permission and a lawful basis to do so. For a known minor, use the known-minor option before entering personal details: TurfScore stores a neutral local player label, does not save the name, phone or jersey number, and keeps the linked match on this device. TurfScore does not currently provide a verifiable guardian-consent flow. This control depends on the scorer accurately marking known minors and is not age verification or a consent substitute. Previously restricted local matches stay excluded from backup until reviewed; this change does not automatically upload them. Existing cloud records are not rewritten. Local guest records remain on the device until you delete them in TurfScore or clear the app’s storage; device loss or app removal may make them unavailable. Guest mode does not sign you in anonymously to Supabase or Firebase Auth, though Firebase services described below may still initialize on the device."),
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
  MapEntry(false, "You can use local guest scoring without creating an account, keep guest records on your device by continuing in guest mode, control notification preferences and OS notification permissions, and hide your profile details from PDF scorecard exports in Profile settings."),
  MapEntry(false, "Account information supports your profile, backup and history while your account is active. You can request permanent deletion by email at hello.vi2ai@gmail.com or use the in-app deletion flow when available in your version. The in-app flow requires recent phone re-verification before it queues deletion. Account deletion removes the Firebase sign-in identity, Supabase profile, phone links, playing preferences, jersey details, notification inbox, preferences and device registrations, and clears telemetry identity state on the device. This local identity reset does not itself erase telemetry already sent to Google; Analytics and Crashlytics data are handled under the providers’ applicable retention and deletion controls, which are separate from the TurfScore account deletion job."),
  MapEntry(false, "For a completed shared match that another verified playing participant needs for their history, the recorded player name may remain visible in that scorecard. The stable player reference and scoring events are retained only to preserve the historical scorecard and statistics; the retained record is detached from the deleted account and has no phone number or current profile link. This retention applies only to eligible completed matches needed for another verified participant’s history, with no fixed automatic expiry date. Only authorized match participants can retrieve shared scorecard details. Drafts, incomplete matches and completed matches without another verified playing participant are removed. A new account using the same number starts with a separate identity and does not automatically reclaim previously deleted account records."),
  MapEntry(false, "A separate scorer may still hold an offline record or a previously exported scorecard. Deleting a cloud account cannot erase independent copies on other devices. Contact us about a copy that appears later in TurfScore."),
  MapEntry(true, "Age, supervision and player privacy"),
  MapEntry(false, "TurfScore is designed primarily for adult cricketers and scorers. Where local law permits, minors may score offline under the supervision of a parent or legal guardian. Adults should manage sign-in and cloud backup. Supervision alone does not establish parental consent. A player’s age is not collected or independently verified in the normal scoring flow. Younger players may appear in scores only where applicable law permits and any required parent or guardian consent has been obtained. Adult account access or a scorer’s acknowledgement does not establish that consent."),
  MapEntry(false, "For a known minor, use the known-minor option before entering identifying details. The known-minor option uses a neutral local label, omits the name, mobile number and jersey number, and keeps that match local. Team names, venues, match context and exported scorecards can still identify someone indirectly. Age-unknown records use the normal player flow; this is not a declaration that the player is an adult. Phone-based registered-player lookup requires sign-in and confirmation that you have permission. Older records marked private by a previous app version remain held from backup until reviewed. Names and player IDs already present in local or cloud history are not automatically rewritten by this policy change."),
  MapEntry(false, "Children and guardians can request access, correction, removal or account deletion at hello.vi2ai@gmail.com. We may need to check identity or authority. Never send passwords or verification codes."),
  MapEntry(true, "Your requests and policy updates"),
  MapEntry(false, "To request access, correction or deletion, email hello.vi2ai@gmail.com. Tell us which information concerns you. We may ask for identity or guardian verification. We will publish changes to this policy here."),
];

// Offline copy of the public terms.
const _termSections = [
  MapEntry(false, "Karthick Ragunathan, an individual developer using the personal brand VI2AI, provides TurfScore for recreational cricket scoring, team management, match history and statistics. These terms cover use of the app and its related services."),
  MapEntry(true, "Scoring and team records"),
  MapEntry(false, "Record accurate match events. TurfScore’s normal player form accepts a name and optional mobile and jersey numbers without requiring an age selection. Add another person’s personal details only when you have permission and any legally required authorization. A player’s age is not independently verified. Do not use player lookup to collect phone numbers, impersonate players or access another person’s account."),
  MapEntry(true, "Offline records and backup"),
  MapEntry(false, "Guest records are held on the scoring device until an authenticated backup. Losing the device or clearing its app storage can lose local records. Check backup status before relying on cloud history. Contact support about an incorrect player association or scorecard."),
  MapEntry(true, "Age, supervision and player privacy"),
  MapEntry(false, "TurfScore is designed primarily for adult cricketers and scorers. Where local law permits, minors may score offline under the supervision of a parent or legal guardian. Adults should manage sign-in and cloud backup. Supervision alone does not establish parental consent. Younger players may appear in scorecards only where applicable law permits and any required parent or legal guardian consent has been obtained. Adult account access, guardian supervision or a scorer’s acknowledgement does not itself verify age or establish legally required consent. TurfScore does not currently offer a verifiable guardian-consent flow."),
  MapEntry(false, "For a known minor, use the known-minor option before entering personal details. TurfScore then uses a neutral local label, omits the name, mobile number and jersey number, and keeps the linked match on the scoring device. Age-unknown entries use the normal player flow and may be included in authenticated backup; that does not mean the player was determined to be an adult. Labels and match context may still identify someone indirectly. Previously restricted records remain held from backup until reviewed, and existing history is not automatically modified."),
  MapEntry(false, "Children and guardians can request access, correction, removal or account deletion at hello.vi2ai@gmail.com. We may need to check identity or authority. Never send passwords or verification codes."),
  MapEntry(true, "Privacy and account closure"),
  MapEntry(false, "Our privacy policy explains who can see match information. You may request permanent account deletion. Direct questions about these terms to hello.vi2ai@gmail.com."),
];

class WelcomeLegalNotice extends StatelessWidget {
  const WelcomeLegalNotice({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 16),
        Text(
          'By continuing, you agree to the Terms and acknowledge the Privacy Policy.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (final terms in [true, false])
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => terms
                        ? const PrivacyPolicyScreen.terms()
                        : const PrivacyPolicyScreen(),
                  ),
                ),
                child: Text(terms ? 'Terms and Conditions' : 'Privacy Policy'),
              ),
          ],
        ),
      ],
    );
  }
}
