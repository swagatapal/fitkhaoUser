import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/utils/time_converter.dart';
import '../../../../core/auth/auth_gate.dart';
import '../../../../core/providers/session_provider.dart';
import '../../providers/subscription_detail_provider.dart';
import '../../../../core/router/route_names.dart';
import '../../../auth/providers/auth_provider.dart';
import '../../models/subscription_plan_model.dart';
import '../../models/wallet_balance_model.dart';
import '../../providers/subscription_plan_provider.dart';
import '../../providers/wallet_provider.dart';
import '../widgets/cancel_subscription_sheet.dart';
import '../widgets/home_plans_showcase.dart' show PujoOfferTag, pujoMrp;
import '../widgets/recharge_topup_modal.dart';
import '../widgets/subscription_benefits.dart';
import 'my_subscription_screen.dart';
import 'subscription_checkout_screen.dart';
import 'transaction_history_screen.dart';
import 'upcoming_subscriptions_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Subscription plan screen.
//
// Composed of small, independently-rebuilding [ConsumerWidget]s so a selection
// tap or a wallet refresh never rebuilds the whole tree:
//   • _WalletBar           → rebuilds only on wallet change
//   • _ActivePlanBanner    → rebuilds only on subscription change
//   • _PlansList / _PlanCard → a card rebuilds only when ITS selected-state flips
//   • _SubscribeBar        → rebuilds on selection / subscription change
// Selection lives in [selectedSubscriptionPlanProvider] (a plain id), not in
// widget state, which is what keeps the rebuild surface minimal.
// ─────────────────────────────────────────────────────────────────────────────

/// Reason shown on the wallet sign-in sheet: "You need an account to …".
const _kWalletSignInReason = 'see your wallet balance';

/// Opens [SubscriptionPlanScreen]. Plans are open to everyone, guests
/// included — only account actions on the screen (wallet balance, subscribing)
/// ask for login.
///
/// Everything it needs from [context] is read synchronously up front, so it
/// is safe to call from a drawer or popup that closes right after.
///
/// [scrollToPlanId] — the plan the user tapped (e.g. a home "View plan"
/// card): it is selected and the screen opens scrolled to it.
Future<void> openSubscriptionPlans(
  BuildContext context, {
  String? scrollToPlanId,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (scrollToPlanId != null) {
    container.read(selectedSubscriptionPlanProvider.notifier).state =
        scrollToPlanId;
  }
  final navigator = Navigator.of(context);

  navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => SubscriptionPlanScreen(scrollToPlanId: scrollToPlanId),
    ),
  );
}

class SubscriptionPlanScreen extends ConsumerStatefulWidget {
  const SubscriptionPlanScreen({super.key, this.scrollToPlanId});

  /// When set, the screen opens scrolled to this plan's card.
  final String? scrollToPlanId;

  @override
  ConsumerState<SubscriptionPlanScreen> createState() =>
      _SubscriptionPlanScreenState();
}

class _SubscriptionPlanScreenState
    extends ConsumerState<SubscriptionPlanScreen> {
  /// One key per plan card, so the screen can scroll to a given plan.
  final Map<String, GlobalKey> _planCardKeys = {};

  /// Set once the user drags the list — auto-scroll never fights them.
  bool _userScrolled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Plans are usually cached from home → scroll right away, then once
      // more after wallet/profile load (their banners push cards down).
      _scrollToRequestedPlan();
      _refresh().then((_) => _scrollToRequestedPlan());
    });
  }

  /// Brings [SubscriptionPlanScreen.scrollToPlanId]'s card into view, just
  /// below the pinned header. No-op when no plan was requested, the card is
  /// not built yet, or the user has started scrolling themselves.
  void _scrollToRequestedPlan() {
    final id = widget.scrollToPlanId;
    if (id == null || _userScrolled) return;
    // After the frame, so freshly built cards have their final layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _userScrolled) return;
      final cardContext = _planCardKeys[id]?.currentContext;
      if (cardContext == null) return;
      Scrollable.ensureVisible(
        cardContext,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        alignment: 0.12, // leave room for the pinned header above the card
      );
    });
  }

  /// Back: pop when there is a screen underneath; otherwise (reached via a
  /// route that replaced the stack) go home instead of a silent no-op pop.
  void _goBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go(RouteNames.home);
    }
  }

  /// Reloads everything on this screen — wallet, plans, and the profile (the
  /// renewal window and grace period come from it and can change while the
  /// app is running). Used on open and by pull-to-refresh.
  Future<void> _refresh() async {
    final signedIn = ref.read(isSignedInProvider);
    await Future.wait([
      // Wallet and profile are account-scoped; a guest has neither.
      if (signedIn) ref.read(walletProvider.notifier).loadWalletBalance(),
      ref.read(subscriptionPlanProvider.notifier).loadPlans(),
      if (signedIn) ref.read(authProvider.notifier).loadProfile(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    // Auto-select a sensible default once plans arrive — the current plan when
    // it can be renewed, else the recommended plan, else the first.
    // `ref.listen` reacts without rebuilding this screen.
    ref.listen<SubscriptionPlanState>(subscriptionPlanProvider, (prev, next) {
      if (next.plans.isEmpty) return;
      // First arrival of plans (cold start) → their cards now exist.
      if (prev == null || prev.plans.isEmpty) _scrollToRequestedPlan();
      if (ref.read(selectedSubscriptionPlanProvider) != null) return;
      final sub = ref.read(authProvider).renewalSubscription;
      SubscriptionPlan? current;
      for (final p in next.plans) {
        if (_isRenewable(sub, p)) {
          current = p;
          break;
        }
      }
      final def = current ??
          next.plans.firstWhere(
            (p) => p.features.suggestedPlan,
            orElse: () => next.plans.first,
          );
      ref.read(selectedSubscriptionPlanProvider.notifier).state = def.id;
    });

    // A guest who logs in from this screen (wallet prompt, Subscribe) gets
    // their wallet, active plan and renewal state loaded right away.
    ref.listen<bool>(isSignedInProvider, (prev, next) {
      if (prev == false && next) _refresh();
    });

    // System back too: with nothing underneath, go home rather than exit.
    final canPop = Navigator.of(context).canPop();

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(RouteNames.home);
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: const Color(0xFFFAFBFC),
        bottomNavigationBar: const _SubscribeBar(),
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: AppColors.primaryGreen,
            onRefresh: _refresh,
            child: NotificationListener<UserScrollNotification>(
              // A drag by the user cancels any pending auto-scroll.
              onNotification: (_) {
                _userScrolled = true;
                return false;
              },
              child: CustomScrollView(
              // Always scrollable so the pull works even when the plans fit
              // on one screen.
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                _buildHeader(),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSizes.screenPaddingHorizontal,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: AppSizes.spacing16),
                        const _WalletBar(),
                        const _UpcomingPlansButton(),
                        const SizedBox(height: AppSizes.spacing16),
                        const _ActivePlanBanner(),
                        const _GracePeriodBanner(),
                        const _PlansHeader(),
                        const SizedBox(height: AppSizes.spacing12),
                        _PlansList(cardKeys: _planCardKeys),
                        const SizedBox(height: AppSizes.spacing24),
                      ],
                    ),
                  ),
                ),
              ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildHeader() {
    return SliverAppBar(
      pinned: true,
      floating: false,
      automaticallyImplyLeading: false,
      backgroundColor: Colors.white,
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      surfaceTintColor: Colors.white,
      toolbarHeight: 64,
      titleSpacing: 0,
      title: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSizes.p20,
          vertical: AppSizes.spacing8,
        ),
        child: Row(
          children: [
            GestureDetector(
              onTap: _goBack,
              child: Container(
                padding: const EdgeInsets.all(AppSizes.spacing8),
                decoration: BoxDecoration(
                  color: AppColors.darkGreen,
                  borderRadius: BorderRadius.circular(AppSizes.radius8),
                ),
                child: const Icon(
                  Icons.arrow_back,
                  color: AppColors.textWhite,
                  size: AppSizes.icon24,
                ),
              ),
            ),
            const SizedBox(width: AppSizes.spacing12),
            const Expanded(
              child: Text(
                'Choose Your Plan',
                style: TextStyle(
                  fontSize: AppTypography.fontSize20,
                  fontWeight: AppTypography.bold,
                  color: AppColors.textPrimary,
                  fontFamily: 'Lato',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Compact wallet bar (balance + recharge + history) ───────────────────────

class _WalletBar extends ConsumerWidget {
  const _WalletBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A guest has no wallet — offer login instead of a zero balance next to
    // top-up and history actions they cannot use.
    if (!ref.watch(isSignedInProvider)) return const _GuestWalletPrompt();

    final wallet = ref.watch(walletProvider.select((s) => s.wallet));
    final balance = wallet?.couponBalance;

    return Container(
      padding: const EdgeInsets.all(AppSizes.spacing12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSizes.radius8),
        border: Border.all(color: AppColors.borderColor.withValues(alpha: 0.4)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSizes.spacing10),
            decoration: BoxDecoration(
              color: AppColors.primaryGreen.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppSizes.radius8),
            ),
            child: const Icon(Icons.account_balance_wallet_rounded,
                color: AppColors.primaryGreen, size: AppSizes.icon20),
          ),
          const SizedBox(width: AppSizes.spacing12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Wallet balance',
                  style: TextStyle(
                    fontSize: AppTypography.fontSize10,
                    color: AppColors.textSecondary.withValues(alpha: 0.8),
                    fontFamily: 'Lato',
                  ),
                ),
                const SizedBox(height: 2),
                balance == null
                    ? Container(
                        width: 70,
                        height: 16,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      )
                    : Text(
                        '₹${balance.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: AppTypography.fontSize18,
                          fontWeight: AppTypography.bold,
                          color: AppColors.textPrimary,
                          fontFamily: 'Lato',
                        ),
                      ),
              ],
            ),
          ),
          // History
          _CompactIconButton(
            icon: Icons.history_rounded,
            tooltip: 'Transaction history',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const TransactionHistoryScreen(),
              ),
            ),
          ),
          const SizedBox(width: AppSizes.spacing8),
          // Recharge
          GestureDetector(
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => const RechargeTopupModal(),
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSizes.spacing12,
                vertical: AppSizes.spacing8,
              ),
              decoration: BoxDecoration(
                color: AppColors.primaryGreen,
                borderRadius: BorderRadius.circular(AppSizes.radius8),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, color: Colors.white, size: 16),
                  SizedBox(width: 4),
                  Text(
                    'Recharge',
                    style: TextStyle(
                      fontSize: AppTypography.fontSize12,
                      fontWeight: AppTypography.semiBold,
                      color: Colors.white,
                      fontFamily: 'Lato',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Wallet bar for guests: the balance is account data, so it asks them to
/// log in. Login returns to this screen, which then loads the wallet.
class _GuestWalletPrompt extends ConsumerWidget {
  const _GuestWalletPrompt();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppSizes.radius8),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSizes.radius8),
        onTap: () => AuthGate.promptSignIn(
          context,
          reason: _kWalletSignInReason,
          ref: ref,
        ),
        child: Container(
          padding: const EdgeInsets.all(AppSizes.spacing12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppSizes.radius8),
            border:
                Border.all(color: AppColors.borderColor.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppSizes.spacing10),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppSizes.radius8),
                ),
                child: const Icon(Icons.account_balance_wallet_rounded,
                    color: AppColors.primaryGreen, size: AppSizes.icon20),
              ),
              const SizedBox(width: AppSizes.spacing12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Wallet balance',
                      style: TextStyle(
                        fontSize: AppTypography.fontSize14,
                        fontWeight: AppTypography.bold,
                        color: AppColors.textPrimary,
                        fontFamily: 'Lato',
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Log in to see your balance and recharge',
                      style: TextStyle(
                        fontSize: AppTypography.fontSize12,
                        color: AppColors.textSecondary,
                        fontFamily: 'Lato',
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSizes.spacing12,
                  vertical: AppSizes.spacing8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen,
                  borderRadius: BorderRadius.circular(AppSizes.radius8),
                ),
                child: const Text(
                  'Log in',
                  style: TextStyle(
                    fontSize: AppTypography.fontSize12,
                    fontWeight: AppTypography.bold,
                    color: Colors.white,
                    fontFamily: 'Lato',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Upcoming plans entry ────────────────────────────────────────────────────

/// Opens [UpcomingSubscriptionsScreen] — paid plans that have not started yet
/// (e.g. renewals queued behind the active plan). Signed-in users only.
class _UpcomingPlansButton extends ConsumerWidget {
  const _UpcomingPlansButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(isSignedInProvider)) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: AppSizes.spacing12),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSizes.radius8),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppSizes.radius8),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const UpcomingSubscriptionsScreen(),
            ),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSizes.spacing12,
              vertical: AppSizes.spacing10,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppSizes.radius8),
              border: Border.all(
                  color: AppColors.borderColor.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(AppSizes.spacing8),
                  decoration: BoxDecoration(
                    color: AppColors.primaryGreen.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(AppSizes.radius8),
                  ),
                  child: const Icon(Icons.event_note_rounded,
                      color: AppColors.primaryGreen, size: AppSizes.icon20),
                ),
                const SizedBox(width: AppSizes.spacing12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Upcoming plans',
                        style: TextStyle(
                          fontSize: AppTypography.fontSize14,
                          fontWeight: AppTypography.bold,
                          color: AppColors.textPrimary,
                          fontFamily: 'Lato',
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Plans that start after your current one',
                        style: TextStyle(
                          fontSize: AppTypography.fontSize10,
                          color: AppColors.textSecondary,
                          fontFamily: 'Lato',
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textSecondary, size: AppSizes.icon20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactIconButton extends StatelessWidget {
  const _CompactIconButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(AppSizes.spacing8),
          decoration: BoxDecoration(
            color: AppColors.primaryGreen.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(AppSizes.radius8),
          ),
          child:
              Icon(icon, color: AppColors.primaryGreen, size: AppSizes.icon20),
        ),
      ),
    );
  }
}

// ─── Active subscription banner (compact) ────────────────────────────────────

class _ActivePlanBanner extends ConsumerWidget {
  const _ActivePlanBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sub = ref.watch(
      walletProvider
          .select((s) => s.hasActiveSubscription ? s.subscription : null),
    );
    if (sub == null) return const SizedBox.shrink();
    final canRenew = ref.watch(
      authProvider.select((s) {
        final a = s.activeSubscription;
        return a != null && a.isActive && a.canRenewNow();
      }),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSizes.spacing16),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Tapping the card opens the subscription detail screen (journey,
        // diet chart, plan manager). The inner Cancel pill has its own gesture,
        // so it intercepts its taps and doesn't trigger this navigation.
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MySubscriptionScreen(
              planName: sub.planName,
              subscriptionId: sub.id,
            ),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(AppSizes.spacing12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF5D9E40), Color(0xFF7AB655)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(AppSizes.radius8),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppSizes.spacing8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(AppSizes.radius8),
                ),
                child: const Icon(Icons.verified_rounded,
                    color: Colors.white, size: AppSizes.icon20),
              ),
              const SizedBox(width: AppSizes.spacing12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Active: ${sub.planName}',
                      style: const TextStyle(
                        fontSize: AppTypography.fontSize14,
                        fontWeight: AppTypography.bold,
                        color: Colors.white,
                        fontFamily: 'Lato',
                      ),
                    ),
                    if (convertMongoUtcToIstExceptTime(sub.endDate)
                        .isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'ends ${convertMongoUtcToIstExceptTime(sub.endDate)}',
                        style: TextStyle(
                          fontSize: AppTypography.fontSize10,
                          color: Colors.white.withValues(alpha: 0.9),
                          fontFamily: 'Lato',
                        ),
                      ),
                    ],
                    if (canRenew) ...[
                      const SizedBox(height: AppSizes.spacing4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSizes.spacing8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius:
                              BorderRadius.circular(AppSizes.radius20),
                        ),
                        child: const Text(
                          'Renewal open',
                          style: TextStyle(
                            fontSize: AppTypography.fontSize10,
                            fontWeight: AppTypography.bold,
                            color: AppColors.primaryGreen,
                            fontFamily: 'Lato',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSizes.spacing8),
              // Cancel the active subscription (opens the refund-preview sheet).
              if (sub.id.isNotEmpty)
                GestureDetector(
                  onTap: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) =>
                        CancelSubscriptionSheet(subscriptionId: sub.id),
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSizes.spacing12,
                      vertical: AppSizes.spacing6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(AppSizes.radius20),
                    ),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        fontSize: AppTypography.fontSize12,
                        fontWeight: AppTypography.semiBold,
                        color: Colors.white,
                        fontFamily: 'Lato',
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: AppSizes.spacing4),
              const Icon(Icons.chevron_right_rounded,
                  color: Colors.white, size: AppSizes.icon20),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Plans header ────────────────────────────────────────────────────────────

class _PlansHeader extends StatelessWidget {
  const _PlansHeader();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Choose a plan',
          style: TextStyle(
            fontSize: AppTypography.fontSize18,
            fontWeight: AppTypography.bold,
            color: AppColors.textPrimary,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Pick the plan that fits your goals',
          style: TextStyle(
            fontSize: AppTypography.fontSize12,
            color: AppColors.textSecondary.withValues(alpha: 0.8),
            fontFamily: 'Lato',
          ),
        ),
      ],
    );
  }
}

// ─── Plans list (loading / error / empty / list) ─────────────────────────────

class _PlansList extends ConsumerWidget {
  const _PlansList({required this.cardKeys});

  /// Owned by the screen; one key per plan id so it can scroll to a card.
  final Map<String, GlobalKey> cardKeys;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(subscriptionPlanProvider);

    if (state.isLoading && state.plans.isEmpty) {
      return const _PlansSkeleton();
    }
    if (state.error != null && state.plans.isEmpty) {
      return _ErrorState(
        message: state.error!,
        onRetry: () => ref.read(subscriptionPlanProvider.notifier).loadPlans(),
      );
    }
    if (state.plans.isEmpty) {
      return const _EmptyState();
    }

    return Column(
      children: [
        for (final plan in state.plans)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSizes.spacing16),
            child: KeyedSubtree(
              key: cardKeys.putIfAbsent(plan.id, GlobalKey.new),
              child: _PlanCard(plan: plan),
            ),
          ),
      ],
    );
  }
}

// ─── Plan card ───────────────────────────────────────────────────────────────

class _PlanCard extends ConsumerWidget {
  const _PlanCard({required this.plan});

  final SubscriptionPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Rebuilds ONLY when this card's selected-state flips.
    final isSelected = ref.watch(
      selectedSubscriptionPlanProvider.select((id) => id == plan.id),
    );
    final isRecommended = plan.features.suggestedPlan;
    // Only the user's existing plan can be renewed, and only while the
    // backend reports its renewal window as open.
    final hasUpcoming = ref.watch(_hasUpcomingPlanProvider);
    final isRenewable = ref.watch(
      authProvider.select((s) => _isRenewable(s.renewalSubscription, plan)),
    );

    return GestureDetector(
      onTap: () =>
          ref.read(selectedSubscriptionPlanProvider.notifier).state = plan.id,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(AppSizes.spacing16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppSizes.radius8),
          border: Border.all(
            color: isSelected
                ? AppColors.primaryGreen
                : AppColors.borderColor.withValues(alpha: 0.35),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? AppColors.primaryGreen.withValues(alpha: 0.14)
                  : Colors.black.withValues(alpha: 0.03),
              blurRadius: isSelected ? 14 : 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header: name + code (+ recommended) + radio ──
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              plan.planName,
                              style: const TextStyle(
                                fontSize: AppTypography.fontSize16,
                                fontWeight: AppTypography.bold,
                                color: AppColors.textPrimary,
                                fontFamily: 'Lato',
                              ),
                            ),
                          ),
                          if (isRecommended) ...[
                            const SizedBox(width: AppSizes.spacing8),
                            const _RecommendedBadge(),
                          ],
                          if (isRenewable) ...[
                            const SizedBox(width: AppSizes.spacing8),
                            const _CurrentPlanBadge(),
                          ],
                        ],
                      ),
                      const SizedBox(height: AppSizes.spacing4),
                      Text(
                        plan.planCode,
                        style: TextStyle(
                          fontSize: AppTypography.fontSize10,
                          fontWeight: AppTypography.semiBold,
                          color: AppColors.textSecondary.withValues(alpha: 0.8),
                          fontFamily: 'Lato',
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
                _RadioDot(isSelected: isSelected),
              ],
            ),

            if (plan.description.trim().isNotEmpty) ...[
              const SizedBox(height: AppSizes.spacing8),
              Text(
                plan.description.trim(),
                style: TextStyle(
                  fontSize: AppTypography.fontSize12,
                  color: AppColors.textSecondary.withValues(alpha: 0.9),
                  height: 1.35,
                  fontFamily: 'Lato',
                ),
              ),
            ],

            const SizedBox(height: AppSizes.spacing12),

            // ── Price ──
            _PriceRow(plan: plan),

            const SizedBox(height: AppSizes.spacing16),
            Divider(
              height: 1,
              color: AppColors.borderColor.withValues(alpha: 0.3),
            ),
            const SizedBox(height: AppSizes.spacing12),

            // ── Feature checklist (shared with checkout) ──
            SubscriptionBenefitsList(plan: plan),

            // ── Cancel-anytime opt-in (available on every plan) ──
            const SizedBox(height: AppSizes.spacing12),
            _CancelAnytimeToggle(planId: plan.id),

            // ── Renew (existing plan only, while the window or the grace
            //    period after the plan ends is open) ──
            if (isRenewable) ...[
              const SizedBox(height: AppSizes.spacing12),
              SizedBox(
                width: double.infinity,
                height: AppSizes.buttonHeightSmall,
                child: ElevatedButton.icon(
                  onPressed: hasUpcoming
                      ? null
                      : () => _openSubscriptionCheckout(
                            context,
                            ref,
                            plan,
                            reason: 'renew your plan',
                          ),
                  icon: const Icon(Icons.autorenew_rounded,
                      size: AppSizes.icon18),
                  label: _RenewPriceLabel(plan: plan),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryGreen,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor:
                        AppColors.borderColor.withValues(alpha: 0.6),
                    disabledForegroundColor: AppColors.textSecondary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppSizes.radius8),
                    ),
                  ),
                ),
              ),
              if (hasUpcoming)
                const Padding(
                  padding: EdgeInsets.only(top: AppSizes.spacing6),
                  child: Text(
                    'You already have an upcoming plan.',
                    style: TextStyle(
                      fontSize: AppTypography.fontSize12,
                      color: AppColors.textSecondary,
                      fontFamily: 'Lato',
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Per-card "cancel anytime" switch. Watches only its own family slice, so
/// toggling rebuilds just this widget — not the card or the list.
class _CancelAnytimeToggle extends ConsumerWidget {
  const _CancelAnytimeToggle({required this.planId});

  final String planId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(cancelAnytimeProvider(planId));
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSizes.spacing12,
        vertical: AppSizes.spacing4,
      ),
      decoration: BoxDecoration(
        color: enabled
            ? AppColors.primaryGreen.withValues(alpha: 0.06)
            : AppColors.borderColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppSizes.radius8),
        border: Border.all(
          color: enabled
              ? AppColors.primaryGreen.withValues(alpha: 0.4)
              : AppColors.borderColor.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.event_busy_rounded,
                  size: AppSizes.icon18,
                  color: enabled
                      ? AppColors.primaryGreen
                      : AppColors.textSecondary),
              const SizedBox(width: AppSizes.spacing8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cancel anytime',
                      style: TextStyle(
                        fontSize: AppTypography.fontSize13,
                        fontWeight: AppTypography.semiBold,
                        color: AppColors.textPrimary,
                        fontFamily: 'Lato',
                      ),
                    ),
                    SizedBox(height: 1),
                    Text(
                      'Cancel your plan whenever you want (small fee applies)',
                      style: TextStyle(
                        fontSize: AppTypography.fontSize10,
                        color: AppColors.textSecondary,
                        fontFamily: 'Lato',
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: enabled,
                activeThumbColor: AppColors.primaryGreen,
                onChanged: (v) =>
                    ref.read(cancelAnytimeProvider(planId).notifier).state = v,
              ),
            ],
          ),
          SizedBox(
            height: 4,
          ),
          Text(
            'Please note: This subscription is non-refundable by default. To receive an applicable refund upon cancellation, you must enable "Cancel Anytime" before subscribing. If you do not enable this option, any unused meals remaining after cancellation will be considered cancelled, and you will receive a ₹50 discount coupon for each cancelled meal, which can be redeemed on food orders from our outlet.',
            style: TextStyle(
              fontSize: 8,
              color: AppColors.textSecondary,
              fontFamily: 'Lato',
            ),
          )
        ],
      ),
    );
  }
}

class _PriceRow extends StatelessWidget {
  const _PriceRow({required this.plan});

  final SubscriptionPlan plan;

  @override
  Widget build(BuildContext context) {
    if (plan.price == 0) {
      return const Text(
        'Free',
        style: TextStyle(
          fontSize: AppTypography.fontSize22,
          fontWeight: AppTypography.bold,
          color: AppColors.primaryGreen,
          fontFamily: 'Lato',
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PujoOfferTag(onDark: false),
        const SizedBox(height: AppSizes.spacing6),
        Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          plan.formattedPrice,
          style: const TextStyle(
            fontSize: AppTypography.fontSize24,
            fontWeight: AppTypography.bold,
            color: AppColors.primaryGreen,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(width: AppSizes.spacing6),
        // Display-only Pujo "was" price (real price is what's charged).
        Text(
          '₹${pujoMrp(plan.price).toStringAsFixed(0)}',
          style: const TextStyle(
            fontSize: AppTypography.fontSize14,
            color: AppColors.textTertiary,
            decoration: TextDecoration.lineThrough,
            decorationColor: AppColors.textTertiary,
            fontFamily: 'Lato',
          ),
        ),
        const SizedBox(width: AppSizes.spacing4),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '/ ${plan.planValidity}',
              style: const TextStyle(
                fontSize: AppTypography.fontSize12,
                color: AppColors.textSecondary,
                fontFamily: 'Lato',
              ),
            ),
            if (plan.gstPercentage > 0)
              Text(
                '+ ${plan.gstPercentage.toStringAsFixed(0)}% GST',
                style: TextStyle(
                  fontSize: AppTypography.fontSize10,
                  color: AppColors.textSecondary.withValues(alpha: 0.8),
                  fontFamily: 'Lato',
                ),
              ),
          ],
        ),
      ],
        ),
      ],
    );
  }
}

class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.isSelected});

  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isSelected ? AppColors.primaryGreen : Colors.transparent,
        border: Border.all(
          color: isSelected ? AppColors.primaryGreen : AppColors.borderColor,
          width: 2,
        ),
      ),
      child: isSelected
          ? const Icon(Icons.check, size: 14, color: Colors.white)
          : null,
    );
  }
}

class _RecommendedBadge extends StatelessWidget {
  const _RecommendedBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: kSubscriptionAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppSizes.radius20),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 12, color: kSubscriptionAccent),
          SizedBox(width: 3),
          Text(
            'RECOMMENDED',
            style: TextStyle(
              fontSize: 9,
              fontWeight: AppTypography.bold,
              color: kSubscriptionAccent,
              letterSpacing: 0.4,
              fontFamily: 'Lato',
            ),
          ),
        ],
      ),
    );
  }
}

class _CurrentPlanBadge extends StatelessWidget {
  const _CurrentPlanBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.primaryGreen.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppSizes.radius20),
      ),
      child: const Text(
        'CURRENT PLAN',
        style: TextStyle(
          fontSize: 9,
          fontWeight: AppTypography.bold,
          color: AppColors.primaryGreen,
          letterSpacing: 0.4,
          fontFamily: 'Lato',
        ),
      ),
    );
  }
}

/// True when [sub] can be renewed as [plan].
///
/// [sub] is `AuthState.renewalSubscription` — the live plan, or, when
/// `activeSubscription` is null, the profile's `lastExpiredSubscription`. It
/// must be the same plan as the card, and [SubscriptionInfo.canRenewNow] must
/// hold: backend `renewalWindowOpen` and now inside the renewal window
/// (`renewalWindowOpensAt`…`renewalWindowClosesAt`, or `endDate +
/// gracePeriodDays` for an ended plan, falling back to the plan's grace days).
bool _isRenewable(SubscriptionInfo? sub, SubscriptionPlan plan) {
  if (sub == null || sub.planCode != plan.planCode) return false;
  return sub.canRenewNow(fallbackGraceDays: plan.gracePeriodDays);
}

/// "Renew · ~~₹3999~~ ₹2999 / 3 Days" — the regular renewal price struck
/// through beside the discounted one, from `plan.renewal`. Without a renewal
/// discount the plan's price is shown on its own.
class _RenewPriceLabel extends StatelessWidget {
  const _RenewPriceLabel({required this.plan});

  final SubscriptionPlan plan;

  @override
  Widget build(BuildContext context) {
    const base = TextStyle(
      fontSize: AppTypography.fontSize14,
      fontWeight: AppTypography.bold,
      color: Colors.white,
      fontFamily: 'Lato',
    );
    final renewal = plan.renewal;
    final discounted = renewal != null && renewal.hasDiscount;

    return Text.rich(
      TextSpan(
        style: base,
        children: [
          const TextSpan(text: 'Renew · '),
          if (discounted) ...[
            TextSpan(
              text: '₹${renewal.price.toStringAsFixed(0)}',
              style: TextStyle(
                fontWeight: AppTypography.regular,
                color: Colors.white.withValues(alpha: 0.75),
                decoration: TextDecoration.lineThrough,
                decorationColor: Colors.white.withValues(alpha: 0.75),
              ),
            ),
            const TextSpan(text: ' '),
            TextSpan(text: '₹${renewal.discountPrice.toStringAsFixed(0)}'),
          ] else
            TextSpan(text: plan.formattedPrice),
          TextSpan(text: ' / ${plan.planValidity}'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// Shown when the user's plan has ended but its grace period is still running:
/// tells them how long they have left to renew it.
class _GracePeriodBanner extends ConsumerWidget {
  const _GracePeriodBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only for an ended plan (live plans use the active banner instead).
    final sub = ref.watch(authProvider.select((s) => s.renewalSubscription));
    final plans = ref.watch(subscriptionPlanProvider.select((s) => s.plans));
    if (sub == null || sub.isActive) return const SizedBox.shrink();

    SubscriptionPlan? plan;
    for (final p in plans) {
      if (p.planCode == sub.planCode) {
        plan = p;
        break;
      }
    }
    if (plan == null ||
        !sub.canRenewNow(fallbackGraceDays: plan.gracePeriodDays)) {
      return const SizedBox.shrink();
    }

    final ended = convertMongoUtcToIstExceptTime(sub.endDate);
    final renewBy = convertMongoUtcToIstExceptTime(sub
        .renewalDeadline(fallbackGraceDays: plan.gracePeriodDays)
        ?.toIso8601String());

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSizes.spacing16),
      child: Container(
        padding: const EdgeInsets.all(AppSizes.spacing12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF8E1),
          borderRadius: BorderRadius.circular(AppSizes.radius8),
          border: Border.all(
              color: const Color(0xFFFFB300).withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            const Icon(Icons.hourglass_bottom_rounded,
                color: Color(0xFFC66301), size: AppSizes.icon20),
            const SizedBox(width: AppSizes.spacing12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${sub.planName} ended'
                    '${ended.isNotEmpty ? ' on $ended' : ''}',
                    style: const TextStyle(
                      fontSize: AppTypography.fontSize14,
                      fontWeight: AppTypography.bold,
                      color: AppColors.textPrimary,
                      fontFamily: 'Lato',
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    renewBy.isNotEmpty
                        ? 'You can still renew it until $renewBy.'
                        : 'You can still renew it for a few days.',
                    style: const TextStyle(
                      fontSize: AppTypography.fontSize12,
                      color: AppColors.textSecondary,
                      fontFamily: 'Lato',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// True once the signed-in user has an upcoming (paid, not started) plan —
/// drives the disabled Subscribe / Renew buttons. Guests have none.
final _hasUpcomingPlanProvider = Provider.autoDispose<bool>((ref) {
  if (ref.watch(isGuestProvider)) return false;
  return ref.watch(upcomingSubscriptionsProvider).valueOrNull?.isNotEmpty ??
      false;
});

/// Opens checkout for [plan] — used both to subscribe and to renew the
/// existing plan. Plans are browsable by anyone; buying one needs an account.
Future<void> _openSubscriptionCheckout(
  BuildContext context,
  WidgetRef ref,
  SubscriptionPlan plan, {
  required String reason,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  void warn(String msg) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: const Color(0xFFC66301),
      behavior: SnackBarBehavior.floating,
    ));

  // One upcoming (paid, not yet started) plan at a time. Guests have none, so
  // only signed-in users are checked; a failed lookup blocks rather than risk a
  // second purchase.
  if (!ref.read(isGuestProvider)) {
    try {
      final upcoming = await ref.refresh(upcomingSubscriptionsProvider.future);
      if (upcoming.isNotEmpty) {
        warn('You already have an upcoming plan. Cancel it or wait until it '
            'starts to buy another.');
        return;
      }
    } catch (_) {
      warn('Could not check your upcoming plans. Please try again.');
      return;
    }
  }
  if (!context.mounted) return;

  AuthGate.run(
    context,
    ref,
    reason: reason,
    action: () => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SubscriptionCheckoutScreen(
          planId: plan.id,
          cancelAnytimeSelected: ref.read(cancelAnytimeProvider(plan.id)),
        ),
      ),
    ),
  );
}

// ─── Sticky subscribe bar ────────────────────────────────────────────────────

class _SubscribeBar extends ConsumerWidget {
  const _SubscribeBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasActive =
        ref.watch(walletProvider.select((s) => s.hasActiveSubscription));
    final hasUpcoming = ref.watch(_hasUpcomingPlanProvider);
    // Renewal window is reported by the profile API; while it is open an
    // active subscriber may buy the next term instead of being blocked.
    final canRenew = ref.watch(
      authProvider.select((s) {
        final a = s.activeSubscription;
        return a != null && a.isActive && a.canRenewNow();
      }),
    );
    final selectedId = ref.watch(selectedSubscriptionPlanProvider);
    final plans = ref.watch(subscriptionPlanProvider.select((s) => s.plans));

    // Nothing to act on yet.
    if (plans.isEmpty) return const SizedBox.shrink();

    SubscriptionPlan? selected;
    for (final p in plans) {
      if (p.id == selectedId) {
        selected = p;
        break;
      }
    }

    final isFree = selected != null && selected.price == 0;

    final String label;
    final VoidCallback? onPressed;
    if (hasUpcoming) {
      label = 'You already have an upcoming plan';
      onPressed = null;
    } else if (hasActive) {
      // Subscribers can't buy a new plan here; renewal of the existing plan
      // is offered on that plan's own card while the window is open.
      label = canRenew
          ? 'Renew from your current plan above'
          : 'You already have an active plan';
      onPressed = null;
    } else if (selected == null) {
      label = 'Select a plan';
      onPressed = null;
    } else if (isFree) {
      label = 'Free plan — no payment needed';
      onPressed = null;
    } else {
      label =
          'Subscribe · ${selected.formattedPrice} / ${selected.planValidity}';
      final plan = selected;
      onPressed = () => _openSubscriptionCheckout(
            context,
            ref,
            plan,
            reason: 'subscribe to a plan',
          );
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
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
          height: 52,
          child: Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: ElevatedButton(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                foregroundColor: Colors.white,
                disabledBackgroundColor:
                    AppColors.borderColor.withValues(alpha: 0.6),
                disabledForegroundColor: AppColors.textSecondary,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppSizes.radius8),
                ),
              ),
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: AppTypography.fontSize14,
                  fontWeight: AppTypography.bold,
                  fontFamily: 'Lato',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── States: skeleton / error / empty ────────────────────────────────────────

class _PlansSkeleton extends StatelessWidget {
  const _PlansSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(
        2,
        (_) => Container(
          height: 240,
          margin: const EdgeInsets.only(bottom: AppSizes.spacing16),
          decoration: BoxDecoration(
            color: Colors.grey.shade200,
            borderRadius: BorderRadius.circular(AppSizes.radius16),
          ),
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacing20),
      decoration: BoxDecoration(
        color: const Color(0xFFFEE8E6),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        border: Border.all(color: AppColors.errorColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          const Icon(Icons.error_outline_rounded,
              size: 40, color: AppColors.errorColor),
          const SizedBox(height: AppSizes.spacing12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: AppTypography.fontSize14,
              color: AppColors.errorColor,
              fontFamily: 'Lato',
            ),
          ),
          const SizedBox(height: AppSizes.spacing12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.errorColor,
              ),
              child:
                  const Text('Try Again', style: TextStyle(fontFamily: 'Lato')),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSizes.spacing24),
      decoration: BoxDecoration(
        color: AppColors.primaryGreen.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppSizes.radius12),
        border:
            Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.2)),
      ),
      child: Column(
        children: [
          Icon(Icons.inbox_rounded,
              size: 48, color: AppColors.primaryGreen.withValues(alpha: 0.4)),
          const SizedBox(height: AppSizes.spacing12),
          const Text(
            'No plans available',
            style: TextStyle(
              fontSize: AppTypography.fontSize16,
              fontWeight: AppTypography.semiBold,
              color: AppColors.textPrimary,
              fontFamily: 'Lato',
            ),
          ),
          const SizedBox(height: AppSizes.spacing8),
          Text(
            'Check back soon for subscription plans',
            style: TextStyle(
              fontSize: AppTypography.fontSize12,
              color: AppColors.textSecondary,
              fontFamily: 'Lato',
            ),
          ),
        ],
      ),
    );
  }
}
