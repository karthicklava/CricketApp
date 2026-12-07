# Account deletion staging deployment

This setup targets Supabase staging project `amrriiqkqbrqcqfkrexx` and Firebase
staging project `phoneauthtest-2cc31`. Do not use production credentials or
production project references here.

## Required staging-only secrets

In Supabase Dashboard → Edge Functions → Secrets, set:

- `FIREBASE_PROJECT_ID` to the staging Firebase project ID.
- `FIREBASE_SERVICE_ACCOUNT_JSON` to a service account JSON created in that
  Firebase staging project, with Firebase Authentication administration
  permission.
- `ACCOUNT_DELETION_WORKER_SECRET` to a randomly generated value of at least
  32 characters.

Supabase supplies `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` to Edge
Functions. The worker checks that the Firebase credential's project ID matches
`FIREBASE_PROJECT_ID` before it can serve requests.

Store the worker secret and the staging publishable key in Supabase Vault under
the names referenced by `supabase/cron/account_deletion_worker_staging.sql`.
Do not commit either value or put it in a migration file.

## Deploy

Authenticate the Supabase CLI locally, review the linked project reference, and
apply only the deletion migrations after verifying the remote migration list.
Do not run an unrestricted `db push` if it would apply unrelated pending
migrations. Then deploy the function with JWT verification disabled at the
Supabase gateway; the function validates Firebase tokens itself:

```sh
npx supabase login
npx supabase migration list --project-ref amrriiqkqbrqcqfkrexx
npx supabase functions deploy account-deletion --project-ref amrriiqkqbrqcqfkrexx --no-verify-jwt
```

Run `supabase/cron/account_deletion_worker_staging.sql` in the staging SQL
Editor only after the function and Vault secrets are ready. Verify the job in
Supabase Cron run history before testing deletion.

## Staging app build

Build the Android staging APK with the deletion endpoint set to:

```text
https://amrriiqkqbrqcqfkrexx.supabase.co/functions/v1/account-deletion
```

Install it only on the staging emulator, then use a synthetic Firebase staging
account. Confirm request acceptance, sign-out, worker completion, Firebase user
removal, Supabase cleanup, and same-phone re-registration receiving a new UID.
