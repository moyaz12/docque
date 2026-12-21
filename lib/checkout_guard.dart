/// Pending means either an unused order or a payment still in flight.
/// Only the payment backend can distinguish the two.
bool canResumeOrder(Map<dynamic, dynamic> reply) =>
    reply['status'] == 'pending' && reply['retryAllowed'] == true;

bool matchesChatOrder(
  Map<dynamic, dynamic> order,
  Map<String, dynamic> consultation,
) {
  final amount = order['amount'];
  final id = order['orderId'];
  final key = order['keyId'];
  return consultation['status'] == 'accepted' &&
      consultation['paymentStatus'] == 'unpaid' &&
      consultation['isFreeTest'] != true &&
      amount is int &&
      amount >= 100 &&
      amount == consultation['feePaise'] &&
      id is String &&
      id.trim().isNotEmpty &&
      key is String &&
      key.trim().isNotEmpty &&
      (consultation['orderId'] == null || consultation['orderId'] == id);
}
