import 'angel_api_service.dart';

/// Post-execution reconciliation for Angel One SmartAPI orders.
///
/// SmartAPI gives no client order id (only a <= 20 character `ordertag`), an
/// HTTP 2xx acknowledgement is not a fill, and quantities above the per-contract
/// freeze quantity must be split into child orders by the client. These helpers
/// are deliberately pure/injectable so the trading engine can stay testable
/// without any live HTTP call.
class OrderReconciliationService {
  static const Set<String> _terminalStatuses = <String>{
    'COMPLETE',
    'REJECTED',
    'CANCELLED',
  };

  /// True when [status] is final and can no longer change.
  ///
  /// Terminal: `COMPLETE`, `REJECTED`, `CANCELLED` (case-insensitive) and the
  /// SmartAPI broker-error codes that start with `AB` (e.g. `AB01...`).
  /// Non-terminal: `OPEN`, `PENDING`, `TRIGGER PENDING`, `VALIDATION PENDING`,
  /// `MODIFY PENDING`, `CANCEL PENDING`, and anything unknown/null/empty.
  static bool isTerminalStatus(String? status) {
    if (status == null) return false;
    final normalized = status.trim().toUpperCase();
    if (normalized.isEmpty) return false;
    if (_terminalStatuses.contains(normalized)) return true;
    return normalized.startsWith('AB');
  }

  /// Poll an order until it reaches a terminal status.
  ///
  /// [fetchOrderDetails] is injected (typically
  /// `(id) => AngelApiService.getOrderDetails(config: config, uniqueOrderId: id)`);
  /// for every poll the service fetches the order details map and hands back the
  /// last map only when [isTerminalStatus] recognises its `status` (or
  /// `orderstatus`) field.
  ///
  /// Returns null on timeout, missing fetcher, empty id, or if the fetcher keeps
  /// throwing. Never throws into the caller.
  static Future<Map<String, dynamic>?> awaitTerminalStatus({
    required String uniqueOrderId,
    Duration timeout = const Duration(seconds: 20),
    Duration pollInterval = const Duration(seconds: 2),
    Future<Map<String, dynamic>?> Function(String uniqueOrderId)? fetchOrderDetails,
  }) async {
    final fetcher = fetchOrderDetails;
    if (fetcher == null || uniqueOrderId.trim().isEmpty) return null;
    final effectiveInterval =
        pollInterval <= Duration.zero ? const Duration(milliseconds: 200) : pollInterval;
    final effectiveTimeout = timeout.isNegative ? Duration.zero : timeout;
    final deadline = DateTime.now().add(effectiveTimeout);
    while (true) {
      try {
        final details = await fetcher(uniqueOrderId);
        if (details != null && _isTerminalDetails(details)) return details;
      } catch (_) {
        // A transient order-details failure must not break reconciliation;
        // keep polling until the deadline.
      }
      final now = DateTime.now();
      if (!now.isBefore(deadline)) return null;
      final remaining = deadline.difference(now);
      await Future<void>.delayed(remaining < effectiveInterval ? remaining : effectiveInterval);
    }
  }

  /// Pure mirror of `AngelApiService.sliceByFreeze` (intentionally duplicated so
  /// the reconciliation layer has no dependency beyond [AngelOrderResult]).
  ///
  /// Whole-lot slices, each no larger than [freezeQty]. Empty when the inputs
  /// are non-positive, [quantity] is not a whole-lot multiple, or [freezeQty]
  /// is smaller than one lot. On success the slices sum back to [quantity].
  static List<int> sliceQuantity(int quantity, int lotSize, int freezeQty) {
    if (quantity <= 0 || lotSize <= 0 || freezeQty <= 0) return <int>[];
    if (quantity % lotSize != 0) return <int>[];
    final lotsPerSlice = freezeQty ~/ lotSize;
    if (lotsPerSlice <= 0) return <int>[];
    final sliceSize = lotsPerSlice * lotSize;
    final slices = <int>[];
    var remaining = quantity;
    while (remaining > 0) {
      final slice = remaining > sliceSize ? sliceSize : remaining;
      slices.add(slice);
      remaining -= slice;
    }
    return slices;
  }

  /// Place [quantity] as sequential child orders, one per freeze-safe slice.
  ///
  /// [placeOne] is called once per slice in order and must actually submit the
  /// order (the aggregate [AngelOrderResult] intentionally carries no order ids:
  /// each child order must be tracked inside [placeOne]).
  ///
  /// Stops at the first failed slice; the returned failure message reports how
  /// many slices were already placed and how much quantity they cover. Invalid
  /// slice inputs fail without calling [placeOne] at all. Never throws.
  static Future<AngelOrderResult> placeWithSlice({
    required int quantity,
    required int lotSize,
    required int freezeQty,
    required Future<AngelOrderResult> Function(int sliceQty) placeOne,
  }) async {
    final slices = sliceQuantity(quantity, lotSize, freezeQty);
    if (slices.isEmpty) {
      return AngelOrderResult(
        success: false,
        message: 'Cannot slice quantity=$quantity into whole lots of $lotSize under '
            'freeze quantity $freezeQty. No order was placed.',
      );
    }

    final placedSlices = <int>[];
    for (final sliceQty in slices) {
      AngelOrderResult result;
      try {
        result = await placeOne(sliceQty);
      } catch (e) {
        result = AngelOrderResult(success: false, message: 'Slice placer threw: $e');
      }
      if (!result.success) {
        final placedQuantity = placedSlices.fold<int>(0, (sum, slice) => sum + slice);
        return AngelOrderResult(
          success: false,
          message: 'Slice ${placedSlices.length + 1}/${slices.length} failed after placing '
              '${placedSlices.length} slice(s) [${_describe(placedSlices)}] = '
              '$placedQuantity/$quantity qty. Reason: ${result.message}',
        );
      }
      placedSlices.add(sliceQty);
    }

    final placedQuantity = placedSlices.fold<int>(0, (sum, slice) => sum + slice);
    return AngelOrderResult(
      success: true,
      message: 'Placed ${placedSlices.length} slice(s) '
          '[${_describe(placedSlices)}] totalling $placedQuantity qty. '
          'HTTP acknowledgement is not a fill - reconcile order details next.',
    );
  }

  static bool _isTerminalDetails(Map<String, dynamic> details) {
    final rawStatus = details['status'] ?? details['orderstatus'] ?? details['orderStatus'];
    return isTerminalStatus(rawStatus?.toString());
  }

  static String _describe(List<int> slices) => slices.isEmpty ? 'none' : slices.join(' + ');
}
