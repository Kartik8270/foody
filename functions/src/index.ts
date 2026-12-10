import { randomUUID } from "node:crypto";
import { initializeApp } from "firebase-admin/app";
import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { getAuth } from "firebase-admin/auth";
import { onCall, onRequest, HttpsError } from "firebase-functions/v2/https";
import { defineSecret } from "firebase-functions/params";
import Stripe from "stripe";
import {
  canCancelPaymentIntent,
  getOrderPaymentUpdate,
} from "./payment-state.js";

initializeApp();
const db = getFirestore();
const stripeSecret = defineSecret("STRIPE_SECRET_KEY");
const webhookSecret = defineSecret("STRIPE_WEBHOOK_SECRET");
const currency = "usd";

function stripeClient(): Stripe {
  const key = stripeSecret.value();
  if (!key) throw new HttpsError("failed-precondition", "Stripe is not configured.");
  return new Stripe(key);
}

function requireUser(request: { auth?: { uid: string } | null }): string {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in to continue.");
  return request.auth.uid;
}

function parseItems(data: unknown): Array<{ productId: string; quantity: number }> {
  if (!Array.isArray(data) || data.length === 0 || data.length > 50) {
    throw new HttpsError("invalid-argument", "Add between 1 and 50 cart items.");
  }
  const quantities = new Map<string, number>();
  for (const raw of data) {
    if (!raw || typeof raw !== "object") {
      throw new HttpsError("invalid-argument", "Cart contains an invalid item.");
    }
    const item = raw as { productId?: unknown; quantity?: unknown };
    if (
      typeof item.productId !== "string" ||
      item.productId.length < 1 ||
      item.productId.length > 128 ||
      !Number.isSafeInteger(item.quantity) ||
      (item.quantity as number) < 1 ||
      (item.quantity as number) > 99
    ) {
      throw new HttpsError("invalid-argument", "Cart contains an invalid item.");
    }
    quantities.set(item.productId, (quantities.get(item.productId) ?? 0) + (item.quantity as number));
  }
  if ([...quantities.values()].some((quantity) => quantity > 99)) {
    throw new HttpsError("invalid-argument", "A maximum of 99 of each item can be ordered.");
  }
  return [...quantities].map(([productId, quantity]) => ({ productId, quantity }));
}

async function priceItems(data: unknown) {
  const requestedItems = parseItems(data);
  const products = await Promise.all(
    requestedItems.map(({ productId }) => db.collection("products").doc(productId).get()),
  );
  const items = products.map((product, index) => {
    const data = product.data();
    if (!product.exists || data?.isActive !== true) {
      throw new HttpsError("failed-precondition", "A product in your cart is no longer available.");
    }
    if (
      typeof data.name !== "string" ||
      !Number.isSafeInteger(data.priceCents) ||
      data.priceCents <= 0
    ) {
      throw new HttpsError("failed-precondition", "A product has invalid inventory details.");
    }
    return {
      productId: product.id,
      name: data.name,
      imageAsset: typeof data.imageAsset === "string" ? data.imageAsset : "",
      quantity: requestedItems[index].quantity,
      unitPriceCents: data.priceCents as number,
      lineTotalCents: (data.priceCents as number) * requestedItems[index].quantity,
    };
  });
  const totalCents = items.reduce((total, item) => total + item.lineTotalCents, 0);
  if (!Number.isSafeInteger(totalCents) || totalCents > 1_000_000) {
    throw new HttpsError("invalid-argument", "The order total is too large.");
  }
  return { items, totalCents };
}

function orderData(
  userId: string,
  items: Awaited<ReturnType<typeof priceItems>>["items"],
  totalCents: number,
  deliveryAddress: string,
  paymentMethod: string,
  paymentStatus: string,
  status: string,
) {
  return {
    userId,
    items,
    totalCents,
    deliveryAddress,
    currency,
    paymentMethod,
    paymentStatus,
    status,
    createdAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  };
}

function parseDeliveryAddress(value: unknown): string {
  if (typeof value !== "string" || value.trim().length < 8 || value.trim().length > 500) {
    throw new HttpsError("invalid-argument", "Enter a complete delivery address.");
  }
  return value.trim();
}

export const createCashOrder = onCall(async (request) => {
  const uid = requireUser(request);
  const { items, totalCents } = await priceItems(request.data?.items);
  const address = parseDeliveryAddress(request.data?.deliveryAddress);
  const order = db.collection("orders").doc();
  await order.set(orderData(uid, items, totalCents, address, "cash", "due", "confirmed"));
  return { orderId: order.id };
});

export const createWalletOrder = onCall(async (request) => {
  const uid = requireUser(request);
  const { items, totalCents } = await priceItems(request.data?.items);
  const address = parseDeliveryAddress(request.data?.deliveryAddress);
  const userRef = db.collection("users").doc(uid);
  const orderRef = db.collection("orders").doc();
  const transactionRef = userRef.collection("walletTransactions").doc(randomUUID());
  await db.runTransaction(async (transaction) => {
    const user = await transaction.get(userRef);
    const balanceCents = user.data()?.balanceCents;
    if (!Number.isSafeInteger(balanceCents) || balanceCents < totalCents) {
      throw new HttpsError("failed-precondition", "Your wallet balance is too low.");
    }
    transaction.update(userRef, {
      balanceCents: balanceCents - totalCents,
      updatedAt: FieldValue.serverTimestamp(),
    });
    transaction.set(orderRef, orderData(uid, items, totalCents, address, "wallet", "paid", "confirmed"));
    transaction.set(transactionRef, {
      type: "purchase",
      amountCents: -totalCents,
      orderId: orderRef.id,
      createdAt: FieldValue.serverTimestamp(),
    });
  });
  return { orderId: orderRef.id };
});

export const createCardOrder = onCall(
  { secrets: [stripeSecret] },
  async (request) => {
    const uid = requireUser(request);
    const { items, totalCents } = await priceItems(request.data?.items);
    const address = parseDeliveryAddress(request.data?.deliveryAddress);
    if (totalCents < 50) {
      throw new HttpsError("invalid-argument", "Card payments require an order total of at least $0.50.");
    }
    const orderRef = db.collection("orders").doc();
    const order = orderData(uid, items, totalCents, address, "card", "pending", "awaiting_payment");
    await orderRef.set(order);
    try {
      const intent = await stripeClient().paymentIntents.create({
        amount: totalCents,
        currency,
        automatic_payment_methods: { enabled: true },
        metadata: { type: "order", userId: uid, orderId: orderRef.id },
      });
      await orderRef.update({ paymentIntentId: intent.id });
      if (!intent.client_secret) {
        throw new HttpsError("internal", "Stripe did not return payment details.");
      }
      return { orderId: orderRef.id, clientSecret: intent.client_secret };
    } catch (error) {
      await orderRef.delete();
      throw error;
    }
  },
);

export const cancelCardOrder = onCall(
  { secrets: [stripeSecret] },
  async (request) => {
    const uid = requireUser(request);
    const orderId = request.data?.orderId;
    if (typeof orderId !== "string") {
      throw new HttpsError("invalid-argument", "Order ID is invalid.");
    }
    const orderRef = db.collection("orders").doc(orderId);
    const orderSnapshot = await orderRef.get();
    const order = orderSnapshot.data();
    if (!orderSnapshot.exists || order?.userId !== uid) {
      throw new HttpsError("not-found", "Order was not found.");
    }
    if (typeof order.paymentIntentId !== "string" || order.paymentStatus !== "pending") {
      return { success: true };
    }
    const stripe = stripeClient();
    const intent = await stripe.paymentIntents.retrieve(order.paymentIntentId);
    if (intent.status === "succeeded") return { success: true };
    if (intent.status === "canceled") {
      await orderRef.update({
        paymentStatus: "cancelled",
        status: "cancelled",
        updatedAt: FieldValue.serverTimestamp(),
      });
      return { success: true };
    }
    if (!canCancelPaymentIntent(intent.status)) {
      return { success: true, pending: true };
    }
    const cancelledIntent = await stripe.paymentIntents.cancel(intent.id);
    if (cancelledIntent.status !== "canceled") {
      return { success: true, pending: true };
    }
    await orderRef.update({
      paymentStatus: "cancelled",
      status: "cancelled",
      updatedAt: FieldValue.serverTimestamp(),
    });
    return { success: true };
  },
);

export const createWalletTopUp = onCall(
  { secrets: [stripeSecret] },
  async (request) => {
    const uid = requireUser(request);
    const amountCents = request.data?.amountCents;
    if (![1000, 2000, 5000, 10000].includes(amountCents)) {
      throw new HttpsError("invalid-argument", "Choose a listed wallet top-up amount.");
    }
    const intent = await stripeClient().paymentIntents.create({
      amount: amountCents,
      currency,
      automatic_payment_methods: { enabled: true },
      metadata: { type: "wallet_top_up", userId: uid },
    });
    if (!intent.client_secret) {
      throw new HttpsError("internal", "Stripe did not return payment details.");
    }
    return { clientSecret: intent.client_secret };
  },
);

export const stripeWebhook = onRequest(
  { secrets: [stripeSecret, webhookSecret] },
  async (request, response) => {
    const signature = request.headers["stripe-signature"];
    if (typeof signature !== "string") {
      response.status(400).send("Missing Stripe signature.");
      return;
    }
    let event: Stripe.Event;
    try {
      event = stripeClient().webhooks.constructEvent(
        request.rawBody,
        signature,
        webhookSecret.value(),
      );
    } catch {
      response.status(400).send("Invalid Stripe signature.");
      return;
    }
    if (![
      "payment_intent.succeeded",
      "payment_intent.payment_failed",
      "payment_intent.canceled",
    ].includes(event.type)) {
      response.status(200).send("Event ignored.");
      return;
    }
    const intent = event.data.object as Stripe.PaymentIntent;
    const paymentSucceeded = event.type === "payment_intent.succeeded";
    const { type, userId, orderId } = intent.metadata;
    if (!userId || !["wallet_top_up", "order"].includes(type)) {
      response.status(400).send("Payment metadata is invalid.");
      return;
    }
    const eventRef = db.collection("stripeEvents").doc(event.id);
    const userRef = db.collection("users").doc(userId);
    try {
      await db.runTransaction(async (transaction) => {
        const eventSnapshot = await transaction.get(eventRef);
        if (eventSnapshot.exists) return;
        if (type === "wallet_top_up") {
          if (
            paymentSucceeded &&
            (intent.currency !== currency ||
              intent.amount_received !== intent.amount ||
              ![1000, 2000, 5000, 10000].includes(intent.amount_received))
          ) {
            throw new Error("Wallet payment amount is invalid.");
          }
          const user = await transaction.get(userRef);
          if (!user.exists && paymentSucceeded) throw new Error("Wallet owner does not exist.");
          if (paymentSucceeded) {
            const previousBalance = user.data()?.balanceCents;
            if (!Number.isSafeInteger(previousBalance) || previousBalance < 0) {
              throw new Error("Wallet balance is invalid.");
            }
            transaction.update(userRef, {
              balanceCents: previousBalance + intent.amount_received,
              updatedAt: FieldValue.serverTimestamp(),
            });
            transaction.set(userRef.collection("walletTransactions").doc(intent.id), {
              type: "top_up",
              amountCents: intent.amount_received,
              paymentIntentId: intent.id,
              createdAt: FieldValue.serverTimestamp(),
            });
          }
        } else {
          if (!orderId) throw new Error("Paid order ID is missing.");
          const orderRef = db.collection("orders").doc(orderId);
          const orderSnapshot = await transaction.get(orderRef);
          const order = orderSnapshot.data();
          if (
            !orderSnapshot.exists ||
            order?.userId !== userId ||
            order?.paymentIntentId !== intent.id ||
            (paymentSucceeded &&
              (intent.currency !== currency || intent.amount_received !== order.totalCents))
          ) {
            throw new Error("Paid order does not match payment.");
          }
          const paymentUpdate = getOrderPaymentUpdate(order.paymentStatus, event.type);
          if (paymentUpdate) {
            transaction.update(orderRef, {
              ...paymentUpdate,
              updatedAt: FieldValue.serverTimestamp(),
            });
          }
        }
        transaction.create(eventRef, {
          type: event.type,
          processedAt: FieldValue.serverTimestamp(),
        });
      });
      response.status(200).send("Payment processed.");
    } catch (error) {
      console.error("Could not process Stripe payment webhook.", error);
      response.status(500).send("Payment processing failed.");
    }
  },
);

export const setOrderStatus = onCall(async (request) => {
  const uid = requireUser(request);
  const user = await getAuth().getUser(uid);
  if (user.customClaims?.admin !== true) {
    throw new HttpsError("permission-denied", "Administrator access is required.");
  }
  const { orderId, status } = request.data ?? {};
  const allowedStatuses = ["confirmed", "preparing", "ready", "out_for_delivery", "delivered"];
  if (typeof orderId !== "string" || !allowedStatuses.includes(status)) {
    throw new HttpsError("invalid-argument", "Order status update is invalid.");
  }
  const orderRef = db.collection("orders").doc(orderId);
  const order = await orderRef.get();
  if (!order.exists) throw new HttpsError("not-found", "Order was not found.");
  if (!["paid", "due"].includes(order.data()?.paymentStatus)) {
    throw new HttpsError("failed-precondition", "Only paid or cash-on-delivery orders can be prepared.");
  }
  await orderRef.update({
    status,
    updatedAt: FieldValue.serverTimestamp(),
  });
  return { success: true };
});
