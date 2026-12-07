# TurfScore Google Play Data Safety draft

Confirm against the signed build and provider agreements before submission. No DOB field. Local scoring alone is on-device. Account use and requested backup transfer records off-device.

|Data|Collected and required?|Shared under Play rules|Purpose and duration|Deletion|
|---|---|---|---|---|
|Names, phone, account IDs|Yes for account use. Roster phone optional|Assess visible names and phone lookup separately. Verify processor exception|Authentication, identity, lookup. Persistent|Account deletion or correction request|
|Teams, scores, user content|Yes on cloud use, optional for guest|Participants see records. Review disclosure and user-directed exemption|History, backup, statistics. Persistent|Deletion request. Shared records may retain historical names|
|Installation IDs and push tokens|Treat as collected. Push registration optional, check automatic SDK activity|Verify service provider exception|Messaging, security. Persistent|Token deactivation, account cleanup and provider retention|
|App interactions, crash logs, diagnostics, inferred location|Optional Analytics and crash uploads off by default. Verify SDK and server traffic before answering|Pending verification|Check logs, IP handling and SDK retention|Review provider deletion controls|
|Advertising ID|Expected absent, verify final manifest and traffic|Pending verification|No ads|N/A|

Verify transport encryption, public deletion URL and in-app deletion. Check phone auth and SDK disclosures against the final dependency versions. Evidence in mobile/lib/core/auth, mobile/lib/core/services, mobile/lib/data/sync and Android merged manifest.

## Audience and privacy release checks

Adult-focused scoring with supervised offline participation where permitted. If intentionally serving teenagers select 13–15, 16–17 and 18+ in Play Console, leave Restrict minor access off and assess Families for child audiences in each country. Do not target younger groups without separate review. Answer IARC from actual content and sharing. No ads. Confirm Advertising ID absence on the signed artifact.

No DOB collection or independent age verification. Player entries default to youth or age unknown; the app saves a neutral local label and no name, jersey number or phone number for those new entries. Phone lookup requires explicit adult-permission confirmation. Guest backup excludes non-adult player rows, any team containing them, and any match involving those players or teams. Existing historical records are not rewritten; matches with unclassified participants are marked local-only on the first local database upgrade. This exclusion is an application safeguard, not verified parental consent or legal clearance. Before launch, review older cloud records and SDK traffic, and verify applicable consent or exemptions before processing identifiable child data, including India's DPDP Act section 9 and Rule 10 commencement.

Sources: [Play audience](https://support.google.com/googleplay/android-developer/answer/9867159), [Families](https://support.google.com/googleplay/android-developer/answer/9893335), [Firebase disclosures](https://firebase.google.com/docs/android/play-data-disclosure), [DPDP Rules](https://www.meity.gov.in/static/uploads/2025/11/53450e6e5dc0bfa85ebd78686cadad39.pdf).
