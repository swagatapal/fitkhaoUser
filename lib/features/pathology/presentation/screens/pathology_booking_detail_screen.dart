import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../shared/widgets/custom_text_field.dart';
import '../../models/pathology_models.dart';
import '../../providers/pathology_providers.dart';
import 'pathology_widgets.dart';

/// One booking: details, reports, invoice, reschedule and cancel.
class PathologyBookingDetailScreen extends ConsumerWidget {
  const PathologyBookingDetailScreen({super.key, required this.bookingId});
  final String bookingId;

  void _refresh(WidgetRef ref) {
    ref.invalidate(labBookingDetailProvider(bookingId));
    ref.invalidate(myLabBookingsProvider);
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cancel booking?', style: ts(AppTypography.fontSize18, w: AppTypography.bold)),
        content: CustomTextField(
            controller: reason, label: 'Reason (optional)', hintText: 'Change of plans'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Keep booking', style: ts(AppTypography.fontSize14))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Cancel it',
                  style: ts(AppTypography.fontSize14, c: AppColors.errorColor))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref
          .read(pathologyRepositoryProvider)
          .cancel(bookingId, reason: reason.text.trim());
      _refresh(ref);
      if (context.mounted) {
        toast(context, 'Booking cancelled. Refunds are processed by our team.');
      }
    } catch (e) {
      if (context.mounted) toast(context, errText(e), error: true);
    }
  }

  Future<void> _reschedule(
      BuildContext context, WidgetRef ref, PathologyBooking b) async {
    final iso = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppSizes.radius20))),
      builder: (_) => _RescheduleSheet(booking: b),
    );
    if (iso == null || !context.mounted) return;
    try {
      await ref.read(pathologyRepositoryProvider).reschedule(bookingId, iso);
      _refresh(ref);
      if (context.mounted) toast(context, 'Booking rescheduled');
    } catch (e) {
      if (context.mounted) toast(context, errText(e), error: true);
    }
  }

  Future<void> _invoice(BuildContext context, WidgetRef ref) async {
    try {
      final inv = await ref.read(pathologyRepositoryProvider).invoice(bookingId);
      if (!context.mounted) return;
      showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.white,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(AppSizes.radius20))),
          builder: (_) => _InvoiceSheet(inv));
    } catch (e) {
      if (context.mounted) toast(context, errText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => PathologyPage(
        title: 'Booking details',
        subtitle: 'Reports, invoice & changes',
        body: AsyncView<BookingDetail>(
          value: ref.watch(labBookingDetailProvider(bookingId)),
          onRetry: () => _refresh(ref),
          builder: (d) {
            final b = d.booking;
            return RefreshIndicator(
              color: AppColors.primaryGreen,
              onRefresh: () => ref.refresh(labBookingDetailProvider(bookingId).future),
              child: ListView(padding: kPagePadding, children: [
                Container(
                  padding: const EdgeInsets.all(AppSizes.spacing16),
                  decoration: BoxDecoration(
                    color: AppColors.primaryGreen.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(AppSizes.radius16),
                    border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.3)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                          child: Text(b.number,
                              style: ts(AppTypography.fontSize16, w: AppTypography.bold))),
                      StatusChip(b.status),
                    ]),
                    const SizedBox(height: AppSizes.spacing12),
                    InfoRow(Icons.biotech_outlined, b.tests.map((t) => t.name).join(', ')),
                    InfoRow(Icons.local_hospital_outlined,
                        [b.lab.name, b.lab.address].where((e) => e.isNotEmpty).join(', ')),
                    InfoRow(Icons.calendar_today_rounded, fmtDateTime(b.scheduledAt)),
                    InfoRow(b.isHome ? Icons.home_outlined : Icons.place_outlined,
                        b.isHome ? 'Home collection — ${b.address}' : 'Visit the lab'),
                    if (b.referralDoctorName.isNotEmpty)
                      InfoRow(Icons.person_outline_rounded, 'Dr. ${b.referralDoctorName}'),
                    if (b.notes.isNotEmpty) InfoRow(Icons.notes_rounded, b.notes),
                    InfoRow(Icons.payments_outlined,
                        '${rupees(b.totalAmount)} • payment ${b.paymentStatus}'),
                    if (b.status == 'cancelled' && b.cancellationReason.isNotEmpty)
                      InfoRow(Icons.cancel_outlined, 'Reason: ${b.cancellationReason}'),
                  ]),
                ),
                if (d.reports.any((r) => r.files.isNotEmpty)) ...[
                  const SizedBox(height: AppSizes.spacing16),
                  const SectionLabel('Reports'),
                  for (final r in d.reports) ...[
                    for (final f in r.files)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSizes.spacing8),
                        child: PCard(
                          onTap: () => launchUrl(Uri.parse(f.url),
                              mode: LaunchMode.externalApplication),
                          child: Row(children: [
                            const Icon(Icons.picture_as_pdf_outlined,
                                color: AppColors.errorColor),
                            const SizedBox(width: AppSizes.spacing12),
                            Expanded(
                                child: Text(f.fileName.isEmpty ? 'Report' : f.fileName,
                                    style: ts(AppTypography.fontSize14,
                                        w: AppTypography.semiBold))),
                            const Icon(Icons.open_in_new_rounded,
                                size: AppSizes.icon18, color: AppColors.textTertiary),
                          ]),
                        ),
                      ),
                    if (r.notes.isNotEmpty)
                      Text(r.notes,
                          style: ts(AppTypography.fontSize12, c: AppColors.textSecondary)),
                  ],
                ],
                const SizedBox(height: AppSizes.spacing16),
                if (b.isPaid && b.invoiceNumber.isNotEmpty) ...[
                  GreenButton('Invoice ${b.invoiceNumber}',
                      icon: Icons.receipt_long_outlined,
                      onPressed: () => _invoice(context, ref)),
                  const SizedBox(height: AppSizes.spacing12),
                ],
                if (d.canReschedule) ...[
                  GreenButton('Reschedule',
                      icon: Icons.event_repeat_rounded,
                      onPressed: () => _reschedule(context, ref, b)),
                  const SizedBox(height: AppSizes.spacing12),
                ],
                if (d.canCancel)
                  SizedBox(
                    height: AppSizes.buttonHeight,
                    child: OutlinedButton(
                      onPressed: () => _cancel(context, ref),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.errorColor,
                        side: const BorderSide(color: AppColors.errorColor),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppSizes.radius8)),
                      ),
                      child: Text('Cancel booking',
                          style: ts(AppTypography.fontSize14,
                              w: AppTypography.bold, c: AppColors.errorColor)),
                    ),
                  )
                else if (b.status == 'scheduled')
                  Text(
                      'Changes are allowed up to ${d.editThresholdHours} hours before the slot.',
                      style: ts(AppTypography.fontSize12, c: AppColors.textSecondary)),
              ]),
            );
          },
        ),
      );
}

class _RescheduleSheet extends StatefulWidget {
  const _RescheduleSheet({required this.booking});
  final PathologyBooking booking;
  @override
  State<_RescheduleSheet> createState() => _RescheduleSheetState();
}

class _RescheduleSheetState extends State<_RescheduleSheet> {
  LabSlot? _slot;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Align(
              alignment: Alignment.centerLeft,
              child: Text('Pick a new slot',
                  style: ts(AppTypography.fontSize16, w: AppTypography.bold))),
          const SizedBox(height: AppSizes.spacing12),
          SlotPicker(
            labId: widget.booking.lab.id,
            collectionType: widget.booking.collectionType,
            selected: _slot,
            onSlot: (s) => setState(() => _slot = s),
          ),
          const SizedBox(height: AppSizes.spacing16),
          GreenButton('Confirm new slot',
              onPressed:
                  _slot == null ? null : () => Navigator.pop(context, _slot!.scheduledAtIso)),
        ]),
      );
}

class _InvoiceSheet extends StatelessWidget {
  const _InvoiceSheet(this.inv);
  final Map<String, dynamic> inv;

  @override
  Widget build(BuildContext context) {
    final items = (inv['lineItems'] as List? ?? const []).whereType<Map>();
    final lab = inv['lab'] as Map? ?? const {};
    final cust = inv['customer'] as Map? ?? const {};
    final pay = inv['payment'] as Map? ?? const {};
    num n(dynamic v) => v is num ? v : 0;
    Widget row(String l, String r, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Flexible(child: Text(l, style: ts(AppTypography.fontSize14))),
          Text(r, style: ts(AppTypography.fontSize14, w: bold ? AppTypography.bold : AppTypography.medium)),
        ]));
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSizes.p20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Invoice ${inv['invoiceNumber'] ?? ''}',
            style: ts(AppTypography.fontSize18, w: AppTypography.bold)),
        Text('Booking ${inv['bookingNumber'] ?? ''}',
            style: ts(AppTypography.fontSize12, c: AppColors.textSecondary)),
        const SizedBox(height: 10),
        Text('${lab['labName'] ?? ''}, ${lab['city'] ?? ''}', style: ts(AppTypography.fontSize14)),
        Text('Billed to ${cust['name'] ?? ''}', style: ts(AppTypography.fontSize14)),
        const Divider(height: 24),
        for (final i in items) row('${i['testName']}', rupees(n(i['unitPrice']))),
        if (n(inv['homeCollectionFee']) > 0)
          row('Home collection', rupees(n(inv['homeCollectionFee']))),
        const Divider(height: 24),
        row('Total', rupees(n(inv['totalAmount'])), bold: true),
        const SizedBox(height: 6),
        Text('Paid via ${pay['method'] ?? 'razorpay'} • ${pay['paymentId'] ?? ''}',
            style: ts(AppTypography.fontSize12, c: AppColors.textSecondary)),
      ]),
    );
  }
}
