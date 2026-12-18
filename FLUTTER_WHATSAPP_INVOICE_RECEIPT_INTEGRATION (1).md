# WhatsApp Invoice and Payment Receipt: Flutter Integration Guide

## 1. Read this first

Customers get their **Invoice** and their **Payment Receipt** as a PDF on WhatsApp. **The backend does all of it.**

**The Flutter app never talks to MSG91 or WhatsApp.** It does not build the WhatsApp PDF and it does not send the message itself. The app only does four things, all against our backend:

| # | What the app does | Needed? |
|---|---|---|
| 1 | Record a payment, or confirm a delivery or pickup, as it already does | The WhatsApp message then goes out **automatically**. No extra call. |
| 2 | Show the WhatsApp history of an order (sent, failed, skipped) | Recommended |
| 3 | Let the user **re-send** an invoice or a receipt by hand | Optional |
| 4 | Open or share the **Invoice PDF** and the **Receipt PDF** inside the app | Optional |

You do **not** need an MSG91 account, AuthKey, template id or any WhatsApp package.

If your app only records payments and confirms deliveries, you have to do **nothing** for WhatsApp to work. Sections 5 to 8 are for the order screen features (2, 3 and 4).

---

## 2. How it works

```
Flutter app                    Our backend                              MSG91 / WhatsApp
   | record payment /            |                                           |
   | confirm delivery            |                                           |
   |---------------------------->| save the work and COMMIT                  |
   |<-- 200 (normal answer) -----|                                           |
   |                             | (after the commit, in the background)     |
   |                             | build the PDF, store it                   |
   |                             |---- template message + PDF link --------->|--> customer's WhatsApp
   |                             | save a row in the order's history         |
   |                             |    queued -> sent | failed | skipped       |
   |                                                                         |
   | GET /orders/{id}/whatsapp   |                                           |
   |---------------------------->| returns that history                      |
   |<----------------------------|                                           |
```

- A WhatsApp problem **never** fails or slows down a payment or a delivery. The normal answer comes back first and the message is sent after it.
- Because the send is in the background, the history row appears a few seconds after the action. Refresh it (pull to refresh, or one reload after 3 to 5 seconds). Do not poll in a tight loop.
- **`sent` means MSG91 accepted the message. It does not mean delivered or read.** Never show "Delivered" or "Read".

---

## 3. When messages are sent automatically

| Message | Sent automatically when | Not sent when |
|---|---|---|
| **Receipt** | A payment is recorded against an order. A partial payment gets a "Partially Paid" receipt. The payment that settles the order gets a "Fully Paid" one. | The payment has no order (a general payment). |
| **Invoice** | A delivery is confirmed (partial or full), a takeaway order is picked up, an order is marked "Delivered", or an invoice is created for an order that was already delivered. Every invoice of the order that has not been sent yet goes out. | Nothing has been delivered yet. Credit notes and returned, void or cancelled invoices are never sent. |

Rules you should know:

- **Each payment's receipt and each invoice goes out automatically at most once.** Confirming a second partial delivery does not send the same invoice again.
- A **manual** send (section 6) always makes a new attempt, even if it was sent before.
- **Collections need approval first.** When a delivery partner submits a collection, the status is "Awaiting Approval". The payment and its receipt are created when an admin approves it, so the receipt goes out **at approval**, not at submission.
- A home delivery order usually has **one invoice for the whole order**, created with the order. It is sent when the first delivery (partial or full) is confirmed.
- If something is delivered but the order has **no invoice yet**, the history shows one `skipped` row with the reason below, and the invoice is sent when it is created.

Both messages go to the customer's mobile number (the main phone, otherwise the alternate mobile). It must be a valid **Indian** mobile number. Otherwise the row is `skipped` with the reason "Customer has no valid Indian mobile number".

---

## 4. What the customer receives

- A WhatsApp template message from the **company's WhatsApp Business number**, with the PDF attached as a document. The text is a fixed template (customer name, store name, order number, amounts and dates). The app cannot change it.
- **Invoice PDF:** the same tax invoice PDF the web app downloads (`GET /invoices/{id}/pdf`, detailed format), using the company's own invoice settings (logo, signature, template, terms).
- **Receipt PDF:** one payment. It shows "Payment Received!", the amount, order id, date and time, payment method, the items, the totals, and a payment summary: Order Total, Paid so far, Balance Due and a label **FULLY PAID**, **PARTIALLY PAID** or **UNPAID**. "Paid so far" is the total up to and including **that** payment.
- **Receipt Banner:** if the company has set a Receipt Banner (Company Settings > Branding & Identity), it is printed across the top of the receipt. If not, there is no banner. The banner is read when the PDF is **built**, so changing or removing it also changes receipts that are opened or re-sent later.
- The document link in the WhatsApp message works for 24 hours (WhatsApp copies the file when it delivers).

---

## 5. Base URL, auth, permissions

```
https://crm-saas-backend.bsmart.workers.dev
```

Every call below needs `Authorization: Bearer <access_token>` (the same session as the rest of the app; refresh handling is in section 8 of the OTP guide). Send JSON bodies with `Content-Type: application/json`.

| Call | Staff permission needed |
|---|---|
| `GET` history, `GET` receipt PDF | `sales_orders` **view** |
| `POST /orders/{order_id}/whatsapp/invoice` (re-send **invoice**) | `sales_orders` **edit** |
| `POST /orders/{order_id}/whatsapp/receipt` (re-send **receipt**) | `sales_orders` **edit** |
| `GET /invoices/{id}/pdf` (invoice PDF in the app) | `invoices` **view** (a different permission) |

Other gates:

- **Scope:** an order outside the user's data scope answers **404 "Sales order not found"**, as if it did not exist.
- **Plan:** all order endpoints need the plan feature `sales.orders`, and the invoice PDF needs `invoice.sales_invoices`. **Sending** also needs `notifications.whatsapp_delivery`.
- **Locked company** (trial expired or suspended): re-sending is refused with 403 (see section 7).

`{order_id}` can be the order's UUID **or** its order number (for example `SO-10001-2026-1264`).

---

## 6. The endpoints

The invoice and the receipt are **two different documents with two separate APIs each**: one POST to send it on WhatsApp, one GET to open its PDF. There are 5 calls in total:

| # | Purpose | Method and path | Section |
|---|---|---|---|
| 1 | WhatsApp history and availability | `GET /orders/{order_id}/whatsapp` | 6.1 |
| 2 | **Send the INVOICE** on WhatsApp | `POST /orders/{order_id}/whatsapp/invoice` | 6.2 |
| 3 | **Send the RECEIPT** on WhatsApp | `POST /orders/{order_id}/whatsapp/receipt` | 6.3 |
| 4 | **Invoice PDF** (open in the app) | `GET /invoices/{invoice_id}/pdf?format=detailed` | 6.5 |
| 5 | **Receipt PDF** (open in the app) | `GET /orders/{order_id}/payments/{payment_id}/receipt/pdf` | 6.5 |

The two POST calls differ in what they need: the invoice POST takes an optional `invoice_id` (no body means the latest invoice), the receipt POST **requires** a `payment_id`. Both return the same history-row shape.

### 6.1 History and availability

`GET /orders/{order_id}/whatsapp`

```json
{
  "available": true,
  "unavailable_reason": null,
  "messages": [
    {
      "id": "6f1c…",
      "order_id": "fb62…",
      "payment_id": "ffac…",
      "invoice_id": null,
      "kind": "receipt",
      "trigger": "auto",
      "status": "sent",
      "error": null,
      "to_phone": "+91******10",
      "document_url": "/files/9d3e…",
      "document_name": "Receipt-SO-10001-2026-1264-RCPT-10001-2026-1106.pdf",
      "requested_by": "3b7a…",
      "created_at": "2026-12-07T09:41:12Z",
      "sent_at": "2026-12-07T09:41:15Z"
    }
  ]
}
```

- `messages` is **newest first**.
- `kind`: `invoice` or `receipt`. Very old rows can be `bill`; show them as "Bill" and do not offer a re-send.
- A `receipt` row has `payment_id`. An `invoice` row has `invoice_id`.
- `trigger`: `auto` (sent by the system) or `manual` (someone pressed re-send).
- `to_phone` is already **masked**. The full number is never returned.
- `available: false` means this company cannot send right now. `unavailable_reason` is the text to show, for example `WhatsApp sending is not set up` or `WhatsApp messages are not available on the current plan`. Hide or disable the re-send buttons in that case. The history list can still be shown.

**Status values**

| `status` | Meaning | Suggested label | `error` |
|---|---|---|---|
| `queued` | Being prepared or sent right now | Sending... | none |
| `sent` | Accepted by the WhatsApp provider | Sent to WhatsApp | none |
| `failed` | The attempt failed | Failed | shown to the user |
| `skipped` | Nothing was attempted | Not sent | shown to the user |

**`error` texts (safe to show as they are)**

| Text | Meaning |
|---|---|
| Customer has no valid Indian mobile number | Fix the customer's phone, then re-send |
| The customer's number could not receive the WhatsApp message | The number is not on WhatsApp |
| WhatsApp template or account settings were rejected by the provider | A company or setup problem; tell an admin |
| WhatsApp provider is unavailable; try again later | Temporary; re-send later |
| The PDF could not be prepared | Re-send later; report it if it keeps happening |
| Delivered, but the order has no invoice yet: it is sent when the invoice is generated | Nothing to do; it goes out when the invoice exists |

### 6.2 Re-send an invoice

`POST /orders/{order_id}/whatsapp/invoice`

Send the **latest** invoice of the order: no body (or `{}`).

```json
{ "invoice_id": "a1b2…" }
```

Send **that** invoice: pass its id. Invoice ids come from the order (`invoice_id`), or from `invoice_id` in the history rows.

An invoice can be sent by hand at any time once it exists, even before delivery. Credit notes and returned invoices cannot be sent.

### 6.3 Re-send a receipt

`POST /orders/{order_id}/whatsapp/receipt`

```json
{ "payment_id": "ffac…" }
```

`payment_id` must be a payment **made against this order**. Payment ids come from `payments[]` in `GET /orders/{order_id}`.

> Careful: `payments[]` can also contain money that reached this order through allocation of a general collection. Those rows have a different `order_id` and a receipt for them answers **404**. Offer "Send receipt" and "View receipt" only for payments whose `order_id` equals the order you are looking at.

### 6.4 The answer of a re-send

Both POST calls return one history row (same shape as in 6.1). **The call is synchronous**: the backend builds the PDF and calls the provider before it answers, so it can take several seconds. Use a **60 second timeout**.

> **A re-send can return 200 with `status: "failed"` or `"skipped"`.** The HTTP status only says the request was handled. Always read `status` and `error` in the answer and show them.

There is **no duplicate protection**. Two taps send two real WhatsApp messages. Disable the button while the request runs.

### 6.5 PDFs for the app screens

| What | Request |
|---|---|
| Invoice PDF | `GET /invoices/{invoice_id}/pdf?format=detailed` (or `format=simple` for the short customer copy) |
| Receipt PDF | `GET /orders/{order_id}/payments/{payment_id}/receipt/pdf` (add `?download=true` to get an attachment instead of inline) |

Both return `application/pdf` and **need the bearer token**, so you cannot hand the URL to a browser or a PDF viewer widget. Download the bytes with the header, save them to a temporary file, then open or share the file (sample code in section 9).

`document_url` in a history row (`/files/{id}`) is the exact PDF that was sent to the customer. `GET /files/{id}` needs no token (the id is the secret) and answers with a redirect to a temporary link. Prefer 6.5 for screens; use `document_url` only if you want to show "the file as it was sent".

---

## 7. Errors

| Status | When | What the app should do |
|---|---|---|
| 400 `This order has no invoice yet` | Re-send invoice on an order without an invoice | Show it |
| 401 | Token expired | Refresh once and repeat; if refresh fails, go to login |
| 403 string, `You do not have permission to perform this action` | Role lacks `sales_orders` edit (re-send) or `invoices` view (invoice PDF) | Hide the matching button for this user |
| 403 string, `Your trial has expired. Please upgrade your plan to continue.` (or suspended / inactive) | Locked company | Show it |
| 403 **object** `{ "code": "PLAN_FEATURE_NOT_AVAILABLE", "feature": "...", "message": "..." }` | Plan lacks a feature | Show `message` |
| 404 `Sales order not found` | Wrong id, or outside the user's scope | Go back |
| 404 `Invoice not found for this order (credit notes and returned invoices are not sent)` | Bad `invoice_id` | Show it |
| 404 `Payment not found for this order` | Bad `payment_id`, or a payment of another order | Show it |
| 422 | Malformed body | Developer error |
| 503 `WhatsApp sending is not set up` | WhatsApp is not configured on the server | Hide the buttons |

`detail` is usually a string, sometimes a list (validation) and sometimes an object (the plan error). Handle all three. A PDF request made with a blob/bytes response still gets a JSON error body, so decode it as text on a non-200 answer.

---

## 8. Limits and things that are not in the app's hands

- The message **text** and the **template** are fixed on the server. Template changes need our team and WhatsApp approval.
- Sending can be switched off for a company by plan. Then `available` is `false`.
- WhatsApp and MSG91 charge per message. Every manual re-send is a **real, paid message** to a real customer.
- A message to a customer who has not chatted with the company in 24 hours works because it is a template message. If the customer's number is not on WhatsApp, the row is `failed` with the "could not receive" text.

---

## 9. Flutter implementation

Reference code. It was **not compiled**, so adapt it to your app's state management, your own HTTP and token handling, and your design.

```yaml
# pubspec.yaml
dependencies:
  http: ^1.2.0
  path_provider: ^2.1.0
  open_filex: ^4.4.0      # open the saved PDF in the phone's viewer
  # share_plus: ^9.0.0    # optional: share the PDF file
```

### `order_whatsapp_api.dart`

```dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

const _base = 'https://crm-saas-backend.bsmart.workers.dev';

class ApiException implements Exception {
  ApiException(this.statusCode, this.message);

  /// 0 means there was no response (network problem or timeout).
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

class WhatsAppMessage {
  WhatsAppMessage.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        kind = (j['kind'] ?? '') as String,
        trigger = (j['trigger'] ?? '') as String,
        status = ((j['status'] ?? '') as String).toLowerCase(),
        error = j['error'] as String?,
        toPhone = j['to_phone'] as String?,
        paymentId = j['payment_id'] as String?,
        invoiceId = j['invoice_id'] as String?,
        documentName = j['document_name'] as String?,
        createdAt = DateTime.parse(j['created_at'] as String),
        sentAt = j['sent_at'] == null ? null : DateTime.parse(j['sent_at'] as String);

  final String id, kind, trigger, status;
  final String? error, toPhone, paymentId, invoiceId, documentName;
  final DateTime createdAt;
  final DateTime? sentAt;

  bool get isSent => status == 'sent'; // accepted by the provider, NOT delivered
}

class OrderWhatsAppStatus {
  OrderWhatsAppStatus(this.available, this.unavailableReason, this.messages);
  final bool available;
  final String? unavailableReason;
  final List<WhatsAppMessage> messages; // newest first
}

class OrderWhatsAppApi {
  /// [token] returns the current access token. Add your own refresh-and-retry-once
  /// on 401 (see section 8 of the OTP guide).
  OrderWhatsAppApi({required this.token, http.Client? client}) : _client = client ?? http.Client();

  final Future<String> Function() token;
  final http.Client _client;

  Future<Map<String, String>> _headers({bool json = false}) async => {
        'Authorization': 'Bearer ${await token()}',
        if (json) 'Content-Type': 'application/json',
      };

  // detail can be a String, a List (validation) or a Map (plan error).
  String _detail(http.Response r, String fallback) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      final detail = d is Map ? d['detail'] : null;
      if (detail is String && detail.isNotEmpty) return detail;
      if (detail is List) {
        final msgs = detail.map((e) => e is Map ? '${e['msg']}' : '$e').where((s) => s.isNotEmpty);
        if (msgs.isNotEmpty) return msgs.join(', ');
      }
      if (detail is Map && detail['message'] is String) return detail['message'] as String;
    } catch (_) {}
    return fallback;
  }

  Future<http.Response> _run(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(const Duration(seconds: 60));
    } on SocketException {
      throw ApiException(0, 'No internet connection. Please try again.');
    } on http.ClientException {
      throw ApiException(0, 'No internet connection. Please try again.');
    } on Exception {
      throw ApiException(0, 'The request took too long. Please try again.');
    }
  }

  Never _fail(http.Response r, String fallback) {
    if (r.statusCode == 401) throw ApiException(401, 'Your session has expired. Please sign in again.');
    throw ApiException(r.statusCode, r.statusCode >= 500 ? fallback : _detail(r, fallback));
  }

  Future<OrderWhatsAppStatus> status(String orderId) async {
    final r = await _run(() async => _client.get(Uri.parse('$_base/orders/$orderId/whatsapp'), headers: await _headers()));
    if (r.statusCode != 200) _fail(r, 'Unable to load WhatsApp status.');
    final d = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    return OrderWhatsAppStatus(
      d['available'] == true,
      d['unavailable_reason'] as String?,
      ((d['messages'] ?? []) as List).map((e) => WhatsAppMessage.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  /// A 200 answer can still carry status "failed" or "skipped": check [WhatsAppMessage.status].
  Future<WhatsAppMessage> sendInvoice(String orderId, {String? invoiceId}) async {
    final r = await _run(() async => _client.post(
          Uri.parse('$_base/orders/$orderId/whatsapp/invoice'),
          headers: await _headers(json: true),
          body: jsonEncode(invoiceId == null ? <String, dynamic>{} : {'invoice_id': invoiceId}),
        ));
    if (r.statusCode != 200) _fail(r, 'Invoice could not be sent on WhatsApp.');
    return WhatsAppMessage.fromJson(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
  }

  Future<WhatsAppMessage> sendReceipt(String orderId, String paymentId) async {
    final r = await _run(() async => _client.post(
          Uri.parse('$_base/orders/$orderId/whatsapp/receipt'),
          headers: await _headers(json: true),
          body: jsonEncode({'payment_id': paymentId}),
        ));
    if (r.statusCode != 200) _fail(r, 'Receipt could not be sent on WhatsApp.');
    return WhatsAppMessage.fromJson(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
  }

  Future<Uint8List> invoicePdf(String invoiceId, {bool simple = false}) async {
    final r = await _run(() async => _client.get(
          Uri.parse('$_base/invoices/$invoiceId/pdf?format=${simple ? 'simple' : 'detailed'}'),
          headers: await _headers(),
        ));
    if (r.statusCode != 200) _fail(r, 'The invoice PDF could not be loaded.');
    return r.bodyBytes;
  }

  Future<Uint8List> receiptPdf(String orderId, String paymentId) async {
    final r = await _run(() async => _client.get(
          Uri.parse('$_base/orders/$orderId/payments/$paymentId/receipt/pdf'),
          headers: await _headers(),
        ));
    if (r.statusCode != 200) _fail(r, 'The receipt PDF could not be loaded.');
    return r.bodyBytes;
  }
}

/// Saves the PDF to a temporary file and opens it in the phone's PDF viewer.
Future<void> openPdfBytes(Uint8List bytes, String fileName) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  await file.writeAsBytes(bytes, flush: true);
  await OpenFilex.open(file.path);
}
```

### How a screen can use it (outline)

```dart
// Order detail screen: "WhatsApp" card
final status = await api.status(order.id);

if (!status.available) {
  // show status.unavailableReason, hide the Send buttons
}

// Send receipt button (only for payments where payment.orderId == order.id)
setState(() => _sending = true);                    // disable the button: no duplicate protection
try {
  final m = await api.sendReceipt(order.id, payment.id);
  if (m.status == 'sent') {
    toast('Receipt sent to WhatsApp');
  } else {
    toast(m.error ?? 'Receipt was not sent');       // failed / skipped come back as 200
  }
  await reloadHistory();
} on ApiException catch (e) {
  toast(e.message);
} finally {
  setState(() => _sending = false);
}

// View receipt
final bytes = await api.receiptPdf(order.id, payment.id);
await openPdfBytes(bytes, 'Receipt-${payment.receiptNumber}.pdf');
```

For the history list, map `status` to a chip: `sent` green "Sent to WhatsApp", `queued` grey "Sending...", `failed` red "Failed", `skipped` amber "Not sent", and show `error` under the chip when it is not empty. Show `kind`, the payment's receipt number or the invoice number, `to_phone` (already masked) and `created_at`.

---

## 10. What to show when

| Situation | Show |
|---|---|
| Payment just recorded | Nothing special. The receipt goes out by itself. Optionally reload history after 3 to 5 seconds. |
| Collection submitted by a delivery partner | Payment status "Awaiting Approval". No receipt yet. |
| Collection approved by an admin | A receipt row appears in the history shortly after. |
| First delivery confirmed | An invoice row appears (once per invoice). |
| History row `skipped` with "no valid Indian mobile number" | Tell the user to fix the customer's phone, then re-send |
| `available` is false | Hide the buttons, show `unavailable_reason` |

---

## 11. Test checklist

> Use **only a phone number you hold** as the customer's number. Every automatic and manual send is a real WhatsApp message and costs money. Never test with a customer's real number.

Ask us for a test company and a test customer whose number is your own.

| # | Test | Expected |
|---|---|---|
| 1 | Open the WhatsApp card of an order with no messages | `available: true`, empty list |
| 2 | Record a partial payment on an order | Receipt row appears (`auto`, `sent`). On the phone: "PARTIALLY PAID", Balance Due above 0 |
| 3 | Record the payment that settles the order | A second receipt: "FULLY PAID", Balance Due 0.00 |
| 4 | Confirm a delivery (or pick up a takeaway order) | One invoice row (`auto`). The PDF is the tax invoice |
| 5 | Confirm a second partial delivery | **No** second invoice message |
| 6 | Re-send the invoice | New `manual` row, a new message on the phone |
| 7 | Re-send a receipt | New `manual` row |
| 8 | Customer without a valid mobile number | Row `skipped`, "Customer has no valid Indian mobile number" |
| 9 | Order that is delivered but has no invoice | One `skipped` row with the "no invoice yet" text |
| 10 | A receipt `payment_id` from another order | 404 `Payment not found for this order` |
| 11 | A user without `sales_orders` edit | Re-send buttons are hidden; the POST answers 403 |
| 12 | Order of another salesperson (own scope) | 404 `Sales order not found` |
| 13 | View the invoice and receipt PDFs inside the app | PDF opens; same content as the web app |
| 14 | Company with a Receipt Banner, then without | Banner at the top of the receipt, then no banner |
| 15 | No internet during a re-send | Friendly error, button enabled again, no crash |
| 16 | Tap Send twice quickly | Only one request goes out (the button is disabled while it runs) |

Quick check without the app (sends nothing; needs a valid access token in `$TOKEN`):

```bash
curl https://crm-saas-backend.bsmart.workers.dev/orders/<ORDER_ID>/whatsapp \
  -H "Authorization: Bearer $TOKEN"
```

Live API reference: `https://crm-saas-backend.bsmart.workers.dev/openapi.json`

The web app does the same thing in `SAAS/src/api/orderWhatsapp.js` and the Order Detail screen, if you want to compare behaviour.
