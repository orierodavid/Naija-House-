# Stage 6 dev manual sign-off

This checklist is for the final real-account walkthrough in the development project. Use a dedicated test season and authorized test accounts only. Do not run these destructive or state-changing checks against a live production season. No test accounts have been created in the dev project by the automated work.

## Prerequisites

- One admin account.
- At least four active housemate accounts, including the HOH and the completed-wager winner.
- Two viewer accounts.
- A dedicated test season with its Stage 5 game pool initialized.
- A weekly budget of ₦50,000 and at least one active pantry item with a current price.
- Realtime enabled for the Stage 6 tables, or allow the app's polling fallback.

## Walkthrough

1. **HOH cook choice**
   - Confirm the Monday HOH result and the five-minute cook-selection window.
   - As the HOH, choose any active housemate, including yourself.
   - Confirm the cook role appears once and the selection window changes to chosen.
   - Before the HOH chooses, verify the admin cannot override the cook or randomize remaining roles.

2. **Wager winner role**
   - As the completed-wager winner, claim cleaner, shopper, or waste manager.
   - Verify cook is not offered and a second role claim is rejected.
   - As admin, randomize remaining roles and verify each active housemate has at most one role.

3. **Chores and House Cred**
   - As admin, generate today's chores twice; verify the second run creates no duplicates.
   - As a housemate, complete only your own assigned chore.
   - As admin, record a skip on another assigned chore and verify the configured penalty is deducted, never taking House Cred below zero.
   - Excuse that skipped chore with a reason; verify only the actual prior deduction is refunded and a second refund is impossible.
   - Confirm skip/excuse notices are visible to everyone.

4. **Cooking and budget**
   - As the assigned cook, create a meal with pantry ingredients.
   - Confirm the app blocks an over-budget estimate and the server enforces the authoritative budget.
   - Record the session's price snapshot, then add a new pantry price. Verify the existing session snapshot does not change.
   - Confirm the meal cannot exceed the weekly budget and the spend is serialized against concurrent cooking attempts.

5. **Viewer meal judging**
   - As admin, open viewer judging for the cooked meal and confirm the configured deadline.
   - As viewer one, submit taste, portions, budget and creativity scores (0–10), then edit the rating before close.
   - As viewer two, confirm viewer one's individual rating is not readable.
   - Wait for the timer and finalizer; verify the session is judged and only aggregate category scores are published.
   - Confirm no meal result changes HOH, immunity, nominations, votes, ratings, or eviction.

6. **Cook timeout and low-housemate fallback**
   - In a separate test week, leave the HOH window unanswered and verify random cook assignment after the five-minute deadline.
   - In another test week, reduce active housemates below four before expiry and verify no random cook is selected, an admin alert is recorded, and admin can make the required assignment after the window fails.

## Sign-off record

Record the test season/week, tester role, date/time, pass/fail for each section, and any issue reference in the PR. Do not include passwords, service-role keys, or other secrets in the record.

A real-account walkthrough is the final human sign-off; synthetic local Playwright accounts are not a substitute for it.
