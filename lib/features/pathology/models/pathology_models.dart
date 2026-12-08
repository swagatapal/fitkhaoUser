// Models for pathology / lab-test booking (see pathology-user-api.txt).

String _s(dynamic v) => v is String ? v : (v is num ? v.toString() : '');
num _n(dynamic v) => v is num ? v : (num.tryParse('$v') ?? 0);
Map<String, dynamic> _m(dynamic v) => v is Map<String, dynamic> ? v : const {};
List<Map<String, dynamic>> _l(dynamic v) =>
    v is List ? v.whereType<Map<String, dynamic>>().toList() : const [];

class PathologyTest {
  final String id, name, code, category, sampleType, description;
  final bool fastingRequired;
  final List<String> parameters;

  const PathologyTest({
    required this.id,
    required this.name,
    required this.code,
    required this.category,
    required this.sampleType,
    required this.description,
    required this.fastingRequired,
    required this.parameters,
  });

  factory PathologyTest.fromJson(Map<String, dynamic> j) => PathologyTest(
        id: _s(j['_id']),
        name: _s(j['testName']),
        code: _s(j['testCode']),
        category: _s(j['category']),
        sampleType: _s(j['sampleType']),
        description: _s(j['description']),
        fastingRequired: j['fastingRequired'] == true,
        parameters: (j['parameters'] is List)
            ? (j['parameters'] as List).map(_s).toList()
            : const [],
      );
}

class PathologyLab {
  final String id, name, contact, email, address, city, pincode, logoUrl;
  final String workingHours;
  final bool homeCollectionAvailable;

  const PathologyLab({
    required this.id,
    required this.name,
    this.contact = '',
    this.email = '',
    this.address = '',
    this.city = '',
    this.pincode = '',
    this.logoUrl = '',
    this.workingHours = '',
    this.homeCollectionAvailable = false,
  });

  /// `labId` may arrive as a bare id string or a populated object.
  factory PathologyLab.fromAny(dynamic v) {
    if (v is! Map<String, dynamic>) return PathologyLab(id: _s(v), name: '');
    return PathologyLab(
      id: _s(v['_id']),
      name: _s(v['labName']),
      contact: _s(v['contactNumber']),
      email: _s(v['email']),
      address: _s(v['address']),
      city: _s(v['city']),
      pincode: _s(v['pincode']),
      logoUrl: _s(v['logoUrl']),
      workingHours: _s(v['workingHours']),
      homeCollectionAvailable: v['homeCollectionAvailable'] == true,
    );
  }
}

class LabOffer {
  final PathologyLab lab;
  final num price, discountedPrice, homeCollectionFee;
  final int turnaroundHours;

  const LabOffer({
    required this.lab,
    required this.price,
    required this.discountedPrice,
    required this.homeCollectionFee,
    required this.turnaroundHours,
  });

  /// What the user actually pays for the test.
  num get effectivePrice =>
      (discountedPrice > 0 && discountedPrice < price) ? discountedPrice : price;
  bool get hasDiscount => effectivePrice < price;

  factory LabOffer.fromJson(Map<String, dynamic> j) {
    final p = _m(j['pricing']);
    return LabOffer(
      lab: PathologyLab.fromAny(j['lab']),
      price: _n(p['price']),
      discountedPrice: _n(p['discountedPrice']),
      homeCollectionFee: _n(p['homeCollectionFee']),
      turnaroundHours: _n(p['turnaroundHours']).toInt(),
    );
  }
}

class LabSlot {
  final String id, startTime, endTime, scheduledAtIso;
  final int availableCount;
  final bool isAvailable;

  const LabSlot({
    required this.id,
    required this.startTime,
    required this.endTime,
    required this.scheduledAtIso,
    required this.availableCount,
    required this.isAvailable,
  });

  DateTime? get scheduledAt => DateTime.tryParse(scheduledAtIso);

  /// Bookable = server says free AND not already in the past.
  bool get bookable =>
      isAvailable && (scheduledAt?.isAfter(DateTime.now()) ?? false);

  factory LabSlot.fromJson(Map<String, dynamic> j) => LabSlot(
        id: _s(j['slotId']),
        startTime: _s(j['startTime']),
        endTime: _s(j['endTime']),
        scheduledAtIso: _s(j['scheduledAt']),
        availableCount: _n(j['availableCount']).toInt(),
        isAvailable: j['isAvailable'] == true,
      );
}

class PathologyBooking {
  final String id, number, collectionType, address, status, paymentStatus;
  final String invoiceNumber, referralDoctorName, notes, razorpayOrderId;
  final String cancellationReason;
  final PathologyLab lab;
  final List<PathologyTest> tests;
  final DateTime? scheduledAt;
  final num totalAmount;

  const PathologyBooking({
    required this.id,
    required this.number,
    required this.collectionType,
    required this.address,
    required this.status,
    required this.paymentStatus,
    required this.invoiceNumber,
    required this.referralDoctorName,
    required this.notes,
    required this.razorpayOrderId,
    required this.cancellationReason,
    required this.lab,
    required this.tests,
    required this.scheduledAt,
    required this.totalAmount,
  });

  bool get isHome => collectionType == 'home';
  bool get isPaid => paymentStatus == 'paid';

  factory PathologyBooking.fromJson(Map<String, dynamic> j) => PathologyBooking(
        id: _s(j['_id']),
        number: _s(j['bookingNumber']),
        collectionType: _s(j['collectionType']),
        address: _s(j['address']),
        status: _s(j['status']),
        paymentStatus: _s(j['paymentStatus']),
        invoiceNumber: _s(j['invoiceNumber']),
        referralDoctorName: _s(j['referralDoctorName']),
        notes: _s(j['notes']),
        razorpayOrderId: _s(j['razorpayOrderId']),
        cancellationReason: _s(j['cancellationReason']),
        lab: PathologyLab.fromAny(j['labId']),
        tests: _l(j['testIds']).map(PathologyTest.fromJson).toList(),
        scheduledAt: DateTime.tryParse(_s(j['scheduledAt']))?.toLocal(),
        totalAmount: _n(j['totalAmount']),
      );
}

class PathologyReport {
  final String notes;
  final List<({String url, String fileName})> files;

  const PathologyReport({required this.notes, required this.files});

  factory PathologyReport.fromJson(Map<String, dynamic> j) => PathologyReport(
        notes: _s(j['notes']),
        files: _l(j['files'])
            .map((f) => (url: _s(f['url']), fileName: _s(f['fileName'])))
            .where((f) => f.url.isNotEmpty)
            .toList(),
      );
}

class BookingDetail {
  final PathologyBooking booking;
  final List<PathologyReport> reports;
  final bool canReschedule, canCancel;
  final num editThresholdHours;

  const BookingDetail({
    required this.booking,
    required this.reports,
    required this.canReschedule,
    required this.canCancel,
    required this.editThresholdHours,
  });

  factory BookingDetail.fromJson(Map<String, dynamic> data) {
    final policy = _m(data['policy']);
    return BookingDetail(
      booking: PathologyBooking.fromJson(_m(data['booking'])),
      reports: _l(data['reports']).map(PathologyReport.fromJson).toList(),
      canReschedule: policy['canReschedule'] == true,
      canCancel: policy['canCancel'] == true,
      editThresholdHours: _n(policy['editThresholdHours']),
    );
  }
}

/// Result of POST /bookings — the pending booking plus the Razorpay order.
class CreatedBooking {
  final PathologyBooking booking;
  final String orderId, keyId;
  final int amountPaise;

  const CreatedBooking({
    required this.booking,
    required this.orderId,
    required this.keyId,
    required this.amountPaise,
  });

  factory CreatedBooking.fromJson(Map<String, dynamic> data) {
    final order = _m(data['razorpayOrder']);
    return CreatedBooking(
      booking: PathologyBooking.fromJson(_m(data['booking'])),
      orderId: _s(order['id']),
      keyId: _s(data['razorpayKeyId']),
      amountPaise: _n(order['amount']).toInt(),
    );
  }
}

// ── parsers used by the repository ──

List<PathologyTest> parseTests(Map<String, dynamic> json) =>
    _l(_m(json['data'])['tests']).map(PathologyTest.fromJson).toList();

List<LabOffer> parseOffers(Map<String, dynamic> json) =>
    _l(_m(json['data'])['labs']).map(LabOffer.fromJson).toList();

List<LabSlot> parseSlots(Map<String, dynamic> json) =>
    _l(_m(json['data'])['slots']).map(LabSlot.fromJson).toList();

List<PathologyBooking> parseBookings(Map<String, dynamic> json) =>
    _l(_m(json['data'])['bookings']).map(PathologyBooking.fromJson).toList();

Map<String, dynamic> dataOf(Map<String, dynamic> json) => _m(json['data']);
