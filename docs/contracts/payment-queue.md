# Payment Queue Contract — P7.4

SDK contract v1. Actual acquirer selection, processor journal mapping and product
approval belong to AiResto. This document does not claim provider acceptance.
Normative recovery: [H6](AiResto_Fiscal_Recovery_Contract.md);
transport: [H9](sync-protocol.md). Fiscalization and printing never initiate payment.

## Identity and durable intent

Before processor I/O, the product persists tenant, immutable payment intent,
initiating actor, business idempotency key, operation/correlation/causation IDs,
processor binding and revision, amount in integer minor units, currency and the
original document reference. Keys identify the business operation, not attempts.
One local authority serializes each processor/device binding. Every transition
uses compare-and-set and appends immutable recovery evidence in the same transaction.
PAN, CVV, card track, credentials and unreviewed provider bodies are excluded.

## Outcomes

`queued → sent → confirmed | uncertain | failedNoEffect`.
Timeout, disconnect or restart in `sent` means `uncertain`, not failed payment.
`uncertain → reconciling → reconciled | failedNoEffect | manualRecovery`.
Processor reconciliation must bind the exact original key, processor identity,
amount, currency and operation kind. A definitive match completes the original
operation without another send. Retry is allowed only after authoritative proof
of absence and quiescence of the previous request. Unknown or foreign transactions
require manual recovery with current PDP, reason and immutable audit.
Transport timeout alone never proves absence. Manager approval alone never proves absence.
No automatic lease takeover: replacement authority requires host fencing of the old writer.

A confirmed processor fact is immutable. Correction/refund is a new authorized
operation referencing its original; it never overwrites the original fact.
Payment confirmation does not imply fiscal confirmation or paper delivery.
UI and recovery retain separate payment, fiscal and print states.

## Confirmed fact over H9

`itemType = payment.closed`, `schemaVersion = 1`, `tombstone = false`,
`conflictPolicy = appendOnly`. All H9 envelope/item fields are mandatory;
`aggregateId` is the original payment operation ULID. The payload contains:

| Field | v1 meaning |
|:--|:--|
| `paymentId` | Original payment operation ULID, equal to aggregateId |
| `documentId` | Original business document ULID |
| `processorBindingId` | Enrolled processor binding ULID |
| `processorRevision` | Pinned adapter/config revision |
| `processorTransactionId` | Opaque confirmed processor reference; no card data |
| `operationKind` | `sale` or `refund` |
| `originalPaymentId` | Original operation ULID for refund; null for sale |
| `amountMinor` | Positive integer minor units; no floating point |
| `currencyCode` | Resolved currency code |
| `confirmedAt` | Processor-confirmed UTC instant |

Inbox deduplication, fact application and acceptance share one transaction.
Identical repeat is a no-op. Changed bytes under the same business identity are a
permanent conflict with retained evidence. Unknown domain adapter/schema is parked
under H9 and acknowledged as retained, never as applied. Replaying a closed fact
cannot invoke the processor, fiscal driver, Ledger.post or printer.

## Acceptance boundary

SDK emulator tests verify lost fiscal response, durable intents, single authority,
print retry isolation and offline zero-network. They do not prove processor payment
behavior. Before product integration the AiResto owner must pin the chosen provider,
approve its exact absence/quiescence evidence, demonstrate lost-response/restart
recovery on the authorized test contour and supply the M2.5 pinned product build
and hardware/FFI receipt. Until then the payment/provider and whole P7.4 product
gates remain pending. No live payment/fiscal operation is authorized by this contract.
