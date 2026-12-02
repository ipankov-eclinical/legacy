# EDOCS-1769 manual verification on the local stack (task 9.2)

Stack: `./up.sh` from `legacy/`, SOMS at http://localhost:8081/soms/ (`admin` / `password`). Branch `fix/EDOCS-1769-protect-signature-records` is bind-mounted, so no rebuild is needed. If the JS changed since the last bundle, run `./js.sh` first.

## Setup

- Three users that can sign: A, B, C (create them, or reuse existing ones). A second user X to request signatures is optional; `admin` can be the requester.
- A test study with a folder, and an uploaded PDF document.
- DB shell (used for every check below):
  ```bash
  docker exec -it legacy-db mysql -usoms -psoms_pass soms
  ```
- Replace `<DOC>` with the DocumentID and `<STUDY>` with the StudyID.

Helper queries (paste after each step):

```sql
-- signature rows for the document
SELECT ID, UserID, CartID, DateRequest, DateSigned, DateCancelled, Deleted, RequesterID, AllPartiesNotification
FROM tblDocumentSignature WHERE DocumentID = <DOC> ORDER BY ID;

-- audit entries for those rows (newest first)
SELECT a.ID, a.Type, a.PrimaryKeyValue, a.FieldName, a.OldValue, a.NewValue, a.DateChanged, a.UserID
FROM auditGeneric a
WHERE a.TableName = 'tblDocumentSignature'
  AND a.PrimaryKeyValue IN (SELECT ID FROM tblDocumentSignature WHERE DocumentID = <DOC>)
ORDER BY a.ID DESC LIMIT 40;

-- Sign-on-the-Line placements
SELECT SignOnTheLineID, UserID, Active, SignedDate FROM tblDocumentSignOnTheLine WHERE DocumentID = <DOC>;
```

Row IDs of deleted rows are gone from the first query, so note them before each step. For a `'D'` audit check, filter `auditGeneric` by the noted ID instead of the subselect.

## Scenarios

### 1. The ticket steps: signed signer kept, pending signer cancelled (R1)
1. Edit the document, set Signable, add signers A and B, save. Both get a pending request.
2. Log in as A and sign the document.
3. As admin, open the document form. A's row shows "(signed …)" with **no X**; B's row has an X. Remove B and save.
4. **Expect:** A's row unchanged (`DateSigned` set). B's row still exists with `Deleted = 1` and `DateCancelled` set. `auditGeneric` has a `'U'` entry for B's row (`DateCancelled`, `Deleted`) with the admin's `UserID` and the time.
5. Reopen the document form. **Expect:** only A is listed as a signer. Save unchanged. **Expect:** no new row for B.
6. Log in as B. **Expect:** the document is not in the pending signatures, and the pending count excludes it.

### 2. Re-adding a removed signer
1. Continuing from scenario 1, add B back and save (note B's old row ID first).
2. **Expect:** a new row for B with a new `DateRequest`, `DateCancelled` null, `Deleted = 0`, and a request email for B (check the mail log or `soms/logs/all.log`). The old row ID no longer exists, and `auditGeneric` has a `'D'` entry for it with its values (old `DateRequest`, `DateCancelled`), the admin's `UserID` and the time.

### 3. Make non-signable
1. On a signable document with A signed and C pending, uncheck Signable and save.
2. **Expect:** A's row unchanged. C's row cancelled (`Deleted = 1`, `DateCancelled` set) with a `'U'` audit entry.

### 4. Sign-on-the-Line placement follows removal
1. On a signable PDF, add B and place a Sign-on-the-Line field for B (document viewer, Sign on the Line). The `tblDocumentSignOnTheLine` query shows `Active = 1`.
2. Remove B from the signers and save.
3. **Expect:** B's placement has `Active = 0`.

### 5. Signing a cancelled request is refused
1. As B, open the sign dialog for a pending request and keep the page open.
2. In another tab, as admin, remove B and save.
3. Submit the signature in B's stale tab.
4. **Expect:** a validation error, and B's row still has `DateSigned` null and no new audit entry.

### 6. Reminder skipped for a removed request
1. Give the document a signature due date (so the expiration cron picks it up), add B, then remove B.
2. Run the job: `docker exec -u www-data -w /srv/http/ctms/soms legacy-soms php scripts/doc-signature-expiration.php`
3. **Expect:** no reminder for B (`DateEmailReminder` stays null on B's cancelled row; no email in the log).

### 7. "Signed by all parties" goes only to live requesters
1. As admin (X), request A. As another user (Y), request B for the same document. Remove B (Y's only request).
2. A signs.
3. **Expect:** X gets the "signed by all parties" notification, Y does not (`AllPartiesNotification` is set only on X's row).

### 8. Delete Study
1. Study with a document where A signed and B is pending. Note the row IDs.
2. Delete the study (Study settings, Delete Study).
3. **Expect:** A's row still exists, unchanged, and still points to the soft-deleted document (`tblDocument.Deleted = 1`). B's row is gone, with a `'D'` audit entry holding its values, the admin's `UserID` and the time. B's pending list no longer shows it.

### 9. Form UI
1. A newly selected signer (not saved) shows an X, and clicking it removes the selection without creating a request.
2. A pending signer shows an X. A signed signer shows none (covered in scenario 1).

## Server refusal (optional)
Submit a signer list without A through the API or devtools (resend the document save with A's ID removed from the signers).
**Expect:** A's row is not removed.

## Record the result
Tick 9.2 in `tasks.md` when every **Expect** holds. Note any mismatch against the spec scenarios in `design.md` or on the ticket, with the SQL output.

## Task 10.7: PR #7928 review fixes (run 2026-12-02)

Run over HTTP with curl against the local stack, as `admin`, on copies of document 52801 (documents 53129, 53130, 53131). A page opened before a removal posts the request or placement ID it was loaded with, so each "stale page" step posts that old ID. Signers were added and removed through the document form save (`POST /documents/studysite` with `_signer[]`). Login: `POST index.php?action=/auth/simple-login` (`Input1`, `Input2`), then send the `SESSID` cookie by hand: it is marked `secure`, so curl drops it over plain HTTP.

Local DB note: admin's `PasswordDate` (2026-06-04) had passed the expiry window, so every login set `ResetPassword = 3` and the web routes redirected to the login page. It was reset with `UPDATE tblUser SET ResetPassword = 0, PasswordDate = UTC_TIMESTAMP() WHERE UserID = 1`. `docker/db/002-local-setup.sql` does not reset these columns.

| # | Check | Result |
|---|---|---|
| W | Admin and testuser requested; admin removed; the stale web sign posts admin's old request ID to `POST /documents/signatures` | Pass. "This signature request has been cancelled and can no longer be signed." The row stays cancelled with `DateSigned` null, and no audit entry is added. |
| R | Admin re-added (the cancelled request is deleted with a `'D'` audit entry; new request 61640). A second DB session locks the row, waits 6 s, cancels it and commits, while the web sign for it runs | Pass. The sign waited about 6 s on the lock and returned `NOT_PENDING_ERROR`. The row is cancelled with `DateSigned` null. |
| R2 | The reverse: a DB session locks admin's new request (61641), waits 6 s and signs it, while the form save removes admin | Pass. The request is signed and not cancelled. Its only audit entries are its insert. |
| S | Active placement 296 for admin on 53130; admin removed (the placement becomes `Active = 0`); the stale Sign-on-the-Line sign posts placement 296 to `POST /api/v1/documents/signontheline/sign` | Pass. Placement 296 stays unsigned, and admin's request stays cancelled and unsigned. |
| S+ | Control: admin re-added, active placement 297, signed through the same endpoint | Pass. Placement 297 and admin's request 61644 are signed, so the endpoint and the guard let a pending signing through. |
| C | On 53131, admin's document request 61645 cancelled through the form; cart 44 with a cart request for admin, signed through `POST /documents/signatures` (cart branch); cart archived with `DELETE /carts` | Pass. Archive returns `status 0`; cart `Status = 3`. The signed request 61647 moves to `CartID = 0` (`SoftDeleteFlag = 44`). 61645 is deleted, with 31 `'D'` audit entries holding its values (including `DateCancelled`) under admin's user ID. |

The test documents, cart 44 and the placements are left in the local DB. `./down.sh -v` drops them.

