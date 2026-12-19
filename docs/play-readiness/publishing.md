# TurfScore public pages

The publishable files are under `public/`. Review all four pages, keep the confirmed responsible developer identity current and verify the disclosure against the final release configuration before publishing. Karthick Ragunathan is the individual developer operating under the VI2AI personal brand. The account deletion page links to the verified production phone-OTP form, with the VI2AI support inbox available for users unable to access their registered number. The production web and in-app deletion flows were tested through completion.

Published on 18 December 2026 in the dedicated public repository [turfscore-support](https://github.com/karthicklava/turfscore-support). Verified all seven resources return HTTP 200 without authentication and match the local reviewed source.

- [Privacy Policy](https://karthicklava.github.io/turfscore-support/privacy/)
- [Account deletion request for Google Play](https://turfscore-app.web.app/delete-account/)
- [Account deletion information and email support](https://karthicklava.github.io/turfscore-support/delete-account/)
- [Terms and Conditions](https://karthicklava.github.io/turfscore-support/terms/)
- [Contact and Support](https://karthicklava.github.io/turfscore-support/contact/)

For future updates to GitHub Pages, copy only the contents of `public/` into a dedicated public repository. In repository Settings → Pages, choose Deploy from a branch, select the publishing branch and /(root), and save. Use the HTTPS address displayed by GitHub for that repository. Open /privacy/, /delete-account/, /terms/ and /contact/ below that address in a signed-out browser on desktop and mobile. Verify navigation and confirm the deletion link opens the branded secure OTP page and that the email fallback opens a draft with the correct recipient and subject. Use the verified HTTPS addresses in Play Console and add the Privacy Policy link to both guest and signed-in app settings.


- [GitHub Pages publishing sources](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site)
- [Google Play target audience](https://support.google.com/googleplay/android-developer/answer/9867159)
- [India Digital Personal Data Protection Act](https://www.meity.gov.in/static/uploads/2024/06/2bf1f0e9f04e6fb4f8fef35e82c42aa5.pdf)
- [India commencement notification](https://www.meity.gov.in/static/uploads/2025/11/c56ceae6c383460ca69577428d36828b.pdf)

Build the app with `--dart-define=PRIVACY_POLICY_URL=https://karthicklava.github.io/turfscore-support/privacy/` and, only after the production deletion migrations and worker are separately approved and deployed, `--dart-define=ACCOUNT_DELETION_URL=<production deletion endpoint>`. Without the second define, the in-app Delete Account action reports that deletion is unavailable. The Profile section exposes the privacy link for guests and signed-in users. Verify both links from guest and signed-in sessions before release.

## Audience and privacy release checks

Adult-focused scoring with supervised offline participation where permitted. If intentionally serving teenagers select 13–15, 16–17 and 18+ in Play Console, leave Restrict minor access off and assess Families for child audiences in each country. Do not target younger groups without separate review. Answer IARC from actual content and sharing. No ads. Confirm Advertising ID absence on the signed artifact.

No DOB collection or independent age verification. Keep account and cloud use adult-managed. Do not enable optional analytics, crash reporting or child accounts without reassessment. Supervision and notification permission do not establish parental consent. New normal player entries do not classify age and may sync when an authenticated scorer requests backup. The known-minor path removes direct player identifiers and keeps its match local; records held by the previous unknown/private policy remain blocked until reviewed. These are client-side controls, not age verification or a verifiable guardian-consent flow, and they do not change existing cloud history. Before launch, audit SDK traffic on upgrade and cold start, old tokens, local exports, older rosters, phone matching and backup, and determine the server-side controls and consent basis needed for identifiable child data. Verify applicable consent or exemptions before identifiable child processing, including Indian DPDP section 9 and Rule 10 scheduled for May 2027.

Sources: [Play audience](https://support.google.com/googleplay/android-developer/answer/9867159), [Families](https://support.google.com/googleplay/android-developer/answer/9893335), [Firebase disclosures](https://firebase.google.com/docs/android/play-data-disclosure), [DPDP Rules](https://www.meity.gov.in/static/uploads/2025/11/53450e6e5dc0bfa85ebd78686cadad39.pdf).
