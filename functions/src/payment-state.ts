export type PaymentEventType =
  | "payment_intent.succeeded"
  | "payment_intent.payment_failed"
  | "payment_intent.canceled";

export interface OrderPaymentUpdate {
  paymentStatus: "paid" | "failed" | "cancelled";
  status: "confirmed" | "payment_failed" | "cancelled";
}

export function getOrderPaymentUpdate(
  currentPaymentStatus: unknown,
  eventType: string,
): OrderPaymentUpdate | null {
  if (currentPaymentStatus === "paid") return null;

  switch (eventType as PaymentEventType) {
    case "payment_intent.succeeded":
      return { paymentStatus: "paid", status: "confirmed" };
    case "payment_intent.payment_failed":
      return { paymentStatus: "failed", status: "payment_failed" };
    case "payment_intent.canceled":
      return { paymentStatus: "cancelled", status: "cancelled" };
    default:
      return null;
  }
}

export function canCancelPaymentIntent(status: string): boolean {
  return [
    "requires_payment_method",
    "requires_confirmation",
    "requires_action",
    "requires_capture",
  ].includes(status);
}
