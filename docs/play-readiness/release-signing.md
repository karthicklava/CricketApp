# Android release signing

The release build source no longer falls back to the debug key. Release packaging now requires an owner-controlled upload key configured in the ignored `mobile/android/key.properties`; debug builds remain unaffected. A previously built local release artifact may still be debug-signed and is not evidence of a Play-ready bundle. Keep application ID `com.cric.turf_score`.

1. Confirm whether Play Console already lists an upload certificate for TurfScore. If it does, use the existing upload keystore and compare the public certificate fingerprint. If the key is unavailable, follow the Play Console reset process.
2. If no upload key exists, the owner can create one in Android Studio using **Build → Generate Signed Bundle / APK → Android App Bundle → Create new**. Save the keystore and recovery information in owner-controlled secure storage.
3. Copy `mobile/android/key.properties.example` to `mobile/android/key.properties`. Fill it locally with the existing key's absolute keystore path, alias and passwords. The repository ignores `key.properties`, `*.jks` and `*.keystore`. Gradle checks the required values and keystore file before release packaging; it does not print their values. Keep passwords out of source, commands and shared logs. No upload key was generated or replaced as part of this change.
4. Build with `flutter build appbundle --release` and the approved production Dart defines, including the published `PRIVACY_POLICY_URL` and the production `ACCOUNT_DELETION_URL` after its backend is deployed. Verify the AAB signature with `jarsigner -verify` and inspect the signing certificate with `keytool -printcert -jarfile <bundle-path>`. Compare the fingerprint to the expected upload certificate.
5. Use a Play test track to verify the app actually delivered by Play. Register the Play app-signing certificate fingerprints with the production Firebase Android app as needed for Phone Auth. Verify login, push notifications, the merged manifest and 16 KB page support on that build.

- [Android upload key and Play App Signing](https://developer.android.com/studio/publish/app-signing)
