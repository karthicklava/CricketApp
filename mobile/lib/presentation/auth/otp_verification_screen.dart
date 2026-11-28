import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/auth/auth_notifier.dart';
import '../../core/theme.dart';
import '../common/widgets/sports_ui.dart';

class OtpVerificationScreen extends ConsumerStatefulWidget {
  const OtpVerificationScreen({super.key});

  @override
  ConsumerState<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends ConsumerState<OtpVerificationScreen> {
  final List<TextEditingController> _controllers =
      List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());

  int _resendCooldown = 30;
  Timer? _timer;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _startResendTimer();

    for (int i = 0; i < 6; i++) {
      final index = i;
      _focusNodes[index].onKeyEvent = (node, event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.backspace) {
          if (_controllers[index].text.isEmpty && index > 0) {
            _focusNodes[index - 1].requestFocus();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      };
    }
  }

  void _startResendTimer() {
    setState(() => _resendCooldown = 30);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_resendCooldown > 0) {
        setState(() => _resendCooldown--);
      } else {
        timer.cancel();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  String get _otpCode => _controllers.map((c) {
        final txt = c.text.replaceAll(RegExp(r'\D'), '');
        return txt.isEmpty ? '' : txt[0];
      }).join();

  void _handleOnChanged(int index, String rawValue) {
    final digitsOnly = rawValue.replaceAll(RegExp(r'\D'), '');

    // Handle Pasting multiple digits
    if (digitsOnly.length > 1) {
      int digitIdx = 0;
      for (int i = index; i < 6 && digitIdx < digitsOnly.length; i++) {
        final char = digitsOnly[digitIdx];
        _controllers[i].value = TextEditingValue(
          text: char,
          selection: TextSelection.collapsed(offset: char.length),
        );
        digitIdx++;
      }

      final lastFilled = (index + digitsOnly.length - 1).clamp(0, 5);
      if (lastFilled < 5) {
        _focusNodes[lastFilled + 1].requestFocus();
      } else {
        _focusNodes[lastFilled].unfocus();
      }
      setState(() {});
      return;
    }

    if (rawValue.isNotEmpty) {
      // Single digit entry or replacement
      final newChar = rawValue.substring(rawValue.length - 1);
      _controllers[index].value = TextEditingValue(
        text: newChar,
        selection: TextSelection.collapsed(offset: newChar.length),
      );

      if (index < 5) {
        _focusNodes[index + 1].requestFocus();
      } else {
        // Keep focus on field 6 or unfocus; DO NOT auto submit!
        _focusNodes[index].unfocus();
      }
    } else {
      // Single digit cleared: focus stays on current field index
      _controllers[index].text = '';
    }

    setState(() {});
  }

  bool _dispatchedSuccess = false;

  Future<void> _verifyOtp() async {
    if (_dispatchedSuccess || _isSubmitting) return;
    final code = _otpCode;
    final authState = ref.read(authNotifierProvider);

    if (code.length < 6 || authState.isLoading) {
      return;
    }

    _isSubmitting = true;
    setState(() {});

    FocusScope.of(context).unfocus();

    try {
      final success =
          await ref.read(authNotifierProvider.notifier).verifyPhoneOtp(code);

      if (success) {
        _dispatchedSuccess = true;
        if (mounted) {
          final user = ref.read(authNotifierProvider).user;
          context.go(user?.needsProfileSetup == true ? '/auth/profile-setup' : '/');
        }
        return;
      }
    } finally {
      if (mounted && !_dispatchedSuccess) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> _resendOtp() async {
    if (_resendCooldown > 0) return;
    final phone = ref.read(authNotifierProvider).pendingPhoneNumber;
    if (phone != null) {
      final success = await ref
          .read(authNotifierProvider.notifier)
          .sendPhoneOtp(phone);
      if (mounted && success) {
        _startResendTimer();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Verification code resent successfully.')),
        );
      }
    }
  }

  String _formatMaskedPhone(String? phone) {
    if (phone == null || phone.length < 8) return phone ?? '';
    final prefix = phone.substring(0, 3);
    final suffix = phone.substring(phone.length - 4);
    return '$prefix ***** $suffix';
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authNotifierProvider);
    final phone = authState.pendingPhoneNumber;
    final isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    final isOtpComplete = _otpCode.length == 6;
    final isVerifying = authState.isLoading || _isSubmitting;
    final isButtonEnabled = isOtpComplete && !isVerifying;

    return PopScope(
      canPop: !isKeyboardOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (isKeyboardOpen) {
          FocusScope.of(context).unfocus();
        }
      },
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Verify Phone Number'),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  const Icon(
                    Icons.mark_email_read_rounded,
                    size: 64,
                    color: AppColors.primary,
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Verify your number',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'We sent a verification code to\n${_formatMaskedPhone(phone)}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 32),

                  // Error Message Banner
                  if (authState.errorMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.red.shade200),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, color: Colors.red),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              authState.errorMessage!,
                              style: const TextStyle(color: Colors.red, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  // 6-Digit PIN Field Boxes
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: List.generate(6, (index) {
                      return SizedBox(
                        width: 44,
                        height: 54,
                        child: TextField(
                          controller: _controllers[index],
                          focusNode: _focusNodes[index],
                          autofocus: index == 0,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            counterText: '',
                            contentPadding: EdgeInsets.zero,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onChanged: (val) => _handleOnChanged(index, val),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 32),

                  // Resend OTP Cooldown
                  Center(
                    child: TextButton(
                      onPressed: _resendCooldown == 0 && !isVerifying ? _resendOtp : null,
                      child: Text(
                        _resendCooldown > 0
                            ? 'Resend code in ${_resendCooldown}s'
                            : 'Resend Verification Code',
                        style: TextStyle(
                          color: _resendCooldown > 0 || isVerifying
                              ? Colors.grey
                              : AppColors.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Primary Verification Button
                  PrimaryButton(
                    label: isVerifying ? 'Verifying...' : 'Verify & Continue',
                    loading: isVerifying,
                    onPressed: isButtonEnabled ? _verifyOtp : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
