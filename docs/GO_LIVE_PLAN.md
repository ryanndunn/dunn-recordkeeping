# Going live: trial run with real clients

**Goal:** before the first trial session next week, the app runs on the **business Google account**, with live Stripe, the business forms and calendar, and real clients added by hand. It runs on **two Macs and two Android phones**.

**What changes from the old plan:** clients are **added in the app**, not imported. The import stays in **Settings → Import** for later, for example to bring in past history once the trial goes well. It skips clients already in the app with the same name, so it won't make duplicates.

Each step says who does it: **You**, or **Claude** (ask in the Claude app on this Mac). Tick a box by changing `[ ]` to `[x]`, or ask Claude to.

> **Rules that keep this working**
> - **Build every update on this Mac.** Google sign-in on the phones only accepts apps built here, because it's tied to this Mac's Android signing key.
> - **Install phone updates with Claude** (`adb install -r`), which keeps the phone's data. Never use `flutter install`: it erases the app's data.
> - **Never paste keys in chat.** That includes the Stripe key and the Maps API key. Type them into the app's Settings.
> - **Stripe keys must start with `rk_live_`** (a secret key with custom permissions). Never use one that starts with `sk_`: that's full access.

---

## Part 1 · Claude gets the app ready (this week)

- [x] **1. Alarms only on the phone that goes to sessions** · *Claude*
  Each phone now has its own **Settings → Booking → Session alarms on this phone** switch, so the second phone can stay quiet. It's on unless you turn it off, and it stays as set when you switch Google account.

- [x] **2. Stripe starts at the trial** · *Claude*
  The app used to read Stripe payments back to January 1 of last year. Without imported sessions, every old payment would pile up under **Needs a session**. Now **Settings → Stripe → Read payments from** sets the start date. Set it to the trial's first day (step 15). It's shared by every device.

- [x] **3. Fresh builds and a backup** · *Claude*
  Build the Mac app and the phone app from the latest code. Commit and push to GitHub.
  - [x] Built with the business sign-in IDs.
  - [x] Committed and pushed.

- [x] **4. Back up the two files that aren't on GitHub** · *You*
  Copy these into a private place, such as a password manager, an encrypted drive, or a private (unshared) folder in the business account's Google Drive. Done: they're in a private Drive folder. Without them, a new Mac can't build an app that signs in.
  - [x] `config/google_oauth.json` (the Google sign-in IDs). It's left out of git on purpose.
  - [x] `~/.android/debug.keystore` (the phone app's signing key).

---

## Part 2 · Get the business account's pieces ready · *You*

- [x] **5. Google Cloud project on the business account** · *You, then Claude*
  Follow `docs/BUSINESS_GOOGLE_CLOUD_SETUP.md`. It covers the project, billing, APIs, the sign-in screen, the sign-in IDs and a new Maps key. It ends with Claude rebuilding the apps with the business account's sign-in IDs. Do this **before Part 3**, because the switch signs in through the new project.

- [ ] **6. Forms, owned by the business account**
  - [ ] **Policy forms:** one per rate, plus the payer and no-payer forms.
    - [x] Standard rate form, linked.
    - [ ] Other rates, and the payer and no-payer forms: link them when a client needs one.
  - [x] **Leads form**
  - [x] **Dunn Club form**

  A form sends replies to one spreadsheet at a time. In Part 6, pointing a form at the app's spreadsheet sends new replies there. The old spreadsheet keeps the replies it already has.

- [ ] **7. Calendar**
  - [ ] Pick the **shared calendar** sessions will go on.
  - [ ] In Google Calendar, open the consultation **appointment schedule → Booked appointment settings → Check calendar availability**. Tick the shared calendar, so consultation slots skip booked sessions.

- [x] **8. Stripe, live mode**
  - [x] Stripe → Developers → API keys → **Create secret key → Custom permissions** (Stripe's new name for a restricted key), named "Dunn Record Keeping". It starts with `rk_live_`.
    - **Read:** Checkout Sessions, PaymentIntents, Charges, Balance.
    - **Write:** Payment Links, Products, Prices.
    - Leave everything else at **None**.
  - [x] Keep the key somewhere private until step 15.

---

## Part 3 · Switch this Mac and this phone · *You*

- [x] **9. This Mac**
  **Settings → Google account → Switch account → Start fresh → Erase and switch**, then sign in with the **business** account.
  - After the rebuild with the business sign-in IDs, Settings says the device **isn't signed in any more**, with a **Sign in again** button. Use **Switch account** underneath it instead. Sign in again would carry the test data over.
  - This erases the test clients, trips, sessions, payments and expenses on this Mac.
  - It makes a new **"Dunn Record Keeping - Business Records"** spreadsheet in the business Drive.
  - Kept: the starting point, donation centers and Maps API key.
  - Reset to defaults: pricing, open hours and the sessions calendar. You set them again in step 16.

- [x] **10. This phone**
  Do the same: **Switch account → Start fresh → Erase and switch → business account**. Then tap **refresh**.

---

## Part 4 · Install on the second Mac · *You, with Claude*

- [ ] **11. Copy the app over**
  - [ ] Claude builds the Mac app. It runs on Apple-chip and Intel Macs with macOS 12 or newer.
  - [ ] Copy **Dunn Record Keeping.app** from `build/macos/Build/Products/Release/` to the other Mac's **Applications** folder. AirDrop or a USB drive works.
  - [ ] First open: macOS blocks it, because the app isn't signed by an Apple developer account. Open **System Settings → Privacy & Security**, find the message about Dunn Record Keeping, and choose **Open Anyway**. You only do this once per copy.
  - [ ] If macOS asks to use the **keychain**, choose **Always Allow**. That's where it keeps keys.

- [ ] **12. Sign in**
  **Settings → Google account → Sign in** with the business account.
  - Clients, sessions, payments, settings, the Maps key and the Stripe key arrive through the business account's Drive.
  - **Calendar tab → Connect** once on this Mac too. Each device asks for calendar access separately.

  **Updates:** this Mac doesn't update on its own. After each change, copy the new app over again. Replace the old one. Its data stays.

---

## Part 5 · Install on the second Android phone · *You, with Claude*

- [ ] **13. Get the phone ready for a USB install**
  - [ ] **Settings → About phone → Software information** → tap **Build number** 7 times, to turn on Developer options.
  - [ ] **Settings → Developer options → USB debugging:** on.
  - [ ] Samsung: **Auto Blocker** off. It turns USB debugging off. It can go back on after the install.
  - [ ] Plug the phone into **this** Mac. Tap **Allow** on the phone's "Allow USB debugging?" prompt.

- [ ] **14. Install and set up**
  - [ ] Claude installs the app.
  - [ ] Open it and sign in with the business account.
  - [ ] Allow **notifications**.
  - [ ] **Phone that goes to sessions:**
    - **Settings → Automatic trips:** on. Location: **Allow all the time**. Battery: **Unrestricted**.
    - **Settings → Booking → Session alarms on this phone:** on. Allow **Alarms & reminders**, then tap **Test** to hear it.
  - [ ] **The other phone:** automatic trips off, and **Session alarms on this phone** off. Otherwise its own drives get logged, and it rings for every session.
  - [ ] **This phone too** (from Part 3): set both the same way, depending on whether it goes to sessions.

---

## Part 6 · Connect the business tools · *You*

Most of these sync to every device, so do them once, on a Mac.

- [x] **15. Stripe**
  - [x] **Settings → Stripe → Read payments from:** pick the trial's first day. Doing this before connecting means older payments are never read.
  - [x] **Connect Stripe**, then type in the `rk_live_` key.

- [x] **16. Settings to check**
  - [x] **Starting point:** where drives start each day. One starting point is shared by every device.
  - [x] **Pricing:**
    - Night & weekend surcharge: $10/hour after 5:00 PM.
    - Travel fee: from Parkville, free within 30 minutes.
  - [x] **Booking:**
    - **Put sessions on:** the shared calendar.
    - **Open hours**
    - **Time to leave** and **Wrap up**
  - [x] **Google Maps:** the API key is there.

- [ ] **17. Policy forms**
  **Settings → Policies forms** lists them. For each form, open it in Google Forms → **Responses → Link to Sheets → Select existing spreadsheet** → "Dunn Record Keeping - Business Records". Don't rename the "Form Responses" tabs Google adds.

- [x] **18. Leads and Dunn Club forms**
  Do the same **Link to Sheets** step. The **Leads** and **Club** tabs show how.
  - Old form replies show up as well.
  - On **Leads**, dismiss anyone you're no longer talking to.

- [ ] **19. Calendar**
  **Calendar tab → Connect** on each device: both Macs and both phones.

---

## Part 7 · Add your clients · *You*

- [ ] **20. Add each trial client**
  **Clients → Add client:**
  - Client name. For a business, put the business in Client name and the person you deal with in **Main contact**.
  - Address: pick it from Google Maps.
  - Phone and email.

  Then, on the client's page:
  - [ ] **Status:** for example Pending policy doc, or Active once the policy doc is signed.
  - [ ] **Hourly rate**, and the address's name (for example "Home").
  - [ ] **Other addresses:** a storage unit, a second home.
  - [ ] **Contacts:** tick **Pays** for whoever pays. Set their **preferred payment** and **tax receipt**. The client is the payer unless you pick someone else.
  - [ ] The travel card shows the drive from Parkville and any travel fee. Measuring takes a moment after you save.

  Start with the clients in the trial. Add others as they come in (or from Leads → **Make client**).

- [ ] **21. Book the trial sessions**
  On each client's page → **Add session**: the day, times, who pays and which addresses.
  - [ ] The session appears on the shared Google Calendar.
  - [ ] **Billing → Upcoming:** each session shows **Ready**, or what's missing (policy doc, pre-pay).
  - [ ] Send **pre-pay links** from Billing, and policy forms where needed.

---

## Part 8 · Trial week checks · *You*

- [ ] **22. Before the first session**
  - [ ] Every device shows the same clients and sessions. Tap refresh if not.
  - [ ] The session phone's **Test** alarm rings.
  - [ ] **Ready** is shown, or you've decided to go ahead anyway.

- [ ] **23. During**
  - [ ] **Time to leave** rings, and the phone notices you arriving and leaving.
  - [ ] **Wrap up** rings before the end.

- [ ] **24. After**
  - [ ] Refresh on a Mac. The session is under **Billing**, with the right time, miles and price, including any surcharge or travel fee.
  - [ ] Ran over? Choose **Bill it** or **Give it**.
  - [ ] **Send bill**. When it's paid through Stripe, the payment matches the session by itself.
  - [ ] **Settings → Open business records:** Sessions, Payments, Mileage Log and Summary are filled in.

- [ ] **25. End of the week**
  Write down anything that felt wrong or slow, and ask Claude to fix it.

---

## Later

- [ ] **Bring in past history** (optional) · *You*. Fill in `docs/Import template.xlsx` and use **Settings → Import**. Clients already in the app are left as they are.
- [ ] **Faster phone app** · *Claude*. Make a release build instead of the debug build. It needs a one-time signing setup, and a second Android sign-in ID in Google Cloud.
- [ ] **Clean up** · *You*
  - [ ] Delete the old test spreadsheet in the personal Gmail's Drive.
  - [ ] Delete the Stripe **test** key.
- [ ] **Commit the final state** · *Claude*
