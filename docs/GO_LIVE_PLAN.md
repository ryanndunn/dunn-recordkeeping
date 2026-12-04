# Going live with real clients

The app works today on the **personal Gmail (test account)** with made-up clients. This plan moves it to the **business Google account**, with your real clients and history, on both the phone and the Mac.

Each step says who does it: **You**, or **Claude** (ask in the Claude app). Tick a box by changing `[ ]` to `[x]`, or ask Claude to tick it.

---

## Part 1 · Get ready (nothing changes yet)

- [x] **1. Back up the code** · *Claude*
  Commit the latest work and push it to GitHub, so it's safe if anything happens to the Mac. *(Done: 4fa2843.)*

- [ ] **2. Fill in the import spreadsheet** · *You*
  Open `docs/Import template.xlsx` (or upload it to the business Google Drive and open it in Google Sheets). Read the **Start here** tab first.
  - [ ] **Clients tab first**, one row per client. Every other tab picks clients from this list, so type each name once, exactly how you want it shown.
  - [ ] **Businesses:** put the business in **Client name** and the person you deal with in **Main contact**. Their Email and Phone go on the same row. Other owners or staff go on **Other contacts**. For a client who is a person, leave Main contact blank.
  - [ ] **Stripe → Customers → Export** has names, emails, phones and addresses.
  - [ ] **Stripe → Payments → Export** has each payment's date and amount for the **Sessions** tab. For Stripe payments, use the amount the client was **charged** (before Stripe's fee) and set **Paid by** to Stripe · Card (or Affirm / Klarna). That's how the app matches each Stripe payment to its session, so it isn't counted twice.
  - [ ] **Google Forms → policy form → Responses** has who signed and when (**Policies signed date**, and payers on **Other contacts**).
  - [ ] **Your calendar** has session dates, start times and hours, and sessions already booked.
  - [ ] **Mileage:** leave **Miles** blank. The app works out the driving distance. **From** and **To** can be `Home`, a client's name, or an address.
  - [ ] **Other income** and **Expenses** (optional).
  - [ ] **Club members** (optional): one row per email, from the **Dunn Club form → Responses**. Members who are clients are linked by email. When the club form is linked later (step 12), anyone already imported isn't added twice.
  - [ ] Used Google Sheets? Download it: **File → Download → Microsoft Excel (.xlsx)**.

- [ ] **3. Practice the import on the test account** · *You, on the Mac*
  **Settings → Import → Import clients and history → Choose the spreadsheet.**
  - [ ] Read the review screen, especially **Worth a look** and any client marked **Not found on the map**. Fix the spreadsheet and choose it again until it looks right.
  - [ ] Tap **Import**.
  - [ ] **Clients:** everyone's there, with the right status and To bill / Unpaid badges.
  - [ ] **Billing:** past sessions, with paid, billed and to-bill amounts that match your records.

  This practice data is erased in Part 3, so mistakes here cost nothing.

- [ ] **4. Have the business account's pieces ready** · *You*
  - [ ] The **policy Google Forms** (one per rate, plus the payer and no-payer forms), owned by the business account.
  - [ ] The **leads form** and the **Dunn Club form**, owned by the business account.
  - [ ] The **business Google Calendar**.
  - [ ] A **Stripe live restricted key**: Stripe → Developers → API keys → **Create restricted key**, named "Dunn Record Keeping".
    - Set these to **Read**: Checkout Sessions, PaymentIntents, Charges, Balance.
    - Set these to **Write**: Payment Links, Products, Prices.
    - Leave everything else at None.
    - It starts with `rk_live_`. Never use a key that starts with `sk_`.

---

## Part 2 · Let the business account sign in (one time)

- [ ] **5. Google Cloud console → Google Auth Platform** (the project the app uses) · *You*
  - [ ] **Data Access:** the scopes include `calendar.events` (next to `calendar.readonly`), so the app can put sessions on the calendar.
  - [ ] **Audience → Test users:** add the business email address.
  - [ ] Better: **Audience → Publish app**. Apps left in Testing make you sign in again about every 7 days. When signing in you may see "Google hasn't verified this app". Choose **Advanced → Go to Mileage Log**.

  See `docs/GOOGLE_CLOUD_SETUP.md`, step 3.

---

## Part 3 · Switch both devices to the business account

- [ ] **6. Put the latest version on the phone** · *Claude*
  Connect the phone by USB, and Claude installs it with your data kept. Phones disable USB debugging when Auto Blocker is on.

- [ ] **7. Switch the Mac** · *You*
  **Settings → Google account → Switch account → Start fresh → Erase and switch**, then sign in with the **business** account.
  - This erases the test clients, trips, sessions, payments and expenses on the Mac.
  - It makes a new **"Dunn Record Keeping - Business Records"** spreadsheet in the business Drive.
  - Your home address, donation centers and Maps API key stay.

- [ ] **8. Import the real data** · *You, on the Mac*
  **Settings → Import → Choose the spreadsheet → review → Import.** Wait until Settings shows it has synced.

- [ ] **9. Switch the phone** · *You*
  Same as step 7: **Switch account → Start fresh → Erase and switch → business account**. Then tap **refresh** and the imported clients and sessions appear.

- [ ] **10. Check automatic trips on the phone** · *You*
  - [ ] **Settings → Automatic trips** is on, with location set to **Allow all the time**. The new clients' addresses are watched automatically.
  - [ ] Optional: **Hide the tracking notification**. Session start and end alerts still come.

---

## Part 4 · Reconnect the business tools · *You*

These belong to the account, so they start empty after the switch.

- [ ] **11. Policy forms:** **Settings → Policies forms**, then for each form, in Google Forms → **Responses → Link to Sheets → Select existing spreadsheet →** "Dunn Record Keeping - Business Records". Don't rename the "Form Responses" tabs Google adds.

- [ ] **12. Leads and Dunn Club forms:** the same **Link to Sheets** step for each. The **Leads** and **Club** tabs show how.

- [ ] **13. Stripe:** **Settings → Stripe → Connect Stripe**, then paste the `rk_live_` key.
  The app reads payments from the start of last year. Payments it can't match on its own show under **Needs a session** on the Stripe page. Assign each one to its session, or mark it "Not a client's session".

- [ ] **14. Calendar:** **Calendar tab → Connect**, signed in as the business account, on the Mac and on the phone. Then:
  - [ ] **Settings → Booking → Put sessions on:** pick the shared calendar. Sessions already booked go on it.
  - [ ] **Settings → Booking → Open hours:** set the days and hours sessions can be booked.
  - [ ] **Settings → Pricing:** check the night & weekend surcharge and the travel fee.
  - [ ] On the phone, allow **Reminders on the minute** (Settings → Booking) if it asks.
  - [ ] In Google Calendar, open the consultation **appointment schedule → Booked appointment settings → Check calendar availability**, and make sure the shared calendar is ticked, so consultation slots skip booked sessions.

---

## Part 5 · Check everything · *You*

- [ ] **15. Clients:** right number of clients, statuses, and To bill / Unpaid badges.
- [ ] **16. Billing:** paid totals for this year match Stripe and your records. Nothing under Paid is doubled.
- [ ] **17. Business Records spreadsheet** (Settings → Open business records): Sessions, Payments, Expenses, Mileage Log and Summary are filled in.
- [ ] **18. Mileage:** imported drives are in the Mac's mileage log and the spreadsheet. They don't show in the phone's mileage log, but the spreadsheet has everything.
- [ ] **19. One real session:**
  - [ ] The phone says when the session starts and ends.
  - [ ] Afterwards, tap refresh on the Mac and the session appears in Billing.
  - [ ] Then **Send bill**.

---

## Part 6 · Tidy up

- [ ] **20. Remove the Import option** · *Claude*. Once you're happy with the data, it's no longer needed.
- [ ] **21. Optional clean-up** · *You*
  - [ ] Delete the old test spreadsheet in the personal Gmail's Drive.
  - [ ] Delete the Stripe **test** key.
- [ ] **22. Optional: faster phone app** · *Claude*. Switch the phone from the debug build to a release build. It needs a one-time signing setup.
- [ ] **23. Commit the final state** · *Claude*.
