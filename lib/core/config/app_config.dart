/// Application configuration
/// Control app behavior with feature flags
class AppConfig {
  AppConfig._();

  /// Show debug information in UI (for development)
  static const bool showDebugInfo = true;

  /// OTP Configuration
  static const int otpLength = 6;
  static const int otpResendTimerSeconds = 60;

  /// Valid OTP for verification
  /// Use "1234" to successfully verify OTP
  static const String mockValidOtp = '1234';

  /// App Version
  static const String appVersion = '1.0.0';

  /// App Name
  static const String appName = 'FitKhao';

  /// API
  //static const String baseApiUrl = 'http://10.15.146.1:7071';
  //static const String baseApiUrl = 'https://fitkhao-cbacb6hnb6b0dpab.centralindia-01.azurewebsites.net';

// development url
//    static const String baseApiUrl =
//       'https://fitkhaodev-dtambvcxh2c2c7f3.centralindia-01.azurewebsites.net';


 // UAT url
 //  static const String baseApiUrl =
 //      'https://fitkhaouat-cpaaf6ggg6hnabfr.centralindia-01.azurewebsites.net';

 //production url
 static const String baseApiUrl  = 'https://fitkhao-cbacb6hnb6b0dpab.centralindia-01.azurewebsites.net';

  static const String sendOtpPath = '/api/auth/send-otp';
  static const String verifyOtpPath = '/api/auth/verify-otp';
  static const String updateProfilePath = '/api/user/profile';

  /// Request a call back from the team (auth, POST, empty body). The server
  /// reads name / mobile / address from the token.
  static const String userCallbackPath = '/api/user/callback';

  /// Delivery addresses (user-managed)
  /// • list   → GET    deliveryAddressesPath
  /// • create → POST   deliveryAddressPath
  /// • update → PUT    deliveryAddressPath/{id}
  /// • delete → DELETE deliveryAddressPath/{id}
  static const String deliveryAddressPath = '/api/user/delivery-address';
  static const String deliveryAddressesPath = '/api/user/delivery-addresses';
  static const String createSubscriptionPath = '/api/subscription/create';
  static const String walletTopupPath = '/api/wallet/topup';
  static const String placeOrderPath = '/api/orders/place';
  static const String walletOrderPaymentPath = '/api/wallet/order-payment';
  static const String orderHistoryPath = '/api/orders/history';
  static const String orderPreviewPath = '/api/orders/preview';
  static const String orderInvoicePath = '/api/orders';
  static const String cancelOrderPath = '/api/orders/cancel';

  /// Change a subscription order's delivery slot/address (auth, PUT).
  /// Allowed only before 6:00 AM IST on the delivery date.
  static String orderSubscriptionSlotPath(String orderId) =>
      '/api/orders/$orderId/subscription-slot';
  static const String walletTransactionsPath = '/api/wallet/transactions';
  static const String uploadImagePath = '/api/upload/image';

  /// Medical records / prescriptions (auth).
  /// • upload → POST multipart (documents[], recordType, notes, consultationId)
  /// • list   → GET (own records)
  static const String medicalRecordsPath = '/api/user/medical-records';

  /// Consultation booking (auth).
  static const String nutritionistsPath = '/api/user/nutritionists';
  static String nutritionistSlotsPath(String nutritionistId) =>
      '/api/adm/nutritionist/$nutritionistId/slots';
  static const String consultationBookSlotPath =
      '/api/user/consultations/book-slot';
  static const String consultationActiveSubscriptionPath =
      '/api/user/consultations/active-subscription';
  static const String consultationCancelSlotPath =
      '/api/user/consultations/cancel-slot';

  /// Pathology (lab tests) — see pathology-user-api.txt. All auth.
  /// shortcut: assumes the `/api` mount like every other route; change here
  /// if the backend serves it at bare `/pathology`.
  static const String pathologyPath = '/api/pathology';

  /// All consultations for a subscription (GET, `?subscriptionId=`).
  static const String consultationsPath = '/api/consultations';

  /// Update a consultation's status (PATCH, body `{status, notes?}`).
  static String consultationStatusPath(String consultationId) =>
      '/api/consultations/$consultationId/status';

  /// Weekly delivery-slot preferences (auth).
  /// • get  → GET
  /// • set  → POST (first-time)
  /// • edit → PUT  (replace)
  static const String weeklyDeliverySlotsPath =
      '/api/user/weekly-delivery-slots';

  /// Delivery Slots
  static const String deliverySlotListPath = '/api/delivery-slot/list';
  static const String deliverySlotConfirmPath = '/api/delivery-slots/confirm';
  static const String deliverySlotsPath = '/api/delivery-slots';

  /// Subscription plans (public)
  static const String subscriptionPlansPath = '/api/adm/subscription-plan';

  /// Pricing preview for a plan (auth). Query: planId, cancelAnytimeSelected.
  static const String subscriptionPricingPreviewPath =
      '/api/subscription/pricing-preview';

  /// Refund preview for an active subscription before cancelling (auth).
  static String subscriptionCancelPreviewPath(String subscriptionId) =>
      '/api/subscriptions/$subscriptionId/cancel-preview';

  /// Cancel an active subscription (auth).
  static String subscriptionCancelPath(String subscriptionId) =>
      '/api/subscriptions/$subscriptionId/cancel';

  /// Upcoming (paid, not yet started) subscriptions of the user (auth, GET).
  static const String upcomingSubscriptionsPath = '/api/subscription/upcoming';

  /// Cancel an upcoming subscription before it starts (auth, POST).
  /// Body (optional): `{ reason }`.
  static String subscriptionCancelUpcomingPath(String subscriptionId) =>
      '/api/subscriptions/$subscriptionId/cancel-upcoming';

  /// Subscription invoice (auth).
  static String subscriptionInvoicePath(String subscriptionId) =>
      '/api/subscriptions/$subscriptionId/invoice';

  /// Subscription event history (auth).
  static String subscriptionHistoryPath(String subscriptionId) =>
      '/api/subscriptions/$subscriptionId/history';

  /// Subscription journey timeline for the current user (auth, token-scoped).
  static const String subscriptionTimelinePath = '/api/subscription/timeline';

  /// App content — terms & conditions, privacy policy (public)
  static const String appContentPath = '/api/app-content';
  static const String appConstant = '/api/app/constants';

  static const String appVersionPath = '/api/app-version';
  static const String eligibleCouponsPath = '/api/user/coupons';

  /// Validate a partner/organisation referral code (POST, body
  /// `{ referralCode }`). 404 when unknown or inactive.
  static const String validateReferralCodePath =
      '/api/user/validate-referral-code';

  /// Members of a referring organisation. Supports `?organisationId=` to scope
  /// the list to one organisation.
  static const String organisationMembersPath = '/api/adm/organisation-members';
  static const String razorpayCreateOrderPath = '/api/razorpay/create-order';
  static const String razorpayVerifyPaymentPath =
      '/api/razorpay/verify-payment';
  static const String notificationsPath = '/api/notifications';
  static const String userHistoryPath = '/api/user/history';
  static const String dishReviewPath = '/api/user/dish/review';

  /// Server-backed cart (GET fetch / POST upsert+remove).
  static const String cartPath = '/api/cart';

  /// Google Maps / Places API key (must have Maps SDK + Places API enabled)
  static const String googleMapsApiKey =
      'AIzaSyDp2r7Do-Z-cwgxiYpE1yzZecBHFz0ocaw';

  /// Kitchen open/close status — append /{kitchenId}/open-status
  static const String kitchenOpenStatusPath = '/api/adm/kitchen';

  /// Meal (dish) categories — Breakfast/Lunch/… (auth).
  static const String dishCategoryPath = '/api/adm/dish-category';

  /// Dish categories (outlet-level)
  static const String outletDishCategoryPath = '/api/adm/outlet-dish-category';

  /// Dishes with optional category filter
  static const String outletDishPath = '/api/adm/outlet-dish';
  //static const outletDishPath = '/api/user/outlet-dish';

  /// Backend dish search (by query + kitchen)
  static const String outletDishSearchPath = '/api/adm/outlet-dishes/search';

  static const String exercisePath = '/api/adm/exercise';
  static const String physiologicalCategoriesPath =
      '/api/adm/physiological-category';
  static const String professionPath = '/api/adm/profession';

  /// Analytics base (trending)
  //static const String trendingPath = '/api/analytics/trending/';
}
