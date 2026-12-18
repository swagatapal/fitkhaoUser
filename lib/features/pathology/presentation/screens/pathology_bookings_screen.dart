import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../models/pathology_models.dart';
import '../../providers/pathology_providers.dart';
import 'pathology_booking_detail_screen.dart';
import 'pathology_widgets.dart';

/// "My bookings" — upcoming / past lab-test bookings.
class PathologyBookingsScreen extends StatelessWidget {
  const PathologyBookingsScreen({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: PathologyPage(
          title: 'My Test Bookings',
          subtitle: 'Track slots, reports & invoices',
          body: Column(children: [
            Container(
              color: Colors.white,
              child: TabBar(
                labelColor: AppColors.primaryGreen,
                unselectedLabelColor: AppColors.textSecondary,
                indicatorColor: AppColors.primaryGreen,
                labelStyle: ts(AppTypography.fontSize14, w: AppTypography.bold),
                unselectedLabelStyle: ts(AppTypography.fontSize14),
                tabs: const [Tab(text: 'Upcoming'), Tab(text: 'Past')],
              ),
            ),
            const Expanded(
              child: TabBarView(
                  children: [_BookingList('upcoming'), _BookingList('past')]),
            ),
          ]),
        ),
      );
}

class _BookingList extends ConsumerWidget {
  const _BookingList(this.scope);
  final String scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AsyncView<List<PathologyBooking>>(
        value: ref.watch(myLabBookingsProvider(scope)),
        onRetry: () => ref.invalidate(myLabBookingsProvider(scope)),
        builder: (list) => RefreshIndicator(
          color: AppColors.primaryGreen,
          onRefresh: () => ref.refresh(myLabBookingsProvider(scope).future),
          child: list.isEmpty
              ? ListView(children: const [
                  SizedBox(height: 120),
                  CenterMessage(Icons.event_busy_rounded, 'No bookings here yet.'),
                ])
              : ListView.separated(
                  padding: kPagePadding,
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: AppSizes.spacing8),
                  itemBuilder: (_, i) {
                    final b = list[i];
                    return PCard(
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => PathologyBookingDetailScreen(bookingId: b.id)));
                        ref.invalidate(myLabBookingsProvider);
                      },
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                              child: Text(b.tests.map((t) => t.name).join(', '),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: ts(AppTypography.fontSize14, w: AppTypography.bold))),
                          const SizedBox(width: AppSizes.spacing8),
                          StatusChip(b.status),
                        ]),
                        const SizedBox(height: 2),
                        Text(b.lab.name,
                            style: ts(AppTypography.fontSize12, c: AppColors.textSecondary)),
                        const SizedBox(height: AppSizes.spacing8),
                        Wrap(spacing: AppSizes.spacing12, runSpacing: 2, children: [
                          MetaChip(Icons.calendar_today_rounded, fmtDateTime(b.scheduledAt)),
                          MetaChip(b.isHome ? Icons.home_outlined : Icons.local_hospital_outlined,
                              b.isHome ? 'Home' : 'At lab'),
                          MetaChip(Icons.payments_outlined,
                              '${rupees(b.totalAmount)}${b.isPaid ? '' : ' • ${b.paymentStatus}'}'),
                        ]),
                      ]),
                    );
                  },
                ),
        ),
      );
}
