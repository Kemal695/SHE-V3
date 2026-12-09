// =============================================================================
// SHE V3 — Payment Screen (Telebirr via Chapa)
// =============================================================================
// Premium plan cards. No overflow (ListView). Keyboard-safe.
// =============================================================================

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:go_router/go_router.dart';

import '../../core/entitlements/entitlement_service.dart';
import '../../core/entitlements/quota_service.dart';
import '../../core/theme/v3_design_tokens.dart';
import 'payment_service.dart';
import 'subscription_provider.dart';
import '../../l10n/app_localizations.dart';

class PaymentScreen extends ConsumerStatefulWidget {
  final String plan;

  /// MONTHLY | ANNUAL — chosen on the plan picker, passed through the route.
  final String cycle;

  const PaymentScreen({super.key, required this.plan, this.cycle = 'MONTHLY'});

  @override
  ConsumerState<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends ConsumerState<PaymentScreen> {
  bool _isLoading = false;
  String? _errorMessage;
  String? _checkoutUrl;
  String? _paymentId;   // tx_ref for verification
  bool _checking = false;
  bool _openingCheckout = false;

  // Shown on the card. Filled from the server, never hardcoded — the old screen
  // said "150 ETB" while checkout charged 900.
  String _planName = '';
  String _planPrice = '';

  /// Backend plan codes are machine names; the card shows a human label.
  static String _planLabel(String plan) {
    switch (plan) {
      case 'B2C_PREMIUM':
        return 'Premium';
      case 'B2C_FAMILY':
        return 'Family';
      default:
        return plan;
    }
  }

  @override
  void initState() {
    super.initState();
    _planName = _planLabel(widget.plan);
    _loadQuote();
    _initiatePayment();
  }

  /// Ask the backend to verify the payment and, if Chapa says success, activate
  /// the subscription. Safe to press repeatedly.
  Future<void> _checkPayment() async {
    final id = _paymentId;
    if (id == null) return;
    setState(() => _checking = true);
    try {
      final res = await ref.read(paymentServiceProvider).verifyPayment(id);
      final status = (res['status'] ?? '').toString().toLowerCase();
      if (!mounted) return;
      setState(() => _checking = false);
      if (status == 'success') {
        // M-02 (Wave 1): a paying customer used to keep seeing their OLD
        // limits until an app restart — the WS handler only dropped the
        // subscription cache and this screen navigated straight away. Drop
        // BOTH caches here so the dashboard re-reads entitlements for the
        // new plan without a restart.
        ref.invalidate(entitlementsProvider);
        ref.invalidate(currentSubscriptionProvider);
        ref.invalidate(quotaProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(AppLocalizations.of(context)?.paymentConfirmed ??
                  'Payment confirmed — your plan is active')),
        );
        context.go('/dashboard');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  AppLocalizations.of(context)?.chapaSays(status) ?? 'Chapa says: $status')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _checking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(AppLocalizations.of(context)?.couldNotVerify(e.toString()) ??
                'Could not verify: $e')),
      );
    }
  }

  /// What checkout WILL charge, fetched before the payment starts.
  Future<void> _loadQuote() async {
    try {
      final q = await ref
          .read(paymentServiceProvider)
          .quote(widget.plan, billingCycle: widget.cycle);
      if (!mounted) return;
      setState(() {
        _planPrice = '${q['amount']} ${q['currency'] ?? 'ETB'}';
        if (widget.cycle == 'ANNUAL') _planPrice = '$_planPrice / year';
      });
    } catch (_) {
      // The quote is cosmetic and intentionally ignored on failure — the
      // payment call below is the authority.
    }
  }

  Future<void> _initiatePayment() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await ref.read(paymentServiceProvider).initiatePayment(
        plan: widget.plan,
        billingCycle: widget.cycle,
      );
      setState(() {
        _checkoutUrl = result['checkout_url'];
        _paymentId = result['payment_id']?.toString();
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = e.toString().contains('502')
            ? 'Payment service not available. Please try again later.'
            : 'Failed to initiate payment. Please try again.';
        _isLoading = false;
      });
    }
  }

  /// Open Chapa's hosted checkout in a browser tab and wait for the return
  /// hop (P0-1, Wave 1).
  ///
  /// How the loop closes:
  ///  1. Chapa shows its own payment page at checkout_url (Telebirr / CBE
  ///     Birr / card) — the app never touches card data.
  ///  2. When the payment finishes, Chapa redirects to the return_url. Chapa
  ///     REJECTS custom schemes in that field (verified against the sandbox:
  ///     400 "The return url must be a valid URL"), so it points at an https
  ///     hop (default https://she.et/payments/return) which then redirects
  ///     to she-app://payments/success — the scheme this app registers on
  ///     Android and iOS and the one flutter_web_auth_2 listens for.
  ///  3. Back in the app, the existing verify loop asks the backend what
  ///     happened; the backend's atomic claim (B-01) means the webhook and
  ///     this verify cannot double-grant.
  ///
  /// Every failure mode degrades to the manual "I've paid" button below —
  /// the user is never stranded: cancel, timeout, or a deployment without
  /// the redirect hop all leave the verify loop available.
  Future<void> _openCheckout() async {
    final url = _checkoutUrl;
    if (url == null) return;
    setState(() => _openingCheckout = true);
    try {
      // flutter_web_auth_2 3.x `authenticate` takes only url / callbackUrlScheme
      // / options — there is no `timeout` argument, so the deadline is applied
      // to the returned Future instead. Without it a customer who never comes
      // back leaves this awaiting until the process dies.
      await FlutterWebAuth2.authenticate(
        url: url,
        callbackUrlScheme: 'she-app',
      ).timeout(const Duration(minutes: 10));
      // The return hop landed — confirm with the backend before
      // celebrating. The webhook may already have done it; verify is
      // idempotent.
      if (!mounted) return;
      setState(() => _openingCheckout = false);
      await _checkPayment();
    } on TimeoutException {
      // Ten minutes, no return hop. The payment may still have gone through,
      // so point at verify rather than calling it a failure.
      _checkoutInterrupted('The checkout timed out. If you completed the '
          'payment, tap "I\u2019ve paid".');
    } on PlatformException {
      // User closed the browser, or the return hop never fired (a deployment
      // without the https redirect). Not an error: the customer can still
      // pay and press "I've paid — check my subscription".
      _checkoutInterrupted('Complete the payment in your browser, then come '
          'back and tap "I\u2019ve paid".');
    } catch (e) {
      // Already surfaced via _checkoutInterrupted's snackbar — deliberately
      // not logged a second time.
      _checkoutInterrupted('Could not open checkout: $e');
    }
  }

  /// Leave the pay button usable again and say what to do next.
  void _checkoutInterrupted(String message) {
    if (!mounted) return;
    setState(() => _openingCheckout = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final planName = _planName;
    final planPrice = _planPrice.isEmpty ? '…' : _planPrice;

    return PopScope(
      canPop: true,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon:  Icon(Icons.arrow_back, color: V3Colors.textPrimary),
            onPressed: () => context.go('/dashboard'),
          ),
          title: Text(AppLocalizations.of(context)?.upgradeTo(planName) ?? 'Upgrade to $planName'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(V3Spacing.lg),
            children: [
              // ---- Plan summary card ----
              Card(
                child: Container(
                  padding: const EdgeInsets.all(V3Spacing.lg),
                  child: Column(
                    children: [
                      Container(
                        width: 56, height: 56,
                        decoration: BoxDecoration(
                          gradient:  LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [V3Colors.primary, V3Colors.secondary],
                          ),
                          borderRadius: BorderRadius.circular(V3Radius.xl),
                          boxShadow: V3Colors.activeGlow(isOn: true),
                        ),
                        child: const Icon(Icons.workspace_premium, color: Colors.white, size: 28),
                      ),
                      const SizedBox(height: V3Spacing.md),
                      Text('SHE $planName', style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: V3Spacing.xs),
                      Text(planPrice, style:  TextStyle(
                        color: V3Colors.primary,
                        fontSize: V3Typography.titleSize,
                        fontWeight: FontWeight.w700,
                      )),
                      const SizedBox(height: V3Spacing.lg),
                      // Features
                      _featureRow('Unlimited devices'),
                      _featureRow('Automations + scenes'),
                      _featureRow('OTA updates'),
                      _featureRow('Energy monitoring'),
                      _featureRow('Anomaly alerts'),
                      if (widget.plan == 'B2C_FAMILY')
                        _featureRow('5 members + shared homes'),
                      if (widget.plan == 'B2C_FAMILY')
                        _featureRow('Priority support'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: V3Spacing.lg),

              // ---- Loading ----
              if (_isLoading)
                 Padding(
                  padding: EdgeInsets.all(V3Spacing.lg),
                  child: Center(
                    child: Column(
                      children: [
                        CircularProgressIndicator(color: V3Colors.primary, strokeWidth: 3),
                        SizedBox(height: V3Spacing.md),
                        Text(AppLocalizations.of(context)?.initiatingPayment ?? 'Initiating payment...'),
                      ],
                    ),
                  ),
                ),

              // ---- Error ----
              if (_errorMessage != null)
                Container(
                  padding: const EdgeInsets.all(V3Spacing.md),
                  margin: const EdgeInsets.only(bottom: V3Spacing.md),
                  decoration: BoxDecoration(
                    color: V3Colors.error.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(V3Radius.md),
                    border: Border.all(color: V3Colors.error.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                       Icon(Icons.error_outline, color: V3Colors.error, size: 20),
                      const SizedBox(width: V3Spacing.sm),
                      Expanded(child: Text(_errorMessage!,
                          style:  TextStyle(color: V3Colors.error, fontSize: V3Typography.captionSize))),
                    ],
                  ),
                ),

              // ---- Pay button ----
              if (_checkoutUrl != null)
                ElevatedButton.icon(
                  onPressed: _openingCheckout ? null : _openCheckout,
                  icon: _openingCheckout
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.payment),
                  label: Text(_openingCheckout
                      ? 'Waiting for payment…'
                      : 'Pay $planPrice via Telebirr'),
                ),

              // Chapa's webhook cannot reach a dev machine, so the app must be
              // able to close the loop itself: ask Chapa what happened, and the
              // backend activates the subscription when it says success.
              if (_checkoutUrl != null && _paymentId != null)
                TextButton(
                  onPressed: _checking ? null : _checkPayment,
                  child: Text(_checking
                      ? 'Checking…'
                      : (AppLocalizations.of(context)?.ivePaidCheck ??
                          "I've paid — check my subscription")),
                ),

              if (_errorMessage != null)
                ElevatedButton(
                  onPressed: _initiatePayment,
                  child: Text(AppLocalizations.of(context)?.retry ?? 'Retry'),
                ),

              const SizedBox(height: V3Spacing.md),

              // ---- Payment methods ----
               Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.phone_android, size: 16, color: V3Colors.textSecondary),
                  SizedBox(width: V3Spacing.xs),
                  Text('Telebirr', style: TextStyle(color: V3Colors.textSecondary, fontSize: V3Typography.captionSize)),
                  SizedBox(width: V3Spacing.md),
                  Icon(Icons.account_balance, size: 16, color: V3Colors.textSecondary),
                  SizedBox(width: V3Spacing.xs),
                  Text('CBE Birr', style: TextStyle(color: V3Colors.textSecondary, fontSize: V3Typography.captionSize)),
                  SizedBox(width: V3Spacing.md),
                  Icon(Icons.credit_card, size: 16, color: V3Colors.textSecondary),
                  SizedBox(width: V3Spacing.xs),
                  Text(AppLocalizations.of(context)?.cards ?? 'Cards', style: TextStyle(color: V3Colors.textSecondary, fontSize: V3Typography.captionSize)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _featureRow(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: V3Spacing.xs),
      child: Row(
        children: [
           Icon(Icons.check_circle, color: V3Colors.success, size: 18),
          const SizedBox(width: V3Spacing.sm),
          Expanded(child: Text(text, style:  TextStyle(
            color: V3Colors.textPrimary,
            fontSize: V3Typography.bodySize,
          ))),
        ],
      ),
    );
  }
}
