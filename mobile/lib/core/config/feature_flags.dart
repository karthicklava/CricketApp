import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Centralized typed configuration for TurfScore feature flags.
class FeatureFlags {
  /// Controls access and visibility to the Launcher Icon Preview experience.
  /// Disabled by default (`false`) as required by specification.
  static const bool defaultEnableLauncherIconPreview = bool.fromEnvironment(
    'ENABLE_LAUNCHER_ICON_PREVIEW',
    defaultValue: false,
  );

  final bool enableLauncherIconPreview;

  const FeatureFlags({
    this.enableLauncherIconPreview = defaultEnableLauncherIconPreview,
  });

  FeatureFlags copyWith({
    bool? enableLauncherIconPreview,
  }) {
    return FeatureFlags(
      enableLauncherIconPreview:
          enableLauncherIconPreview ?? this.enableLauncherIconPreview,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FeatureFlags &&
          runtimeType == other.runtimeType &&
          enableLauncherIconPreview == other.enableLauncherIconPreview;

  @override
  int get hashCode => enableLauncherIconPreview.hashCode;
}

class FeatureFlagsNotifier extends StateNotifier<FeatureFlags> {
  FeatureFlagsNotifier([FeatureFlags? initial])
      : super(initial ?? const FeatureFlags());

  void setLauncherIconPreviewEnabled(bool enabled) {
    state = state.copyWith(enableLauncherIconPreview: enabled);
  }

  void reset() {
    state = const FeatureFlags();
  }
}

/// Global provider for application feature flags.
final featureFlagsProvider =
    StateNotifierProvider<FeatureFlagsNotifier, FeatureFlags>((ref) {
  return FeatureFlagsNotifier();
});
