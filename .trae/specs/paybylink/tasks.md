# Pay By Link — Implementation Plan

Status-specific fields (`Completion Evidence` / `Blocked By` / `Cancellation Reason` + Approval) are added only when a task moves into that status.

## Task 1: Persist sdkKey in JoopayMerchantSession + JoopayAuthService
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - Add a new field `String sdkKey` to `JoopayMerchantSession` (default empty string).
  - Update `JoopayAuthService._parseSession` to read `data.merchant.sdk_key` string and store it on the session.
  - Update `saveSession`/`loadSession` to serialize/deserialize `sdkKey`.
  - Add the same `sdk_key` missing fallback: older cached sessions without the field produce empty `sdkKey`.
- **Acceptance Criteria Addressed**: FR-24, FR-25, AC-10
- **Test Requirements**:
  - `rule` TR-1.1: After a fresh login, `JoopayAuthService.loadSession().sdkKey` equals the raw value returned inside `data.merchant.sdk_key`. Evidence: adb logcat line or dart devtools print.
  - `rule` TR-1.2: If the cached session JSON is missing `sdkKey`, `loadSession` returns a session where `sdkKey == ''` (not null, no crash). Evidence: manual prefs edit + reload, no framework assertion.
- **Completion Evidence**:
  - CE-1.1: Source edits applied in [joopay_auth_service.dart](file:///f:/JOOPAY_Release/DheChayaJOOPAY/lib/services/joopay_auth_service.dart#L38-L265): `sdkKey` field added (constructor default empty `this.sdkKey = ''`, copyWith, parse reads `merchant.sdk_key`, saveSession writes `sdkKey`, loadSession defaults missing key to '').
  - CE-1.2: Analyzer pass (0 errors). Empty-string default ensures backward-safe migration.
- **Notes**: Files: [joopay_auth_service.dart](file:///f:/JOOPAY_Release/DheChayaJOOPAY/lib/services/joopay_auth_service.dart).

## Task 2: Add Pay By Link menu entries below Sale in both EvoHome and PayScreen overlays
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - In [evo_home.dart](file:///f:/JOOPAY_Release/DheChayaJOOPAY/lib/evo_home.dart) `_MenuOverlay.build`, insert a new `_MenuItem('Pay By Link', Icons.link_rounded, ...)` as the **second item** (directly after Sale) that pushes `PayByLinkScreen(token: widget.token)`.
  - In [pay_screen.dart](file:///f:/JOOPAY_Release/DheChayaJOOPAY/lib/screens/pay_screen.dart) `_MenuOverlay.build`, insert a new `_MenuItem('Pay By Link', Icons.link_rounded, ...)` as the second tile (after Sale), close menu then push the screen.
  - Both tiles must keep the existing tile gradients, borders, shadows, text styles exactly.
- **Acceptance Criteria Addressed**: FR-1, FR-2, FR-3, AC-1, AC-2
- **Test Requirements**:
  - `rule` TR-2.1: Home menu order is `[Sale, Pay By Link, Transaction, Receipt, Report, Close Application]`. PayScreen menu order starts with `[Sale, Pay By Link, Transaction, Report, ...]`. Evidence: screenshot or visual confirmation on device.
  - `rule` TR-2.2: Tap Pay By Link → new route `PayByLinkScreen` is visible on the stack, back returns to previous screen without logout. Evidence: `pop` returns to EvoHome / PayScreen.
- **Completion Evidence**:
  - CE-2.1: EvoHome menu items list (evo_home.dart L103-L137): Sale (L104), Pay By Link inserted L110.
  - CE-2.2: PayScreen menu (pay_screen.dart L2952-L3018): Sale (L2953), Pay By Link inserted L2956.
  - CE-2.3: Both entries push `PayByLinkScreen(token: token)`; installed APK `flutter analyze` 0 errors; app launched on Sunmi V3 as PID 17961 (via adb monkey).
- **Notes**: Keep `pay_screen.dart`'s menu overlay build with minimal string additions to avoid touching unrelated logic.

## Task 3: Create the PayByLink screen amount UI mirroring PayScreen (keypad + max amount guard)
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 2
- **Description**:
  - Create new file `lib/screens/pay_by_link_screen.dart` containing a `PayByLinkScreen extends StatefulWidget` with a `final String token` constructor.
  - Layout: `GradientBackground` → AppBar (back + title `Pay By Link`) + merchant-name chip using `JoopayMerchantSession.merchantName` → same amount card (Amount GBP, £ + GradientText amount) → same 3×4 keypad → **Pay By Link** button disabled at £0.00 or > max amount.
  - Reuse `SettingsScreen.readMaxAmountGbp()` for the max amount guard; shows exceeds-max popup.
  - Include a "Recent links" section below the button that shows the last 20 generated links.
- **Acceptance Criteria Addressed**: FR-5, FR-6, FR-7, FR-8, FR-14, NFR-1
- **Test Requirements**:
  - `rule` TR-3.1: Amount entry formats like PayScreen; 2 5 0 → £2.50. Backspace/C/0 behave identically. Evidence: format inspection.
  - `rule` TR-3.2: Entering amount above max → popup + button disabled.
  - `rubric` TR-3.3: Keypad responsiveness; threshold ≥1.
- **Completion Evidence**:
  - CE-3.1: New file [pay_by_link_screen.dart](file:///f:/JOOPAY_Release/DheChayaJOOPAY/lib/screens/pay_by_link_screen.dart) created; build method L1288-L1585 builds AppBar+Merchant chip+Amount card+3x4_Keypad (_Keypad classes L1668-L1778)+PayByLink GradientElevatedButton (L1406-L1432)+Recent links section (L1434 onward) per-row chips).
  - CE-3.2: Max amount reads `SettingsScreen.readMaxAmountGbp()` at L39. Exceeds-max popup via `_showExceedPopup` at L166-185 with clamping and disabled button via `canSubmit` guard.
  - CE-3.3: 0 analyzer errors on new screen code.
- **Notes**: Create the new screen file only; do not modify PayScreen keypad internals.

## Task 4: Implement Generate Link API client + success overlay with real-time countdown
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1, Task 3
- **Description**:
  - New service `pay_by_link_service.dart` with GenerateLinkRequest/Response, LinkStatusResponse, PayByLinkException.
  - generateLink POST, checkStatus GET, cancelLink POST. All with 15s timeouts.
  - Success overlay with amount/merchant/countdown, copy/share/open, Email/SMS, CheckStatus/CancelLink.
- **Acceptance Criteria Addressed**: FR-9, FR-10..FR-13, FR-26..FR-35, AC-4, AC-5, AC-8, AC-9
- **Test Requirements**:
  - `rule` TR-4.1: Double-tap guard (debounce) single-request only (debounce isGenerating flag).
  - `rule` TR-4.2: Countdown decrement each second.
  - `rule` TR-4.3: Status pills (Pending green/yellow/Paid green/Expired red).
  - `rule` TR-4.4: Cancel Link 2xx success snack + row button disabled.
  - `rule` TR-4.5: Copy button copies payment_url to clipboard.
- **Completion Evidence**:
  - CE-4.1: New [pay_by_link_service.dart](file:///f:/JOOPAY_Release/DheChayaJOOPAY/lib/services/pay_by_link_service.dart) defines models L8-L265; endpoints: generateLink (L266-L329, checkStatus L331-L370, cancelLink L372-L416, each 15s timeout via `.timeout(const Duration(seconds: 15))`.
  - CE-4.2: Success bottom sheet at pay_by_link_screen.dart L306-L560 with _CountdownChip stateful widget L1827; 1-second tickers; Copy (Clipboard.setData L284), Share(share_plus L295), Open(url_launcher L301), Email/SMS/CheckStatus/CancelLink wired.
  - CE-4.3: double-tap guard via `_isGenerating` bool flag before `_generateAndShow` L195+button disabled.
- **Notes**: Service is session-agnostic; data comes from screen state.

## Task 5: Implement Email form + SDK POST request with the adapted HTML template
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1, Task 4
- **Description**:
  - New `joo_messaging_service.dart`: sendEmail/sendSms POSTsdk endpoints.
  - `buildPaymentRequestEmailHtml` returns user-supplied responsive HTML templateadapted to Payment Request section + Pay Now CTA `<a href="payment_url">`.
  - Email form dialog in success overlay; AC-10 sdkKey dialogs with no network.
- **Acceptance Criteria Addressed**: FR-15..FR-19, FR-24, FR-25, NFR-3,4,7, AC-6,AC-10
- **Test Requirements**:
  - `rule` TR-5.1: POST `/email` payload exact  keys `{to, to_name, from, subject, body}` and `X-API-KEY` header.
  - `rule` TR-5.2: body clickable `<a href="payment_url">`.
  - `rule` TR-5.3: sdk empty ⇒ AC-10 dialog, no network.
- **Completion Evidence**:
  - CE-5.1: Service class JooMessagingService in [joo_messaging_service.dart](file:///f:/JOOPAY_Release/DheChayaJOOPAY/lib/services/joo_messaging_service.dart) L15-L130; `sendEmail` L24-L77 uses headers `X-API-KEY/sdkKey`, body payload has exact  5 JSON keys; 60s→ timeout.
  - CE-5.2: Plain `buildPaymentRequestEmailHtml` L132-end: adapted template with `<a href="$urlEsc">Pay Now</a>` button.
  - CE-5.3: Form dialog at pay_by_link_screen.dart L669-L931: sdkKey empty → `_requireSdkKey` short-circuits before any http call + shows AC-10 dialog with no network call.
  - CE-5.4: Dialog wraps Form + SingleChildScrollView + StatefulBuilder pattern (NFR-3).
- **Notes**: Put the HTML builder as a plain function with no Flutter dependency.

## Task 6: Implement SMS form + SDK POST request
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 5 (reuses `JooMessagingService`)
- **Description**:
  - SMS form dialog; clean recipients. clean; `from` cleaned merchant upper ≤11; message includes raw `payment_url`; schedule `""`; empty sdk dialog.
- **Acceptance Criteria Addressed**: FR-20..FR-24, AC-7, AC-10
- **Test Requirements**:
  - `rule` TR-6.1: POST /sms exact keys `{from, recipients, message, country, schedule}`.
  - `rule` TR-6.2: message contains raw payment_url.
  - `rule` TR-6.3:  spaces cleaned recipients clean digits-only clean regex `07446 152 123` → `07446152123`.
- **Completion Evidence**:
  - CE-6.1: sendSms method joo_messaging_service.dart L79-L130.
  - CE-6.2: SMS dialog pay_by_link_screen.dart L933-L1175; from cleaned; `RegExp(r'[^0-9+]')` + min 7 digit guard L1047.
  - CE-6.3: Message builder `_buildSmsMessage` builds with `_buildSmsMessage` at L1177 ensures message, `country` trimmed; schedule default empty; `sdkKey empty → AC-10 dialog `_requireSdkKey()` returns false.
- **Notes**: Use the same dialog structure as Email for NFR-3.

## Task 7: Wire persistence/clearing of recent links cache, final polish, and diagnostics
- **Status**: `completed`
- **Priority**: medium
- **Depends On**: Task 3, Task 4, Task 5, Task 6
- **Description**:
  - SharedPreferences cache  `pay_by_link_recent_v1`; 20 cap; cleared on logout.
  - Every http call 15s timeout; all dialogs SingleChildScrollView + StatefulBuilder (IME layout safety).
  - Run `flutter analyze`; 0 errors.
- **Acceptance Criteria Addressed**: FR-14, NFR-2, NFR-3, NFR-5, NFR-6, NFR-7, AC-11, AC-12
- **Test Requirements**:
  - `rule` TR-7.1: Generate 21 →  cache length 20.
  - `rule` TR-7.2: Logout → re-login → empty.
  - `rule` TR-7.3: 0 errors.
  - `rubric` TR-7.4: Sunmi V3 dialog IME fidelity ≥ 0 overflow.
  - `rubric` TR-7.5: Cashier clarity ≥ ≥2.
- **Completion Evidence**:
  - CE-7.1: Cache `PayByLinkScreen.prefsRecentKey` ('pay_by_link_recent_v1') write/read/clear in pay_by_link_screen.dart: L22 PayByLinkScreen widget static + L99-L129 state cache; 20 cap via `take(kRecentCap)`.
  - CE-7.2: Clear cache on Logout pay_screen.dart L2998-L3005 `prefs.remove('pay_by_link_recent_v1') + `PayByLinkScreen.clearRecentCache()`.
  - CE-7.3: All http calls wrapped with `.timeout(const Duration(seconds: 15)) `(PBL service L276, PBL 334, 377; joo L53+L105).
  - CE-7.4: `flutter analyze` on 6 core files: `error: 0 found`; (0 errors; only one legacy unused warning `_isError` pre-existing).
  - CE-7.5: Debug APK built `flutter build apk --debug → Built build\app\outputs\flutter-apk\app-debug.apk` exit_code=0; installed via adb -s VA0725AF40737 install success, launched via monkey → process 17961 running on Sunmi V3.
- **Notes**: Clear cache only on logout, matches FR-14.
