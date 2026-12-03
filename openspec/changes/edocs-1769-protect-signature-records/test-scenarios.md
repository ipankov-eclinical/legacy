# EDOCS-1769 test scenarios

Protecting signature records: signed signatures are never erased, and removing an unsigned signer cancels the request instead of deleting it.

For testers. Each scenario is Given / When / Then. The developer-level steps with SQL are in `manual-verification.md`.

## Test data

- Users **A**, **B**, **C** who can sign, and an admin who edits documents.
- A study with a signable PDF document ("the document").
- A second document and a cart, for the cart scenarios.
- "Audit trail" means the audit log entries for the signature request.

## 1. Signed signers are kept

| # | Given | When | Then |
|---|---|---|---|
| 1.1 | The document has signers A and B. A has signed, B has not. | The admin opens the document form. | A's row shows as signed and has **no remove control**. B's row has one. |
| 1.2 | Same document. | The admin removes B and saves. | A's signature is unchanged. B is no longer listed. |
| 1.3 | Same document. | A request that leaves A out of the signer list is sent anyway (for example from a stale form). | The save keeps A as a signer. A's signature is untouched. |
| 1.4 | A has signed and B is pending. | The admin makes the document non-signable and saves. | A's signature is untouched. B's request is cancelled. |
| 1.5 | The document has a signed request and a pending request. | The study is deleted. | The signed request is kept with the soft-deleted document. The pending request is deleted. |
| 1.6 | A has a signed document request and a separate pending cart request. | The admin opens the document form. | A shows as signed, with no remove control. |

## 2. Removing an unsigned signer cancels the request

| # | Given | When | Then |
|---|---|---|---|
| 2.1 | B has a pending request. | The admin removes B and saves. | B's request is kept as cancelled, not deleted. The audit trail shows who cancelled it and when. |
| 2.2 | B's request was cancelled. | The admin reopens the document form. | B is not listed. Saving the form unchanged does not create a new request for B. |
| 2.3 | B's request was cancelled. | B opens their pending signatures. | The document is not listed and the pending count does not include it. |
| 2.4 | B's request was cancelled. | The reminder job runs. | B gets no reminder. |
| 2.5 | B has a cancelled request and a requester asked for an all-parties-signed email. | A signs the document. | The requester of the cancelled request gets no all-parties-signed email. |
| 2.6 | B's request was cancelled by the admin. | B signs from a page that was opened before the removal. | The signature is refused and B is told it can no longer be signed. Nothing is saved. |

## 3. Re-adding a removed signer

| # | Given | When | Then |
|---|---|---|---|
| 3.1 | B's request was cancelled. | The admin adds B again and saves. | B gets a new pending request and a request email. The old cancelled request is removed, with an audit entry. |
| 3.2 | B has a cart request that was deleted from the cart. | The admin adds B to the document and saves. | B's request is revived with the new statement, and B can sign it. |
| 3.3 | B has a cart request that was cancelled. | The admin adds B to the document and saves. | B gets a fresh request. The cancelled one stays cancelled. |

## 4. Signing

| # | Given | When | Then |
|---|---|---|---|
| 4.1 | A has a pending request. | A signs from the web. | The signature is saved. |
| 4.2 | A has signed. | A tries to sign the same request again (second tab, or a repeated submit). | The second signing is refused. The first signature and its date are unchanged. |
| 4.3 | A has a pending API request. | A signs through `POST /api/v1/documents/sign`. | The signature is saved. If the request was cancelled meanwhile, the API answers with an error and saves nothing. |
| 4.4 | A has a pending cart request for two documents. | A signs the cart. | Both signatures are saved. If one request was cancelled before the signing, the signer is told so for that document. |

## 5. Sign-on-the-Line

| # | Given | When | Then |
|---|---|---|---|
| 5.1 | B has a Sign-on-the-Line field and a pending request. | The admin removes B and saves. | B's field is deactivated and no longer shown. |
| 5.2 | B opened the signing viewer before the removal. | B signs after the admin removed B. | Nothing is saved. The viewer shows an error and stays open. |
| 5.3 | A has signed through Sign-on-the-Line. | A submits the signing again from an old page. | It is refused. The completed signature is unchanged. |
| 5.4 | A has signed through Sign-on-the-Line. | The admin saves the document's setup without changing anything. | The save succeeds. A's signature is unchanged, and no error is shown. |
| 5.5 | A has not signed yet and the admin sets up a field for A with a presigned value. | The admin saves the setup. | The presigned value is saved. |
| 5.6 | A's request was cancelled. | A presign for A is saved. | The presigned value is dropped and an error is shown. The rest of the setup is saved. |
| 5.7 | A field belongs to another user or document. | A tries to sign it with a crafted request. | The field is not signed. |

## 6. Two actions at the same moment

Needs two browsers, or the check from `manual-verification.md`.

| # | Given | When | Then |
|---|---|---|---|
| 6.1 | B has a pending request. | B signs while the admin removes B, at the same time. | Only one wins: either the signature is kept, or the request is cancelled and B is told it can't be signed. Never both. |
| 6.2 | B has a pending request. | B signs while the study is deleted. | Either B's signature is kept, or the request is deleted and the signer is told. Never a half state. |

## 7. Carts

| # | Given | When | Then |
|---|---|---|---|
| 7.1 | B's document request was cancelled, then B signs the same document through a cart. | The cart is archived. | Archiving succeeds. B's signed request is kept, and the audit trail shows the cancelled request was removed. |
| 7.2 | A cart request is signed. | The cart is archived. | The signature moves to the document and stays signed. |

## 8. Reports and counts

| # | Given | When | Then |
|---|---|---|---|
| 8.1 | The document has one live request and one cancelled request. | Open the signature request counts for the document. | Total and pending count only the live request. |
| 8.2 | The orphan report is run with the read-only account. | Run it on staging. | It lists orphaned signatures and orphaned pending requests, and changes no data. This is input for a separate cleanup ticket. |

## Out of scope

- eConsent paths (separate ticket for the Engage team).
- Cleaning up orphans that already exist.
- Two simultaneous saves that re-add the same signer. One of them may fail with a database error; no data is damaged.
- Making cart signing one transaction for the whole cart.
