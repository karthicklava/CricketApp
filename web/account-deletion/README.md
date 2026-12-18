# TurfScore web account deletion

The staging test form is hosted at https://phoneauthtest-2cc31.web.app/delete-account/.
It is deliberately separate from the public policy pages. The browser uses Firebase phone authentication with reCAPTCHA and in-memory authentication state. After verification, the user explicitly confirms deletion. The existing Supabase account-deletion function verifies the Firebase token, requires recent phone authentication, and resolves the UID from that token. The worker handles queued deletion and retries. The page displays an accepted request reference and never describes an accepted job as completed.

The form is for existing accounts. Firebase phone sign-in can create a Firebase-only identity for a number with no prior Firebase user. The current worker requires an existing TurfScore profile and rejects this case. Do not provision a profile or canonical player in the web form. Resolve and test handling of Firebase-only identities before production release.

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
