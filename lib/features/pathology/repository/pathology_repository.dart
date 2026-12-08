import 'package:flutter/material.dart';
import '../../../core/config/app_config.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/local_storage_service.dart';
import '../models/pathology_models.dart';

/// Pathology lab-test booking API (pathology-user-api.txt).
class PathologyRepository {
  final ApiClient _api;
  final LocalStorageService _storage;

  PathologyRepository({
    required ApiClient apiClient,
    required LocalStorageService localStorage,
  })  : _api = apiClient,
        _storage = localStorage;

  String _url(String path, [Map<String, String?> q = const {}]) {
    final params = {
      for (final e in q.entries)
        if (e.value != null && e.value!.isNotEmpty) e.key: e.value!,
    };
    return Uri(
            path: '${AppConfig.pathologyPath}$path',
            queryParameters: params.isEmpty ? null : params)
        .toString();
  }

  Future<List<PathologyTest>> getTests({String? search}) => _run(
      'tests', () async => parseTests(await _api.getJson(_url('/tests', {'search': search}), headers: _headers())));

  Future<List<LabOffer>> getLabs(String testId, {bool? homeCollection}) => _run(
      'labs',
      () async => parseOffers(await _api.getJson(
          _url('/tests/$testId/labs', {
            'homeCollection': homeCollection?.toString(),
          }),
          headers: _headers())));

  Future<List<LabSlot>> getSlots({
    required String labId,
    required String date,
    required String collectionType,
  }) =>
      _run(
          'slots',
          () async => parseSlots(await _api.getJson(
              _url('/labs/$labId/slots',
                  {'date': date, 'collectionType': collectionType}),
              headers: _headers())));

  Future<CreatedBooking> createBooking({
    required String labId,
    required List<String> testIds,
    required String collectionType,
    required String scheduledAt,
    String? address,
    String? referralDoctorName,
    String? notes,
  }) =>
      _run('create', () async {
        final json = await _api.postJson(_url('/bookings'),
            headers: _headers(),
            body: {
              'labId': labId,
              'testIds': testIds,
              'collectionType': collectionType,
              'scheduledAt': scheduledAt,
              if (address != null && address.isNotEmpty) 'address': address,
              if (referralDoctorName != null && referralDoctorName.isNotEmpty)
                'referralDoctorName': referralDoctorName,
              if (notes != null && notes.isNotEmpty) 'notes': notes,
            });
        return CreatedBooking.fromJson(dataOf(json));
      });

  Future<PathologyBooking> verifyPayment({
    required String bookingId,
    required String orderId,
    required String paymentId,
    required String signature,
  }) =>
      _run('verify', () async {
        final json = await _api.postJson(_url('/bookings/$bookingId/verify-payment'),
            headers: _headers(),
            body: {
              'razorpayOrderId': orderId,
              'razorpayPaymentId': paymentId,
              'razorpaySignature': signature,
            });
        return PathologyBooking.fromJson(
            dataOf(json)['booking'] as Map<String, dynamic>? ?? const {});
      });

  Future<void> cancel(String bookingId, {String? reason}) => _run(
      'cancel',
      () => _api.postJson(_url('/bookings/my/$bookingId/cancel'),
          headers: _headers(),
          body: {if (reason != null && reason.isNotEmpty) 'reason': reason}));

  Future<void> reschedule(String bookingId, String scheduledAt) => _run(
      'reschedule',
      () => _api.patchJson(_url('/bookings/my/$bookingId/reschedule'),
          headers: _headers(), body: {'scheduledAt': scheduledAt}));

  Future<List<PathologyBooking>> myBookings({String scope = 'all'}) => _run(
      'history',
      () async => parseBookings(await _api.getJson(
          _url('/bookings/my', {'scope': scope, 'pageSize': '50'}),
          headers: _headers())));

  Future<BookingDetail> bookingDetail(String bookingId) => _run(
      'detail',
      () async => BookingDetail.fromJson(dataOf(await _api.getJson(
          _url('/bookings/my/$bookingId'),
          headers: _headers()))));

  Future<Map<String, dynamic>> invoice(String bookingId) => _run(
      'invoice',
      () async => dataOf(await _api.getJson(
          _url('/bookings/my/$bookingId/invoice'),
          headers: _headers()))['invoice'] as Map<String, dynamic>? ??
          const {});

  Future<T> _run<T>(String label, Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      debugPrint('[PathologyRepository] $label error: $e');
      if (e is AppException) rethrow;
      throw NetworkException(
          message: ExceptionHandler.getErrorMessage(e), originalError: e);
    }
  }

  Map<String, String> _headers() {
    final token = _storage.getAuthToken();
    if (token == null || token.isEmpty) {
      throw AuthException(
          message: 'Authentication required. Please login again.');
    }
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }
}
