# Pay By Link — Spec

## 1 Problem / Opportunity
Inside the existing home / menu flows the merchant currently only has "Sale" (card terminal payment via Ryft) as an immediate payment entry. For customers who are not present or prefer remote checkout, the merchant needs a **Pay By Link** flow inside the same POS app:

1. Enter a GBP amount on a keypad UI identical to Sale.
2. Tap a single button to generate a checkout link (strict 10-minute expiry).
3. Deliver the link via **Email** or **SMS** using the Joopay JustOrderOnline SDK APIs (credits come from the merchant login).
4. In-app **Check Status / Cancel Link** for the generated link, plus a local history of recently generated links.

User quote: *"in my menu add a paybylink option below the sale and i click paybylink show the amount enter field same as sale and the pay button change to pay by link ... pass the payment link in this mail ... if they choose sms ... share the payment link ... in my pay by link document contain Check Status, Cancel Link etc.., please integrate this in my application"*.

## 2 Users
- Cashier / merchant operator (Sunmi V3 POS) — primary user.
- Remote customer — receives the link via Email / SMS and pays on `https://checkout.joopay.co.uk/pay-link/{token}` (hosted checkout).

## 3 Goals
- [G1] Add an obvious Pay By Link entry point in the menu **directly below Sale**.
- [G2] Provide a keypad amount-entry screen that feels identical to Sale (same keypad, same amount formatting, same max-amount guard from Settings).
- [G3] Generate a link via `POST https://checkout.joopay.co.uk/api/v1/pay-by-link` using the login-derived `joopay_account_id` as `sub_merchant_id`, then deliver it via Email OR SMS using the merchant login's `sdk_key` for the JustOrderOnline APIs.
- [G4] Surface the 10-minute expiration countdown, Check Status (poll `GET /api/v1/pay-by-link/{token}`), and Cancel Link (`POST /api/v1/pay-by-link/{token}/cancel`) actions for the most recently generated link, and for a short recent-links list.
- [G5] Show the exact result of each HTTP step to the cashier (no swallowed errors; never "Unknown error" if the API returns a structured message).

## 4 Non-goals
- No native payment capture inside the POS (capture is performed by the hosted checkout).
- No printing or ESC/POS receipts for pay-by-link transactions in this spec (digital receipt is on `pay-link/{token}/success`).
- No Play signing or release build changes.
- No changes to the existing Ryft terminal Sale flow (`PayScreen`) other than a menu entry that navigates away.
- No database / remote persistence of link history. History is in-memory plus a small SharedPreferences cache only.

## 5 Functional Requirements

### 5.1 Menu navigation
- FR-1: On both the home menu (`EvoHome._MenuOverlay`) and the Sale menu (`PayScreen._MenuOverlay`), there must be a menu item labelled **Pay By Link** inserted **immediately below Sale** in the items list.
- FR-2: The Pay By Link menu icon must be visually distinct (e.g. `Icons.link_rounded`) and consistent with the other menu tiles in layout, gradients, and border.
- FR-3: Tapping Pay By Link must close the menu overlay, then push a new `PayByLinkScreen` route.
- FR-4: `PayByLinkScreen` must not require any device/terminal to be online or available (independent of the Ryft terminal state).

### 5.2 Amount entry screen
- FR-5: Amount presentation matches `PayScreen`:
  - `Amount (GBP)` muted header.
  - Large `£` sign + a `GradientText` amount display with the exact digits/format `PayScreen` uses (pounds and pence: `£NNNN.NN`, no leading zeros unless `0.00`).
  - 3×4 keypad with digits 1–9, `0`, `C` (clear), backspace icon, decimal logic identical to `PayScreen._addDigit`.
- FR-6: Max amount guard uses the same stored Settings value as `PayScreen._maxAmountGbp` (GBP, pounds only, not cents). If the amount exceeds it, show the same `£X.XX exceeds maximum` popup used by Sale and block submission.
- FR-7: The main action button caption must be **Pay By Link** (not `Pay Now`), using the same `GradientElevatedButton` style as Sale. Button is disabled when amount is `£0.00` or exceeds max amount.
- FR-8: `PayByLinkScreen` must show the current merchant name (from login session) in the header area so the cashier knows which sub-merchant context is active.

### 5.3 Generate link (POST Pay-By-Link)
- FR-9: On tapping **Pay By Link**:
  - Call `POST https://checkout.joopay.co.uk/api/v1/pay-by-link` with JSON body:
    ```json
    {
      "sub_merchant_id": "<joopay_account_id from JoopayMerchantSession>",
      "amount": <cents integer>,
      "currency": "GBP",
      "order_id": "PBL-<YYMMDDHHmmssSSS>-<rand4>"
    }
    ```
    Headers: `Content-Type: application/json`, `Accept: application/json`.
  - If a `JoopayMerchantSession` cannot be loaded → fail with *"Login session missing. Please log out and back in."* and never POST.
- FR-10: The screen must show a blocking in-progress state for the generation step (spinner + *"Generating payment link…"*). The keypad and **Pay By Link** button must be disabled while `isGenerating == true`.
- FR-11: On success (`response.success == true` and 2xx), parse:
  `token, url, payment_url, amount, amount_formatted, currency, order_id, merchant_name, platform_fee_percent, platform_fee_amount, status, expires_at, expires_in_minutes, expires_in_seconds, message`.
- FR-12: On failure, surface a clear error that includes `response.message` if present, otherwise HTTP status + a 100-character snippet of the raw body. Never collapse to *"Unknown error"*.
- FR-13: On generation success, immediately show a success overlay / bottom sheet that includes:
  - Amount £ formatted, merchant name, expiry countdown (`MM:SS` ticking in real time from `expires_in_seconds` or from `expires_at` now), copyable `payment_url`, and two distinct primary CTAs: **Send via Email** and **Send via SMS**, plus **Share link** (system share sheet) and **Copy link**.
- FR-14: Each generated link must be appended to a small **Recent links** list inside the screen (in-memory list, plus a `SharedPreferences` cached list of last 20 tokens with the metadata needed to render rows: amount, order_id, created_at, expires_at, status).

### 5.4 Email send (JustOrderOnline SDK)
- FR-15: The Email send entry point on the success overlay opens a form with fields:
  - Recipient Email (required, validated via loose email pattern: something@something.tld)
  - Customer Name (optional; default blank string)
  - Subject — default: *"Payment request from <merchant_name>"*, editable
- FR-16: Sender `from` / `from` name on the email payload uses:
  - `to_name` = customer name if provided, otherwise "Customer"
  - `from` = `merchant_name` from the login response (or if empty, fallback `rest` hardcoded label)
- FR-17: The request uses exactly the SDK contract:
  - URL: `POST https://justorderonline.uk/index.php/api/email`
  - Headers: `X-API-KEY: <merchant.sdk_key from login>`, `Content-Type: application/json`
  - JSON body keys: `{ to, to_name, from, subject, body }`
- FR-18: `body` must be the full HTML email template provided in the request with:
  - Restaurant header (`{{$restaurant->name}}` → merchant_name; logo img tag stripped to the merchant name since no local logo asset exists)
  - "Booking Accepted" heading replaced with *"Payment Request"*
  - Booking ID row → "Amount" row with `£amount_formatted` / "Reference" row with `order_id`
  - Contact support CTA row replaced with a prominent **Pay Now** CTA button whose `href` is exactly the returned `payment_url`
  - Customer greeting paragraph updated to: *"Dear Customer, please complete your payment of £amount_formatted before the link expires in 10 minutes."*
- FR-19: In progress state: *"Sending email…"*; success snack *"Email sent to <to>"*; failure shows the SDK response message if parseable, otherwise the HTTP body snippet.

### 5.5 SMS send (JustOrderOnline SDK)
- FR-20: The SMS send entry point on the success overlay opens a form with fields:
  - Recipient Phone (required, digits/spaces/+ only, min 7 chars after cleanup)
  - Country selector — preset to `UK` (text field default `UK`, editable), as per the SDK body key `"country"`.
- FR-21: The request uses exactly the SDK contract:
  - URL: `POST https://justorderonline.uk/index.php/api/sms`
  - Headers: `X-API-KEY: <merchant.sdk_key from login>`, `Content-Type: application/json`
  - JSON body keys: `{ from, recipients, message, country, schedule }`
  - `from` = merchant_name (truncated to 11 chars, alphanumeric only; fallback `"JOOPAY"`)
  - `recipients` = cleaned phone number (strip spaces/parens/dashes)
  - `country` = country field value
  - `schedule = ""` (empty string, immediate send)
- FR-22: `message` must contain: *"<merchant_name> payment request: £amount_formatted. Pay here: <payment_url> — expires in 10 minutes."* Ensure URL is visible and un-shortened so any SMS preview shows the raw link.
- FR-23: In progress state: *"Sending SMS…"*; success snack *"SMS sent to <recipients>"*; failure shows SDK response or HTTP snippet.

### 5.6 Login session fields (SDK key / merchant ID)
- FR-24: The login flow (`JoopayAuthService.login` → `_parseSession`) MUST parse and persist `merchant.sdk_key` AND `merchant.sdk_key` MUST be accessible as a new `String sdkKey` field on the `JoopayMerchantSession` model (saved + loaded via SharedPreferences `joopay_merchant_session_v1`). If an older session JSON has no `sdkKey`, fall back to empty string and the Email/SMS forms must refuse to send with the error *"SDK key missing from login session. Please log out and back in."*
- FR-25: `sub_merchant_id` for Pay By Link is always the session's `joopayAccountId` field (the same value driving the Ryft `Account` header elsewhere in the app — never a hardcoded fallback for production; hardcoded fallback acceptable only for the empty-session guard error path).

### 5.7 Check Status
- FR-26: Success overlay and each Recent links row expose a **Check Status** action.
- FR-27: Check Status calls `GET https://checkout.joopay.co.uk/api/v1/pay-by-link/{token}` with `Accept: application/json` and parses:
  - Top-level keys: `success, token, status, is_paid, is_expired, amount, amount_formatted, currency, order_id, sub_merchant_id, ryft_session_id, expires_at, remaining_seconds, paid_at`
- FR-28: Status presentation uses color-coded pills consistent with existing app conventions:
  - `paid` → success-green pill text: **Paid £amount_formatted** with a `paid_at` subtitle (local timezone) if present
  - `pending` → warning-yellow pill: **Pending · remaining MM:SS** using `remaining_seconds`
  - `expired` → danger-red pill: **Expired**
  - Unknown status → muted info pill: **Status: X**
- FR-29: Check Status must never silently swallow API errors. If the GET returns non-2xx the cashier sees the HTTP code + any readable message in the dialog.

### 5.8 Cancel Link
- FR-30: Success overlay and each Recent links row expose a **Cancel Link** action for any link whose status is currently `pending`; it is disabled/grayed out for `paid` or `expired`.
- FR-31: Cancel Link calls `POST https://checkout.joopay.co.uk/api/v1/pay-by-link/{token}/cancel` with `Accept: application/json`.
- FR-32: On a 2xx response with `success==true` → show a success snack *"Link cancelled (token …)"* and update the in-memory / cached status for that row.
- FR-33: On failure, surface the endpoint message if parseable; otherwise show HTTP status and first 120 chars of body. Never "Unknown error".

### 5.9 Expiry countdown
- FR-34: Anywhere a pending link is shown (success overlay, recent rows), a countdown timer ticks each second from the server-returned `remaining_seconds` OR calculates from `expires_at` (use whichever exists; prefer `expires_at` to avoid drift if the app suspends). If remaining drops to 0 → auto-mark UI row as `expired` without waiting for the next status API call.

### 5.10 Copy / Share / Open in browser
- FR-35: The success overlay must offer:
  - **Copy link** → copies `payment_url` to the Android clipboard and shows *"Link copied to clipboard"* toast.
  - **Share link** → launches system share sheet via `Share.share(payment_url, subject: Payment request from <merchant>)`.
  - **Open link** → opens `payment_url` via `url_launcher` in the device browser or custom tab (if available; if not installed degrade gracefully and fall back to Copy link with explanation snack).

## 6 Non-functional Requirements
- NFR-1: **Keypad input responsiveness** — no rebuild jank on digit taps. At most 1 frame of latency on the Sunmi V3 (720×1504).
- NFR-2: **No duplicate API calls**:
  - Generate Link is guarded (`isGenerating`) so a double-tap cannot produce two tokens for the same amount submit.
  - Cancel Link and Check Status are also disabled while their request is in flight.
- NFR-3: **Dialog layout safety on Sunmi V3**: every form (Email, SMS, Success, Status, Cancel) is wrapped in `SingleChildScrollView` + `StatefulBuilder` where needed, and buttons are inside the scroll content (never an `AlertDialog.actions` fixed row) to avoid `RenderFlex overflow` when the IME is open.
- NFR-4: **Secrets / credentials**:
  - `sdk_key` in SharedPreferences is only ever displayed in redacted form in logs (first 4, last 4). Never log the full `X-API-KEY` header value.
  - `joopay_account_id` is safe to show in a debug log.
- NFR-5: **Persistence volume**: recent links cache is capped at 20 rows, new inserts evict the oldest insert. Cache survives logout? — it must be **cleared on Logout** (alongside `access_token` and `joopay_merchant_session_v1`).
- NFR-6: **Timeouts**: every HTTP call gets `timeout(const Duration(seconds: 15))`.
- NFR-7: **Fallback behavior**: if the cashier never navigates away (old session JSON, no `sdk_key`), the Email/SMS buttons are visible but tapping them immediately surfaces the *"SDK key missing…"* dialog without executing a network call.

## 7 Constraints / Dependencies / Assumptions

### 7.1 Constraints
- C-1: `sub_merchant_id` MUST come from the logged-in merchant's session (Joopay account id). Hardcoded fallback IDs are forbidden in the production generate-link payload.
- C-2: The JOO SDK endpoints (`index.php/api/email`, `index.php/api/sms`) use exactly the headers and body keys the user provided. No `Authorization: Bearer` header. Only `X-API-KEY` + `Content-Type: application/json`.
- C-3: The 10-minute strict expiry is enforced server-side. Client countdown is a display convenience; final status authority is the GET `/api/v1/pay-by-link/{token}` endpoint.
- C-4: All Pay By Link screens reuse the existing theme/gradients (`AppColors`, `AppGradients`, `GradientElevatedButton`, `GradientBackground`, `GradientText`) exactly — no new palette.

### 7.2 Dependencies
- D-1: Existing `JoopayAuthService` model/session persistence (must add `sdk_key`).
- D-2: Existing `SharedPreferences` (app-start prefs bootstrap in `main.dart`).
- D-3: Existing `SettingsScreen.readMaxAmountGbp()` for the amount cap.
- D-4: Existing `package:http` as `http` (already used widely).
- D-5: `package:share_plus` (already imported in `pay_screen.dart`) for system Share link.
- D-6: `package:url_launcher` (add if missing) for Open link; if unavailable at compile, provide a Copy-link fallback.
- D-7: Flutter built-in `Clipboard` + `SystemChannels` for Copy link (no plugin needed).
- D-8: Play signing / keystore / `build.gradle.kts` are unchanged.

### 7.3 Assumptions
- A-1: The Pay By Link endpoints (`checkout.joopay.co.uk/api/v1/pay-by-link*`) do not require an Authorization header. User's cURL sample uses only `Content-Type` + `Accept`.
- A-2: The "order_id" uniqueness guarantee can be achieved client-side with timestamp + random 4 chars, or if the server rejects a duplicate, we retry once with a new suffix before failing.
- A-3: Email/SMS delivery reporting is out-of-scope; we only care about HTTP success/error of the SDK endpoints.
- A-4: A single merchant identity is active at any time (no multi-merchant switch in the same session).
- A-5: The current `sdk_key` production value `Ap_NXttRXbiRWfBeFb+i7zf0oNCGua1wzn0Y78D8FY` in the user prompt is treated as an example only; the real value MUST come from the login response `data.merchant.sdk_key` and must NOT be hardcoded as a constant anywhere.

## 8 Open Questions (resolved by assumptions above)
- Q1: Which exact menu locations should contain Pay By Link? → **A1**: *Both* `EvoHome` menu AND `PayScreen._MenuOverlay`, positioned as the second tile (directly after Sale).
- Q2: Does the cancel endpoint expect a body? → Joopay docs sample for cancel shows POST no body; we'll send empty body and handle 2xx/errors.
- Q3: Recent links survive app restarts? → Yes (20-row SharedPreferences cache), but cleared on Logout.
- Q4: SMS message length limits? → We generate one short line and leave splitting to the SMS gateway. If it exceeds 160 chars for the default message, truncate merchant_name first. User can shorten if gateway complains. (Cashier cannot edit the SMS body; we use the fixed template. This matches the user's request: *"the message i need to share the payment link"*.)

## 9 Acceptance Criteria

| ID | Type | Statement | Evidence |
|---|---|---|---|
| AC-1 | rule | Menu items labelled `Pay By Link` appear as second item in `EvoHome._MenuOverlay` and in `PayScreen._MenuOverlay`, immediately below `Sale`. | Tap menu on home and on Sale screen; inspect item order and icon. |
| AC-2 | rule | Tapping Pay By Link pushes `PayByLinkScreen`. Back button returns to the prior screen without logging out. | Navigate → tap system back / app bar back → confirm return. |
| AC-3 | rule | `PayByLinkScreen` amount display formats pence as `£NNN.NN` with same keypad layout as `PayScreen`; max amount guard prevents submission above the stored Settings max. | Tap 1, 0, 0, 0, 0 on a 100 GBP max; confirm exceeds-max popup; cannot click Pay By Link. |
| AC-4 | rule | Pay By Link submit calls `POST /api/v1/pay-by-link` with the session `joopayAccountId` as `sub_merchant_id` (network-visible payload) and returns a token/url. | Run app with a request logger or inspect HTTP logs; confirm body keys. |
| AC-5 | rule | Success overlay displays copyable `payment_url` and countdown from `expires_in_seconds` / `expires_at` that decrements each second. | Generate link → wait 5s → countdown decreased by 5. |
| AC-6 | rule | Email form → valid email & submit → network call `POST https://justorderonline.uk/index.php/api/email` with `X-API-KEY: <session.sdkKey>` header and body `{to, to_name, from, subject, body}`. Body contains the provided HTML template adapted with a clickable CTA `href=<payment_url>`. | Intercept payload; confirm headers and body keys; open HTML and click CTA. |
| AC-7 | rule | SMS form → valid phone → network call `POST /index.php/api/sms` with correct headers and body keys; `message` contains payment_url. | Intercept payload; confirm keys; message contains raw URL. |
| AC-8 | rule | For a link with status `pending`: Check Status updates row pills correctly; Cancel Link calls `POST {token}/cancel` 2xx + success snack → row no longer shows Cancel. | Use a test token; Check Status (pending) → Cancel → Check Status again (expired/cancelled). |
| AC-9 | rule | For a `paid` status link: Check Status shows green Paid pill with amount + `paid_at`. | Use a paid token → Check Status → confirm pill color + fields. |
| AC-10 | rule | When session has no `sdkKey` (legacy persisted JSON or logout state), Email/SMS buttons immediately show *"SDK key missing from login session. Please log out and back in."* and never make a network call. | Manually edit the cached session JSON to omit sdkKey → relaunch → confirm dialog. |
| AC-11 | rubric | Dialog layout fidelity on Sunmi V3: no `RenderFlex overflow` with the IME visible for Email/SMS/Success/Status/Cancel dialogs. Scale: 0=crash/overflow visible, 1=minor padding issue, 2=perfect layout + scroll. Threshold ≥1. | Open each dialog, open the on-screen keypad, scroll up/down, inspect debug console for overflow warnings. |
| AC-12 | rubric | Overall cashier-journey clarity: from menu → generate link → send email/sms → check status has zero ambiguity. Scale 0–2. Threshold ≥2. | Heuristic: a new operator can generate, email, and check a link without asking for help. |
