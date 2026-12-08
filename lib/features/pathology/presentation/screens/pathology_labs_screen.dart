import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../models/pathology_models.dart';
import '../../providers/pathology_providers.dart';
import 'pathology_booking_screen.dart';
import 'pathology_widgets.dart';

/// Labs that offer [test], cheapest first.
class PathologyLabsScreen extends ConsumerStatefulWidget {
  const PathologyLabsScreen({super.key, required this.test});
  final PathologyTest test;

  @override
  ConsumerState<PathologyLabsScreen> createState() => _PathologyLabsScreenState();
}

class _PathologyLabsScreenState extends ConsumerState<PathologyLabsScreen> {
  @override
  Widget build(BuildContext context) {
    final t = widget.test;
    final q = (testId: t.id, homeOnly: false);
    return PathologyPage(
      title: t.name,
      subtitle: 'Choose a lab',
      body: ListView(padding: kPagePadding, children: [
        if (t.description.isNotEmpty || t.parameters.isNotEmpty || t.fastingRequired) ...[
          Container(
            padding: const EdgeInsets.all(AppSizes.spacing16),
            decoration: BoxDecoration(
              color: AppColors.primaryGreen.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppSizes.radius16),
              border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.3)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (t.description.isNotEmpty)
                InfoRow(Icons.info_outline_rounded, t.description),
              if (t.parameters.isNotEmpty)
                InfoRow(Icons.list_alt_rounded, 'Includes: ${t.parameters.join(', ')}'),
              if (t.fastingRequired)
                const InfoRow(Icons.no_food_outlined,
                    'Fasting required before sample collection'),
            ]),
          ),
          const SizedBox(height: AppSizes.spacing16),
        ],
        const SectionLabel('Available labs'),
        AsyncView<List<LabOffer>>(
          value: ref.watch(labOffersProvider(q)),
          onRetry: () => ref.invalidate(labOffersProvider(q)),
          builder: (offers) => offers.isEmpty
              ? const CenterMessage(
                  Icons.local_hospital_outlined, 'No labs offer this test yet.',
                  compact: true)
              : Column(children: [
                  for (var i = 0; i < offers.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSizes.spacing8),
                      child: _LabCard(
                        offer: offers[i],
                        cheapest: i == 0 && offers.length > 1,
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) =>
                                PathologyBookingScreen(test: t, offer: offers[i]))),
                      ),
                    ),
                ]),
        ),
      ]),
    );
  }
}

class _LabCard extends StatelessWidget {
  const _LabCard({required this.offer, required this.cheapest, required this.onTap});
  final LabOffer offer;
  final bool cheapest;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lab = offer.lab;
    return PCard(
      onTap: onTap,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: AppColors.primaryGreen.withValues(alpha: 0.12),
          backgroundImage: lab.logoUrl.isNotEmpty ? NetworkImage(lab.logoUrl) : null,
          onBackgroundImageError: lab.logoUrl.isNotEmpty ? (_, __) {} : null,
          child: lab.logoUrl.isEmpty
              ? Text(lab.name.isNotEmpty ? lab.name[0].toUpperCase() : '?',
                  style: ts(AppTypography.fontSize18,
                      w: AppTypography.bold, c: AppColors.primaryGreen))
              : null,
        ),
        const SizedBox(width: AppSizes.spacing12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(lab.name, style: ts(AppTypography.fontSize14, w: AppTypography.bold)),
            if (lab.address.isNotEmpty || lab.city.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text([lab.address, lab.city].where((e) => e.isNotEmpty).join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ts(AppTypography.fontSize12, c: AppColors.textSecondary)),
            ],
            const SizedBox(height: AppSizes.spacing6),
            Wrap(spacing: AppSizes.spacing8, runSpacing: 2, children: [
              if (offer.turnaroundHours > 0)
                MetaChip(Icons.schedule_rounded, 'Report in ${offer.turnaroundHours}h'),
              MetaChip(
                  lab.homeCollectionAvailable ? Icons.home_outlined : Icons.local_hospital_outlined,
                  lab.homeCollectionAvailable
                      ? 'Home +${rupees(offer.homeCollectionFee)}'
                      : 'Visit lab'),
            ]),
          ]),
        ),
        const SizedBox(width: AppSizes.spacing8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(rupees(offer.effectivePrice),
              style: ts(AppTypography.fontSize16, w: AppTypography.bold, c: AppColors.darkGreen)),
          if (offer.hasDiscount)
            Text(rupees(offer.price),
                style: ts(AppTypography.fontSize12,
                    c: AppColors.textTertiary, deco: TextDecoration.lineThrough)),
          if (cheapest)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Lowest price',
                  style: ts(AppTypography.fontSize10,
                      w: AppTypography.bold, c: AppColors.successColor)),
            ),
        ]),
      ]),
    );
  }
}
