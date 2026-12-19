# Backend changes required — Vehicle Loading / Invoice resend

Source: Google Meet recording with Venkat (18 Dec 2026), read from the live captions and the shared
screens. Captions are noisy; items marked **(confirm)** are my reading and need Venkat's sign-off.

The app changes for items 1–3 are already in this branch. They work without the backend, but
use client-side fallbacks (listed per item) that the backend should replace.

---

## DECISIONS (confirmed 19 Dec)

- The first load is **Draft until a separate Confirm** (Save does not confirm).
- **Pending blocks end of day**, as well as Draft.
- **Old open sessions with 0 remaining are closed automatically.** Sessions with stock still on the
  van stay open and are listed for an admin to close.

## 1. Load status `draft | pending | confirmed` (needed)

- Add `load_status` on vehicle loading sessions, separate from `status` (`active | closed | reconciled`).
- `POST /vehicle-stock/{id}/confirm` — owning partner or admin; sets `confirmed`.
- `POST /vehicle-stock/loading` creates the session as **`draft`**.
- `extra-load` and Edit Load set **`pending`**; `confirm` sets `confirmed`.
- Return `load_status` from `current`, `/{id}`, the list, `/today` and `/history`.
- One migration (new column). Existing sessions become `confirmed`.

**App now:** the status is kept locally (`lib/utils/vehicle_load_status_store.dart`), so it is lost on
reinstall or on another device. When the backend field exists, the app already prefers
`status == draft|pending` from the server. Then call the confirm endpoint in `_confirmLoad()`
and remove the store.

## 2. Stale "Today's Loading" (needed)

Cause: the 08 Dec session was never closed, so `current/{id}` correctly returns it (only `active`
sessions). Side effects: the partner cannot start an ad-hoc load ("already has an active session"),
and new delivery loads attach to the 08 Dec session.

- Auto-close open sessions from past days whose **remaining is 0** (nothing to return).
- Sessions from past days with remaining > 0 stay open. Return `session_date` and
  `carried_over: true|false`, and list them on the admin Vehicle Stock page so they get closed.
- The app currently only hides past/future sessions with nothing left; it does not fix the
  attach-to-old-session problem.

## 3. End of day guard (needed)

- `POST /vehicle-stock/{id}/end-of-day` returns 409 when `load_status` is `draft` or `pending`, or
  the session has no loaded items. Leave `reconcile` unguarded (it only records a count).
- The app already blocks Draft and Pending with a "Confirm your vehicle load" screen.

## 4. Invoice resend for Delivery Partner (needed)

**Meeting:** customers contact the delivery person for a 2nd/3rd copy of the invoice. The delivery
person currently can't send it from the app; the admin sends it from the admin panel.
Receipts already work for delivery partners.

**Today:** the app calls `POST /orders/{order_id}/whatsapp/invoice`. We believe the delivery role is
rejected with **403**. (The receipt endpoint works, so the permission gap is specific to invoice.)
**(please verify with a delivery login and read the response body.)**

**Needed (preferred):** a delivery-specific, restricted endpoint rather than granting `sales_orders:edit`,
because that permission also allows cancel and reassign:
- `POST /delivery/orders/{order_id}/whatsapp/invoice`, or allow the existing route for the delivery
  role.
- Allowed only if the order is assigned to the calling delivery partner, and only to send the
  existing invoice to the order's customer (no free-form number).
- Repeat sends must be allowed (2nd / 3rd time). Add a short server-side rate limit (for example 1 per
  30 s per order) as duplicate-tap protection in addition to the app's in-flight guard.
- Return `{status: sent|queued|failed, error?}` as the existing endpoint does.
- If no invoice exists for the order, return a distinct error so the app can show the right message.

**App now:** the button and in-flight guard already exist (`delivery_detail_screen.dart`). The app shows
the server's own error message, and a friendly message for 429 (wait 30 s). Please return the 403
response body so the cause can be identified (inactive firm, plan without `sales.orders`, or role).

## 5. Order creation: Delivery Date + Delivery Partner (verify only)

Whiteboard rule: orders created by sales person, delivery person or admin select **Delivery Date +
Delivery Person**. Please confirm the API rejects an order without `delivery_date` / delivery partner
when created from those roles. (The app's delivery-order screen already collects both.)

## 6. "Retry" pages / timeouts (investigate — no change proposed yet)

The captions say 2–3 pages kept showing Retry because the first call took too long, and the timeout was
extended once so the second call succeeds. I did **not** raise the global 20 s timeout in the app, because
that would hide a slow endpoint.

**Needed from backend:** identify which endpoints exceed 20 s and why (candidates: the vehicle-stock
sessions list, `current/{id}`, products with images). Add indexes or pagination or cache as appropriate.
Please send the endpoint list; the app can then set a per-endpoint timeout.

## 7. Testing checklist (backend + app)

- Order with a future delivery date → Today's Loading shows **Draft 0/0/0**, Load button still enabled.
- Partially loaded orders → loaded/remaining counters add up.
- Add new load → status **Pending** → confirm → **Confirmed**, survives pull-to-refresh and app restart.
- Carry-forward of unreturned stock from the previous day.
- End of day blocked on Draft; allowed on Confirmed.
- Delivery partner sends invoice 2–3 times; rapid double-tap sends once; non-assigned order rejected.

## 8. Release follow-ups (non-code)

- Send the build for items 1–3 today; fresh Play Store and App Store upload after Venkat's review.
- Apple review: raise a complaint and email Apple (the app has waited more than 10 days).
- Remaining changes: 2–3 days; Venkat asked to treat as urgent.
