# Tasks

All code paths are in `soms/` on `release/SOMS-2027.1.0.0`. Run commands from `soms/` unless noted.

## 1. Decisions and groundwork

- [x] 1.1 Post OQ1, OQ2 and OQ3 from `design.md` on EDOCS-1769. Verify: the comment is visible on the ticket. (Posted 2026-11-24.)
- [x] 1.2 Record the answers in `design.md`: replace each Open Question with a decision, update D5/D7, and drop the eConsent group if OQ3 is out of scope. Verify: `openspec validate edocs-1769-protect-signature-records` passes and no Open Question is left unanswered. (Answered 2026-11-25: OQ1 = cancel, OQ2 = delete pending with audit, OQ3 = out of scope.)
- [x] 1.3 List every SOMS read of `tblDocumentSignature` / `DocumentSignature` that selects rows without a `Deleted = 0` filter, and note in `design.md` which would surface rows that are now kept (cancelled or signed on deleted documents). Verify: the list is in `design.md` and each entry is marked "fix here" or "unaffected".

## 2. Signer-list differ (pure logic)

- [x] 2.1 Add the signer-list differ in `app/Service/Signing/` (namespace `CTMS\App\Service\Signing`). Given the live rows and the submitted signer IDs and statements, it returns `toRemove`, `toUpdateStatement` and `toAdd`. Rows with `DateSigned` set are never in `toRemove`, and the statement of a signed row is never changed. Verify: `vendor/bin/phpunit tests/php/Unit/App/Service/Signing/<Differ>Test.php` covers signed-not-listed, pending-not-listed, pending-kept-with-new-statement, new signer, and an empty list (non-signable).
- [x] 2.2 Treat signer IDs below 1 as absent, matching today's loop. Verify: unit test case in the same file.

## 3. Request reading and removal

- [x] 3.1 Add the live-request reader: non-cart (`CartID = 0`), non-sheet (`DateSheetSignature IS NULL`), `Deleted = 0`, `DateCancelled IS NULL`. Verify: integration test under `tests/php/Integration/Services/` seeds live, cancelled, deleted, cart and sheet rows and gets only the live ones back (run locally against the docker DB, since this suite is excluded from CI).
- [x] 3.2 Add the request remover. It operates on a `DocumentSignature` instance and throws `LogicException` for a row with `DateSigned` set. Verify: unit test asserts the throw and asserts that no write happens.
- [x] 3.3 Implement the removal as cancel in place (D7): `DateCancelled = UTC now`, `Deleted = 1`, `save()`. Verify: integration test asserts that the row still exists with `DateCancelled` set and `Deleted = 1`, and that there is a `'U'` `auditGeneric` entry for `tblDocumentSignature` with the acting user ID and timestamp.

## 4. Delete Study

- [x] 4.1 Narrow `Study::removeDocuments()` so signed rows are never written. Verify: integration test under `tests/php/Integration/Model/` deletes a study with one signed and one pending row, and the signed row is unchanged.
- [x] 4.2 Keep permanently deleting the unsigned rows through the audited bulk `where(…)->delete()`, limited to the unsigned rows locked by `UnsignedRequestDeleter` (D5). Do not use the remover from 3.3 here. Verify: the same test asserts that the pending row no longer exists and that `auditGeneric` has a `'D'` entry for it with its values, the acting user ID and the timestamp.

## 5. Edit signers / non-signable (`Document::afterSave()`)

- [x] 5.1 Replace the `Signable == 1` mark-and-sweep (raw update L2082, revive loop, raw delete L2119, post-sweep Sign-on-the-Line lookup) with: read live rows, then diff, then remove `toRemove`, update statements, and insert `toAdd`. Keep notifications, `SignatureRequester` on the first request, and `ViewBeforeSigning` handling as they are. Verify: integration test reproduces the ticket steps (A signed, B pending, B removed). A is unchanged, B is cancelled in place (D7) with an audit entry, and no raw SQL on `tblDocumentSignature` remains in the branch (`grep -n "raw(" app/models/Document.php` shows no signature statements).
- [x] 5.2 Replace the `Signable == 0` branch (L2159–L2175) with the same remover over every live unsigned row. Verify: integration test makes a document with A signed and B pending non-signable. A is unchanged and B is cancelled with an audit entry.
- [x] 5.3 Make the existing-request lookup for added signers ignore document requests that are `Deleted = 1` or `DateCancelled IS NOT NULL`, and leave cart-row and signed-row matching as it is. When the lookup skipped such a request, permanently delete it through the audited model delete before inserting the new request, in one transaction (D3). Verify: integration tests show (a) remove B, re-add B: a new row with a new `DateRequest`, the notification is triggered, and the cancelled row is gone with a `'D'` audit entry holding its values; (b) a signer with a pending cart request added to document signers behaves the same as before the change.
- [x] 5.4 Deactivate Sign-on-the-Line for each user in `toRemove`, in both branches (D4). Verify: integration test shows an active `tblDocumentSignOnTheLine` row for B becomes `Active = 0` after B is removed.

## 6. Reads that would show cancelled requests (design R1–R8)

- [x] 6.1 R1: Filter `ds.Deleted = 0` in `Document::getSigners()` (fills `_signers` / `_allSigners`). Verify: integration test under `tests/php/Integration/Model/`: A signed, B pending, B removed. The reloaded document's `_signers` and `_allSigners` hold A and not B, and saving the reloaded signer list unchanged creates no request for B.
- [x] 6.2 R6: In the non-cart sign path (`DocumentSignature::validateSignature()`, called only from `POST /documents/signatures`), refuse a request with `Deleted = 1` or `DateCancelled IS NOT NULL`: return a validation error and write nothing. Leave `validateCartSignature()` unchanged, since the cart sign paths share it. Verify: integration test under `tests/php/Integration/Model/`: B's cancelled request gets the error and the row is unchanged (`DateSigned` null, no new `auditGeneric` entry). A live pending request still validates.
- [x] 6.3 R2, R8: Filter `Deleted = 0` in `User::getTotalPendingSignatures()` and in the signature join of `Document::getSignatureRequestDocDetails()`. Verify: integration test: A live (requested by X), B cancelled (requested by Y, later `DateRequest`). B's pending count is 0, and the document details name X as requester.
- [x] 6.4 R3: Filter `ds.Deleted = 0` in the join in `DocumentUser::getSignees()`. Verify: integration test: B removed. B's signee row carries no request statement (as before the change), and a live signer's row keeps theirs.
- [x] 6.5 R4, R5: Add `DocumentSignature::findLiveRequest(int $documentID, int $userID)` (`Deleted = 0`) and use it in `GET /api/v1/documents/users/all` (`controllers/documents.php`) and `GET /api/v1/documents/signature-statements` (`controllers/api.php`). Verify: integration test: B's request cancelled, plus a signed cart request for B on the same document. The finder returns the signed cart request, never the cancelled one.
- [x] 6.6 R7: Add a `DocumentSignature` finder for requesters still owed the all-parties notification (`Deleted = 0`, `AllPartiesNotification = 0`, grouped by `RequesterID`) and use it in `POST /documents/signatures`. Verify: integration test: requester Y, whose only request was cancelled, is not returned. Requester X is.

## 7. Document form UI

- [x] 7.1 Add an optional `canRemoveItem(item)` prop to `app/comp/ItemSelector.jsx` that defaults to removable. When it returns false, no remove button is rendered for that row. Verify: `npm test -- app/comp/ItemSelector.test.js` has cases for the default (button present) and for false (button absent).
- [x] 7.2 Pass `canRemoveItem` from `app/comp/DocumentForm.jsx` so signers with `DateSigned` have no remove control, while pending and newly selected signers keep it. Verify: a jest test for the signer selector covers all three rows, and on the docker stack the signed signer shows "(signed …)" with no X.

## 8. Orphan investigation report (read-only)

- [x] 8.1 Write the read-only SQL for the four categories in design D8, kept in this change folder as `orphan-report.sql`. Verify: each query runs without error against the local docker DB.
- [ ] 8.2 Run the report on staging with the read-only account for the agreed sites, and attach the counts and a sample of IDs to EDOCS-1769 as input for a cleanup ticket. Verify: comment on the ticket with the results.

## 9. Integration checks

- [x] 9.1 Static checks and CI suites pass: `composer test:unit`, `composer analyze`, `composer phpcs`, `npm test`.
- [x] 9.2 Run the ticket's steps on the local stack (`./up.sh` from `legacy/`), including Delete Study. Confirm `tblDocumentSignature` and `auditGeneric` match the spec scenarios, and that a removed signer no longer appears as pending in SOMS or in the document form's signer list (R1).

## 10. PR #7928 review fixes

- [x] 10.1 Treat a request with `DateCancelled` set as cancelled whatever `Deleted` says: add `DateCancelled IS NULL` to `findLiveRequest()`, `findRequestersOwedAllPartiesNotification()`, `getSignatureRequestDocDetails()`, `getSigners()`, `DocumentUser::getSignees()`, `User::getTotalPendingSignatures()` and the Sign-on-the-Line signing lookups (D7). Verify: `tests/php/Integration/Model/TimestampCancelledSignatureRequestReadsTest.php` seeds a request with only `DateCancelled` set and covers each read. It fails without the filters.
- [x] 10.2 Free the slot of a cancelled document request before cart archival moves a signed cart request to the document, through `RemovedRequestSlotReleaser`, shared with the adder (D10). Verify: `tests/php/Integration/Model/CartDeactivateSignablesTest.php`: the signed request moves to `CartID = 0` and the cancelled request is deleted with a `'D'` audit entry. Without the fix the archival fails on the unique key.
- [x] 10.3 Add `PendingRequestWriter` (D9) and route the remover and the statement update through it. The remover returns false when the request is no longer pending, and the updater deactivates placements only for cancelled requests. Verify: `tests/php/Integration/Services/PendingRequestWriterTest.php` and `SignatureRequestRemoverTest.php` (a request signed or cancelled after it was loaded is left unchanged, with no audit entry), and `tests/php/Unit/App/Service/Signing/DocumentSignerListUpdaterTest.php`.
- [x] 10.4 Save signings through `PendingRequestWriter::saveIfPending()` in `POST /documents/signatures` (document request branch), `POST /api/v1/documents/sign`, and `SignOnTheLine::sign()` / `updateSignatures()` (D9). Verify: `PendingRequestWriterTest` covers a prepared signing of a pending request and of one no longer pending.
- [x] 10.5 Lock the unsigned requests in `Study::removeDocuments()` through `UnsignedRequestDeleter` and delete exactly those (D5). Verify: `tests/php/Integration/Model/StudyRemoveDocumentsSignaturesTest.php` still passes.
- [x] 10.6 Sign only the signer's own active Sign-on-the-Line placements, passing the API user from `POST /api/v1/documents/signontheline/sign` (D11). Verify: `tests/php/Integration/Model/SignOnTheLineSignPlacementTest.php` (an inactive placement and someone else's placement stay unsigned). It fails without the fix.
- [x] 10.7 Re-run the manual check on the local stack: remove a pending signer, then sign from a page opened before the removal, through the web sign dialog and through Sign-on-the-Line. Also archive a cart after removing its signer from the document. Verify: the signing is refused or skipped, the request stays cancelled, and the cart archives with the signed request on the document. (Run 2026-12-02 over HTTP against the local stack; steps and results in `manual-verification.md`, "Task 10.7".)
- [x] 10.8 Placement writes and the request write share one locked transaction: `SignOnTheLine::sign()` and `updateSignatures()` lock the signer's live request first, refuse when there is none (the error reaches the caller), and send emails and the reprint after the commit. The placement lookup requires the placement to be on the document. The signer-list adder's fallback writes only `Statement` and `Deleted` through `writeIfUnsigned()`. The document request counts and `updateWaitingForEmail()` skip requests with `DateCancelled` set. Verify: `SignOnTheLineSignPlacementTest` (placement on another document, cancelled request, presign refused), `SignatureRequestAdderTest` (a signing that lands before the lock is kept) and `TimestampCancelledSignatureRequestReadsTest` (counts). Each fails without its fix.
- [x] 10.9 Review round 3. The cart signing paths (`POST /documents/signatures` cart branch and `prepareSignature()` for `/api/v1/documents/sign`) save through `PendingRequestWriter::saveIfPending()` and report a refusal. `lockLiveRequest()` became `lockPendingRequest()` and also requires `DateSigned IS NULL`, so a signed request takes no more Sign-on-the-Line signing; a presign keeps an already signed placement. `SignatureRequests` (the signature request list) filters `DateCancelled IS NULL`. `Document::mapSigners()` never lets an unsigned request replace a signed one, so Remove stays hidden for a signer with a signed document request and a pending cart request. `Sign.sendSign()` shows a refusal and keeps the viewer open. The adder no longer reuses a cart request with `DateCancelled` set: it makes a fresh request.

## Workflow follow-up

- eConsent ticket for the Engage team (OQ3 out of scope): `EConsent::deactivate()` and `EConsent::setupDocumentSignatures()` destroy signed rows. Christopher Wilk (or the team) creates it, and Nathan Levens notifies the Engage team. It needs a product decision on what happens to existing signatures when eConsent is deactivated.
- Archive the change after the SOMS PR merges.
