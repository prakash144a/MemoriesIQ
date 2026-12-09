# Releasing MemoriesIQ to Google Play and the App Store

Everything needed to publish the Android and iOS apps: which accounts to buy, what is already in
the repository, what still has to be built, and the answers the store forms will ask for.
Checked against the code on 2026-12-08.

## 1. Accounts — do this first, it is the slowest part

Publish under **NativeMinds AI Solutions LLC**, not as an individual. Both stores show the
developer name on the listing, and an organization account avoids Google's testing gate below.

| | Google Play Console | Apple Developer Program |
|---|---|---|
| Cost | US$25, once | US$99 a year |
| Enroll as | Organization | Organization |
| Needs | D-U-N-S number, website, contact email and phone | D-U-N-S number, legal entity name exactly as registered, website on your own domain, authority to bind the LLC |
| Verification | Identity and organization checks, typically days | Apple calls to verify, typically days to two weeks |

- **Get the D-U-N-S number now.** It is free from Dun & Bradstreet (Apple has a lookup and
  request page for developers) but can take up to about 30 days, and both stores need it. The
  legal name on it must match the LLC's registration exactly: **NativeMinds AI Solutions LLC**
  (capital S in "Solutions", confirmed 2026-12-08). Use exactly this spelling on the D-U-N-S
  request and on both developer accounts.
- Use an address on `nativemindsai.com` (for example `info@nativemindsai.com`) as the developer
  contact. Apple checks that the website belongs to the organization.
- **Why organization on Google matters:** a *personal* Play account created after November 2023
  must run a closed test with at least 12 testers for 14 days in a row before it may publish to
  production. Organization accounts are exempt.

## 2. Already done in the repository

**Android**
- Application id `com.memoriesiq.app`, label "MemoriesIQ", the launcher icon, target SDK from
  Flutter (36), microphone and internet permissions only.
- **Release signing.** An upload key was generated on 2026-12-08:
  - keystore `C:\Users\praka\.memoriesiq-keys\memoriesiq-upload.jks` (alias `upload`),
    outside the repository;
  - its passwords are in `app/android/key.properties`, which is gitignored;
  - certificate SHA-256 `0A:41:E2:02:19:74:4B:B5:82:73:9B:18:FD:B0:3A:1C:40:F2:19:8D:31:B2:37:53:79:79:52:6E:C6:68:89:A4`.

  **Back up both files somewhere safe and private** (a password manager holds both). With Play
  App Signing, Google keeps the real signing key and this is only the upload key, so a lost one
  can be reset through Play support — but that takes days.
- A signed release bundle builds (53.6 MB, `app/build/app/outputs/bundle/release/app-release.aab`).
- Version `1.0.0+1` in `app/pubspec.yaml`.

**iOS**
- The `app/ios` project now exists: bundle id `com.memoriesiq.app`, display name "MemoriesIQ",
  minimum iOS 13, the microphone permission text, and `ITSAppUsesNonExemptEncryption = NO`
  (the app only uses standard HTTPS, so no export-compliance paperwork).
- The iOS app is registered in Firebase (`memoriesiq-prod`) and wired into
  `app/lib/firebase_options.dart`.
- The app icon set is generated from the same source as every other icon
  (`tools/branding/generate_icons.py`), square and without an alpha channel, as App Store
  Connect requires.
- CI has an `ios` job on a macOS runner that runs `flutter build ios --no-codesign`, so every
  change proves the iOS project still compiles. **It has not run yet** — nothing here has been
  built for iOS on a Mac.

**Both**
- Production settings for store builds are in `app/config/production.json` (API URL and the
  version reported to the backend). Keep `APP_VERSION` in step with `version:` in `pubspec.yaml`.
- Account deletion from inside the app (both stores require it), and the web page Play requires
  for deletion without the app: `site/delete-account.html` — **not deployed yet**.
- The privacy policy was corrected on 2026-12-08 to match what the app collects (it still
  described the old anonymous sign-in, and was missing typed memories, journals and recall
  conversations) — **not deployed yet**, and still awaiting the lawyer's review.
- A 512×512 Play listing icon: `tools/branding/store/play-icon-512.png`.
- **AI consent.** After sign-in, before anything can be recorded, the app explains that memories
  and questions go to Google's Gemini AI and asks for permission (Apple guideline 5.1.2(i)).
  Declining signs out. Asked once per person per device, and again if `AiConsentStore.version`
  is raised.
- **Privacy Policy and Terms in Settings**, opening in the browser (Google Play wants the policy
  reachable inside the app, not only at sign-in).

## 3. Still to do before the first submission

1. **A sign-in for the store reviewers.** Both reviews sign in, and MemoriesIQ only signs in
   with a code emailed to the person — a reviewer cannot receive it. Two options:
   - a dedicated review account whose email accepts one fixed code, set as a secret on Cloud
     Run and allowed for that one address only (a small backend change; recommended), or
   - giving the reviewers the login to a mailbox that receives the code (no code change, but
     reviewers often will not open a separate mailbox).
   Either way, put a few sample memories in the review account so the app is not empty.
2. **An iOS build that can be uploaded.** There is no Mac here, so it has to be built in the
   cloud: GitHub Actions on macOS (free for this public repository) with an App Store Connect
   API key, or Codemagic. Needs the Apple account first, then a distribution certificate and
   provisioning profile for `com.memoriesiq.app`.
3. **Test on a real iPhone through TestFlight.** The app has never run on iOS. Recording
   (`record`), playback (`audioplayers`) and the live voice stream (`flutter_pcm_sound`) all
   depend on the iOS audio session, which is the part most likely to need work.
4. **A Play internal test first.** Upload the bundle to an internal testing track, install it
   from Play on a phone, and record, recall and sign in once before going to production.
5. **Deploy the site** (`site/privacy.html`, `site/delete-account.html`).
6. **Screenshots and graphics** (section 5).
7. **Lawyer's sign-off** on the terms and the corrected privacy policy (already a milestone).
8. **Restrict the Firebase API keys** for Android and iOS to the app's package and bundle id in
   the Google Cloud console.

Not needed for launch, but decided by store rules:
- **Selling premium in the app** must go through Google Play Billing and Apple in-app purchase
  (both take 15% under their small-business programs). Until that exists, premium stays
  admin-granted and the app must not show prices or point to paying elsewhere.
- **Ads (Phase 5)** will need the AdMob SDK, a consent prompt where required, Apple's App
  Tracking Transparency prompt on iOS if ads are personalized, and new answers to the data forms
  below.
- **Sign in with Apple** is only required when an app offers third-party sign-in (Google,
  Facebook…). MemoriesIQ signs in with email, so it is not required.

## 4. Listing copy (drafts)

- **App name:** MemoriesIQ
- **iOS subtitle** (30 characters max): `Your life, remembered by voice`
- **Play short description** (80 max): `Record life's moments by voice, then ask an AI about anything you remember.`
- **Category:** Lifestyle (alternative: Productivity)
- **Support URL:** `https://memoriesiq.nativemindsai.com` · **Privacy policy:**
  `https://memoriesiq.nativemindsai.com/privacy.html` · **Account deletion:**
  `https://memoriesiq.nativemindsai.com/delete-account.html`
- **iOS keywords** (100 max): `memory,journal,diary,voice,recorder,AI,life,moments,remember,family,notes,reflection`

**Full description:**

> MemoriesIQ keeps the moments of your life in your own voice — and lets you ask about them
> later.
>
> Record a moment as it happens, or write it down. MemoriesIQ transcribes it, gives it a title
> and a summary, and keeps it on its day. Back-date a memory to any day you want to remember.
>
> Then ask. "When did we first visit the lake?" "What did Dad say at my graduation?" Type your
> question or talk to MemoriesIQ out loud, and it answers from your own memories, pointing you to
> the ones it used.
>
> - Record by voice or type a memory
> - Ask questions about your past, by text or in a spoken conversation
> - On This Day brings back what happened on this date in past years
> - Journals keep related memories together, and recall can search just one
> - Calendar view of every day you recorded
> - Speak in your own language — memories and questions work across languages
>
> Your memories are private. They are encrypted, never sold, never used for advertising, and
> never used to train AI models. Delete a memory, or your whole account, at any time from the
> app.

## 5. Screenshots and graphics

| | Google Play | App Store |
|---|---|---|
| App icon | 512×512 PNG — done | taken from the build — done |
| Feature graphic | 1024×500, required | — |
| Phone screenshots | 2–8, 16:9 or 9:16, at least 1080 px on the short side recommended | 6.9" iPhone (1320×2868 or 1290×2796), required; smaller sizes scale from it |
| Tablet screenshots | optional | 13" iPad (2064×2752), required because the app runs on iPad |

Good screens to show: Home with On This Day, recording a memory, a recall answer citing memories,
the voice conversation, Calendar, Journals. They can be captured from the Android emulator and,
once it builds, the iOS simulator in CI; a sample account with realistic memories makes them read
well. If iPad support is not wanted at launch, set the iOS target to iPhone only and the iPad
screenshots are no longer required.

## 6. Data forms

Both forms ask what the app collects. The answers below follow the code and the corrected privacy
policy; nothing is shared with third parties for their own use (Google Cloud and Azure act as
processors, which the forms do not count as sharing), nothing is used for tracking or
advertising, everything is encrypted in transit, and users can delete their data.

**Google Play — Data safety**

| Data type | Collected | Purpose | Required? |
|---|---|---|---|
| Personal info → Email address | Yes | Account management, app functionality | Required |
| Personal info → Name (preferred name) | Yes | App functionality | Optional |
| Audio → Voice or sound recordings | Yes | App functionality | Optional (typing also works) |
| App activity → Other user-generated content (typed memories, journals, recall questions) | Yes | App functionality | Optional |
| App activity → App interactions (daily activity counters) | Yes | Analytics, account management | Required |
| App info and performance → Diagnostics (problem reports the user sends) | Yes | App functionality | Optional |
| Device or other IDs (random install id, not a hardware id) | Yes | Account management, fraud prevention | Required |
| Location, contacts, photos, financial info, advertising id | No | | |

The data is stored, not processed only ephemerally. Encrypted in transit: yes. Deletion: users
can delete in the app and through the web page.

**App Store — App Privacy** (all "linked to the user", none "used to track"):
Contact Info → Email Address, Name · User Content → Audio Data, Other User Content ·
Identifiers → User ID, Device ID · Usage Data → Product Interaction · Diagnostics → Other
Diagnostic Data.

**Content rating:** answer the questionnaires honestly; the app has no violence, sexual content,
gambling or purchases. Both forms now ask about AI-generated content and user-generated content —
answers are AI-generated text answers from the user's own memories, and user content is not shared
with other users (this changes when sharing ships, Phase 5).

## 7. Building a release

**Android** (from `app/`, on the machine with `key.properties`):

```bash
flutter build appbundle --release --dart-define-from-file=config/production.json
# → build/app/outputs/bundle/release/app-release.aab
```

Bump `version:` in `pubspec.yaml` (the number after `+` must go up on every upload) and
`APP_VERSION` in `config/production.json` together.

**iOS:** through CI once the Apple account exists (section 3, item 2). Locally on a Mac it would be
`flutter build ipa --release --dart-define-from-file=config/production.json`.
