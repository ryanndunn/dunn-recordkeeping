# Google Cloud setup on the business account

**Why:** today the app's Google Cloud project belongs to the personal Gmail. That includes the sign-in IDs, the Maps key and the billing. This guide makes a new project owned by the **business account**, so the business owns its own setup and pays its own (small) Maps bill.

**Time:** about 30 minutes, then Claude rebuilds the apps.

Do every step in a browser **signed in as the business account**. Check the account picture in the top-right corner of the Cloud console before each part.

> The business account is a plain **@gmail.com**, so step 4 uses **External**, with the business account as a test user and then **Publish app**.

---

## 1. Create the project

- [x] Go to <https://console.cloud.google.com/>, signed in as the business account. Accept the terms if it's your first time.
- [x] Use the project picker in the top bar → **New project**.
  - **Name:** `Dunn Record Keeping`
  - **Organization:** leave as shown.
  - **Create**.
- [x] Make sure the project picker now shows **Dunn Record Keeping** before going on.

## 2. Billing (needed for Maps)

Google Maps (driving distances and address search) needs a billing account. The app's use stays well inside Google's free monthly allowance.

- [x] Menu ☰ → **Billing** → **Link a billing account**, or create one with the business card.
- [x] **Billing → Budgets & alerts → Create budget**: $5 a month, with email alerts. You'll hear about it if usage ever goes up. A budget only warns, it doesn't stop spending. The daily caps in step 3 do that.

> **Did setting up billing create an organization and another project?** That can happen. Use the project inside the organization, as below. An organization doesn't make **Internal** work, though: Internal only lets in accounts on a company domain (Google Workspace). The business account is an **@gmail.com**, so step 4 uses **External**.
> 1. Open the project picker → **All** tab. Find the project billing made, which sits under the organization (often "My First Project").
> 2. Use **that** one. Select it → **IAM & Admin → Settings** → change **Project name** to `Dunn Record Keeping` → **Save**. Its project ID can't change, and that doesn't matter.
> 3. **Billing → Account management:** check that the project is linked to the billing account.
> 4. Shut down the project from step 1, the one under "No organization": select it → **IAM & Admin → Settings → Shut down**.
> 5. Carry on from step 3 in the renamed project.

## 3. Turn on the APIs

Go to Menu ☰ → **APIs & Services → Library**. Search for each of these, open it, and click **Enable**:

- [x] **Google Sheets API**
- [x] **Google Drive API**
- [x] **Google Calendar API**
- [x] **Routes API**
- [x] **Places API (New)**. Choose the one with "(New)", not the older Places API.

**Daily caps:** these are what actually stop charges. Each Maps service has a free monthly amount. A daily cap of about a thirtieth of it keeps every month free, and the app normally uses a few dozen a day. If a cap is ever reached, address search and miles stop working until midnight Pacific time.

Go to **APIs & Services → Enabled APIs & services** → click the API → **Quotas & System Limits** tab. Filter for **per day**, tick the row, click **Edit** (✏️), enter the number, and **Submit**.

- [x] **Routes API:** Compute Routes requests **per day → 300** (10,000 free a month).
- [x] **Places API (New):**
  - Autocomplete requests **per day → 300** (10,000 free a month)
  - Get Place (place details) requests **per day → 150** (5,000 free a month, because the app asks for the place's name)
- [x] An API with no "per day" row has nothing to set. Leave its per-minute limits as they are.

## 4. Sign-in screen (Google Auth Platform)

Go to Menu ☰ → **APIs & Services → OAuth consent screen**. It may open as **Google Auth Platform → Get started**.

- [x] **App information**
  - App name: `Dunn Record Keeping`
  - User support email: the business email
- [x] **Audience:**
  - **@gmail.com account (the business account):** choose **External**. If **Internal** was picked, change it with **Audience → Make external**. Internal refuses Gmail accounts with "Error 403: org_internal".
  - **Workspace account** (a company domain): choose **Internal**. Only accounts in your business can sign in. There are no test users, no "unverified app" warning, and no signing in again every week.
- [x] **Contact information:** the business email. Then **Create**.
- [x] **Data Access → Add or remove scopes.** Tick these four. If one isn't in the list, paste it into **Manually add scopes**. Then **Update** and **Save**.
  - `https://www.googleapis.com/auth/drive.file`
  - `https://www.googleapis.com/auth/drive.appdata`
  - `https://www.googleapis.com/auth/calendar.readonly`
  - `https://www.googleapis.com/auth/calendar.events`
- [x] **External (Gmail) only:**
  - **Audience → Test users → Add users:** the business email.
  - Once signing in works (after Claude's rebuild), come back and choose **Audience → Publish app**. Apps left in Testing make you sign in again about every 7 days.
  - Publishing needs a home page and privacy policy on the **Branding** page. Done: home page `https://ryanndunn.github.io/dunn-recordkeeping/`, privacy policy `https://ryanndunn.github.io/dunn-recordkeeping/privacy.html`, authorized domain `ryanndunn.github.io`. The app is published.
  - Each device will show **"Google hasn't verified this app"** once. Choose **Advanced → Go to Dunn Record Keeping**. That's normal for a private app, and no review by Google is needed for a handful of users.

## 5. Sign-in IDs

Go to Menu ☰ → **APIs & Services → Credentials** (or **Google Auth Platform → Clients**) → **Create credentials → OAuth client ID**. Make three:

- [x] **Web application.** The Android phones need this one, even though there's no website.
  - Name: `Dunn Record Keeping Android server`
  - Leave the origins and redirect URIs empty → **Create**.
  - Copy its **Client ID**, which ends in `.apps.googleusercontent.com`.

- [x] **Desktop app.** This is the Mac sign-in.
  - Name: `Dunn Record Keeping Mac`
  - **Create**, then **Download JSON**.
  - Leave the file in **Downloads**. It holds a client secret, so don't email it or paste it in chat.

- [x] **Android.** This is the phone sign-in.
  - **First, in the old personal project:** Google allows only one Android sign-in ID per app and signing key across all projects. Switch the project picker to the **personal** account's project → Credentials → delete its **Android** client. The test account's phone sign-in stops working, which is fine, since you're switching anyway. Switch back to the business account and the **Dunn Record Keeping** project.
  - Back in the business project → **Create credentials → OAuth client ID → Android:**
    - Name: `Dunn Record Keeping Android`
    - Package name: `com.dunnrecordkeeping.mileage_log`
    - SHA-1 certificate fingerprint: `CA:E9:1E:D3:20:9A:ED:FD:46:91:93:6E:C2:CC:1F:C1:17:87:73:AA`

      This is the signing key on the Mac that builds the app, so it's the same for every phone you install on from that Mac.
    - **Create**. Nothing to copy.

## 6. Maps key

- [x] **Credentials → Create credentials → API key.**
- [x] Open the new key → **API restrictions → Restrict key** → tick only **Routes API** and **Places API (New)** → **Save**.
- [x] Rename it `Dunn Record Keeping Maps`.
- [x] Keep the key handy, but don't paste it in chat. You'll type it into the app in step 8.

---

## 7. Hand off to Claude

Tell Claude it's done, and paste **only** the **Web application Client ID** (it isn't secret). Claude then:

- [x] reads the Desktop JSON from Downloads and puts the new IDs in the app's build settings. The old ones are kept as a backup, never committed.
- [x] rebuilds the Mac and phone apps and installs them.

From then on, the apps sign in through the business project. The personal Gmail isn't a test user, so it can't sign in to the business project.

## 8. Back in the go-live plan

Carry on with **Part 3** of `docs/GO_LIVE_PLAN.md`: switch each device to the business account with **Start fresh**.

> After the rebuild, each device shows **"isn't signed in to Google any more · Sign in again"**, because the old sign-in belonged to the personal project. **Don't tap Sign in again.** It would carry the test data into the business account. Tap **Switch account → Start fresh → Erase and switch**, and pick the business account.

Then:

- [x] **Settings → Google Maps → API key:** change it to the new `Dunn Record Keeping Maps` key, on one device. It reaches the others through sync.
- [x] Check an address search still works.
- [ ] Check a drive's miles: the travel card on a new client's page (GO_LIVE_PLAN step 20) shows the drive from Parkville.

## Later (optional)

- [ ] In the **personal** project, delete the old Maps key, or shut the whole project down (**IAM & Admin → Settings → Shut down**), so it can't run up charges.
- [ ] Release build for the phones: needs one more **Android** sign-in ID with the release key's SHA-1. Claude will give it to you then.
