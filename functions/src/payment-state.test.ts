import assert from "node:assert/strict";
import test from "node:test";

import {
  canCancelPaymentIntent,
  getOrderPaymentUpdate,
} from "./payment-state.js";

test("late failure and cancellation events cannot undo a paid order", () => {
  assert.equal(
    getOrderPaymentUpdate("paid", "payment_intent.payment_failed"),
    null,
  );
  assert.equal(
    getOrderPaymentUpdate("paid", "payment_intent.canceled"),
    null,
  );
});

test("succeeded event marks an unpaid order paid", () => {
  assert.deepEqual(
    getOrderPaymentUpdate("pending", "payment_intent.succeeded"),
    { paymentStatus: "paid", status: "confirmed" },
  );
});

test("failed and canceled events update orders that are not paid", () => {
  assert.deepEqual(
    getOrderPaymentUpdate("pending", "payment_intent.payment_failed"),
    { paymentStatus: "failed", status: "payment_failed" },
  );
  assert.deepEqual(
    getOrderPaymentUpdate("pending", "payment_intent.canceled"),
    { paymentStatus: "cancelled", status: "cancelled" },
  );
});

test("processing PaymentIntents are not cancelled by checkout cleanup", () => {
  assert.equal(canCancelPaymentIntent("processing"), false);
  assert.equal(canCancelPaymentIntent("succeeded"), false);
  assert.equal(canCancelPaymentIntent("requires_payment_method"), true);
});
