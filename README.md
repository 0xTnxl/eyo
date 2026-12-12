# Eyo

Flutter Android demo of the Eyo hybrid contactless and digital payment platform. It shows the core flow with test money: sending transfers, issuing NFC cards, and taking offline payments by NFC card.

Design: black and white minimal fintech style, black balance cards, a black NFC card illustration, PIN keypads, green success checks.

## What is in the app

- Onboarding with a local 4 digit PIN, sign in and register
- Wallet home with wallet balance and offline purse balance
- Send money: recipient lookup by phone, amount, PIN confirmation, idempotency key per attempt
- Fund wallet (opens the checkout URL) or add test money in demo mode
- Issue NFC card: tap a blank card, read its UID, assign it, load a starting offline balance
- Offline payments: merchant enters an amount, customer taps the card and the customer's per-card PIN is confirmed (set when the card is issued; stored only as a salted PBKDF2 hash), the card purse is debited locally and the transaction is queued
- Sync: registers the device and posts queued transactions, automatically when connectivity returns
- Card readers: phone NFC or ACR122U over USB host, chosen in Profile

API base URL: `https://fincore.mhetlabs.com` (Bearer JWT). Endpoints used: `/api/auth/*`, `/api/wallet-accounts`, `/api/transfers/*`, `/api/card-assignments/*`, `/api/wallet-funding/initialize`, `/offline/devices/register`, `/offline/reconcile`.

## Setup

```
flutter pub get
flutter analyze
flutter test
flutter run            # on a connected Android device
```

Requires Flutter (stable) and the Android SDK. minSdk is 23.

## Download the APK from CI

Every push runs `.github/workflows/build-apk.yml`. Open the run in the GitHub Actions tab and download the `eyo-apk` artifact (`app-release.apk`). The release build is signed with the debug key so it installs for demos. It is not suitable for the Play Store.

## Card readers

### Phone NFC
Choose "Phone NFC" in Profile. Hold the card against the back of the phone. Cards are identified by UID. Writing the balance to the card works only for MIFARE Classic cards on phones with NXP NFC chips. Otherwise the balance is kept in the device ledger.

### ACR122U over USB
1. Connect the reader with a USB OTG cable. Use a phone that supports USB host.
2. Choose "ACR122U USB" in Profile. Android shows a USB permission prompt the first time. Accept it.
3. Place a MIFARE Classic card on the reader and scan. The app reads the UID with `FF CA 00 00 00` and reads or writes block 4 using `FF 82`, `FF 86`, `FF B0`, `FF D6` with the default key A (`FFFFFFFFFFFF`).

The reader is matched by vendor `0x072F` and product `0x2200`. Plugging it in can also launch the app. See `android/app/src/main/kotlin/com/mhetlabs/eyo/Acr122uPlugin.kt`.

## Demo script

1. Open the app, tap Get started, create a PIN.
2. Leave Demo mode on (test money). Create an account and sign in. For the live API, turn Demo mode off before registering.
3. Home shows the wallet balance. Tap Add test money to top up.
4. Tap Issue card, scan a blank card (or use the simulated card in demo mode), set a starting offline balance and a 4 digit customer card PIN, and issue it.
5. Tap Send money, enter a phone number, find the recipient, enter an amount, confirm with the PIN, see the green check.
6. Turn on airplane mode. Tap Offline pay, enter an amount, charge the card (tap or pick the simulated card), enter the card's customer PIN. The card balance drops and the payment is queued.
7. Turn the network back on. The app syncs automatically, or open Sync and tap Sync now. Queued items change to Synced.

## Security notes

- The app PIN and each card PIN are stored as salted PBKDF2-HMAC-SHA256 hashes (random per-record salt) in secure storage. After 5 wrong attempts the PIN locks for 30 seconds, doubling every further 5 failures up to 15 minutes. The counter survives restarts.
- A 401 from the server clears the session and returns to sign-in with a message.
- The device ledger is the authority. If a card write fails, the card is flagged and listed under Offline sync with an "Update card" action that rewrites it from the ledger.

## Known limitations

- The `/offline/reconcile` schema is not documented. The payload is tolerant (several field aliases) and failures keep the queue for retry.
- Card balance integrity uses a simple checksum and the default MIFARE key. It is a demo, not a secure element design. Production needs per-card keys, signed records and server-side limits.
- Register and login field names are inferred. Card assignment needs a super admin, so a 403 falls back to local issuing.
- Demo mode keeps balances on the device only.
- Android only. The Android SDK was not available in the authoring sandbox, so the APK is built by CI.
