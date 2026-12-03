-- EDOCS-1769 orphan investigation report (design D8). Read-only: SELECT statements only.
--
-- Run it against each site database with the read-only account, e.g.
--   mysql -h <host> -u <read-only user> -p <site database> < orphan-report.sql
-- Each category has a summary query (counts) and a sample query (up to 50 rows, newest first) to
-- attach to EDOCS-1769 as input for the data-cleanup ticket. Nothing here changes data.
--
-- A row in this report is a candidate for review, not proof of a fault: each category notes what
-- else can produce the same rows.

-- ---------------------------------------------------------------------------------------------------
-- 1. Live unsigned requests on documents that are deleted, not signable, or in a deleted study.
--
-- Live = not removed (Deleted = 0), not cancelled (DateCancelled IS NULL), not signed, and not a
-- signature-sheet entry. Delete Study removes the study row and soft-deletes its documents, but
-- it only reaches the documents of one of the study's folders, so documents in its other folders
-- can still be live. Deleting a single document also leaves its requests live, so most rows in the
-- 'document deleted' group can come from ordinary document deletes. Cart requests are counted
-- separately (CartID > 0).
-- ---------------------------------------------------------------------------------------------------

SELECT
    CASE
        WHEN d.Deleted = 1 THEN 'document deleted'
        WHEN f.Type = 'study' AND f.StudyID > 0 AND s.StudyID IS NULL THEN 'study deleted'
        ELSE 'document not signable'
    END AS Reason,
    IF(ds.CartID = 0, 'document request', 'cart request') AS RequestKind,
    COUNT(*) AS Requests,
    COUNT(DISTINCT ds.DocumentID) AS Documents
FROM tblDocumentSignature AS ds
JOIN tblDocument AS d ON d.DocumentID = ds.DocumentID
LEFT JOIN tblDocumentFolder AS f ON f.FolderID = d.FolderID
LEFT JOIN tblStudies AS s ON s.StudyID = f.StudyID
WHERE ds.Deleted = 0
    AND ds.DateCancelled IS NULL
    AND ds.DateSigned IS NULL
    AND ds.DateSheetSignature IS NULL
    AND (
        d.Deleted = 1
        OR d.Signable = 0
        OR (f.Type = 'study' AND f.StudyID > 0 AND s.StudyID IS NULL)
    )
GROUP BY Reason, RequestKind
ORDER BY Reason, RequestKind;

SELECT
    ds.ID AS SignatureID,
    ds.DocumentID,
    ds.UserID,
    ds.CartID,
    ds.DateRequest,
    ds.RequesterID,
    d.Deleted AS DocumentDeleted,
    d.Signable,
    f.StudyID,
    (f.Type = 'study' AND f.StudyID > 0 AND s.StudyID IS NULL) AS StudyDeleted
FROM tblDocumentSignature AS ds
JOIN tblDocument AS d ON d.DocumentID = ds.DocumentID
LEFT JOIN tblDocumentFolder AS f ON f.FolderID = d.FolderID
LEFT JOIN tblStudies AS s ON s.StudyID = f.StudyID
WHERE ds.Deleted = 0
    AND ds.DateCancelled IS NULL
    AND ds.DateSigned IS NULL
    AND ds.DateSheetSignature IS NULL
    AND (
        d.Deleted = 1
        OR d.Signable = 0
        OR (f.Type = 'study' AND f.StudyID > 0 AND s.StudyID IS NULL)
    )
ORDER BY ds.ID DESC
LIMIT 50;

-- ---------------------------------------------------------------------------------------------------
-- 2. Active Sign-on-the-Line placements whose user has no live request on the document.
--
-- Left behind by the edit-signers path, which looked placements up only after it had deleted the
-- requests (D4), so it never deactivated any. A placement set up for a signer before the document
-- was first saved with signers can look the same. Delete Study deletes the pending requests of the
-- documents it reaches but leaves their placements active, so those rows show up in the
-- 'document deleted' group.
-- ---------------------------------------------------------------------------------------------------

SELECT
    IF(d.DocumentID IS NULL, 'document missing', IF(d.Deleted = 1, 'document deleted', 'document live'))
        AS DocumentState,
    COUNT(*) AS Placements,
    COUNT(DISTINCT sotl.DocumentID, sotl.UserID) AS SignerDocuments
FROM tblDocumentSignOnTheLine AS sotl
LEFT JOIN tblDocument AS d ON d.DocumentID = sotl.DocumentID
WHERE sotl.Active = 1
    AND NOT EXISTS (
        SELECT 1
        FROM tblDocumentSignature AS ds
        WHERE ds.DocumentID = sotl.DocumentID
            AND ds.UserID = sotl.UserID
            AND ds.Deleted = 0
            AND ds.DateCancelled IS NULL
    )
GROUP BY DocumentState
ORDER BY DocumentState;

SELECT
    sotl.SignOnTheLineID,
    sotl.DocumentID,
    sotl.UserID,
    sotl.SignatureType,
    sotl.SignedDate,
    sotl.CreatedTimestamp,
    d.Deleted AS DocumentDeleted,
    d.Signable
FROM tblDocumentSignOnTheLine AS sotl
LEFT JOIN tblDocument AS d ON d.DocumentID = sotl.DocumentID
WHERE sotl.Active = 1
    AND NOT EXISTS (
        SELECT 1
        FROM tblDocumentSignature AS ds
        WHERE ds.DocumentID = sotl.DocumentID
            AND ds.UserID = sotl.UserID
            AND ds.Deleted = 0
            AND ds.DateCancelled IS NULL
    )
ORDER BY sotl.SignOnTheLineID DESC
LIMIT 50;

-- ---------------------------------------------------------------------------------------------------
-- 3. Signature rows whose document no longer exists.
-- ---------------------------------------------------------------------------------------------------

SELECT
    IF(ds.DateSigned IS NULL, 'unsigned', 'signed') AS SignedState,
    IF(ds.CartID = 0, 'document request', 'cart request') AS RequestKind,
    COUNT(*) AS Signatures,
    COUNT(DISTINCT ds.DocumentID) AS MissingDocuments
FROM tblDocumentSignature AS ds
LEFT JOIN tblDocument AS d ON d.DocumentID = ds.DocumentID
WHERE d.DocumentID IS NULL
GROUP BY SignedState, RequestKind
ORDER BY SignedState, RequestKind;

SELECT
    ds.ID AS SignatureID,
    ds.DocumentID,
    ds.UserID,
    ds.CartID,
    ds.DateRequest,
    ds.DateSigned,
    ds.Deleted,
    ds.DateCancelled
FROM tblDocumentSignature AS ds
LEFT JOIN tblDocument AS d ON d.DocumentID = ds.DocumentID
WHERE d.DocumentID IS NULL
ORDER BY ds.ID DESC
LIMIT 50;

-- ---------------------------------------------------------------------------------------------------
-- 4a. Signed signature rows that were permanently deleted with an audit entry.
--
-- An audited delete writes one 'D' row per column, all sharing the deleted row's ID
-- (PrimaryKeyValue) and the same DateChanged. A non-empty DateSigned old value means a signed row
-- was destroyed: the Delete Study path did this before the change. Any other audited delete of
-- signature rows shows up here too, so check DeletedBy and the date.
-- ---------------------------------------------------------------------------------------------------

SELECT
    YEAR(a.DateChanged) AS DeletedYear,
    COUNT(*) AS SignedRowsDeleted,
    COUNT(DISTINCT doc.OldValue) AS Documents
FROM auditGeneric AS a
LEFT JOIN auditGeneric AS doc
    ON doc.TableName = a.TableName
    AND doc.Type = 'D'
    AND doc.PrimaryKeyValue = a.PrimaryKeyValue
    AND doc.DateChanged = a.DateChanged
    AND doc.FieldName = 'DocumentID'
WHERE a.TableName = 'tblDocumentSignature'
    AND a.Type = 'D'
    AND a.FieldName = 'DateSigned'
    AND a.OldValue IS NOT NULL
    AND a.OldValue NOT IN ('', '0000-00-00 00:00:00')
GROUP BY DeletedYear
ORDER BY DeletedYear;

SELECT
    a.PrimaryKeyValue AS SignatureID,
    doc.OldValue AS DocumentID,
    signer.OldValue AS SignerUserID,
    a.OldValue AS DateSigned,
    a.DateChanged AS DateDeleted,
    a.UserID AS DeletedBy
FROM auditGeneric AS a
LEFT JOIN auditGeneric AS doc
    ON doc.TableName = a.TableName
    AND doc.Type = 'D'
    AND doc.PrimaryKeyValue = a.PrimaryKeyValue
    AND doc.DateChanged = a.DateChanged
    AND doc.FieldName = 'DocumentID'
LEFT JOIN auditGeneric AS signer
    ON signer.TableName = a.TableName
    AND signer.Type = 'D'
    AND signer.PrimaryKeyValue = a.PrimaryKeyValue
    AND signer.DateChanged = a.DateChanged
    AND signer.FieldName = 'UserID'
WHERE a.TableName = 'tblDocumentSignature'
    AND a.Type = 'D'
    AND a.FieldName = 'DateSigned'
    AND a.OldValue IS NOT NULL
    AND a.OldValue NOT IN ('', '0000-00-00 00:00:00')
ORDER BY a.DateChanged DESC
LIMIT 50;

-- ---------------------------------------------------------------------------------------------------
-- 4b. Documents with a signed file but no signed signature row.
--
-- The edit-signers path deleted rows with raw SQL and left no audit entry, so the only trace is a
-- signed file (SignedHash) with no signed or signature-sheet row behind it. Left out, because they
-- get a signed file without any signer: certified documents (the certification page is merged in),
-- documents with a signature sheet, and consent tracking documents (Type 'patient.consent', whose
-- signed file is the patient's consent form). eConsent documents are left out too: their signatures
-- are kept elsewhere, and eConsent is out of scope for this ticket. A signed Sign-on-the-Line
-- placement on the document (SignedPlacements) is a hint of who signed.
-- ---------------------------------------------------------------------------------------------------

SELECT
    d.Deleted AS DocumentDeleted,
    COUNT(*) AS Documents
FROM tblDocument AS d
WHERE d.SignedHash IS NOT NULL
    AND d.SignedHash != ''
    AND COALESCE(d.Certified, 0) = 0
    AND (d.SignatureSheetHash IS NULL OR d.SignatureSheetHash = '')
    AND COALESCE(d.Type, '') != 'patient.consent'
    AND COALESCE(d.HasEConsent, 0) = 0
    AND NOT EXISTS (
        SELECT 1
        FROM tblDocumentSignature AS ds
        WHERE ds.DocumentID = d.DocumentID
            AND (ds.DateSigned IS NOT NULL OR ds.DateSheetSignature IS NOT NULL)
    )
GROUP BY d.Deleted
ORDER BY d.Deleted;

SELECT
    d.DocumentID,
    d.Title,
    d.FolderID,
    d.Deleted AS DocumentDeleted,
    d.Signable,
    d.DateSigned AS DocumentDateSigned,
    d.DateUpdated,
    (
        SELECT COUNT(*)
        FROM tblDocumentSignOnTheLine AS sotl
        WHERE sotl.DocumentID = d.DocumentID
            AND sotl.SignedDate IS NOT NULL
    ) AS SignedPlacements,
    (
        SELECT COUNT(*)
        FROM tblDocumentSignature AS ds
        WHERE ds.DocumentID = d.DocumentID
    ) AS SignatureRows
FROM tblDocument AS d
WHERE d.SignedHash IS NOT NULL
    AND d.SignedHash != ''
    AND COALESCE(d.Certified, 0) = 0
    AND (d.SignatureSheetHash IS NULL OR d.SignatureSheetHash = '')
    AND COALESCE(d.Type, '') != 'patient.consent'
    AND COALESCE(d.HasEConsent, 0) = 0
    AND NOT EXISTS (
        SELECT 1
        FROM tblDocumentSignature AS ds
        WHERE ds.DocumentID = d.DocumentID
            AND (ds.DateSigned IS NOT NULL OR ds.DateSheetSignature IS NOT NULL)
    )
ORDER BY d.DocumentID DESC
LIMIT 50;

-- ---------------------------------------------------------------------------------------------------
-- 4c. Signed signature rows that no longer exist and left no delete audit.
--
-- Signing a request writes a 'U' audit entry with the new DateSigned. A request that the audit
-- trail shows as signed, whose row is gone and which has no 'D' audit entry, was destroyed by a
-- raw delete. Its document and signer come from its insert audit entry ('I'), when there is one.
-- ---------------------------------------------------------------------------------------------------

SELECT
    YEAR(signed.DateChanged) AS SignedYear,
    COUNT(DISTINCT signed.PrimaryKeyValue) AS SignedRowsMissing,
    COUNT(DISTINCT doc.NewValue) AS Documents
FROM auditGeneric AS signed
LEFT JOIN tblDocumentSignature AS ds ON ds.ID = signed.PrimaryKeyValue
LEFT JOIN auditGeneric AS doc
    ON doc.TableName = signed.TableName
    AND doc.Type = 'I'
    AND doc.PrimaryKeyValue = signed.PrimaryKeyValue
    AND doc.FieldName = 'DocumentID'
WHERE signed.TableName = 'tblDocumentSignature'
    AND signed.Type = 'U'
    AND signed.FieldName = 'DateSigned'
    AND signed.NewValue IS NOT NULL
    AND signed.NewValue NOT IN ('', '0000-00-00 00:00:00')
    AND ds.ID IS NULL
    AND NOT EXISTS (
        SELECT 1
        FROM auditGeneric AS deleted
        WHERE deleted.TableName = signed.TableName
            AND deleted.Type = 'D'
            AND deleted.PrimaryKeyValue = signed.PrimaryKeyValue
    )
GROUP BY SignedYear
ORDER BY SignedYear;

SELECT DISTINCT
    signed.PrimaryKeyValue AS SignatureID,
    doc.NewValue AS DocumentID,
    signer.NewValue AS SignerUserID,
    signed.NewValue AS DateSigned,
    signed.UserID AS SignedBy,
    (d.DocumentID IS NOT NULL) AS DocumentExists
FROM auditGeneric AS signed
LEFT JOIN tblDocumentSignature AS ds ON ds.ID = signed.PrimaryKeyValue
LEFT JOIN auditGeneric AS doc
    ON doc.TableName = signed.TableName
    AND doc.Type = 'I'
    AND doc.PrimaryKeyValue = signed.PrimaryKeyValue
    AND doc.FieldName = 'DocumentID'
LEFT JOIN auditGeneric AS signer
    ON signer.TableName = signed.TableName
    AND signer.Type = 'I'
    AND signer.PrimaryKeyValue = signed.PrimaryKeyValue
    AND signer.FieldName = 'UserID'
LEFT JOIN tblDocument AS d ON d.DocumentID = doc.NewValue
WHERE signed.TableName = 'tblDocumentSignature'
    AND signed.Type = 'U'
    AND signed.FieldName = 'DateSigned'
    AND signed.NewValue IS NOT NULL
    AND signed.NewValue NOT IN ('', '0000-00-00 00:00:00')
    AND ds.ID IS NULL
    AND NOT EXISTS (
        SELECT 1
        FROM auditGeneric AS deleted
        WHERE deleted.TableName = signed.TableName
            AND deleted.Type = 'D'
            AND deleted.PrimaryKeyValue = signed.PrimaryKeyValue
    )
ORDER BY DateSigned DESC
LIMIT 50;
