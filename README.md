# Foody

Foody is a Flutter food-ordering app backed by Firebase Authentication, Cloud
Firestore, Firebase Cloud Functions, and Stripe. It includes a live product
menu, cart, checkout, wallet, order tracking, profile, and admin inventory and
order management.

## Features

- Email/password sign-up, login, and password reset
- Missing Firestore user/wallet records initialized for existing accounts
- Live menu and cart data in Cloud Firestore
- Server-priced checkout with card (Stripe), wallet, or cash-on-delivery payment
- Wallet top-ups through Stripe PaymentSheet; wallet credits are applied only
  after a verified Stripe webhook
- Live order status and wallet transaction history
- Admin-only product and order management protected by Firebase custom claims

All amounts are stored as integer US cents. Card payments are supported on
iOS 15+ and Android. Cash and wallet checkout use callable Cloud Functions.

## Setup

### Firebase

1. Configure Firebase Authentication (Email/Password) and Cloud Firestore.
2. Keep the Android Firebase configuration at `android/app/google-services.json`.
   For iOS, add your own `GoogleService-Info.plist` to `ios/Runner/`.
3. Install the backend and select your Firebase project:

   ```sh
   flutter pub get
   npm --prefix functions install
   npm --prefix functions run build
   npm --prefix functions test
   firebase use <your-firebase-project-id>
   ```

4. Configure the Stripe secret key using Firebase Secret Manager:

   ```sh
   firebase functions:secrets:set STRIPE_SECRET_KEY
   ```

   The webhook function also requires `STRIPE_WEBHOOK_SECRET`. You can create
   its Stripe endpoint at the predictable URL
   `https://us-central1-<project-id>.cloudfunctions.net/stripeWebhook` before
   deployment and set the signing secret now. Alternatively, set a temporary
   value to deploy, then replace it with Stripe's signing secret after creating
   the endpoint and redeploy Functions.

   Set the webhook secret with:

   ```sh
   firebase functions:secrets:set STRIPE_WEBHOOK_SECRET
   ```

5. Deploy the backend and Firestore rules:

   ```sh
   firebase deploy --only functions,firestore:rules,firestore:indexes
   ```

   In Stripe, register the `stripeWebhook` HTTPS function as a webhook endpoint
   and subscribe to `payment_intent.succeeded`, `payment_intent.payment_failed`,
   and `payment_intent.canceled`. If you set a temporary webhook secret above,
   replace it with the endpoint's signing secret and redeploy Functions.
6. Add products by signing in as an admin. Product documents use:

   ```text
   products/{id}
     name: string
     description: string
     category: string
     imageAsset: string       # e.g. images/salad3.png
     priceCents: integer      # e.g. 1299 means $12.99
     isActive: boolean
   ```

### Admin access

Create a regular account in the app, then grant the Firebase Auth user the
`admin` custom claim from a trusted environment with Firebase Admin
Application Default Credentials. Do not commit service-account credentials.

```sh
GCLOUD_PROJECT=<your-firebase-project-id> \
GOOGLE_APPLICATION_CREDENTIALS=/path/to/service-account.json \
npm --prefix functions run grant-admin -- <firebase-auth-uid>
```

Sign out and back in (or refresh the ID token) to open the Admin dashboard.
The custom claim, not a client-editable profile field, controls admin access.

### Run the app

Pass the Stripe **publishable** test key at build/run time; never put the Stripe
secret key in the Flutter app:

```sh
flutter run --dart-define=STRIPE_PUBLISHABLE_KEY=pk_test_...
```

Without a publishable key, the app still runs and supports cash and wallet
checkout, but card payments and wallet top-ups are disabled. Firebase settings
and Stripe webhooks must be deployed to the same Firebase project used by the
app.

## Backend functions

- `createCashOrder`, `createWalletOrder`, and `createCardOrder` read current
  prices from Firestore; client-submitted prices are never trusted.
- `createWalletTopUp` creates a PaymentIntent for one of the displayed preset
  amounts.
- `cancelCardOrder` cancels a card PaymentIntent when checkout is abandoned.
- `stripeWebhook` validates Stripe's signature and applies wallet credits and
  paid-order status idempotently.
- `setOrderStatus` authorizes order updates using the server-verified admin
  custom claim.

Firestore rules prevent clients from changing wallet balances, orders, or
payment history. Deploy the supplied rules before using the app.
