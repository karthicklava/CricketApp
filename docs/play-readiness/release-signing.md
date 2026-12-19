# Android release signing

The release build source no longer falls back to the debug key. Release packaging now requires an owner-controlled upload key configured in the ignored `mobile/android/key.properties`; debug builds remain unaffected. A previously built local release artifact may still be debug-signed and is not evidence of a Play-ready bundle. Keep application ID `com.cric.turf_score`.

1. Confirm whether Play Console already lists an upload certificate for TurfScore. If it does, use the existing upload keystore and compare the public certificate fingerprint. If the key is unavailable, follow the Play Console reset process.
2. If no upload key exists, the owner can create one in Android Studio using **Build → Generate Signed Bundle / APK → Android App Bundle → Create new**. Save the keystore and recovery information in owner-controlled secure storage.
3. Copy `mobile/android/key.properties.example` to `mobile/android/key.properties`. Fill it locally with the existing key's absolute keystore path, alias and passwords. The repository ignores `key.properties`, `*.jks` and `*.keystore`. Gradle checks the required values and keystore file before release packaging; it does not print their values. Keep passwords out of source, commands and shared logs. No upload key was generated or replaced as part of this change.
4. Build with `flutter build appbundle --release` and the approved production Dart defines, including the published `PRIVACY_POLICY_URL` and the production `ACCOUNT_DELETION_URL` after its backend is deployed. Verify the AAB signature with `jarsigner -verify` and inspect the signing certificate with `keytool -printcert -jarfile <bundle-path>`. Compare the fingerprint to the expected upload certificate.
5. Use a Play test track to verify the app actually delivered by Play. Register the Play app-signing certificate fingerprints with the production Firebase Android app as needed for Phone Auth. Verify login, push notifications, the merged manifest and 16 KB page support on that build.

- [Android upload key and Play App Signing](https://developer.android.com/studio/publish/app-signing)

## First Android release — 19 December 2026

The owner created a new Play Console app for `com.cric.turf_score`. An owner-local RSA 2048-bit upload key was generated in a private directory outside the repository, with the ignored `mobile/android/key.properties` restricted to owner access. Back up both the keystore and its signing properties securely; never commit or share their contents. The signed artifact is `.artifacts/first-release/TurfScore-1.0.0-build-1.aab` (version 1.0.0, code 1, target API 36).

- SHA-256 artifact: `6c1485704ebfe430eae3daf72893bca5643d58afaebee52706f823f2468d0d16`.
- Upload certificate SHA-256: `64:89:68:7B:38:8A:62:46:C2:8D:97:02:B8:E5:78:CB:19:AD:98:1E:07:40:63:CF:1A:52:65:EB:4C:67:9A:1C`.
- The normal Flutter release build succeeded after installing checksum-verified Android SDK command-line tools; `jarsigner` verified the bundle and `bundletool` 1.18.3 validated it. The bundle specifies `PAGE_ALIGNMENT_16K`; every one of its 15 native libraries has LOAD segments aligned to at least 16 KB, and its generated universal verification APK passed `zipalign -c -P 16`. Runtime testing on a 16 KB device remains pending.
- The final manifest has no Advertising ID or Install Referrer permissions, is non-debuggable, and disables Analytics, Crashlytics and FCM auto-init by default. Firebase project, production Supabase, deletion and role-claim endpoints and privacy-policy URL were verified inside the final artifact. R8 mapping and native debug-symbol metadata are included. All 477 Flutter tests passed on the source used for this release.
- Upload to an internal test track first, configure Play App Signing, then add the **Play app-signing** certificate SHA-1/SHA-256 to the production Firebase Android app. Verify OTP, notifications and app behavior using the Play-delivered build. Complete the listing and compliance declarations, closed testing with 12 continuously opted-in testers over 14 days, and production access application. No Play Console upload or submission was made by the assistant.
