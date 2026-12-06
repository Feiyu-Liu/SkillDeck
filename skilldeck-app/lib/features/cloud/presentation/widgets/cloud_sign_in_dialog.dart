import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:next_ui/next_ui.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:skills_manager/shared/widgets/app_dialog.dart';
import 'package:skills_manager/shared/widgets/app_dialog_motion.dart';

Future<void> showCloudSignInDialog(BuildContext context, WidgetRef ref) async {
  final vm = ref.read(cloudSignInViewModelProvider.notifier);
  if (!vm.beginSignIn()) return;
  CloudSignInSucceeded? result;
  try {
    result = await AppDialogMotion.show<CloudSignInSucceeded>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _SignInDialog(),
    );
  } finally {
    vm.finishSignIn(result);
  }
}

class _SignInDialog extends ConsumerStatefulWidget {
  const _SignInDialog();
  @override
  ConsumerState<_SignInDialog> createState() => _DialogState();
}

class _DialogState extends ConsumerState<_SignInDialog> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  EmailSignInAttempt? _attempt;
  EmailSignInFailure? _error;
  bool _sent = false;
  bool _busy = false;
  int _seconds = 0;
  Timer? _timer;
  bool get _throttled =>
      _error?.reason == EmailSignInError.throttled && _seconds > 0;

  // The fields refuse edits while busy instead of turning read-only. On macOS,
  // a text field that turns read-only in the same semantics update that
  // changes its value (the sixth digit submits the code) makes Flutter's
  // accessibility bridge send `startEditing` to a node that is no longer a
  // text field, which aborts the App.
  late final _locked = _LockedFormatter(() => _busy || _throttled);

  String get email => _email.text.trim();
  bool get plausible => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

  void _countdown(int seconds) {
    _timer?.cancel();
    _seconds = seconds;
    if (seconds <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _seconds--);
      if (_seconds == 0) {
        timer.cancel();
        if (_error?.reason == EmailSignInError.throttled) _error = null;
      }
    });
  }

  void _changeEmail() {
    setState(() {
      _sent = false;
      _attempt = null;
      _error = null;
      _code.clear();
      _countdown(0);
    });
  }

  Future<void> _submit({bool resend = false}) async {
    if (_busy || _throttled || !plausible) return;
    final verify = _sent && !resend;
    if (verify && _code.text.length != 6 || !verify && _seconds > 0) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final service = ref.read(cloudSignInProvider)!;
    final locale = Localizations.localeOf(context).languageCode;
    try {
      if (_attempt == null) {
        final device = await ref.read(cloudDeviceProvider)();
        final start = await service.startEmailSignIn(device, uiLocale: locale);
        if (!mounted) return;
        if (start is EmailSignInFailure) {
          _failed(start);
          return;
        }
        _attempt = (start as EmailSignInSuccess<EmailSignInAttempt>).value;
      }
      if (verify) {
        final result = await service.verifyEmailCode(
          _attempt!,
          email,
          _code.text,
        );
        if (!mounted) return;
        if (result is EmailSignInFailure) {
          _failed(result);
          return;
        }
        Navigator.of(context)
            .pop((result as EmailSignInSuccess<CloudSignInSucceeded>).value);
      } else {
        final result = await service.sendEmailCode(_attempt!, email);
        if (!mounted) return;
        if (result is EmailSignInFailure) {
          _failed(result);
          return;
        }
        setState(() {
          _sent = true;
          _code.clear();
          _countdown(60);
        });
      }
    } on Object {
      if (mounted) _failed(const EmailSignInFailure(EmailSignInError.protocol));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _failed(EmailSignInFailure error) {
    setState(() {
      _error = error;
      _code.clear();
      switch (error.reason) {
        case EmailSignInError.throttled:
          _countdown(error.retryAfter?.inSeconds ?? 0);
        case EmailSignInError.codeExpired:
          _countdown(0);
        case EmailSignInError.attemptExpired ||
            EmailSignInError.tooManyAttempts:
          _attempt = null;
          _sent = false;
          _countdown(0);
        default:
          break;
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = AppPalette.of(context);
    void cancel() => Navigator.of(context).pop();
    final canSubmit =
        !_busy &&
        !_throttled &&
        (_sent ? _code.text.length == 6 : plausible && _seconds == 0);
    return AppDialogScaffold(
      width: 480,
      onEscape: _busy ? null : cancel,
      header: AppDialogHeader(
        icon: _sent ? LucideIcons.keyRound : LucideIcons.mail,
        title: _sent ? l.cloudCodeTitle : l.cloudEmailTitle,
        subtitle: _sent ? l.cloudCodeSubtitle(email) : l.cloudEmailSubtitle,
      ),
      sections: [
        AppDialogSection(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_sent) ...[
                Text(l.cloudEmailLabel),
                const SizedBox(height: 8),
                CupertinoTextField(
                  key: const ValueKey('cloud-email'),
                  controller: _email,
                  autofocus: true,
                  inputFormatters: [_locked],
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => setState(() {
                    _attempt = null;
                    _error = null;
                  }),
                  onSubmitted: (_) => unawaited(_submit()),
                ),
              ] else ...[
                Stack(
                  alignment: Alignment.center,
                  children: [
                    ExcludeSemantics(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (var i = 0; i < 6; i++)
                            Container(
                              width: 48,
                              height: 50,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                border: Border.all(color: colors.border),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                i < _code.text.length ? _code.text[i] : '',
                                style: AppTypography.of(context).title,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Positioned.fill(
                      child: Opacity(
                        opacity: 0,
                        alwaysIncludeSemantics: true,
                        child: CupertinoTextField(
                          key: const ValueKey('cloud-code'),
                          controller: _code,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          autocorrect: false,
                          enableSuggestions: false,
                          inputFormatters: [
                            _locked,
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          onChanged: (value) {
                            setState(() => _error = null);
                            if (value.length == 6) unawaited(_submit());
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (_error case final failure?)
                Text(switch (failure.reason) {
                  EmailSignInError.invalidEmail => l.cloudInvalidEmail,
                  EmailSignInError.wrongCode => l.cloudWrongCode,
                  EmailSignInError.codeExpired => l.cloudCodeExpired,
                  EmailSignInError.attemptExpired => l.cloudAttemptExpired,
                  EmailSignInError.tooManyAttempts => l.cloudTooManyAttempts,
                  EmailSignInError.throttled =>
                    failure.retryAfter == null
                        ? l.cloudThrottled
                        : l.cloudThrottledSeconds(_seconds),
                  EmailSignInError.network => l.cloudSignInNetworkFailed,
                  EmailSignInError.server => l.cloudSignInBusy,
                  _ => l.cloudSignInOtherFailed,
                }, style: TextStyle(color: colors.danger)),
              if (_sent) ...[
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Text(
                      l.cloudResendPrompt,
                      style: AppTypography.of(context).caption,
                    ),
                    CupertinoButton(
                      key: const ValueKey('cloud-resend'),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      onPressed: _busy || _seconds > 0
                          ? null
                          : () => unawaited(_submit(resend: true)),
                      child: Text(
                        _seconds > 0
                            ? l.cloudResendCountdown(_seconds)
                            : l.cloudResend,
                        style: AppTypography.of(context).caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: _busy || _seconds > 0
                              ? colors.textMuted
                              : colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
      footer: AppDialogFooter(
        equalWidth: true,
        actions: [
          AppButton(
            label: _sent ? l.commonBack : l.commonCancel,
            fullWidth: true,
            size: NeoButtonSize.large,
            onPressed: _busy
                ? null
                : _sent
                ? _changeEmail
                : cancel,
          ),
          AppButton(
            label: _sent ? l.cloudSignIn : l.commonContinue,
            fullWidth: true,
            size: NeoButtonSize.large,
            style: NeoButtonVariant.primary,
            loading: _busy,
            onPressed: canSubmit ? () => unawaited(_submit()) : null,
          ),
        ],
      ),
    );
  }
}

/// Keeps a field's text unchanged while [locked] returns true.
final class _LockedFormatter extends TextInputFormatter {
  _LockedFormatter(this.locked);

  final bool Function() locked;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => locked() && newValue.text != oldValue.text ? oldValue : newValue;
}
