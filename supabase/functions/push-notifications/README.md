# Push notification credentials

Set `FCM_PROJECT_ID`, `FCM_CLIENT_EMAIL`, and `FCM_PRIVATE_KEY` in the
Supabase Edge Function secrets for the target project. Use the project ID,
service account email, and private key for the Firebase project that sends
TurfScore push notifications.

For local development, copy `supabase/.env.example` to `supabase/.env` and
supply development credentials. The Edge Function returns HTTP 503 when
any required FCM value is missing.

During rotation, update `FCM_PRIVATE_KEY` in the target project's Edge
Function secrets and verify push delivery before revoking the previous
Google Cloud IAM service account key.
