enum AuthMode {
  initializing,
  guest,
  authenticated,
  unauthenticated,
}

class AuthUser {
  final String? id;
  final String? phoneNumber;
  final String? displayName;
  final AuthMode mode;
  final DateTime? createdAt;
  final bool? requiresProfileSetup;

  const AuthUser({
    this.id,
    this.phoneNumber,
    this.displayName,
    required this.mode,
    this.createdAt,
    this.requiresProfileSetup,
  });

  factory AuthUser.guest() => const AuthUser(mode: AuthMode.guest);

  factory AuthUser.unauthenticated() =>
      const AuthUser(mode: AuthMode.unauthenticated);

  factory AuthUser.initializing() =>
      const AuthUser(mode: AuthMode.initializing);

  bool get needsProfileSetup =>
      requiresProfileSetup ?? usableDisplayName(displayName) == null;

  static String? usableDisplayName(String? value) {
    final name = value?.trim();
    if (name == null ||
        name.isEmpty ||
        const {'turfscore player', 'guest scorer', 'guest user'}
            .contains(name.toLowerCase())) {
      return null;
    }
    return name;
  }

  bool get isGuest => mode == AuthMode.guest;
  bool get isAuthenticated => mode == AuthMode.authenticated;
  bool get isInitializing => mode == AuthMode.initializing;
}

class AuthState {
  final AuthMode mode;
  final AuthUser? user;
  final bool isLoading;
  final String? errorMessage;
  final String? pendingPhoneNumber;
  final String? verificationId;

  const AuthState({
    required this.mode,
    this.user,
    this.isLoading = false,
    this.errorMessage,
    this.pendingPhoneNumber,
    this.verificationId,
  });

  factory AuthState.initializing() => const AuthState(
        mode: AuthMode.initializing,
        user: AuthUser(mode: AuthMode.initializing),
        isLoading: true,
      );

  factory AuthState.unauthenticated() => const AuthState(
        mode: AuthMode.unauthenticated,
        user: AuthUser(mode: AuthMode.unauthenticated),
      );

  factory AuthState.guest() => const AuthState(
        mode: AuthMode.guest,
        user: AuthUser(mode: AuthMode.guest),
      );

  factory AuthState.authenticated(AuthUser user) => AuthState(
        mode: AuthMode.authenticated,
        user: user,
      );

  bool get isAuthenticated => mode == AuthMode.authenticated;
  bool get isGuest => mode == AuthMode.guest;
  bool get isInitializing => mode == AuthMode.initializing;

  AuthState copyWith({
    AuthMode? mode,
    AuthUser? user,
    bool? isLoading,
    String? errorMessage,
    String? pendingPhoneNumber,
    String? verificationId,
    bool clearErrorMessage = false,
  }) {
    return AuthState(
      mode: mode ?? this.mode,
      user: user ?? this.user,
      isLoading: isLoading ?? this.isLoading,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      pendingPhoneNumber: pendingPhoneNumber ?? this.pendingPhoneNumber,
      verificationId: verificationId ?? this.verificationId,
    );
  }
}
