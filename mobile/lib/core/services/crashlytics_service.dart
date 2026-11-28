import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

class CrashlyticsService {
  static bool _isInitialized = false;

  static Future<void> initialize() async {
    try {
      if (kIsWeb) {
        debugPrint('[TurfScore:CrashlyticsService] Web platform detected; Crashlytics skipped.');
        return;
      }
      // Pass Flutter errors to Crashlytics
      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.presentError(details);
        if (_isInitialized) {
          try {
            final exceptionStr = details.exceptionAsString();
            final isOverflowOrUiWarning = details.silent ||
                exceptionStr.contains('RenderFlex overflowed') ||
                exceptionStr.contains('overflowed by') ||
                exceptionStr.contains('ListTile background color');

            // Do not submit UI debug overflow / layout paint warnings to Crashlytics
            if (!isOverflowOrUiWarning) {
              FirebaseCrashlytics.instance.recordFlutterFatalError(details);
            }
          } catch (_) {}
        }
      };

      // Pass asynchronous platform errors to Crashlytics
      PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        if (_isInitialized) {
          try {
            FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
          } catch (_) {}
        } else {
          debugPrint('[TurfScore:CrashlyticsService] Unhandled async error: $error\n$stack');
        }
        return true;
      };

      // Accessing instance will throw if FirebaseApp is not initialized yet
      FirebaseCrashlytics.instance;
      _isInitialized = true;
      debugPrint('[TurfScore:CrashlyticsService] Firebase Crashlytics initialized.');
    } catch (e) {
      _isInitialized = false;
      debugPrint('[TurfScore:CrashlyticsService] Initialization warning (unconfigured/offline): $e');
    }
  }

  static void recordDatabaseError(Object error, StackTrace stackTrace, String contextMessage) {
    debugPrint('[TurfScore:CrashlyticsService] Database error ($contextMessage): $error');
    if (_isInitialized) {
      try {
        FirebaseCrashlytics.instance.recordError(
          error,
          stackTrace,
          reason: 'Database Error: $contextMessage',
          fatal: false,
        );
      } catch (_) {}
    }
  }
}
