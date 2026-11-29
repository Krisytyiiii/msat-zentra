# Google sign-in / sign-up (web + mobile)

Zentra brokers Google auth through **Supabase Auth**. The Express API never
talks to Google directly: the client completes the Google round-trip with
Supabase, then posts the resulting Supabase access token to the backend, which
verifies it against `/auth/v1/user` and issues the app's own JWT.

The web app and the mobile app share the same Supabase project, Google OAuth
client and backend services. Only the redirect target differs.

| Step | Web | Mobile |
|---|---|---|
| Start OAuth | `supabase.auth.signInWithOAuth` in the browser | Supabase `/auth/v1/authorize` with PKCE in the system browser |
| Callback | `https://<web>/auth/callback` | `msat-zentra://login-callback` |
| Exchange | `POST /api/auth/google/exchange` | `POST /api/mobile/auth/google/exchange` (refresh token also in the body) |
| Student LRN step | `POST /api/auth/google/complete` | `POST /api/mobile/auth/google/complete` |

## Roles

- **Sign-in** is role-agnostic: the verified email's own account decides which
  desk opens. Staff accounts still sign in with Google on the shared login page.
- **Sign-up** on mobile offers only **Student** and **Parent/Guardian**:
  - `intent: "signup"`, `role: "student"` → pending student; the app then asks
    for the LRN and the registrar verifies it.
  - `intent: "signup"`, `role: "parent"` → pending guardian immediately; the
    guardian links learners after the school approves the account.
- Teacher Google sign-up remains on the web (`/register`); mobile does not
  create teacher accounts.

## Supabase setup

1. The Google provider must already be configured for the web app.
2. In **Supabase Dashboard → Authentication → URL Configuration → Additional
   Redirect URLs**, add exactly:

   ```
   msat-zentra://login-callback
   ```

   A wildcard such as `msat-zentra://**` also works.

No Google Cloud Console change is needed: the mobile app reuses the existing
Web application OAuth client, and Supabase redirects back to the app's custom
scheme.

## Mobile configuration

`mobile/.env` (copy from `mobile/.env.example`):

```env
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_ANON_KEY=<anon/publishable key>
```

These are the same public values as the web's `NEXT_PUBLIC_SUPABASE_URL` and
`NEXT_PUBLIC_SUPABASE_ANON_KEY`. Build/run with:

```bash
cd mobile
flutter run --dart-define-from-file=.env
```

If either value is empty, the Google button explains that Google sign-in is not
configured; password sign-in keeps working.

Platform registration (already committed):

- Android: `AndroidManifest.xml` intent filter for `msat-zentra://login-callback`
  and `flutter_deeplinking_enabled=false` so GoRouter does not consume the OAuth
  callback.
- iOS: `CFBundleURLTypes` with the `msat-zentra` scheme and
  `FlutterDeepLinkingEnabled=false`.

## Troubleshooting

- **Browser returns to the app but nothing happens** — the redirect URL is not
  in the Supabase allow list, or the app was built without the `SUPABASE_*`
  defines. Check the Supabase Auth logs.
- **`INVALID_GOOGLE_TOKEN` / `EMAIL_NOT_VERIFIED`** — the Supabase project
  rejected the session. Start the flow again; make sure the Google account has a
  verified email.
- **`PORTAL_REQUIRED`** — a sign-up call reached the backend without a role.
  The mobile sign-up screen always sends student/parent.
- **`ROLE_MISMATCH`** — the Google email belongs to a different account type
  (for example an existing teacher account used on the guardian sign-up screen).
  Sign in instead.
- **Account stays pending** — this is expected until the administrator approves
  it (students also need the LRN step). The login page shows a pending notice on
  the next Google attempt.
