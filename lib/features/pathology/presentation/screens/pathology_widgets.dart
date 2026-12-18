import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../shared/widgets/app_back_button.dart';
import '../../models/pathology_models.dart';
import '../../providers/pathology_providers.dart';

// Same look as the consultation booking screen: Lato, white header bar with a
// soft shadow, #FAFBFC page, bordered radius-12 cards, sticky confirm bar.

TextStyle ts(double size,
        {FontWeight w = AppTypography.regular,
        Color c = AppColors.textPrimary,
        TextDecoration? deco}) =>
    TextStyle(
        fontSize: size,
        fontWeight: w,
        color: c,
        fontFamily: 'Lato',
        decoration: deco);

Color get borderSoft => AppColors.borderColor.withValues(alpha: 0.6);

String rupees(num v) =>
    '₹${v == v.roundToDouble() ? v.toInt() : v.toStringAsFixed(2)}';
String fmtDateTime(DateTime? d) =>
    d == null ? '—' : DateFormat('EEE, d MMM y • h:mm a').format(d);
String errText(Object e) => ExceptionHandler.getErrorMessage(e);

void toast(BuildContext c, String msg, {bool error = false}) =>
    ScaffoldMessenger.of(c)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: error ? AppColors.errorColor : AppColors.primaryGreen,
        behavior: SnackBarBehavior.floating,
      ));

/// Page chrome: header bar + body + optional sticky [bottom] bar.
class PathologyPage extends StatelessWidget {
  const PathologyPage({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.body,
    this.bottom,
  });
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget body;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Scaffold(
          backgroundColor: const Color(0xFFFAFBFC),
          body: SafeArea(
            bottom: false,
            child: Column(children: [
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSizes.p20, vertical: AppSizes.spacing12),
                decoration: BoxDecoration(color: Colors.white, boxShadow: [
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: AppSizes.shadowBlur10,
                      offset: const Offset(0, AppSizes.spacing2)),
                ]),
                child: Row(children: [
                  const AppBackButton(),
                  const SizedBox(width: AppSizes.spacing12),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ts(AppTypography.fontSize20,
                                  w: AppTypography.bold)),
                          if (subtitle != null)
                            Text(subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ts(AppTypography.fontSize12,
                                    c: AppColors.textSecondary)),
                        ]),
                  ),
                  if (trailing != null) trailing!,
                ]),
              ),
              Expanded(child: body),
              if (bottom != null) bottom!,
            ]),
          ),
        ),
      );
}

/// Padding used by every scrolling body.
const kPagePadding = EdgeInsets.fromLTRB(AppSizes.screenPaddingHorizontal,
    AppSizes.spacing16, AppSizes.screenPaddingHorizontal, AppSizes.spacing32);

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(bottom: AppSizes.spacing12),
      child: Text(text, style: ts(AppTypography.fontSize16, w: AppTypography.bold)));
}

/// Bordered radius-12 card; green outline when [selected].
class PCard extends StatelessWidget {
  const PCard({super.key, required this.child, this.onTap, this.selected = false});
  final Widget child;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSizes.spacing12),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primaryGreen.withValues(alpha: 0.06)
                : Colors.white,
            borderRadius: BorderRadius.circular(AppSizes.radius12),
            border: Border.all(
                color: selected ? AppColors.primaryGreen : borderSoft,
                width: selected ? 1.5 : 1),
          ),
          child: child,
        ),
      );
}

class MetaChip extends StatelessWidget {
  const MetaChip(this.icon, this.label, {super.key});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: AppSizes.icon14, color: AppColors.textSecondary),
        const SizedBox(width: 3),
        Text(label, style: ts(AppTypography.fontSize10, c: AppColors.textSecondary)),
      ]);
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.icon, this.label, {super.key});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: AppSizes.spacing8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: AppSizes.icon16, color: AppColors.primaryGreen),
          const SizedBox(width: AppSizes.spacing8),
          Expanded(child: Text(label, style: ts(AppTypography.fontSize14))),
        ]),
      );
}

class CenterMessage extends StatelessWidget {
  const CenterMessage(this.icon, this.message,
      {super.key, this.onRetry, this.compact = false});
  final IconData icon;
  final String message;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final content = Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon,
          size: compact ? 32 : 44,
          color: AppColors.textTertiary.withValues(alpha: 0.7)),
      const SizedBox(height: AppSizes.spacing8),
      Text(message,
          textAlign: TextAlign.center,
          style: ts(AppTypography.fontSize14, c: AppColors.textSecondary)),
      if (onRetry != null)
        TextButton(
            onPressed: onRetry,
            child: Text('Retry',
                style: ts(AppTypography.fontSize14, c: AppColors.primaryGreen))),
    ]);
    return compact
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSizes.spacing20),
            child: Center(child: content))
        : Center(
            child: Padding(
                padding: const EdgeInsets.all(AppSizes.spacing24), child: content));
  }
}

/// Loading / error+retry / data switch for an [AsyncValue].
class AsyncView<T> extends StatelessWidget {
  const AsyncView(
      {super.key, required this.value, required this.onRetry, required this.builder});
  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context) => value.when(
        loading: () => const Center(
            child: CircularProgressIndicator(color: AppColors.primaryGreen)),
        error: (e, _) => CenterMessage(Icons.error_outline_rounded, errText(e),
            onRetry: onRetry),
        data: builder,
      );
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'completed' => AppColors.successColor,
      'cancelled' || 'failed' => AppColors.errorColor,
      'scheduled' => AppColors.primaryGreen,
      _ => AppColors.warningColor,
    };
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSizes.spacing8, vertical: AppSizes.spacing2),
      decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppSizes.radius6)),
      child: Text(status.replaceAll('_', ' ').toUpperCase(),
          style: ts(AppTypography.fontSize10, w: AppTypography.bold, c: color)),
    );
  }
}

/// Primary green button (same as the consultation screen's actions).
class GreenButton extends StatelessWidget {
  const GreenButton(this.label,
      {super.key, required this.onPressed, this.loading = false, this.icon});
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: AppSizes.buttonHeight,
        child: ElevatedButton.icon(
          onPressed: loading ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryGreen,
            foregroundColor: Colors.white,
            disabledBackgroundColor: AppColors.borderColor.withValues(alpha: 0.6),
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSizes.radius8)),
          ),
          icon: loading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Icon(icon, size: icon == null ? 0 : AppSizes.icon20),
          label: loading
              ? const SizedBox.shrink()
              : Text(label, style: ts(AppTypography.fontSize14, w: AppTypography.bold, c: Colors.white)),
        ),
      );
}

/// Sticky white bar with a top shadow holding one [GreenButton].
class ConfirmBar extends StatelessWidget {
  const ConfirmBar(this.label,
      {super.key, required this.onPressed, this.loading = false, this.summary});
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final Widget? summary;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(
            AppSizes.screenPaddingHorizontal,
            AppSizes.spacing12,
            AppSizes.screenPaddingHorizontal,
            AppSizes.spacing12 + MediaQuery.of(context).padding.bottom),
        decoration: BoxDecoration(color: Colors.white, boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 10,
              offset: const Offset(0, -2)),
        ]),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (summary != null) ...[summary!, const SizedBox(height: AppSizes.spacing12)],
          GreenButton(label, onPressed: onPressed, loading: loading),
        ]),
      );
}

class SlotChip extends StatelessWidget {
  const SlotChip(this.label,
      {super.key, required this.selected, required this.disabled, this.onTap});
  final String label;
  final bool selected, disabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bg = disabled
        ? AppColors.borderColor.withValues(alpha: 0.15)
        : (selected ? AppColors.primaryGreen : Colors.white);
    final fg = disabled
        ? AppColors.textTertiary
        : (selected ? Colors.white : AppColors.textPrimary);
    final border = disabled
        ? AppColors.borderColor.withValues(alpha: 0.4)
        : (selected ? AppColors.primaryGreen : AppColors.borderColor.withValues(alpha: 0.7));
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSizes.spacing12, vertical: AppSizes.spacing8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppSizes.radius8),
          border: Border.all(color: border, width: selected ? 1.5 : 1),
        ),
        child: Text(label,
            style: ts(AppTypography.fontSize12,
                w: AppTypography.semiBold,
                c: fg,
                deco: disabled ? TextDecoration.lineThrough : null)),
      ),
    );
  }
}

/// 14-day date strip + the day's slots. Reports the chosen slot (null when the
/// date changes) through [onSlot].
class SlotPicker extends ConsumerStatefulWidget {
  const SlotPicker({
    super.key,
    required this.labId,
    required this.collectionType,
    required this.selected,
    required this.onSlot,
  });
  final String labId, collectionType;
  final LabSlot? selected;
  final ValueChanged<LabSlot?> onSlot;

  @override
  ConsumerState<SlotPicker> createState() => _SlotPickerState();
}

class _SlotPickerState extends ConsumerState<SlotPicker> {
  late final DateTime _today = DateUtils.dateOnly(DateTime.now());
  late DateTime _date = _today;

  @override
  Widget build(BuildContext context) {
    final q = (
      labId: widget.labId,
      date: DateFormat('yyyy-MM-dd').format(_date),
      type: widget.collectionType,
    );
    final slots = ref.watch(labSlotsProvider(q));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 72,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: 14,
          separatorBuilder: (_, __) => const SizedBox(width: AppSizes.spacing8),
          itemBuilder: (_, i) {
            final d = _today.add(Duration(days: i));
            final sel = d == _date;
            final sub = sel ? Colors.white.withValues(alpha: 0.9) : AppColors.textSecondary;
            return GestureDetector(
              onTap: () {
                setState(() => _date = d);
                widget.onSlot(null);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 56,
                decoration: BoxDecoration(
                  color: sel ? AppColors.primaryGreen : Colors.white,
                  borderRadius: BorderRadius.circular(AppSizes.radius8),
                  border: Border.all(color: sel ? AppColors.primaryGreen : borderSoft),
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(DateFormat('EEE').format(d),
                      style: ts(AppTypography.fontSize10, w: AppTypography.semiBold, c: sub)),
                  const SizedBox(height: 2),
                  Text('${d.day}',
                      style: ts(AppTypography.fontSize16,
                          w: AppTypography.bold,
                          c: sel ? Colors.white : AppColors.textPrimary)),
                  Text(DateFormat('MMM').format(d), style: ts(AppTypography.fontSize10, c: sub)),
                ]),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: AppSizes.spacing16),
      slots.when(
        loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSizes.spacing24),
            child: Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))),
        error: (e, _) => CenterMessage(Icons.error_outline_rounded, errText(e),
            compact: true, onRetry: () => ref.invalidate(labSlotsProvider(q))),
        data: (list) => list.isEmpty
            ? const CenterMessage(Icons.event_busy_rounded, 'No slots available on this date.',
                compact: true)
            : Wrap(spacing: AppSizes.spacing8, runSpacing: AppSizes.spacing8, children: [
                for (final s in list)
                  SlotChip('${s.startTime} - ${s.endTime}',
                      selected: s.bookable && widget.selected?.scheduledAtIso == s.scheduledAtIso,
                      disabled: !s.bookable,
                      onTap: s.bookable ? () => widget.onSlot(s) : null),
              ]),
      ),
    ]);
  }
}
