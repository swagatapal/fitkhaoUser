import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/providers/providers.dart';
import '../../../../core/services/razorpay_service.dart';
import '../../../../shared/widgets/custom_text_field.dart';
import '../../models/pathology_models.dart';
import '../../providers/pathology_providers.dart';
import 'pathology_booking_detail_screen.dart';
import 'pathology_widgets.dart';

/// Choose collection type + slot, then create the booking and pay (Razorpay).
class PathologyBookingScreen extends ConsumerStatefulWidget {
  const PathologyBookingScreen({super.key, required this.test, required this.offer});
  final PathologyTest test;
  final LabOffer offer;

  @override
  ConsumerState<PathologyBookingScreen> createState() =>
      _PathologyBookingScreenState();
}

class _PathologyBookingScreenState extends ConsumerState<PathologyBookingScreen> {
  late final RazorpayService _razorpay;
  final _address = TextEditingController();
  final _doctor = TextEditingController();
  final _notes = TextEditingController();

  late String _type = widget.offer.lab.homeCollectionAvailable ? 'home' : 'in_lab';
  LabSlot? _slot;
  bool _busy = false;

  // Kept so a dismissed checkout / failed verify can be retried without
  // creating a second booking.
  CreatedBooking? _created;
  ({String paymentId, String orderId, String signature})? _unverified;

  bool get _home => _type == 'home';
  num get _total =>
      widget.offer.effectivePrice + (_home ? widget.offer.homeCollectionFee : 0);

  @override
  void initState() {
    super.initState();
    _razorpay = RazorpayService(
      onSuccess: _onPaid,
      onFailure: (_, m) => toast(context, m, error: true),
      onExternalWallet: (_) {},
    );
  }

  @override
  void dispose() {
    _razorpay.dispose();
    _address.dispose();
    _doctor.dispose();
    _notes.dispose();
    super.dispose();
  }

  /// Any change to the booking inputs abandons the pending (unpaid) booking.
  void _edit(VoidCallback fn) => setState(() {
        fn();
        _created = null;
        _unverified = null;
      });

  Future<void> _pay() async {
    if (_busy) return;
    if (_unverified != null && _created != null) return _verify();
    if (_slot == null) return toast(context, 'Please select a slot.', error: true);
    if (_home && _address.text.trim().isEmpty) {
      return toast(context, 'Please enter the collection address.', error: true);
    }
    setState(() => _busy = true);
    try {
      _created ??= await ref.read(pathologyRepositoryProvider).createBooking(
            labId: widget.offer.lab.id,
            testIds: [widget.test.id],
            collectionType: _type,
            scheduledAt: _slot!.scheduledAtIso,
            address: _home ? _address.text.trim() : null,
            referralDoctorName: _doctor.text.trim(),
            notes: _notes.text.trim(),
          );
      if (!mounted) return;
      final s = ref.read(localStorageProvider).value;
      _razorpay.open(RazorpayPaymentConfig(
        amountInPaise: _created!.amountPaise,
        orderId: _created!.orderId,
        keyId: _created!.keyId,
        description: 'Lab test ${_created!.booking.number}',
        customerName: s?.getUserName() ?? 'FitKhao User',
        customerEmail: s?.getUserEmail() ?? '',
        customerContact: s?.getUserPhone() ?? '',
      ));
    } catch (e) {
      if (mounted) {
        toast(context, errText(e), error: true);
        // Slot may have just filled up — refresh the grid.
        ref.invalidate(labSlotsProvider);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onPaid(String paymentId, String? orderId, String? signature) {
    _unverified = (
      paymentId: paymentId,
      orderId: orderId ?? _created?.orderId ?? '',
      signature: signature ?? '',
    );
    _verify();
  }

  Future<void> _verify() async {
    final c = _created, u = _unverified;
    if (c == null || u == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(pathologyRepositoryProvider).verifyPayment(
            bookingId: c.booking.id,
            orderId: u.orderId,
            paymentId: u.paymentId,
            signature: u.signature,
          );
      ref.invalidate(myLabBookingsProvider);
      if (!mounted) return;
      toast(context, 'Payment verified — booking confirmed');
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (_) => PathologyBookingDetailScreen(bookingId: c.booking.id)));
    } catch (e) {
      if (mounted) {
        toast(context, '${errText(e)} Tap "Retry verification".', error: true);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lab = widget.offer.lab;
    const gap = SizedBox(height: AppSizes.spacing16);
    return PathologyPage(
      title: 'Schedule',
      subtitle: '${widget.test.name} • ${lab.name}',
      body: ListView(padding: kPagePadding, children: [
        const SectionLabel('Sample collection'),
        Row(children: [
          Expanded(
              child: _TypeCard(
                  icon: Icons.home_outlined,
                  label: 'Home',
                  hint: lab.homeCollectionAvailable
                      ? '+${rupees(widget.offer.homeCollectionFee)}'
                      : 'Not offered',
                  selected: _home,
                  enabled: lab.homeCollectionAvailable,
                  onTap: () => _edit(() {
                        _type = 'home';
                        _slot = null;
                      }))),
          const SizedBox(width: AppSizes.spacing12),
          Expanded(
              child: _TypeCard(
                  icon: Icons.local_hospital_outlined,
                  label: 'At lab',
                  hint: 'No extra fee',
                  selected: !_home,
                  enabled: true,
                  onTap: () => _edit(() {
                        _type = 'in_lab';
                        _slot = null;
                      }))),
        ]),
        gap,
        const SectionLabel('Select date & time'),
        SlotPicker(
          labId: lab.id,
          collectionType: _type,
          selected: _slot,
          onSlot: (s) => _edit(() => _slot = s),
        ),
        gap,
        const SectionLabel('Details'),
        if (_home)
          CustomTextField(
              controller: _address,
              label: 'Collection address *',
              hintText: 'House, street, area, pincode',
              maxLines: 3,
              onChanged: (_) => _edit(() {}))
        else if (lab.address.isNotEmpty)
          InfoRow(Icons.place_outlined, 'Visit: ${lab.address}'),
        const SizedBox(height: AppSizes.spacing12),
        CustomTextField(
            controller: _doctor,
            label: 'Referring doctor (optional)',
            onChanged: (_) => _edit(() {})),
        const SizedBox(height: AppSizes.spacing12),
        CustomTextField(
            controller: _notes,
            label: 'Notes (optional)',
            maxLines: 2,
            onChanged: (_) => _edit(() {})),
        gap,
        const SectionLabel('Price details'),
        PCard(
          child: Column(children: [
            _Row('Test fee', rupees(widget.offer.effectivePrice)),
            if (_home) _Row('Home collection', rupees(widget.offer.homeCollectionFee)),
            const Divider(height: AppSizes.spacing24),
            _Row('Total', rupees(_total), bold: true),
          ]),
        ),
      ]),
      bottom: ConfirmBar(
        _unverified != null ? 'Retry verification' : 'Pay ${rupees(_total)} & confirm',
        loading: _busy,
        onPressed: _pay,
      ),
    );
  }
}

class _TypeCard extends StatelessWidget {
  const _TypeCard({
    required this.icon,
    required this.label,
    required this.hint,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });
  final IconData icon;
  final String label, hint;
  final bool selected, enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: enabled ? 1 : 0.5,
        child: PCard(
          selected: selected,
          onTap: enabled ? onTap : null,
          child: Row(children: [
            Icon(icon, color: selected ? AppColors.primaryGreen : AppColors.textSecondary),
            const SizedBox(width: AppSizes.spacing8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: ts(AppTypography.fontSize14, w: AppTypography.bold)),
                Text(hint, style: ts(AppTypography.fontSize12, c: AppColors.textSecondary)),
              ]),
            ),
            Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: AppSizes.icon20,
                color: selected ? AppColors.primaryGreen : AppColors.textTertiary),
          ]),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.l, this.r, {this.bold = false});
  final String l, r;
  final bool bold;
  @override
  Widget build(BuildContext context) {
    final st = ts(bold ? AppTypography.fontSize16 : AppTypography.fontSize14,
        w: bold ? AppTypography.bold : AppTypography.regular);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [Text(l, style: st), Text(r, style: st)]));
  }
}
