# TurfScore web account deletion

The staging test form is hosted at https://phoneauthtest-2cc31.web.app/delete-account/.
It is deliberately separate from the public policy pages. The browser uses Firebase phone authentication with reCAPTCHA and in-memory authentication state. After verification, the user explicitly confirms deletion. The existing Supabase account-deletion function verifies the Firebase token, requires recent phone authentication, and resolves the UID from that token. The worker handles queued deletion and retries. The page displays an accepted request reference and never describes an accepted job as completed.

The form uses verified phone authentication. Firebase may create a sign-in identity for a number without an existing Firebase user. Migration 20261218120000 allows a confirmed request to delete a Firebase-only identity even when no TurfScore profile exists. The web form does not provision a profile or canonical player. If the user cancels before submitting, Firebase may retain the sign-in identity. A verified request can remove it later. The deletion worker leaves unrelated guest player records untouched. Migration 20261219100000 also allows a freshly verified Firebase-only identity to request cleanup during the deletion suppression window. The marker continues to prevent profile recreation with that UID.

## Staging configuration and deployment

Use project `phoneauthtest-2cc31` and Supabase project `amrriiqkqbrqcqfkrexx`. Register a Firebase web app and use its public Web SDK configuration. Generate the ignored file `public/delete-account/config.js` using the shape below. The Firebase web client configuration is intended for browser use, and must never contain a Firebase Admin key, Supabase service-role key, or worker secret.

```js
export const config = {
  firebase: {
    apiKey: "<Firebase web client API key>",
    authDomain: "phoneauthtest-2cc31.firebaseapp.com",
    projectId: "phoneauthtest-2cc31",
    appId: "<Firebase staging web app ID>"
  },
  origin: "https://phoneauthtest-2cc31.web.app",
  deletionEndpoint: "https://amrriiqkqbrqcqfkrexx.supabase.co/functions/v1/account-deletion",
  staging: true
};
```

Authorize the exact Hosting domain in Firebase Authentication settings if necessary. Use the existing fictional staging test phone numbers and keep reCAPTCHA enabled. Set the staging Edge Function secret `ACCOUNT_DELETION_ALLOWED_ORIGINS` to the exact HTTPS origin. Deploy the existing account-deletion function to staging and verify that requests with missing or invalid tokens are rejected. Deploy only the static Hosting directory using the local configuration from this directory:

```sh
firebase deploy --only hosting --project phoneauthtest-2cc31
```

Verify the page, real reCAPTCHA, invalid OTP rejection, correct OTP and explicit confirmation using a disposable test account. Verify the requested job completes, the Firebase user is absent, the Supabase profile is detached/deleted, stale sessions are rejected, and no unrelated matches change. The email support link remains available for account recovery or users who cannot access their phone. Do not send OTPs through email.

Production hosting, allowed origins, Firebase Web app configuration, and deployment require separate approval. Do not enable billing or paid infrastructure for the staging test.

## Production branded site

The approved public production form is https://turfscore-app.web.app/delete-account/. It is a secondary Hosting site in Firebase project `turfscore-d4c04`, using the same production Auth project and Supabase endpoint. Configure the Hosting deployment with `hosting.site` set to `turfscore-app`, the public Web SDK configuration, `origin: "https://turfscore-app.web.app"`, `staging: false`, and the production deletion endpoint. Authorize `turfscore-app.web.app` in Firebase Auth. The current production allowlist also retains `https://turfscore-d4c04.web.app` for the existing default site. Deploy only the intended Hosting site. Keep environment-specific generated `config.js` files out of version control.
