const { applicationDefault, initializeApp } = require("firebase-admin/app");
const { getAuth } = require("firebase-admin/auth");

const uid = process.argv[2];
if (!uid) {
  console.error("Usage: npm run grant-admin -- <firebase-auth-uid>");
  process.exitCode = 1;
} else {
  initializeApp({ credential: applicationDefault() });
  const auth = getAuth();
  auth
    .getUser(uid)
    .then((user) => auth.setCustomUserClaims(uid, {
      ...user.customClaims,
      admin: true,
    }))
    .then(() => console.log(`Admin claim granted to ${uid}.`))
    .catch((error) => {
      console.error("Could not grant admin claim.", error);
      process.exitCode = 1;
    });
}
