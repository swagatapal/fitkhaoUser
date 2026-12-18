import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/providers/providers.dart';
import '../../../../core/services/meta_event_service.dart';
import '../../../../core/services/razorpay_service.dart';
import '../../../auth/providers/auth_provider.dart';
import '../../models/coupon_model.dart';
import '../../models/referral_model.dart';
import '../../models/subscription_pricing_preview_model.dart';
import '../../providers/subscription_detail_provider.dart';
import '../../providers/subscription_plan_provider.dart';
import '../../providers/subscription_pricing_provider.dart';
import '../../providers/wallet_provider.dart';
import '../widgets/subscription_benefits.dart';
import '../widgets/subscription_coupon_sheet.dart';

/// Subscription checkout.
///
/// Receives only [planId] + [cancelAnytimeSelected] — every figure shown is the
/// server-authoritative pricing preview fetched here (no data is carried from
/// the plan screen). State lives in [subscriptionPricingPreviewProvider]; the
/// screen just renders its [AsyncValue].
class SubscriptionCheckoutScreen extends ConsumerStatefulWidget {
  final String planId;
  final bool cancelAnytimeSelected;

  const SubscriptionCheckoutScreen({
    super.key,
    required this.planId,
    this.cancelAnytimeSelected = false,
  });

  @override
  ConsumerState<SubscriptionCheckoutScreen> createState() =>
      _SubscriptionCheckoutScreenState();
}

class _SubscriptionCheckoutScreenState
    extends ConsumerState<SubscriptionCheckoutScreen> {
  bool _isProcessing = false;

  /// "Cancel anytime" for this purchase. Starts from the plan screen's choice
  /// but can be switched here too — a reminder for anyone who skipped it.
  /// Every price, the wallet purchase and the Razorpay order use this value.
  late bool _cancelAnytime = widget.cancelAnytimeSelected;

  void _setCancelAnytime(bool value) {
    if (value == _cancelAnytime) return;
    setState(() => _cancelAnytime = value);
    // Keep the plan screen's switch in step for when the user goes back.
    ref.read(cancelAnytimeProvider(widget.planId).notifier).state = value;
  }

  /// User-chosen payment method ('wallet' | 'online'), or null to use the
  /// smart default (wallet when the balance covers the total, else online).
  String? _selectedMethod;

  late final RazorpayService _razorpayService;
  String? _razorpayOrderId;

  /// Amount the backend put on the Razorpay order, kept so the Purchase event
  /// reports what was actually charged rather than the previewed total.
  int? _razorpayAmountInPaise;

  /// Newest successfully loaded preview. Applying or removing a coupon re-keys
  /// [subscriptionPricingPreviewProvider] — a brand-new family entry with no
  /// data — so this keeps the loaded screen up while the new totals arrive
  /// instead of collapsing the page to a spinner.
  SubscriptionPricingPreview? _lastPreview;

  /// Whether the "Plan amount" row is expanded to reveal what the plan price
  /// is made up of. Collapsed by default so the summary leads with the figures
  /// that are actually charged.
  bool _planBreakdownExpanded = false;

  /// Coupon the user picked, or null when none is applied. Only the id is sent
  /// to the backend — the discount itself is always recomputed server-side.
  CouponModel? _appliedCoupon;

  List<String> get _couponIds =>
      _appliedCoupon == null ? const [] : [_appliedCoupon!.id];

  // ── Referral ───────────────────────────────────────────────────────────────

  final TextEditingController _referralController = TextEditingController();

  /// The validated referral, or null when none is applied.
  ReferralValidation? _referral;

  /// Members of [_referral]'s organisation. Only fetched when the validated
  /// referral is an organisation.
  List<OrganisationMember> _members = const [];

  /// Member the user picked; their id is sent as `consulterId`.
  OrganisationMember? _selectedMember;

  bool _isValidatingReferral = false;

  /// Message from the last failed validation, shown under the field.
  String? _referralError;

  /// Only a validated code is ever sent to the server.
  String get _referralCode => _referral?.referralCode ?? '';

  String get _consulterId => _selectedMember?.id ?? '';

  /// True when an organisation referral is applied but no member is chosen
  /// yet. Choosing one is mandatory — `consulterId` must accompany an
  /// organisation referral on both create paths.
  ///
  /// Requires [_members] to be non-empty: an organisation with no active
  /// members offers nothing to select, and demanding a choice there would
  /// block checkout with no way for the user to satisfy it.
  bool get _needsMemberSelection =>
      _referral != null &&
      _referral!.isOrganisation &&
      _members.isNotEmpty &&
      _selectedMember == null;

  // ── Coupon / referral are mutually exclusive ───────────────────────────────
  //
  // Only one concession can be applied to a subscription, so whichever the
  // user picks first locks the other out until it is removed. Both sections
  // stay visible — the locked one explains itself rather than disappearing,
  // which would leave the user wondering where it went.

  bool get _hasCoupon => _appliedCoupon != null;

  bool get _hasReferral => _referral != null;

  PricingPreviewArgs get _args => pricingPreviewArgs(
        planId: widget.planId,
        cancelAnytimeSelected: _cancelAnytime,
        couponIds: _couponIds,
        referralCode: _referralCode,
      );

  double get _walletBalance =>
      ref.read(walletProvider.select((s) => s.wallet?.couponBalance)) ?? 0;

  /// Effective method given the wallet balance vs the payable [total].
  String _effectiveMethod(double total) =>
      _selectedMethod ?? (_walletBalance >= total ? 'wallet' : 'online');

  // ── Razorpay lifecycle ─────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _razorpayService = RazorpayService(
      onSuccess: _onRazorpaySuccess,
      onFailure: _onRazorpayFailure,
      onExternalWallet: (_) {},
    );
    // Ensure the wallet balance is fresh so the wallet/online default is right.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(walletProvider.notifier).loadWalletBalance();
    });
  }

  @override
  void dispose() {
    _razorpayService.dispose();
    _referralController.dispose();
    super.dispose();
  }

  /// The loaded preview, or null while loading / on error.
  SubscriptionPricingPreview? get _preview =>
      ref.read(subscriptionPricingPreviewProvider(_args)).valueOrNull;

  // ── Razorpay callbacks ─────────────────────────────────────────────────────

  void _onRazorpaySuccess(
    String paymentId,
    String? sdkOrderId,
    String? signature,
  ) {
    debugPrint(
        '[SubscriptionCheckout] Razorpay success — paymentId=$paymentId');
    _verifyAndFinalise(
      paymentId: paymentId,
      sdkOrderId: sdkOrderId,
      signature: signature,
    );
  }

  void _onRazorpayFailure(int code, String message) {
    debugPrint('[SubscriptionCheckout] Razorpay failure — $code $message');
    _razorpayOrderId = null;
    _razorpayAmountInPaise = null;
    if (!mounted) return;
    setState(() => _isProcessing = false);
    _showError(message);
  }

  // ── Payment flow ───────────────────────────────────────────────────────────

  Future<void> _onPayTapped() async {
    if (_isProcessing) return;
    final preview = _preview;
    if (preview == null) return; // not loaded yet

    // An organisation referral is only complete once a member is chosen —
    // paying now would drop the consulterId and lose the attribution.
    if (_needsMemberSelection) {
      setState(() {}); // surfaces the inline prompt on the picker
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Please choose who referred you before paying.'),
            backgroundColor: AppColors.errorColor,
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    // Last-moment re-check (the plan screen may be stale): one upcoming plan
    // at a time. A failed lookup blocks rather than risk a second purchase.
    setState(() => _isProcessing = true);
    String? blocked;
    try {
      final upcoming = await ref.refresh(upcomingSubscriptionsProvider.future);
      if (upcoming.isNotEmpty) {
        blocked = 'You already have an upcoming plan. Cancel it or wait until '
            'it starts to buy another.';
      }
    } catch (_) {
      blocked = 'Could not check your upcoming plans. Please try again.';
    }
    if (!mounted) return;
    setState(() => _isProcessing = false);
    if (blocked != null) {
      _showError(blocked);
      return;
    }

    final method = _effectiveMethod(preview.pricing.totalAmount);

    // A subscription is a single line item, so numItems is always 1.
    MetaEventService.instance.logInitiateCheckout(
      totalAmount: preview.pricing.totalAmount,
      numItems: 1,
      contentType: MetaEventService.contentTypeSubscription,
      contentId: widget.planId,
    );

    _showConfirmationDialog(preview, method);
  }

  /// Wallet path: POST /api/subscription/create — creates the subscription
  /// directly from the wallet balance (no Razorpay).
  Future<void> _payWithWallet(SubscriptionPricingPreview preview) async {
    if (!mounted) return;
    setState(() => _isProcessing = true);
    try {
      final repo = ref.read(subscriptionRepositoryProvider);
      final res = await repo.createSubscription(
        planId: widget.planId,
        cancelAnytimeSelected: _cancelAnytime,
        couponIds: _couponIds,
        referralCode: _referralCode,
        consulterId: _consulterId,
      );
      if (!mounted) return;
      setState(() => _isProcessing = false);
      if (res.success) {
        MetaEventService.instance.logPurchase(
          amount: preview.pricing.totalAmount,
          contentType: MetaEventService.contentTypeSubscription,
          orderId: res.data?.subscriptionId,
          numItems: 1,
        );
        await _refreshAfterPurchase();
        if (!mounted) return;
        _showSuccessDialog();
      } else {
        _showError(res.message.isNotEmpty
            ? res.message
            : 'Could not activate the subscription. Please try again.');
      }
    } catch (e) {
      debugPrint('[SubscriptionCheckout] wallet create error: $e');
      if (!mounted) return;
      setState(() => _isProcessing = false);
      _showError('Could not activate the subscription. Please try again.');
    }
  }

  /// Refresh wallet + profile so the active subscription reflects everywhere —
  /// the reloaded profile populates activeSubscription, so the "My
  /// Subscription" affordance and the home shell update instantly.
  Future<void> _refreshAfterPurchase() async {
    await ref.read(walletProvider.notifier).loadWalletBalance();
    await ref.read(authProvider.notifier).loadProfile();
  }

  void _showConfirmationDialog(
      SubscriptionPricingPreview preview, String method) {
    final viaWallet = method == 'wallet';
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSizes.radius8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSizes.spacing24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(AppSizes.spacing16),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.help_outline,
                    size: AppSizes.icon60, color: AppColors.primaryGreen),
              ),
              const SizedBox(height: AppSizes.spacing20),
              const Text(
                'Confirm Payment',
                style: TextStyle(
                  fontSize: AppTypography.fontSize20,
                  fontWeight: AppTypography.bold,
                  color: AppColors.textPrimary,
                  fontFamily: 'Lato',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSizes.spacing12),
              Text(
                'Pay ${_money(preview.pricing.totalAmount)} for the '
                '${preview.plan.planName} (${preview.plan.planValidity}) plan '
                '${viaWallet ? 'from your wallet' : 'online'}?',
                style: const TextStyle(
                  fontSize: AppTypography.fontSize14,
                  fontWeight: AppTypography.regular,
                  color: AppColors.textSecondary,
                  fontFamily: 'Lato',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSizes.spacing24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.borderColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppSizes.radius4),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: AppSizes.spacing8),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontSize: AppTypography.fontSize16,
                          fontWeight: AppTypography.semiBold,
                          color: AppColors.textPrimary,
                          fontFamily: 'Lato',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSizes.spacing12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        if (viaWallet) {
                          _payWithWallet(preview);
                        } else {
                          _initiateRazorpayFlow(preview);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryGreen,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppSizes.radius4),
                        ),
                        padding: const EdgeInsets.symmetric(
                            vertical: AppSizes.spacing8),
                      ),
                      child: const Text(
                        'Confirm',
                        style: TextStyle(
                          fontSize: AppTypography.fontSize16,
                          fontWeight: AppTypography.semiBold,
                          color: Colors.white,
                          fontFamily: 'Lato',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _initiateRazorpayFlow(SubscriptionPricingPreview preview) async {
    if (!mounted) return;
    setState(() => _isProcessing = true);

    try {
      final orderRepo = ref.read(orderRepositoryProvider);
      final createResponse = await orderRepo.createRazorpaySubscriptionOrder(
        planId: widget.planId,
        cancelAnytimeSelected: _cancelAnytime,
        couponIds: _couponIds,
        referralCode: _referralCode,
        consulterId: _consulterId,
      );

      if (!createResponse.success || createResponse.data == null) {
        if (!mounted) return;
        setState(() => _isProcessing = false);
        _showError(createResponse.message.isNotEmpty
            ? createResponse.message
            : 'Could not initiate payment. Please try again.');
        return;
      }

      final orderData = createResponse.data!;
      _razorpayOrderId = orderData.razorpayOrderId;

      // Backend is authoritative for the amount; fall back to the previewed
      // total only if the backend value is zero.
      final amountInPaise = orderData.amountInPaise > 0
          ? orderData.amountInPaise
          : (preview.pricing.totalAmount * 100).toInt();
      _razorpayAmountInPaise = amountInPaise;

      debugPrint(
        '[SubscriptionCheckout] Razorpay order created — '
        'orderId=${orderData.razorpayOrderId} paise=$amountInPaise',
      );

      if (!mounted) return;
      setState(() => _isProcessing = false);

      final localStorage = ref.read(localStorageProvider).value;
      final userName = localStorage?.getUserName() ?? 'FitKhao User';
      final userEmail = localStorage?.getUserEmail() ?? '';
      final userPhone = localStorage?.getUserPhone() ?? '';

      _razorpayService.open(
        RazorpayPaymentConfig(
          amountInPaise: amountInPaise,
          orderId: orderData.razorpayOrderId,
          description: 'FitKhao ${preview.plan.planName} Subscription',
          customerName: userName,
          customerEmail: userEmail,
          customerContact: userPhone,
        ),
      );
    } catch (e) {
      debugPrint(
          '[SubscriptionCheckout] createRazorpaySubscriptionOrder error: $e');
      _razorpayOrderId = null;
      _razorpayAmountInPaise = null;
      if (!mounted) return;
      setState(() => _isProcessing = false);
      _showError('Payment initiation failed. Please try again.');
    }
  }

  Future<void> _verifyAndFinalise({
    required String paymentId,
    required String? sdkOrderId,
    required String? signature,
  }) async {
    final razorpayOrderId = (_razorpayOrderId?.isNotEmpty == true)
        ? _razorpayOrderId!
        : (sdkOrderId ?? '');

    if (razorpayOrderId.isEmpty) {
      debugPrint('[SubscriptionCheckout] verifyPayment: razorpayOrderId empty');
      if (!mounted) return;
      setState(() => _isProcessing = false);
      _showError('Payment verification failed. Please contact support.');
      return;
    }

    if (!mounted) return;
    setState(() => _isProcessing = true);

    try {
      final orderRepo = ref.read(orderRepositoryProvider);
      final verifyResponse = await orderRepo.verifyRazorpayPayment(
        razorpayOrderId: razorpayOrderId,
        razorpayPaymentId: paymentId,
        razorpaySignature: signature ?? '',
        purpose: 'subscription',
      );

      // Read before clearing; falls back to the previewed total if the
      // create-order response never carried an amount.
      final paidAmount = (_razorpayAmountInPaise ?? 0) > 0
          ? _razorpayAmountInPaise! / 100
          : (_preview?.pricing.totalAmount ?? 0);

      _razorpayOrderId = null;
      _razorpayAmountInPaise = null;
      if (!mounted) return;
      setState(() => _isProcessing = false);

      if (verifyResponse.success) {
        MetaEventService.instance.logPurchase(
          amount: paidAmount,
          contentType: MetaEventService.contentTypeSubscription,
          orderId: widget.planId,
          numItems: 1,
        );
        await _refreshAfterPurchase();
        if (!mounted) return;
        _showSuccessDialog();
      } else {
        _showError(verifyResponse.message.isNotEmpty
            ? verifyResponse.message
            : 'Payment verification failed. Please contact support.');
      }
    } catch (e) {
      debugPrint('[SubscriptionCheckout] verifyRazorpayPayment error: $e');
      _razorpayOrderId = null;
      _razorpayAmountInPaise = null;
      if (!mounted) return;
      setState(() => _isProcessing = false);
      _showError('Payment verification failed. Please try again.');
    }
  }

  // ── Dialogs ────────────────────────────────────────────────────────────────

  void _showSuccessDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSizes.radius16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSizes.spacing32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(AppSizes.spacing20),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_circle,
                    size: AppSizes.icon80, color: AppColors.primaryGreen),
              ),
              const SizedBox(height: AppSizes.spacing24),
              const Text(
                'Subscription Successful!',
                style: TextStyle(
                  fontSize: AppTypography.fontSize20,
                  fontWeight: AppTypography.bold,
                  color: AppColors.textPrimary,
                  fontFamily: 'Lato',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSizes.spacing12),
              const Text(
                'Welcome to FitKhao Plus! Enjoy your premium benefits.',
                style: TextStyle(
                  fontSize: AppTypography.fontSize14,
                  fontWeight: AppTypography.regular,
                  color: AppColors.textSecondary,
                  fontFamily: 'Lato',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSizes.spacing24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () =>
                      Navigator.of(ctx).popUntil((route) => route.isFirst),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryGreen,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppSizes.radius8),
                    ),
                  ),
                  child: const Text(
                    'Continue',
                    style: TextStyle(
                      fontSize: AppTypography.fontSize16,
                      fontWeight: AppTypography.semiBold,
                      color: Colors.white,
                      fontFamily: 'Lato',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showError(String message) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSizes.radius12),
        ),
        title: const Text(
          'Payment Failed',
          style: TextStyle(
            fontSize: AppTypography.fontSize18,
            fontWeight: AppTypography.bold,
            color: AppColors.textPrimary,
            fontFamily: 'Lato',
          ),
        ),
        content: Text(
          message,
          style: const TextStyle(
            fontSize: AppTypography.fontSize14,
            fontWeight: AppTypography.regular,
            color: AppColors.textSecondary,
            fontFamily: 'Lato',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'OK',
              style: TextStyle(
                fontSize: AppTypography.fontSize14,
                fontWeight: AppTypography.medium,
                color: AppColors.primaryGreen,
                fontFamily: 'Lato',
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final previewAsync = ref.watch(subscriptionPricingPreviewProvider(_args));

    final loaded = previewAsync.valueOrNull;
    if (loaded != null) _lastPreview = loaded;

    // Fall back to the previous totals only while the next ones are in flight.
    // On error the stale figures are dropped: paying against pricing the server
    // has since rejected would be worse than showing a retry.
    final preview = loaded ?? (previewAsync.hasError ? null : _lastPreview);
    final isRepricing = previewAsync.isLoading && preview != null;

    return Scaffold(
      backgroundColor: AppColors.background,
      bottomNavigationBar: _buildBottomButton(loaded, isRepricing: isRepricing),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(),
            if (isRepricing)
              const LinearProgressIndicator(
                minHeight: 2,
                color: AppColors.primaryGreen,
                backgroundColor: Colors.transparent,
              ),
            Expanded(
              child: preview != null
                  ? _buildContent(preview, isRepricing: isRepricing)
                  : previewAsync.hasError
                      ? _ErrorView(
                          onRetry: () => ref.invalidate(
                            subscriptionPricingPreviewProvider(_args),
                          ),
                        )
                      : const Center(
                          child: CircularProgressIndicator(
                              color: AppColors.primaryGreen),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(
    SubscriptionPricingPreview preview, {
    required bool isRepricing,
  }) {
    // Dim + freeze the figures while the server recomputes them, so a stale
    // total can never be tapped through.
    return IgnorePointer(
      ignoring: isRepricing,
      child: Opacity(
        opacity: isRepricing ? 0.55 : 1,
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSizes.screenPaddingHorizontal,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: AppSizes.spacing16),
                _buildPlanHeaderCard(preview),
                const SizedBox(height: AppSizes.spacing20),
                _buildCouponSection(preview, isRepricing: isRepricing),
                const SizedBox(height: AppSizes.spacing20),
                _buildReferralSection(),
                const SizedBox(height: AppSizes.spacing20),
                _buildCancelAnytimeOption(preview),
                const SizedBox(height: AppSizes.spacing20),
                _buildPaymentSummary(preview),
                const SizedBox(height: AppSizes.spacing20),
                _buildPaymentMethod(preview),
                const SizedBox(height: AppSizes.spacing12),
                _buildCancellationNote(preview),
                const SizedBox(height: AppSizes.spacing20),
                _buildBenefitsSection(preview),
                const SizedBox(height: AppSizes.spacing24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSizes.p20,
        vertical: AppSizes.spacing8,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: AppSizes.shadowBlur10,
            offset: const Offset(0, AppSizes.spacing2),
          ),
        ],
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => context.pop(),
            child: Container(
              padding: const EdgeInsets.all(AppSizes.spacing8),
              decoration: BoxDecoration(
                color: AppColors.darkGreen,
                borderRadius: BorderRadius.circular(AppSizes.radius8),
              ),
              child: const Icon(Icons.arrow_back,
                  color: AppColors.textWhite, size: AppSizes.icon24),
            ),
          ),
          const SizedBox(width: AppSizes.spacing12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Complete your purchase',
                  style: TextStyle(
                    fontSize: AppTypography.fontSize20,
                    fontWeight: AppTypography.bold,
                    color: AppColors.textPrimary,
                    fontFamily: 'Lato',
                  ),
                ),
                Text(
                  'Review your plan and pay',
                  style: TextStyle(
                    fontSize: AppTypography.fontSize12,
                    fontWeight: AppTypography.regular,
                    color: AppColors.textSecondary,
                    fontFamily: 'Lato',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Plan header card ───────────────────────────────────────────────────────

  // ─── Cancel-anytime option / reminder ──────────────────────────────────────

  /// Lets the user add (or drop) "Cancel anytime" right here. When it's off,
  /// the card is a reminder: it spells out what the add-on gets them versus
  /// cancelling without it. Toggling re-prices the order from the server.
  Widget _buildCancelAnytimeOption(SubscriptionPricingPreview preview) {
    final on = _cancelAnytime;
    final fee = preview.pricing.cancelAnytimeFee > 0
        ? preview.pricing.cancelAnytimeFee
        : preview.cancelAnytimeFee;
    final couponAmount = preview.plan.features.cancelCouponAmount > 0
        ? preview.plan.features.cancelCouponAmount
        : 50;
    final accent = on ? AppColors.primaryGreen : kSubscriptionAccent;

    final benefits = <(IconData, String)>[
      (Icons.event_busy_rounded, 'Cancel your plan whenever you want'),
      (
        Icons.account_balance_wallet_rounded,
        'Get money back for unused meals — not just coupons'
      ),
      (
        Icons.verified_user_rounded,
        'Peace of mind if your schedule or plans change'
      ),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacing16),
      decoration: BoxDecoration(
        color: on
            ? AppColors.primaryGreen.withValues(alpha: 0.06)
            : const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        border: Border.all(color: accent.withValues(alpha: on ? 0.4 : 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(AppSizes.spacing8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  on ? Icons.check_circle_rounded : Icons.lightbulb_rounded,
                  color: accent,
                  size: AppSizes.icon20,
                ),
              ),
              const SizedBox(width: AppSizes.spacing12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      on
                          ? 'Cancel anytime added'
                          : 'Forgot to add Cancel anytime?',
                      style: const TextStyle(
                        fontSize: AppTypography.fontSize15,
                        fontWeight: AppTypography.bold,
                        color: AppColors.textPrimary,
                        fontFamily: 'Lato',
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      fee > 0
                          ? 'Just ${_money(fee)} extra — protect your plan'
                          : 'Small one-time fee — protect your plan',
                      style: const TextStyle(
                        fontSize: AppTypography.fontSize12,
                        color: AppColors.textSecondary,
                        fontFamily: 'Lato',
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: on,
                activeThumbColor: AppColors.primaryGreen,
                onChanged: _isProcessing ? null : _setCancelAnytime,
              ),
            ],
          ),
          const SizedBox(height: AppSizes.spacing12),
          for (final (icon, label) in benefits)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSizes.spacing6),
              child: Row(
                children: [
                  Icon(icon, size: 16, color: accent),
                  const SizedBox(width: AppSizes.spacing8),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: AppTypography.fontSize13,
                        color: AppColors.textPrimary,
                        fontFamily: 'Lato',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (!on) ...[
            const SizedBox(height: AppSizes.spacing6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSizes.spacing10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppSizes.radius8),
              ),
              child: Text(
                'Without it, this plan is non-refundable — unused meals '
                'become ₹$couponAmount outlet coupons each, not money back.',
                style: const TextStyle(
                  fontSize: AppTypography.fontSize12,
                  color: AppColors.textSecondary,
                  height: 1.35,
                  fontFamily: 'Lato',
                ),
              ),
            ),
            const SizedBox(height: AppSizes.spacing12),
            SizedBox(
              width: double.infinity,
              height: AppSizes.buttonHeightSmall,
              child: ElevatedButton.icon(
                onPressed:
                    _isProcessing ? null : () => _setCancelAnytime(true),
                icon: const Icon(Icons.add_rounded, size: AppSizes.icon18),
                label: Text(
                  fee > 0
                      ? 'Add Cancel anytime · ${_money(fee)}'
                      : 'Add Cancel anytime',
                  style: const TextStyle(
                    fontSize: AppTypography.fontSize14,
                    fontWeight: AppTypography.bold,
                    fontFamily: 'Lato',
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppSizes.radius8),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPlanHeaderCard(SubscriptionPricingPreview preview) {
    final plan = preview.plan;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacing16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF5D9E40), Color(0xFF7AB655)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryGreen.withValues(alpha: 0.2),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plan.planName,
                  style: const TextStyle(
                    fontSize: AppTypography.fontSize18,
                    fontWeight: AppTypography.bold,
                    color: Colors.white,
                    fontFamily: 'Lato',
                  ),
                ),
                const SizedBox(height: AppSizes.spacing4),
                Text(
                  '${plan.planCode} · ${plan.planValidity}'
                  '${plan.features.mealCountPerDay > 0 ? ' · ${plan.features.mealCountPerDay} meals/day' : ''}',
                  style: TextStyle(
                    fontSize: AppTypography.fontSize12,
                    color: Colors.white.withValues(alpha: 0.9),
                    fontFamily: 'Lato',
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // On offer: the regular price struck through above the offer
              // price. No offer (`discountedPlanAmount` 0): regular price only.
              if (preview.pricing.hasPlanDiscount)
                Text(
                  _money(preview.pricing.planAmount),
                  style: TextStyle(
                    fontSize: AppTypography.fontSize13,
                    color: Colors.white.withValues(alpha: 0.85),
                    decoration: TextDecoration.lineThrough,
                    decorationColor: Colors.white.withValues(alpha: 0.85),
                    fontFamily: 'Lato',
                  ),
                ),
              Text(
                _money(preview.pricing.effectivePlanAmount),
                style: const TextStyle(
                  fontSize: AppTypography.fontSize24,
                  fontWeight: AppTypography.bold,
                  color: Colors.white,
                  fontFamily: 'Lato',
                ),
              ),
              Text(
                preview.pricing.hasPlanDiscount ? 'offer price' : 'base price',
                style: TextStyle(
                  fontSize: AppTypography.fontSize10,
                  color: Colors.white.withValues(alpha: 0.85),
                  fontFamily: 'Lato',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ─── Payment summary (all figures from the preview) ─────────────────────────

  Widget _buildPaymentSummary(SubscriptionPricingPreview preview) {
    final p = preview.pricing;
    final consultationFee = preview.plan.consultationFee;
    final showCancelFee = p.cancelAnytimeSelected && p.cancelAnytimeFee > 0;

    // What the "Plan amount" disclosure would reveal.
    final hasBreakdown = consultationFee > 0 || p.pricePerMeal > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Payment Summary',
          style: TextStyle(
            fontSize: AppTypography.fontSize18,
            fontWeight: AppTypography.bold,
            color: AppColors.textPrimary,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(height: AppSizes.spacing12),
        Container(
          padding: const EdgeInsets.all(AppSizes.spacing16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppSizes.radius12),
            border: Border.all(color: AppColors.borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              // Tapping the plan amount discloses what makes it up. Only a
              // toggle when there is something inside — an empty dropdown
              // would be a dead affordance.
              // On offer: regular price struck through, then the offer price
              // (`discountedPlanAmount`). No offer: the regular price alone.
              _SummaryRow(
                label: 'Plan amount',
                value: _money(p.effectivePlanAmount),
                strikeValue: p.hasPlanDiscount ? _money(p.planAmount) : null,
                onTap: hasBreakdown
                    ? () => setState(
                        () => _planBreakdownExpanded = !_planBreakdownExpanded)
                    : null,
                expanded: _planBreakdownExpanded,
              ),

              // Breakdown of the plan amount — info only, all of it is already
              // counted inside the figure above.
              if (hasBreakdown)
                AnimatedCrossFade(
                  duration: const Duration(milliseconds: 200),
                  sizeCurve: Curves.easeInOut,
                  firstCurve: Curves.easeIn,
                  secondCurve: Curves.easeOut,
                  crossFadeState: _planBreakdownExpanded
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  firstChild: const SizedBox(width: double.infinity),
                  secondChild: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (consultationFee > 0) ...[
                        const SizedBox(height: AppSizes.spacing6),
                        _SummaryRow(
                          label: 'Incl. consultation fee',
                          value: _money(consultationFee),
                          muted: true,
                        ),
                      ],
                      if (p.pricePerMeal > 0) ...[
                        const SizedBox(height: AppSizes.spacing6),
                        _SummaryRow(
                          label: 'Price per meal',
                          value: _money(p.pricePerMeal),
                          muted: true,
                        ),
                      ],
                    ],
                  ),
                ),

              // Delivery charge — billed per delivery, NOT part of the total
              // below, so it is rendered muted like the other info-only lines.
              const SizedBox(height: AppSizes.spacing6),
              _SummaryRow(
                label: 'Delivery charge',
                value: preview.plan.hasFreeDelivery
                    ? 'Free'
                    : '${_money(preview.plan.effectiveDeliveryCharge)} per delivery',
                muted: true,
                isDiscount: preview.plan.hasFreeDelivery,
              ),

              // Cancel-anytime add-on — only when opted in.
              if (showCancelFee) ...[
                const SizedBox(height: AppSizes.spacing12),
                _SummaryRow(
                  label: 'Cancel-anytime fee',
                  value: _money(p.cancelAnytimeFee),
                ),
              ],

              // Coupon discount — the sum of data.appliedCoupons[].
              // discountAmount, i.e. what the honoured coupons actually took
              // off. Never includes the referral, which has its own row below.
              if (preview.hasCouponDiscount) ...[
                const SizedBox(height: AppSizes.spacing12),
                _SummaryRow(
                  label: preview.couponDiscountLabel,
                  value: '− ${_money(preview.couponDiscount)}',
                  isDiscount: true,
                ),
              ],

              // Referral discount (data.referralDiscount) — a separate
              // concession from the coupon, so it gets its own line rather
              // than being folded into the figure above. Both can apply at
              // once, and the user should be able to see each.
              if (preview.hasReferralDiscount) ...[
                const SizedBox(height: AppSizes.spacing12),
                _SummaryRow(
                  label: _referralDiscountLabel(preview),
                  value: '− ${_money(preview.referralDiscount)}',
                  isDiscount: true,
                ),
              ],

              // Subtotal (shown when it differs from the plan amount shown
              // above — the offer price when there is one).
              if (p.subtotal > 0 && p.subtotal != p.effectivePlanAmount) ...[
                const SizedBox(height: AppSizes.spacing12),
                _SummaryRow(label: 'Subtotal', value: _money(p.subtotal)),
              ],



              // GST.
              if (p.gstAmount > 0) ...[
                const SizedBox(height: AppSizes.spacing12),
                _SummaryRow(
                  label: 'GST (${p.gstPercent.toStringAsFixed(0)}%)',
                  value: _money(p.gstAmount),
                ),
              ],

              const SizedBox(height: AppSizes.spacing12),
              const Divider(height: 1, color: AppColors.borderColor),
              const SizedBox(height: AppSizes.spacing12),

              _SummaryRow(
                label: 'Total payable',
                value: _money(p.totalAmount),
                isBold: true,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─── Coupon ─────────────────────────────────────────────────────────────────

  /// Amount a coupon's `minOrderAmount` is judged against. The plan amount is
  /// used rather than the total because it is the one figure a coupon never
  /// changes — using the total would let an applied discount push the order
  /// under the threshold that qualified it in the first place.
  double _couponBaseAmount(SubscriptionPricingPreview preview) =>
      preview.pricing.planAmount;

  /// True when the server acknowledged the selected coupon. Either signal
  /// counts — a named coupon in `appliedCoupons` or a non-zero discount — so a
  /// response that carries only one of the two is still read as accepted.
  ///
  /// Both are read from the preview (data level), not from `pricing`: the
  /// server reports `appliedCoupons` beside `pricing`, never inside it.
  bool _couponHonoured(SubscriptionPricingPreview preview) =>
      preview.hasCouponDiscount || preview.appliedCoupons.isNotEmpty;

  /// True when a coupon is selected but the server did not honour it.
  ///
  /// [isRepricing] suppresses it: while the new totals are in flight the
  /// screen is still rendering the PREVIOUS preview, which predates the coupon
  /// and therefore carries no `appliedCoupons` — reading that as a rejection
  /// flashed "could not be applied" every time a coupon was picked.
  bool _couponRejected(
    SubscriptionPricingPreview preview, {
    required bool isRepricing,
  }) =>
      !isRepricing &&
      _appliedCoupon != null && !_couponHonoured(preview);

  Widget _buildCouponSection(
    SubscriptionPricingPreview preview, {
    required bool isRepricing,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Offers & coupons',
          style: TextStyle(
            fontSize: AppTypography.fontSize18,
            fontWeight: AppTypography.bold,
            color: AppColors.textPrimary,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(height: AppSizes.spacing12),
        if (_hasReferral)
          const _LockedOptionTile(
            icon: Icons.local_offer_outlined,
            message:
                'A referral code is applied. Remove it to use a coupon instead.',
          )
        else if (_appliedCoupon == null)
          _buildCouponCta(preview)
        else
          _buildAppliedCoupon(preview, isRepricing: isRepricing),
        if (_couponRejected(preview, isRepricing: isRepricing)) ...[
          const SizedBox(height: AppSizes.spacing8),
          const Text(
            'This coupon could not be applied to your plan. Try another one.',
            style: TextStyle(
              fontSize: AppTypography.fontSize12,
              fontWeight: AppTypography.semiBold,
              color: AppColors.errorColor,
              fontFamily: 'Lato',
            ),
          ),
        ],
      ],
    );
  }

  /// Tappable tile shown when no coupon is applied.
  Widget _buildCouponCta(SubscriptionPricingPreview preview) {
    return GestureDetector(
      onTap: () => _openCouponSheet(preview),
      child: Container(
        padding: const EdgeInsets.all(AppSizes.spacing12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppSizes.radius12),
          border: Border.all(
            color: AppColors.primaryGreen.withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(AppSizes.spacing8),
              decoration: BoxDecoration(
                color: AppColors.primaryGreen.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppSizes.radius8),
              ),
              child: const Icon(Icons.local_offer_outlined,
                  size: AppSizes.icon20, color: AppColors.primaryGreen),
            ),
            const SizedBox(width: AppSizes.spacing12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Available coupons',
                    style: TextStyle(
                      fontSize: AppTypography.fontSize14,
                      fontWeight: AppTypography.semiBold,
                      color: AppColors.textPrimary,
                      fontFamily: 'Lato',
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Tap to see offers you can use on this plan',
                    style: TextStyle(
                      fontSize: AppTypography.fontSize12,
                      color: AppColors.textSecondary,
                      fontFamily: 'Lato',
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.primaryGreen),
          ],
        ),
      ),
    );
  }

  /// Confirmation tile shown once a coupon is applied.
  ///
  /// While [isRepricing] the tile stays in its positive state: the preview on
  /// screen still predates the coupon, so judging it now would flip the tile
  /// red and read "Coupon not applied" for the duration of the refetch.
  Widget _buildAppliedCoupon(
    SubscriptionPricingPreview preview, {
    required bool isRepricing,
  }) {
    final coupon = _appliedCoupon!;
    final honoured = isRepricing || _couponHonoured(preview);
    final accent = honoured ? AppColors.primaryGreen : AppColors.errorColor;

    return Container(
      padding: const EdgeInsets.all(AppSizes.spacing12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(honoured ? Icons.verified_rounded : Icons.error_outline_rounded,
              size: AppSizes.icon24, color: accent),
          const SizedBox(width: AppSizes.spacing12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  honoured
                      ? 'Coupon applied — ${coupon.name}'
                      : 'Coupon not applied',
                  style: TextStyle(
                    fontSize: AppTypography.fontSize14,
                    fontWeight: AppTypography.bold,
                    color: accent,
                    fontFamily: 'Lato',
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  honoured && preview.hasCouponDiscount
                      ? '${coupon.code} · you save '
                          '${_money(preview.couponDiscount)}'
                      : coupon.code,
                  style: const TextStyle(
                    fontSize: AppTypography.fontSize12,
                    color: AppColors.textSecondary,
                    fontFamily: 'Lato',
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _openCouponSheet(preview),
            style: TextButton.styleFrom(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSizes.spacing8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Change',
              style: TextStyle(
                fontSize: AppTypography.fontSize13,
                fontWeight: AppTypography.semiBold,
                color: AppColors.primaryGreen,
                fontFamily: 'Lato',
              ),
            ),
          ),
          IconButton(
            onPressed: () => setState(() => _appliedCoupon = null),
            icon: const Icon(Icons.close_rounded,
                size: AppSizes.icon18, color: AppColors.textSecondary),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'Remove coupon',
          ),
        ],
      ),
    );
  }

  /// Opens the coupon sheet and applies the result. Changing the selection
  /// re-keys [subscriptionPricingPreviewProvider], so the totals are refetched
  /// from the server rather than computed on the client.
  Future<void> _openCouponSheet(SubscriptionPricingPreview preview) async {
    if (_hasReferral) return; // referral occupies the concession slot
    final result = await SubscriptionCouponSheet.show(
      context,
      appliedCouponId: _appliedCoupon?.id,
      orderAmount: _couponBaseAmount(preview),
    );
    if (result == null || !mounted) return; // dismissed, nothing changed
    setState(() => _appliedCoupon = result.coupon);
  }

  /// "Referral discount (O2026)" when the server echoes the referral back,
  /// falling back to the organisation name, then a plain label.
  static String _referralDiscountLabel(SubscriptionPricingPreview preview) {
    final r = preview.referral;
    final tag = (r?.code.isNotEmpty ?? false)
        ? r!.code
        : (r?.name.isNotEmpty ?? false)
            ? r!.name
            : '';
    return tag.isEmpty ? 'Referral discount' : 'Referral discount ($tag)';
  }

  // ─── Referral ───────────────────────────────────────────────────────────────

  /// Validates the typed code. On success the code joins the pricing-preview
  /// family key, so the server recomputes the totals with it applied.
  Future<void> _applyReferral() async {
    final code = _referralController.text.trim();
    // A coupon already occupies the single concession slot.
    if (code.isEmpty || _isValidatingReferral || _hasCoupon) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _isValidatingReferral = true;
      _referralError = null;
    });

    try {
      final repo = ref.read(referralRepositoryProvider);
      final referral = await repo.validateReferralCode(code);

      // An organisation referral additionally needs one of its members; a
      // non-organisation one stands alone, so no member list is fetched.
      var members = const <OrganisationMember>[];
      if (referral.isOrganisation && referral.id.isNotEmpty) {
        members = await repo.getOrganisationMembers(
          organisationId: referral.id,
        );
      }

      if (!mounted) return;
      setState(() {
        _referral = referral;
        _members = members;
        _selectedMember = null;
        _isValidatingReferral = false;
      });
    } catch (e) {
      debugPrint('[SubscriptionCheckout] referral validate error: $e');
      if (!mounted) return;
      setState(() {
        _isValidatingReferral = false;
        _referral = null;
        _members = const [];
        _selectedMember = null;
        // The repository surfaces the server's own wording, e.g. "Referral
        // code not found or inactive."
        _referralError = ExceptionHandler.getErrorMessage(e);
      });
    }
  }

  void _clearReferral() {
    _referralController.clear();
    setState(() {
      _referral = null;
      _members = const [];
      _selectedMember = null;
      _referralError = null;
    });
  }

  Widget _buildReferralSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Referral code',
          style: TextStyle(
            fontSize: AppTypography.fontSize18,
            fontWeight: AppTypography.bold,
            color: AppColors.textPrimary,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(height: AppSizes.spacing12),
        if (_hasCoupon)
          const _LockedOptionTile(
            icon: Icons.card_giftcard_rounded,
            message:
                'A coupon is applied. Remove it to use a referral code instead.',
          )
        else if (_referral == null)
          _buildReferralInput()
        else
          _buildAppliedReferral(),
        if (_referralError != null && !_hasCoupon) ...[
          const SizedBox(height: AppSizes.spacing8),
          Text(
            _referralError!,
            style: const TextStyle(
              fontSize: AppTypography.fontSize12,
              fontWeight: AppTypography.semiBold,
              color: AppColors.errorColor,
              fontFamily: 'Lato',
            ),
          ),
        ],
        // Organisation referrals require picking who referred you.
        if (_referral != null && _referral!.isOrganisation) ...[
          const SizedBox(height: AppSizes.spacing12),
          _buildMemberPicker(),
        ],
      ],
    );
  }

  Widget _buildReferralInput() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _referralController,
            enabled: !_isValidatingReferral,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _applyReferral(),
            style: const TextStyle(
              fontSize: AppTypography.fontSize14,
              color: AppColors.textPrimary,
              fontFamily: 'Lato',
            ),
            decoration: InputDecoration(
              hintText: 'Enter referral code (optional)',
              hintStyle: const TextStyle(
                fontSize: AppTypography.fontSize14,
                color: AppColors.textTertiary,
                fontFamily: 'Lato',
              ),
              prefixIcon: const Icon(Icons.card_giftcard_rounded,
                  size: AppSizes.icon20, color: AppColors.primaryGreen),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSizes.spacing12,
                vertical: AppSizes.spacing12,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppSizes.radius12),
                borderSide: const BorderSide(color: AppColors.borderColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppSizes.radius12),
                borderSide: const BorderSide(color: AppColors.primaryGreen),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppSizes.radius12),
                borderSide: const BorderSide(color: AppColors.borderColor),
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSizes.spacing8),
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: _isValidatingReferral ? null : _applyReferral,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              disabledBackgroundColor:
                  AppColors.primaryGreen.withValues(alpha: 0.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSizes.radius12),
              ),
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSizes.spacing20),
            ),
            child: _isValidatingReferral
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2),
                  )
                : const Text(
                    'Apply',
                    style: TextStyle(
                      fontSize: AppTypography.fontSize14,
                      fontWeight: AppTypography.bold,
                      fontFamily: 'Lato',
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildAppliedReferral() {
    final referral = _referral!;
    return Container(
      padding: const EdgeInsets.all(AppSizes.spacing12),
      decoration: BoxDecoration(
        color: AppColors.primaryGreen.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        border:
            Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.verified_rounded,
              size: AppSizes.icon24, color: AppColors.primaryGreen),
          const SizedBox(width: AppSizes.spacing12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Referred by ${referral.name}',
                  style: const TextStyle(
                    fontSize: AppTypography.fontSize14,
                    fontWeight: AppTypography.bold,
                    color: AppColors.primaryGreen,
                    fontFamily: 'Lato',
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  referral.subType.isNotEmpty
                      ? '${referral.referralCode} · ${referral.subType}'
                      : referral.referralCode,
                  style: const TextStyle(
                    fontSize: AppTypography.fontSize12,
                    color: AppColors.textSecondary,
                    fontFamily: 'Lato',
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _clearReferral,
            icon: const Icon(Icons.close_rounded,
                size: AppSizes.icon18, color: AppColors.textSecondary),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'Remove referral code',
          ),
        ],
      ),
    );
  }

  /// Member chooser for an organisation referral. The selected member's id is
  /// sent as `consulterId` on create.
  Widget _buildMemberPicker() {
    if (_members.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSizes.spacing12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF8E1),
          borderRadius: BorderRadius.circular(AppSizes.radius12),
          border:
              Border.all(color: const Color(0xFFFFB300).withValues(alpha: 0.4)),
        ),
        child: const Text(
          'This organisation has no active members to choose from. You can '
          'still continue with the referral code.',
          style: TextStyle(
            fontSize: AppTypography.fontSize12,
            color: Color(0xFF795548),
            height: 1.4,
            fontFamily: 'Lato',
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Who referred you?',
          style: TextStyle(
            fontSize: AppTypography.fontSize14,
            fontWeight: AppTypography.semiBold,
            color: AppColors.textPrimary,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(height: AppSizes.spacing8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSizes.spacing12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppSizes.radius12),
            border: Border.all(
              color: _needsMemberSelection
                  ? AppColors.errorColor.withValues(alpha: 0.5)
                  : AppColors.borderColor,
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<OrganisationMember>(
              value: _selectedMember,
              isExpanded: true,
              hint: const Text(
                'Select a member',
                style: TextStyle(
                  fontSize: AppTypography.fontSize14,
                  color: AppColors.textTertiary,
                  fontFamily: 'Lato',
                ),
              ),
              icon: const Icon(Icons.keyboard_arrow_down_rounded,
                  color: AppColors.textSecondary),
              items: [
                for (final m in _members)
                  DropdownMenuItem<OrganisationMember>(
                    value: m,
                    child: Text(
                      m.specialisation.isNotEmpty
                          ? '${m.name} · ${m.specialisation}'
                          : m.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: AppTypography.fontSize14,
                        color: AppColors.textPrimary,
                        fontFamily: 'Lato',
                      ),
                    ),
                  ),
              ],
              onChanged: (m) => setState(() => _selectedMember = m),
            ),
          ),
        ),
        if (_needsMemberSelection) ...[
          const SizedBox(height: AppSizes.spacing6),
          const Text(
            'Please choose a member to continue.',
            style: TextStyle(
              fontSize: AppTypography.fontSize12,
              fontWeight: AppTypography.semiBold,
              color: AppColors.errorColor,
              fontFamily: 'Lato',
            ),
          ),
        ],
      ],
    );
  }

  // ─── Payment method (wallet vs online) ──────────────────────────────────────

  Widget _buildPaymentMethod(SubscriptionPricingPreview preview) {
    final total = preview.pricing.totalAmount;
    // Watch the balance so the tiles + default react to wallet refreshes.
    final balance =
        ref.watch(walletProvider.select((s) => s.wallet?.couponBalance)) ?? 0;
    final walletOk = balance >= total;
    final method = _effectiveMethod(total);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Payment method',
          style: TextStyle(
            fontSize: AppTypography.fontSize18,
            fontWeight: AppTypography.bold,
            color: AppColors.textPrimary,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(height: AppSizes.spacing12),
        _PaymentOptionTile(
          icon: Icons.account_balance_wallet_rounded,
          title: 'FitKhao Wallet',
          subtitle: walletOk
              ? 'Balance ${_money(balance)}'
              : 'Insufficient balance (${_money(balance)})',
          selected: method == 'wallet',
          enabled: walletOk,
          onTap: walletOk
              ? () => setState(() => _selectedMethod = 'wallet')
              : null,
        ),
        const SizedBox(height: AppSizes.spacing8),
        _PaymentOptionTile(
          icon: Icons.credit_card_rounded,
          title: 'Pay online',
          subtitle: 'UPI · Card · Net banking (Razorpay)',
          selected: method == 'online',
          enabled: true,
          onTap: () => setState(() => _selectedMethod = 'online'),
        ),
      ],
    );
  }

  // ─── Cancellation policy note ───────────────────────────────────────────────

  Widget _buildCancellationNote(SubscriptionPricingPreview preview) {
    final p = preview.pricing;
    final consultationFee = preview.plan.consultationFee;

    // Tailor the copy to whether the user opted into cancel-anytime.
    final String body;
    if (p.cancelAnytimeSelected) {
      final deductions = <String>[
        if (p.cancelAnytimeFee > 0)
          'the ${_money(p.cancelAnytimeFee)} cancel-anytime fee',
        if (consultationFee > 0)
          'the consultation fee (${_money(consultationFee)})',
        'the cost of the meals you have already consumed',
      ];
      body =
          'Cancel anytime is enabled. If you cancel, ${_joinWithAnd(deductions)} '
          'will be deducted and the remaining amount refunded to your wallet.';
    } else {
      body =
          'Please note: This subscription is non-refundable by default. To receive an applicable refund upon cancellation, you must enable "Cancel Anytime" before subscribing. If you do not enable this option, any unused meals remaining after cancellation will be considered cancelled, and you will receive a ₹50 discount coupon for each cancelled meal, which can be redeemed on food orders from our outlet';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacing12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        border:
            Border.all(color: const Color(0xFFFFB300).withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded,
              size: AppSizes.icon18, color: Color(0xFFC66301)),
          const SizedBox(width: AppSizes.spacing10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Cancellation policy',
                  style: TextStyle(
                    fontSize: AppTypography.fontSize13,
                    fontWeight: AppTypography.bold,
                    color: Color(0xFFC66301),
                    fontFamily: 'Lato',
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: const TextStyle(
                    fontSize: AppTypography.fontSize12,
                    color: Color(0xFF795548),
                    height: 1.4,
                    fontFamily: 'Lato',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Benefits ("what you'll get") ──────────────────────────────────────────

  Widget _buildBenefitsSection(SubscriptionPricingPreview preview) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: const [
            Icon(Icons.card_giftcard_rounded,
                size: AppSizes.icon20, color: AppColors.primaryGreen),
            SizedBox(width: AppSizes.spacing8),
            Text(
              "What you'll get",
              style: TextStyle(
                fontSize: AppTypography.fontSize18,
                fontWeight: AppTypography.bold,
                color: AppColors.textPrimary,
                fontFamily: 'Lato',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSizes.spacing12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSizes.spacing16),
          decoration: BoxDecoration(
            color: AppColors.primaryGreen.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(AppSizes.radius12),
            border: Border.all(
                color: AppColors.primaryGreen.withValues(alpha: 0.18)),
          ),
          child: SubscriptionBenefitsList(plan: preview.plan),
        ),
      ],
    );
  }

  Widget _buildBottomButton(
    SubscriptionPricingPreview? preview, {
    bool isRepricing = false,
  }) {
    final canPay = preview != null && !_isProcessing && !isRepricing;
    final String label;
    if (preview == null) {
      label = isRepricing ? 'Updating total…' : 'Loading…';
    } else {
      final viaWallet =
          _effectiveMethod(preview.pricing.totalAmount) == 'wallet';
      label = viaWallet
          ? 'Pay ${_money(preview.pricing.totalAmount)} via Wallet'
          : 'Pay ${_money(preview.pricing.totalAmount)}';
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(
          AppSizes.screenPaddingHorizontal,
          AppSizes.spacing12,
          AppSizes.screenPaddingHorizontal,
          AppSizes.spacing12,
        ),
        child: SizedBox(
          width: double.infinity,
          height: AppSizes.buttonHeight,
          child: ElevatedButton(
            onPressed: canPay ? _onPayTapped : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: Colors.white,
              disabledBackgroundColor:
                  AppColors.primaryGreen.withValues(alpha: 0.6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSizes.radius8),
              ),
              elevation: 0,
            ),
            child: _isProcessing
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2),
                  )
                : Text(
                    label,
                    style: const TextStyle(
                      fontSize: AppTypography.fontSize18,
                      fontWeight: AppTypography.bold,
                      fontFamily: 'Lato',
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  static String _money(double amount) =>
      '₹${amount.toStringAsFixed(amount.truncateToDouble() == amount ? 0 : 2)}';

  /// Joins a list into readable prose: "a, b and c".
  static String _joinWithAnd(List<String> items) {
    if (items.isEmpty) return '';
    if (items.length == 1) return items.first;
    return '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';
  }
}

// ─── Error view ──────────────────────────────────────────────────────────────

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSizes.spacing24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 44, color: AppColors.errorColor),
            const SizedBox(height: AppSizes.spacing12),
            const Text(
              'Could not load pricing. Please try again.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTypography.fontSize14,
                color: AppColors.textSecondary,
                fontFamily: 'Lato',
              ),
            ),
            const SizedBox(height: AppSizes.spacing16),
            OutlinedButton(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryGreen,
                side: const BorderSide(color: AppColors.primaryGreen),
              ),
              child: const Text('Retry', style: TextStyle(fontFamily: 'Lato')),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Locked option tile (coupon / referral are mutually exclusive) ───────────

/// Shown in place of the coupon or referral control when the other one is
/// already applied. Explains why it is unavailable rather than hiding it.
class _LockedOptionTile extends StatelessWidget {
  const _LockedOptionTile({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacing12),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F6F4),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        border: Border.all(color: AppColors.borderColor),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSizes.spacing8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(AppSizes.radius8),
            ),
            child: Icon(icon,
                size: AppSizes.icon20, color: AppColors.textTertiary),
          ),
          const SizedBox(width: AppSizes.spacing12),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: AppTypography.fontSize12,
                color: AppColors.textSecondary,
                height: 1.35,
                fontFamily: 'Lato',
              ),
            ),
          ),
          const Icon(Icons.lock_outline_rounded,
              size: AppSizes.icon18, color: AppColors.textTertiary),
        ],
      ),
    );
  }
}

// ─── Payment option tile ─────────────────────────────────────────────────────

class _PaymentOptionTile extends StatelessWidget {
  const _PaymentOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.primaryGreen;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(AppSizes.spacing12),
          decoration: BoxDecoration(
            color: selected ? accent.withValues(alpha: 0.06) : Colors.white,
            borderRadius: BorderRadius.circular(AppSizes.radius12),
            border: Border.all(
              color: selected
                  ? accent
                  : AppColors.borderColor.withValues(alpha: 0.6),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(icon,
                  size: AppSizes.icon24,
                  color: selected ? accent : AppColors.textSecondary),
              const SizedBox(width: AppSizes.spacing12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: AppTypography.fontSize14,
                        fontWeight: AppTypography.semiBold,
                        color: AppColors.textPrimary,
                        fontFamily: 'Lato',
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: AppTypography.fontSize12,
                        color: AppColors.textSecondary.withValues(alpha: 0.9),
                        fontFamily: 'Lato',
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: AppSizes.icon20,
                color: selected ? accent : AppColors.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Summary row ─────────────────────────────────────────────────────────────

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.isBold = false,
    this.muted = false,
    this.isDiscount = false,
    this.onTap,
    this.expanded = false,
    this.strikeValue,
  });

  final String label;
  final String value;

  /// Former price drawn struck through before [value], e.g. a plan's regular
  /// price beside its offer price. Null draws nothing.
  final String? strikeValue;
  final bool isBold;

  /// Renders as a smaller, secondary "included" line — not a charged total.
  final bool muted;

  /// Renders the value in green as a deduction from the total.
  final bool isDiscount;

  /// When non-null the row becomes a disclosure toggle: a chevron is drawn
  /// after the value and the whole row is tappable.
  final VoidCallback? onTap;

  /// Points the disclosure chevron up. Ignored unless [onTap] is set.
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final fontSize = muted
        ? AppTypography.fontSize12
        : (isBold ? AppTypography.fontSize16 : AppTypography.fontSize14);
    // isDiscount wins over muted for the value colour: a "Free" / "− ₹200"
    // figure stays green even on an info-only line, which keeps its smaller
    // muted type size.
    final color = isDiscount
        ? AppColors.primaryGreen
        : (muted
            ? AppColors.textSecondary
            : (isBold ? AppColors.primaryGreen : AppColors.textPrimary));
    final weight = isBold
        ? AppTypography.bold
        : (isDiscount ? AppTypography.semiBold : AppTypography.regular);

    final row = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // Flexible so a long label (e.g. a coupon code) ellipsises instead of
        // overflowing the card.
        Flexible(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize:
                  muted ? AppTypography.fontSize12 : AppTypography.fontSize14,
              fontWeight: weight,
              color: muted ? AppColors.textSecondary : AppColors.textPrimary,
              fontFamily: 'Lato',
            ),
          ),
        ),
        const SizedBox(width: AppSizes.spacing8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (strikeValue != null) ...[
              Text(
                strikeValue!,
                style: TextStyle(
                  fontSize: AppTypography.fontSize12,
                  color: AppColors.textTertiary,
                  decoration: TextDecoration.lineThrough,
                  decorationColor: AppColors.textTertiary,
                  fontFamily: 'Lato',
                ),
              ),
              const SizedBox(width: AppSizes.spacing6),
            ],
            Text(
              value,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: weight,
                color: color,
                fontFamily: 'Lato',
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: AppSizes.spacing4),
              AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: AppSizes.icon20,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ],
    );

    if (onTap == null) return row;

    // MaterialType.transparency so the ripple paints over the card's own white
    // Container instead of being hidden behind it.
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSizes.radius8),
        child: Padding(
          // Widens the hit area without visibly changing the row's rhythm.
          padding: const EdgeInsets.symmetric(vertical: AppSizes.spacing4),
          child: row,
        ),
      ),
    );
  }
}
