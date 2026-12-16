# Operations System to-do list

## Priority

- [ ] **Fix the Schedule flights 403 Forbidden error on the final Staff step.**

  **What happened** — On Dec 15, 2026, staff options loaded, but six bulk saves and a template download returned 403. Scheduling succeeded after a fresh sign-in. Both actions require `operations.flights.schedule`.

  **Suspected cause** — An old tab may still show one account’s permissions after a token refresh switches it to another account. IIS logs don’t identify the account.

  **Reproduce locally**
  1. Open **Schedule flights** in tab A with an account that can schedule. Leave staff unselected.
  2. In tab B of the same browser, sign out and sign in with an account that cannot schedule.
  3. Return to tab A and submit. Trace the 401 retry in `BrowserApiClient` and compare the identity after `ClientTokenRefresher` runs with `AuthSession.User`.

  **Done when** — Open tabs reflect the active account’s permissions, pending saves never retry under another account, and an authorized user can still schedule after a normal token refresh.
