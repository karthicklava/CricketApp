import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'telemetry_sanitizer.dart';

typedef CrashlyticsTestSink = void Function({
  required String category,
  required String sanitizedException,
  required String sanitizedReason,
  required bool fatal,
});

class CrashlyticsService {
  static bool _isInitialized = false;
  static bool _handlersInstalled = false;
  static Future<void>? _initFuture;
  static final Map<String, int> _recentSignatures = <String, int>{};

  @visibleForTesting
  static CrashlyticsTestSink? testReportSink;

  @visibleForTesting
  static bool? testCollectionEnabledOverride;

  static bool get isInitialized => _isInitialized;

  static bool get shouldCollectReports =>
      testCollectionEnabledOverride ?? false;

  static Future<void> initialize() {
    _initFuture ??= _initializeInternal();
    return _initFuture!;
  }

  static Future<void> _initializeInternal() async {
    try {
      if (kIsWeb) {
        debugPrint(
          '[TurfScore:CrashlyticsService] Web platform detected; Crashlytics skipped.',
        );
        return;
      }

      if (!_handlersInstalled) {
        _handlersInstalled = true;

        final previousFlutterError = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails details) {
          if (previousFlutterError != null) {
            previousFlutterError(details);
          } else {
            FlutterError.presentError(details);
          }
          _recordFlutterFrameworkError(details);
        };

        final previousPlatformError = PlatformDispatcher.instance.onError;
        PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
          _recordSanitizedError(
            error,
            stack,
            category: 'unhandled_async',
            reason: 'Unhandled asynchronous error',
            fatal: true,
          );
          if (previousPlatformError != null) {
            return previousPlatformError(error, stack);
          }
          return true;
        };
      }

      final crashlytics = FirebaseCrashlytics.instance;
      await crashlytics.setCrashlyticsCollectionEnabled(shouldCollectReports);
      // Privacy guard: never attach raw Firebase UIDs or Supabase profile IDs.
      await crashlytics.setUserIdentifier('');
      _isInitialized = true;
      debugPrint(
        '[TurfScore:CrashlyticsService] Firebase Crashlytics initialized (collection=$shouldCollectReports).',
      );
    } catch (e) {
      _isInitialized = false;
      debugPrint(
        '[TurfScore:CrashlyticsService] Initialization warning (unconfigured/offline): ${e.runtimeType}',
      );
    }
  }

  @visibleForTesting
  static void resetForTesting() {
    _isInitialized = false;
    _handlersInstalled = false;
    _initFuture = null;
    _recentSignatures.clear();
    testReportSink = null;
    testCollectionEnabledOverride = null;
  }

  static Future<void> clearTelemetryIdentity() async {
    if (!_isInitialized) return;
    try {
      await FirebaseCrashlytics.instance.setUserIdentifier('');
    } catch (_) {
      // Non-fatal in offline/test environments.
    }
  }

  static void recordDatabaseError(
    Object error,
    StackTrace stackTrace,
    String contextMessage,
  ) {
    _recordSanitizedError(
      error,
      stackTrace,
      category: 'database_error',
      reason: 'Database Error: $contextMessage',
      fatal: false,
    );
  }

  static void recordSyncError(
    Object error,
    StackTrace stackTrace, {
    required String entityType,
    required String operation,
    String? errorCode,
  }) {
    final safeCode =
        errorCode == null ? '' : ' code=${TelemetrySanitizer.sanitizeText(errorCode, maxLength: 32)}';
    _recordSanitizedError(
      error,
      stackTrace,
      category: 'sync_error',
      reason: 'Sync Error: entity=$entityType op=$operation$safeCode',
      fatal: false,
    );
  }

  static void recordScoringError(
    Object error,
    StackTrace stackTrace, {
    required String stage,
  }) {
    _recordSanitizedError(
      error,
      stackTrace,
      category: 'scoring_error',
      reason: 'Scoring Error: stage=$stage',
      fatal: false,
    );
  }

  static void recordCloudBackupError(
    Object error,
    StackTrace stackTrace, {
    required String stage,
  }) {
    _recordSanitizedError(
      error,
      stackTrace,
      category: 'cloud_backup_error',
      reason: 'Cloud Backup/Restore Error: stage=$stage',
      fatal: false,
    );
  }

  static void _recordFlutterFrameworkError(FlutterErrorDetails details) {
    final exceptionStr = details.exceptionAsString();
    final isOverflowOrUiWarning = details.silent ||
        exceptionStr.contains('RenderFlex overflowed') ||
        exceptionStr.contains('overflowed by') ||
        exceptionStr.contains('ListTile background color');

    if (isOverflowOrUiWarning) return;

    final safeMessage = TelemetrySanitizer.sanitizeText(exceptionStr);
    final safeContext = TelemetrySanitizer.sanitizeText(
      details.context?.toDescription(),
      maxLength: 120,
    );

    if (_isDuplicate('flutter_framework|$safeMessage')) return;

    testReportSink?.call(
      category: 'flutter_framework',
      sanitizedException: safeMessage,
      sanitizedReason: safeContext,
      fatal: true,
    );

    if (!_isInitialized || !shouldCollectReports) return;

    try {
      // Omit informationCollector to avoid leaking widget tree text/controllers.
      final sanitizedDetails = FlutterErrorDetails(
        exception: safeMessage.isEmpty ? 'FlutterError' : safeMessage,
        stack: details.stack,
        library: details.library,
        context: safeContext.isEmpty ? null : ErrorDescription(safeContext),
      );
      FirebaseCrashlytics.instance.recordFlutterFatalError(sanitizedDetails);
    } catch (_) {}
  }

  static void _recordSanitizedError(
    Object error,
    StackTrace stackTrace, {
    required String category,
    required String reason,
    required bool fatal,
  }) {
    final safeException = TelemetrySanitizer.sanitizeText(
      '${error.runtimeType}: $error',
    );
    final safeReason = TelemetrySanitizer.sanitizeText(reason, maxLength: 120);

    debugPrint(
      '[TurfScore:CrashlyticsService] [$category] $safeReason ($safeException)',
    );

    if (_isDuplicate('$category|$safeException|$safeReason')) return;

    testReportSink?.call(
      category: category,
      sanitizedException: safeException,
      sanitizedReason: safeReason,
      fatal: fatal,
    );

    if (!_isInitialized || !shouldCollectReports) return;

    try {
      FirebaseCrashlytics.instance.recordError(
        safeException.isEmpty ? error.runtimeType.toString() : safeException,
        stackTrace,
        reason: safeReason.isEmpty ? category : safeReason,
        fatal: fatal,
      );
    } catch (_) {}
  }

  static bool _isDuplicate(String signature) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _recentSignatures.removeWhere((_, ts) => (now - ts) > 5000);
    if (_recentSignatures.containsKey(signature)) {
      return true;
    }
    _recentSignatures[signature] = now;
    return false;
  }
}
