import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/providers.dart';
import '../models/pathology_models.dart';
import '../repository/pathology_repository.dart';

final pathologyRepositoryProvider = Provider<PathologyRepository>((ref) {
  final storage = ref.watch(localStorageProvider).value;
  if (storage == null) throw Exception('LocalStorage not initialized');
  return PathologyRepository(
      apiClient: ref.watch(apiClientProvider), localStorage: storage);
});

/// Active tests. Search is applied client-side (the list is small) so typing
/// doesn't hit the network.
final pathologyTestsProvider =
    FutureProvider.autoDispose<List<PathologyTest>>((ref) async {
  await ref.watch(localStorageProvider.future);
  return ref.read(pathologyRepositoryProvider).getTests();
});

/// Labs offering [testId], cheapest first (server-sorted).
final labOffersProvider = FutureProvider.autoDispose
    .family<List<LabOffer>, ({String testId, bool homeOnly})>((ref, q) async {
  await ref.watch(localStorageProvider.future);
  return ref
      .read(pathologyRepositoryProvider)
      .getLabs(q.testId, homeCollection: q.homeOnly ? true : null);
});

final labSlotsProvider = FutureProvider.autoDispose.family<List<LabSlot>,
    ({String labId, String date, String type})>((ref, q) async {
  await ref.watch(localStorageProvider.future);
  return ref.read(pathologyRepositoryProvider).getSlots(
      labId: q.labId, date: q.date, collectionType: q.type);
});

final myLabBookingsProvider = FutureProvider.autoDispose
    .family<List<PathologyBooking>, String>((ref, scope) async {
  await ref.watch(localStorageProvider.future);
  return ref.read(pathologyRepositoryProvider).myBookings(scope: scope);
});

final labBookingDetailProvider = FutureProvider.autoDispose
    .family<BookingDetail, String>((ref, id) async {
  await ref.watch(localStorageProvider.future);
  return ref.read(pathologyRepositoryProvider).bookingDetail(id);
});
