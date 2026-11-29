// =============================================================================
// SHE V3 — Payment service (Riverpod provider)
// =============================================================================
// V3-PAYMENTS §3. V3-API-SPECIFICATION §11.
// =============================================================================

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/api_constants.dart';
import '../../core/network/dio_client.dart';

final paymentServiceProvider = Provider<PaymentService>((ref) => PaymentService(ref));

class PaymentService {
  final Ref ref;
  PaymentService(this.ref);

  Dio get _dio => ref.read(dioProvider);

  /// POST /api/v3/payments/initiate
  /// V3-PAYMENTS §3.1 — initiates Chapa transaction, returns checkout_url.
  Future<Map<String, dynamic>> initiatePayment({
    required String plan,   // B2C_BASIC | B2C_FAMILY | B2C_PREMIUM | B2B_*
    String? idempotencyKey,
    String billingCycle = 'MONTHLY',   // MONTHLY | ANNUAL
  }) async {
    final response = await _dio.post(ApiConstants.paymentsInitiate, data: {
      'plan': plan,
      'billing_cycle': billingCycle,
      if (idempotencyKey != null) 'idempotency_key': idempotencyKey,
    });
    return response.data['data'];
  }

  /// GET /api/v3/plans — the tiers a customer can choose.
  /// Prices and highlights come from the published plans, so nothing on the
  /// screen is hardcoded (the old screen said "150 ETB" while checkout charged
  /// 900).
  Future<List<Map<String, dynamic>>> listPlans() async {
    final response = await _dio.get('${ApiConstants.apiPrefix}/plans');
    final data = response.data['data'];
    if (data is! List) return const [];
    return data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// GET /api/v3/payments/quote — what checkout WILL charge, before charging it.
  Future<Map<String, dynamic>> quote(String plan, {String billingCycle = 'MONTHLY'}) async {
    final response = await _dio.get(
      '${ApiConstants.apiPrefix}/payments/quote',
      queryParameters: {'plan': plan, 'billing_cycle': billingCycle},
    );
    return response.data['data'];
  }

  /// GET /api/v3/payments/verify/{txRef}
  Future<Map<String, dynamic>> verifyPayment(String txRef) async {
    final response = await _dio.get('${ApiConstants.paymentsVerify}/$txRef');
    return response.data['data'];
  }

  /// GET /api/v3/subscriptions/current
  Future<Map<String, dynamic>> getCurrentSubscription() async {
    final response = await _dio.get(ApiConstants.subscriptionsCurrent);
    return response.data['data'];
  }
}
