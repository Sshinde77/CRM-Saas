# WhatsApp Invoice and Receipt: Web usage map and Flutter gap analysis

Audience: the Flutter developer who will add this feature to the app.
Scope: **no Flutter code was changed.** This document lists what the web app does today, what the Flutter app (`CRM-Saas-main.zip`) has today, and exactly what has to be added.

Companion document: [FLUTTER_WHATSAPP_INVOICE_RECEIPT_INTEGRATION.md](FLUTTER_WHATSAPP_INVOICE_RECEIPT_INTEGRATION.md) holds the full backend contract (every field, every error text) and a sample Dart API class. This document does not repeat it; it says **where** each piece goes in the Flutter app and **why**.

---

## 1. Summary

| Question | Answer |
|---|---|
| Who sends the WhatsApp message? | The **backend** (via MSG91). The app never sends it and never talks to MSG91. |
| Is a "Bill" still part of the feature? | **No.** The Bill endpoints were removed from the backend. Only old history rows can still say `kind: "bill"`. Do not build any Bill button. |
| What does Flutter need for WhatsApp to work automatically? | **Nothing new** for receipts and invoices that are triggered by actions the app already performs (see section 3 and 5.1). |
| What is missing in Flutter? | The whole **visible** side: WhatsApp history card, Send Invoice / Send Receipt buttons, View / Download Invoice and Receipt PDF. None of it exists. |
| Biggest technical gap | The app cannot **open** a PDF at all today (no `path_provider`, `open_filex`, `share_plus`). The challan and quotation "download" only show a byte count. |
| Screens to change | 2 order-detail screens (a new WhatsApp card), the customer collection success message, optionally the invoices screen (currently hard-coded demo data). |
| New endpoints to call | 5 (section 4). |

---

## 2. How the web app uses it (reference behaviour to copy)

Everything lives on the **Order Detail** page.

| File | Role |
|---|---|
| `SAAS/src/api/orderWhatsapp.js` | The 5 calls: history, send invoice, send receipt, invoice PDF, receipt PDF. Error text mapping. |
| `SAAS/src/features/orders/OrderWhatsApp.jsx` | The **WhatsApp card** (below). |
| `SAAS/src/features/orders/OrderDetail.jsx` | Mounts the card (`whatsapp={<OrderWhatsApp … />}`), decides `canSend`, and bumps a refresh signal after actions. |
| `SAAS/src/api/invoices.js` | `listInvoices({order_id})` (to know the latest invoice) and `downloadInvoicePdf`. |
| `SAAS/src/api/orders.js` | Maps `payments[]` of the order (id, order_id, receipt_number, amount, payment_mode, received_on, status). |

### 2.1 The WhatsApp card (what the user sees)

```
WhatsApp                                         [Refresh]

Order Invoice
  INV-2026-0042 · ₹8,856                         [Send Invoice] [View Invoice] [Download Invoice]
  10 Dec 2026 · Latest of 2 invoices
  (or "Invoice not generated yet.")

[notice strip: green / amber / red, result of the last Send]

Payment Receipts
  ₹3,000 · RCPT-2026-1011                        [Send Receipt] [View Receipt] [Download Receipt]
  09 Dec 2026 · Cash
  ₹5,856 · RCPT-2026-1012                        [Send Receipt] [View Receipt] [Download Receipt]
  10 Dec 2026 · UPI

Message History (newest first)
  Receipt · Automatic · [Sent] · +91******10          10 Dec 2026, 4:12 PM
  Receipt-SO-…-RCPT-2026-1012.pdf   (tap = open the PDF)
  Invoice · Manual · [Failed] · +91******10
  Customer has no valid Indian mobile number       (red; amber for Skipped)
```

### 2.2 Rules the web card follows (copy these exactly)

| Rule | Detail |
|---|---|
| Visibility of **Send** buttons | only if `available == true` **and** the user can `sales_orders:edit`. |
| View / Download buttons | always shown (they are not "sending"). Invoice ones are disabled when the order has no invoice. |
| Not available | `available == false` → amber line with `unavailable_reason`; Send buttons hidden; history still shown. |
| Which invoice "Send Invoice" sends | The **latest** invoice. The call has no body. The card lists only sendable invoices: not a credit note, status not `returned` / `void` / `cancelled`. |
| Receipts list | only payments with `payment.order_id == order.id` (allocated general collections belong to another order and answer 404). Voided payments (`void`, `voided`, `cancelled`, `failed`, `rejected`) show "Voided" and get **no** buttons. |
| Double tap | each button is locked while its request runs (a ref guard, not only `disabled`). Two taps would send two real WhatsApp messages. |
| Result of a manual send | Read `status`, not just HTTP 200. `sent` → green "Invoice sent on WhatsApp." / "Receipt sent on WhatsApp."; `skipped`/`failed` → show the backend `error` text (amber / red). Toast for success and error, strip for all three. |
| Status labels | `sent` = "Sent" (never "Delivered" / "Read"), `failed`, `skipped`, `queued`. |
| Kind labels | `receipt` → Receipt, `invoice` → Invoice, `bill` → Bill (old rows, plain text, not clickable). |
| Trigger labels | `auto` → Automatic, `manual` → Manual. |
| History row tap | invoice row opens the PDF by `invoice_id`; receipt row opens the PDF by `payment_id`. |
| Refresh | Loads on open and on the **Refresh** button. After an action that triggers an automatic message, the card reloads **once** 6 seconds later (no polling). |
| Errors | Network error → "Unable to reach the server…"; 401 → "session expired"; 403/503 → backend text. Retry button on a failed load. |

### 2.3 When the web page refreshes the card

`OrderDetail.jsx` increments `whatsAppRefresh` after: **Confirm Order**, **Confirm Pickup**, and **Record Payment** (the `CollectPaymentDrawer`). The card then reloads immediately and once more after 6 s, because the backend sends in the background.

### 2.4 Other WhatsApp-looking features on web (a different feature, do not mix up)

`DeliveryDetail.jsx` and `InvoicePaymentLinks.jsx` open `wa.me` links (the user's own WhatsApp, manually). That is not the backend send. It is not part of this document.

---

## 3. When the backend sends automatically (checked in the backend source)

The app triggers these by doing its normal work. **No extra call is needed.**

| Message | Backend trigger | Endpoint the client calls |
|---|---|---|
| **Receipt** | a payment is recorded for an order | `POST /orders/{id}/payments`, `POST /customers/{id}/payments`, `POST /payment-receipts`, order create with a payment, direct invoice create with a payment |
| **Receipt** | an admin approves a collection | `PATCH /deliveries/collections/{id}/reconcile` |
| **Invoice** | delivery confirmed (partial or full) | `POST /deliveries/{id}/confirm` |
| **Invoice** | pickup confirmed | `POST /orders/{id}/pickup/confirm`, and the pickup path of order create |
| **Invoice** | delivery marked Delivered | `PATCH /deliveries/{id}/status` |
| **Invoice** | invoice created for an order already delivered | `POST /invoices/orders/{order_id}/invoice` |

Facts to keep in mind:

- Each payment's receipt and each invoice goes out automatically **at most once**. A manual send always sends again.
- A delivery partner's collection is **Awaiting Approval**. The payment, and therefore the receipt, only exists after approval. **No receipt at submission.**
- A WhatsApp failure never fails the payment or the delivery. The history row appears seconds later.
- The message goes to the customer's main phone (else the alternate), and it must be a valid Indian mobile number; otherwise the row is `skipped`.

---

## 4. Endpoints Flutter must add

All need `Authorization: Bearer <token>`. Base URL `https://crm-saas-backend.bsmart.workers.dev`. `{order_id}` may be the UUID or the order number.

| # | Purpose | Method and path | Body | Needed permission | Timeout |
|---|---|---|---|---|---|
| 1 | History + availability | `GET /orders/{order_id}/whatsapp` | none | `sales_orders` view | default 20 s |
| 2 | Send **Invoice** | `POST /orders/{order_id}/whatsapp/invoice` | none = latest invoice, or `{"invoice_id": "…"}` | `sales_orders` **edit** | **60 s** |
| 3 | Send **Receipt** | `POST /orders/{order_id}/whatsapp/receipt` | `{"payment_id": "…"}` (required) | `sales_orders` **edit** | **60 s** |
| 4 | Invoice PDF | `GET /invoices/{invoice_id}/pdf?format=detailed` (or `simple`) | none | `invoices` view | 60 s |
| 5 | Receipt PDF | `GET /orders/{order_id}/payments/{payment_id}/receipt/pdf` (`?download=true` = attachment) | none | `sales_orders` view | 60 s |

Supporting data the screen needs:

| Need | Source |
|---|---|
| Latest invoice of the order (number, total, date, status, credit-note flag) | `GET /invoices?order_id={id}` (needs `invoices` view; if the user lacks it, hide the invoice row's detail and use `order.invoice_id` / `invoice_number` from the order) |
| The order's payments (id, order_id, receipt_number, amount, payment_mode, received_on, status) | `payments[]` inside `GET /orders/{id}` (already fetched by `fetchOrderById`) |

Plan gates: `sales.orders` for all order endpoints, `invoice.sales_invoices` for the invoice PDF, `notifications.whatsapp_delivery` for sending. They surface as 403 with a `message`, or as `available: false` with `unavailable_reason`.

Error handling for all five is in section 7 of the companion document. `detail` can be a string, a list, or an object (`{code, feature, message}`).

---

## 5. What the Flutter app has today and what is missing

### 5.1 Current state (checked in the zip)

| Area | File | What exists | Gap |
|---|---|---|---|
| API base | `lib/constants/api_constants.dart` | `ordersDetail`, `ordersPayments`, `ordersPickupConfirm`, `ordersConfirm`, `deliveriesChallanPdf`, customer payment endpoints | No endpoint for `/orders/{id}/whatsapp…`, `/invoices/{id}/pdf`, or the receipt PDF |
| API service | `lib/services/api_service.dart` | `_send` (20 s default timeout, 401 refresh retry, GET cache 2 min fresh + 1 h stale-while-revalidate, cache invalidated per first path segment after a write) | No WhatsApp / invoice PDF / receipt PDF methods. `downloadDeliveryChallan` (≈ line 1183) is the pattern to copy for PDF bytes. |
| Provider | `lib/providers/api_provider.dart` | `can(module, action)` (line ≈ 43), `fetchOrderById`, wrappers | No wrappers for the 5 calls |
| Admin order detail | `lib/screens/admin/orders/order_detail_screen.dart` | Sections: header, **Order Summary**, **Delivery & Customer**, **Items**; the order is a raw `Map<String, dynamic>` (`_order`); actions: Cancel | No payments section, no invoice section, no WhatsApp card |
| Delivery / sales-manager order detail | `lib/screens/delivery/orders/delivery_customer_order_detail_screen.dart` | Items + totals (Paid Amount, Balance), order info | Same: nothing |
| Delivery detail | `lib/screens/delivery/deliveries/delivery_detail_screen.dart` | `_downloadChallan` (≈ line 172) only shows `"Delivery challan downloaded (N bytes)"`; confirm payload (≈ lines 318–337) | PDF is never opened. See finding F2. |
| Collection | `lib/screens/shared/payment_collection_screen.dart` | `_recordCollection` (≈ line 172) → "Collection recorded successfully." | Wording does not say "awaiting approval". |
| Invoices screen | `lib/screens/admin/invoices/invoices_screen.dart` | **Hard-coded demo data** | No real invoices at all |
| Quotation | `lib/screens/admin/quotations/quotation_detail_screen.dart` | `_downloadPdf` shows only a byte count | same PDF problem |
| Packages | `pubspec.yaml` | `http`, `url_launcher`, `shared_preferences`, `provider`, `image_picker`… | **No** `path_provider`, `open_filex`, `share_plus`. The app also builds for web, so file handling must be platform-aware. |

Which screen opens from where (`admin_orders_screen.dart`, `_openOrderDetails`, ≈ line 352): the Admin list opens `OrderDetailScreen`; the **sales-manager shell** opens `DeliveryCustomerOrderDetailScreen`. `DeliveryCustomerOrderDetailScreen` is also opened from `delivery_customer_detail_screen.dart`. **Both screens need the WhatsApp card**, or one shared widget used by both.

### 5.2 Which Flutter roles get which buttons

Use `ApiProvider.can(module, action)`; never hard-code roles. The web uses the same permissions.

| Control | Condition |
|---|---|
| WhatsApp card visible | `can('sales_orders','view')` (the order screen itself needs it) |
| **Send Invoice**, **Send Receipt** | `history.available == true` **and** `can('sales_orders','edit')` |
| **View / Download Receipt** | `can('sales_orders','view')` |
| **View / Download Invoice** | `can('invoices','view')`; if false, hide the two buttons (do not show a button that answers 403) |

A delivery partner normally has no `sales_orders` edit permission, so for them the card shows history and receipt/invoice viewing only. That is correct and needs no role special-casing.

---

## 6. What to build in Flutter

### 6.1 Plumbing (do first)

1. **Endpoints** in `api_constants.dart`: `ordersWhatsapp`, `ordersWhatsappInvoice`, `ordersWhatsappReceipt`, `invoicesPdf`, `ordersPaymentReceiptPdf`.
2. **ApiService methods** (copy the shape of `downloadDeliveryChallan` for PDF bytes):
   - `fetchOrderWhatsApp(orderId)`: GET, **must not be served from the GET cache** (see 6.4).
   - `sendOrderInvoiceWhatsApp(orderId, {invoiceId})`: POST, `timeout: Duration(seconds: 60)`, `retryOnTimeout: false` (a retry would send a second message).
   - `sendPaymentReceiptWhatsApp(orderId, paymentId)`: same.
   - `downloadInvoicePdf(invoiceId, {format})` and `downloadPaymentReceiptPdf(orderId, paymentId, {download})`: return bytes, 60 s timeout. On a non-200, decode the body as text/JSON and throw the readable message.
3. **ApiProvider wrappers** for the five.
4. **Model** `OrderWhatsAppMessage` (id, payment_id, invoice_id, kind, trigger, status, error, to_phone, document_name, created_at, sent_at) and `OrderWhatsAppHistory` (available, unavailable_reason, messages). `status` lower-cased; unknown values shown as-is.
5. **PDF open / share helper** (one shared function used everywhere, including the existing challan and quotation downloads):
   - Mobile: `path_provider` (temp dir) + write bytes + `open_filex` to open; `share_plus` for the Download/Share button.
   - Web: create a blob and open / download it (`dart:html` / `package:web`), because there is no temp file.
   - Add the three packages to `pubspec.yaml`. On iOS no extra permission is needed for the temp directory; on Android 11+ the temp dir needs none either.
6. **Do not** log the Authorization header, and do not put the token in a URL. The PDFs are token-gated, so a plain `url_launcher` on the endpoint will not work.

### 6.2 The WhatsApp card widget (one shared widget)

Create `OrderWhatsAppCard(order, canSend, refreshSignal)` in `lib/widgets/` and mount it in both order-detail screens. Place it **after Items / totals** (the web shows it under the order summary).

Layout and behaviour (same rules as section 2.2):

| Block | Content |
|---|---|
| Header | title "WhatsApp" + Refresh icon button |
| State | loading skeleton, error strip with Retry, amber strip when `available == false` |
| Order Invoice | latest sendable invoice (number, total, date, "Latest of N invoices"); buttons **Send Invoice**, **View Invoice**, **Download / Share Invoice**; "Invoice not generated yet." when none |
| Result strip | green / amber / red after a manual send |
| Payment Receipts | one row per payment where `payment.order_id == order.id`; amount, receipt number, date, mode, "Voided" label; buttons **Send Receipt**, **View Receipt**, **Download / Share Receipt** |
| Message History | list, newest first; kind, Automatic/Manual, status chip, masked phone, time, document name (tap opens PDF), red/amber `error` for failed/skipped |

Button logic:

- Each button has its own busy flag and a guard that ignores a second tap while running (the app has no duplicate protection on the server).
- Show a spinner on the pressed button; keep the others usable.
- After any Send, read the returned row's `status`. Messages:
  - `sent` → "Invoice sent on WhatsApp." / "Receipt sent on WhatsApp."
  - `queued` → "… queued for WhatsApp."
  - `skipped` → "Invoice/Receipt was not sent. {error}"
  - `failed` → "{error}" (for invoices the backend text is written for users) or "Receipt could not be sent on WhatsApp. {error}"
- Reload history afterwards.
- Send during a request that takes up to 60 s: show the spinner on the button; do not block the screen.

### 6.3 Where to call it and when to refresh

| Screen / event | Action |
|---|---|
| Open order detail | load history + invoices once |
| Pull to refresh on order detail | reload order **and** the card |
| After a successful **Confirm Pickup** (`confirmOrderPickup`) | reload history now and once more after ~6 s |
| After a successful **Record Order Payment** (`recordOrderPayment`) | same |
| After **Confirm Order** | same (invoice may be created) |
| After the user comes back from a delivery confirm or collection screen | the existing `if (mounted) _loadOrders()` pattern, plus the card refresh |
| Never | no tight polling loop |

Note: `recordOrderPayment` and `confirmOrderPickup` exist in `ApiService` / `ApiProvider` but **no screen calls them today**. If the Flutter app is meant to record order payments or confirm pickups, those screens are missing too; they are the actions that trigger the automatic receipt/invoice in the web app (see F4).

### 6.4 The GET cache must not hide new rows

`ApiService._send` caches every GET (2 min fresh, 1 h stale-while-revalidate) and clears the cache per first path segment after any non-GET. Effects on this feature:

- Sends from the app (`POST /orders/...`) invalidate the `orders` segment, so a reload after a manual send is fresh.
- But **automatic** rows are created by the backend after *other* calls (`/deliveries`, `/customers`, `/payment-receipts`), so `/orders/{id}/whatsapp` may still be cached and show an old list.
- Fix: give `fetchOrderWhatsApp` a `bypassCache` option (or call `_sendUncached`) and use it for every load of the card. Do the same for `fetchOrderById` when reached from the card's refresh, so `payments[]` is also fresh.

### 6.5 Invoices screen

`lib/screens/admin/invoices/invoices_screen.dart` uses hard-coded demo data. WhatsApp does not require this screen (it lives on the order). If you later build a real invoice list/detail, reuse the same invoice PDF helper and, on the detail, add the same **Send Invoice** only through `POST /orders/{order_id}/whatsapp/invoice` with that `invoice_id` (the invoice's `order_id` is required; a direct invoice with no order has no WhatsApp send).

### 6.6 Collection success message

`payment_collection_screen.dart` `_recordCollection` says "Collection recorded successfully." For a delivery partner the collection is **Awaiting Approval**; the receipt is sent when an admin approves. Suggested text: *"Collection submitted. It is awaiting approval; the customer's receipt is sent after approval."* (only when the response/payment `status` is awaiting approval; an admin who records directly gets the plain "recorded" text).

---

## 7. Flows Flutter must support (end to end)

1. **Home delivery, partial then full**
   Partner confirms delivery 1 (`POST /deliveries/{id}/confirm`) → backend sends the invoice automatically (once) and, if a payment was taken at that moment, the receipt. Order detail card shows the new rows after ~6 s. Delivery 2 → **no second invoice message**, receipts only for new payments.
2. **Takeaway / pickup**
   Confirm pickup → automatic invoice (+ receipt if paid). Card refresh.
3. **Collection by a delivery partner**
   Submit collection → status Awaiting Approval → no message. Admin approves → receipt row appears.
4. **Admin records an order payment**
   Receipt goes out automatically; the row shows in Payment Receipts and in history.
5. **Manual re-send** (admin/sales with `sales_orders` edit)
   Tap Send Invoice / Send Receipt → spinner (≤ 60 s) → result strip → history reloads with a `manual` row.
6. **Failure paths**
   No valid Indian mobile → `skipped` with the reason; tell the user to fix the customer's phone then re-send. `available == false` → buttons hidden, reason shown. 403 locked company → show the message.
7. **View / download**
   Tap View → fetch bytes with the token → open in the system viewer; tap Download/Share → share sheet / browser download.

---

## 8. Findings in the current Flutter code that affect this feature

| # | Finding | Impact | Suggested change |
|---|---|---|---|
| F1 | PDF "downloads" (delivery challan, quotation) only show "N bytes" and never open the file | Same flaw would break invoice/receipt viewing | Build the shared PDF helper (6.1) and reuse it for challan and quotation too |
| F2 | `delivery_detail_screen.dart` confirm payload sends `payment_amount`, `payment_method`, `payment_proof_url` (and `create_delivery_order_screen` sends `payment_amount`, `payment_method`) | The backend's delivery-confirm endpoint does **not** record these as a payment. No payment → no receipt from the delivery flow. Money has to be recorded through the collection / order-payment endpoints. | Do not assume a payment is recorded because the confirm payload contained one. Confirm with the backend owner which endpoint should record the payment, and record it there so the receipt is sent. Show the card so the user can see whether a receipt exists. |
| F3 | `recordOrderPayment` and `confirmOrderPickup` are defined but unused | Receipts/invoices for those paths cannot be produced from the app | Decide whether the app needs those screens (web has them) |
| F4 | GET cache can show an old WhatsApp history | New automatic rows look "missing" | 6.4 |
| F5 | Collection snackbar says "recorded successfully" for an approval-pending collection | User thinks the customer already got a receipt | 6.6 |
| F6 | Invoices screen is demo data | No real invoice list in the app | Optional, 6.5 |
| F7 | The app targets web too, but PDF helpers rely on files | Mobile-only code would break the web build | Platform-conditional helper (6.1) |

---

## 9. Test checklist for the Flutter work

Use a customer whose phone is **your own** number. Every send is real and billed.

| # | Test | Expected |
|---|---|---|
| 1 | Open an order with no WhatsApp activity | Card shows "Invoice not generated yet" or the invoice, no receipts, "No WhatsApp messages for this order yet." |
| 2 | Open as a user without `sales_orders` edit | No Send buttons; View buttons and history visible |
| 3 | Open as a user without `invoices` view | Invoice View/Download hidden |
| 4 | `available == false` company | Amber reason, no Send buttons, history still listed |
| 5 | Record an order payment (if the screen exists) | Receipt row appears after ≤ 6 s; "Partially Paid" then "Fully Paid" PDFs on the phone |
| 6 | Confirm pickup / delivery | One invoice row; second partial delivery adds none |
| 7 | Submit a collection as delivery partner | Message says awaiting approval; no receipt row |
| 8 | Admin approves that collection | Receipt row appears |
| 9 | Tap Send Invoice twice quickly | One request, one message |
| 10 | Send Receipt for a payment | New `manual` row; phone gets the PDF |
| 11 | Customer with no valid mobile | `skipped` + the reason text, amber |
| 12 | View Invoice / View Receipt | PDF opens in the system viewer, same content as web |
| 13 | Download/Share | Share sheet (mobile) / file download (web) |
| 14 | Airplane mode during Send | Friendly error, button usable again, no crash |
| 15 | Token expires during a 60 s send | One silent token refresh, then the request is repeated once (a 401 means the server rejected it before doing anything). A timeout must **not** be retried for the Send POSTs |
| 16 | Receipt for a payment of another order | Not listed (filtered by `order_id`) |
| 17 | Voided payment | "Voided", no buttons |
| 18 | Old `bill` row in history | Label "Bill", not clickable, no re-send |
| 19 | Web build | PDF opens / downloads through the browser path |
| 20 | Pull to refresh | Card shows fresh rows (cache bypassed) |

---

## 10. Order of work (suggested)

1. Packages + shared PDF helper (fixes challan/quotation too).
2. Endpoints, ApiService, ApiProvider, models.
3. `OrderWhatsAppCard` and mount it in both order-detail screens.
4. Refresh hooks after pickup / payment / confirm.
5. Collection message wording.
6. Decide on F2 / F3 with the backend owner.
7. Run the checklist with a test company.

Open points to confirm with the backend owner before coding: F2 (which endpoint records a payment taken at delivery), and whether the delivery-partner role should ever see Send buttons (today the permission rule hides them).
