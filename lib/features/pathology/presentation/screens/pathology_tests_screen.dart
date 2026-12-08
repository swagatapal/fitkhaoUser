import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_sizes.dart';
import '../../../../core/constants/app_typography.dart';
import '../../models/pathology_models.dart';
import '../../providers/pathology_providers.dart';
import 'pathology_bookings_screen.dart';
import 'pathology_labs_screen.dart';
import 'pathology_widgets.dart';

/// "Book Test" entry: pick a test, then a lab that offers it.
class PathologyTestsScreen extends ConsumerStatefulWidget {
  const PathologyTestsScreen({super.key});

  @override
  ConsumerState<PathologyTestsScreen> createState() => _PathologyTestsScreenState();
}

class _PathologyTestsScreenState extends ConsumerState<PathologyTestsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final tests = ref.watch(pathologyTestsProvider);
    return PathologyPage(
      title: 'Book Test',
      subtitle: 'Choose a lab test',
      trailing: IconButton(
        tooltip: 'My bookings',
        icon: const Icon(Icons.event_note_outlined, color: AppColors.darkGreen),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const PathologyBookingsScreen())),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSizes.screenPaddingHorizontal,
              AppSizes.spacing16, AppSizes.screenPaddingHorizontal, 0),
          child: TextField(
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            style: ts(AppTypography.fontSize14),
            decoration: InputDecoration(
              hintText: 'Search tests (e.g. CBC, thyroid)',
              hintStyle: ts(AppTypography.fontSize14, c: AppColors.textTertiary),
              prefixIcon: const Icon(Icons.search, color: AppColors.textTertiary),
              filled: true,
              fillColor: Colors.white,
              contentPadding: EdgeInsets.zero,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSizes.radius12),
                  borderSide: BorderSide(color: borderSoft)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSizes.radius12),
                  borderSide: BorderSide(color: borderSoft)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSizes.radius12),
                  borderSide: const BorderSide(color: AppColors.primaryGreen)),
            ),
          ),
        ),
        Expanded(
          child: AsyncView<List<PathologyTest>>(
            value: tests,
            onRetry: () => ref.invalidate(pathologyTestsProvider),
            builder: (all) {
              final list = all
                  .where((t) =>
                      _query.isEmpty ||
                      t.name.toLowerCase().contains(_query) ||
                      t.code.toLowerCase().contains(_query) ||
                      t.category.toLowerCase().contains(_query))
                  .toList();
              if (list.isEmpty) {
                return const CenterMessage(Icons.biotech_outlined, 'No tests found.');
              }
              return RefreshIndicator(
                color: AppColors.primaryGreen,
                onRefresh: () => ref.refresh(pathologyTestsProvider.future),
                child: ListView.separated(
                  padding: kPagePadding,
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: AppSizes.spacing8),
                  itemBuilder: (_, i) => _TestCard(list[i]),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class _TestCard extends StatelessWidget {
  const _TestCard(this.test);
  final PathologyTest test;

  @override
  Widget build(BuildContext context) => PCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => PathologyLabsScreen(test: test))),
        child: Row(children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.primaryGreen.withValues(alpha: 0.12),
            child: const Icon(Icons.biotech_outlined, color: AppColors.primaryGreen),
          ),
          const SizedBox(width: AppSizes.spacing12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(test.name, style: ts(AppTypography.fontSize14, w: AppTypography.bold)),
              const SizedBox(height: AppSizes.spacing6),
              Wrap(spacing: AppSizes.spacing8, children: [
                if (test.category.isNotEmpty) MetaChip(Icons.category_outlined, test.category),
                if (test.sampleType.isNotEmpty)
                  MetaChip(Icons.water_drop_outlined, test.sampleType),
                if (test.fastingRequired) const MetaChip(Icons.no_food_outlined, 'Fasting'),
              ]),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
        ]),
      );
}
