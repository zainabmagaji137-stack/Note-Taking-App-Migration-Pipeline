;; Markdown to Markdown Transpiler Contract
;; Losslessly converts .md into slightly different .md

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-operation (err u203))
(define-constant err-unauthorized (err u204))

;; Transpilation format types
(define-constant FORMAT-STANDARD u1)
(define-constant FORMAT-COMPACT u2)
(define-constant FORMAT-VERBOSE u3)
(define-constant FORMAT-NESTED u4)

;; Data Variables
(define-data-var total-transpilations uint u0)
(define-data-var total-documents uint u0)
(define-data-var active-format uint FORMAT-STANDARD)

;; Data Maps

;; Document registry
(define-map documents
  { doc-id: uint }
  { 
    owner: principal,
    content-hash: (buff 32),
    current-format: uint,
    created-at: uint,
    last-modified: uint
  }
)

;; Transpilation history
(define-map transpilation-records
  { record-id: uint }
  {
    doc-id: uint,
    from-format: uint,
    to-format: uint,
    timestamp: uint,
    operator: principal
  }
)

;; Document versions
(define-map document-versions
  { doc-id: uint, version: uint }
  {
    content-hash: (buff 32),
    format: uint,
    timestamp: uint
  }
)

;; Version counters per document
(define-map version-counters
  { doc-id: uint }
  { count: uint }
)

;; Format transformation rules
(define-map format-rules
  { from-format: uint, to-format: uint }
  { enabled: bool, priority: uint }
)

;; User document ownership
(define-map user-documents
  { user: principal, doc-id: uint }
  { active: bool }
)

;; Document metadata
(define-map document-metadata
  { doc-id: uint }
  {
    title: (string-ascii 100),
    tags: (list 5 (string-ascii 20)),
    migration-count: uint
  }
)

(define-data-var record-counter uint u0)

;; Read-only functions

(define-read-only (get-document (doc-id uint))
  (match (map-get? documents { doc-id: doc-id })
    doc-data (ok doc-data)
    err-not-found
  )
)

(define-read-only (get-transpilation-record (record-id uint))
  (match (map-get? transpilation-records { record-id: record-id })
    record (ok record)
    err-not-found
  )
)

(define-read-only (get-document-version (doc-id uint) (version uint))
  (match (map-get? document-versions { doc-id: doc-id, version: version })
    version-data (ok version-data)
    err-not-found
  )
)

(define-read-only (get-version-count (doc-id uint))
  (ok (get count (default-to { count: u0 } (map-get? version-counters { doc-id: doc-id }))))
)

(define-read-only (get-total-transpilations)
  (ok (var-get total-transpilations))
)

(define-read-only (get-total-documents)
  (ok (var-get total-documents))
)

(define-read-only (get-active-format)
  (ok (var-get active-format))
)

(define-read-only (is-format-rule-enabled (from-format uint) (to-format uint))
  (match (map-get? format-rules { from-format: from-format, to-format: to-format })
    rule (ok (get enabled rule))
    (ok false)
  )
)

(define-read-only (get-document-metadata (doc-id uint))
  (match (map-get? document-metadata { doc-id: doc-id })
    metadata (ok metadata)
    err-not-found
  )
)

(define-read-only (is-user-document-owner (user principal) (doc-id uint))
  (match (map-get? documents { doc-id: doc-id })
    doc (ok (is-eq (get owner doc) user))
    err-not-found
  )
)

;; Private functions

(define-private (validate-format (format-id uint))
  (or (is-eq format-id FORMAT-STANDARD)
      (or (is-eq format-id FORMAT-COMPACT)
          (or (is-eq format-id FORMAT-VERBOSE)
              (is-eq format-id FORMAT-NESTED))))
)

(define-private (increment-version-counter (doc-id uint))
  (let
    (
      (current (default-to { count: u0 } (map-get? version-counters { doc-id: doc-id })))
      (new-count (+ (get count current) u1))
    )
    (map-set version-counters { doc-id: doc-id } { count: new-count })
    new-count
  )
)

(define-private (record-transpilation (doc-id uint) (from-format uint) (to-format uint))
  (let
    (
      (record-id (var-get record-counter))
      (current-height stacks-block-height)
    )
    (map-set transpilation-records
      { record-id: record-id }
      {
        doc-id: doc-id,
        from-format: from-format,
        to-format: to-format,
        timestamp: current-height,
        operator: tx-sender
      }
    )
    (var-set record-counter (+ record-id u1))
    (var-set total-transpilations (+ (var-get total-transpilations) u1))
    true
  )
)

;; Public functions

(define-public (register-document (doc-id uint) (content-hash (buff 32)) (initial-format uint))
  (begin
    (asserts! (is-none (map-get? documents { doc-id: doc-id })) err-already-exists)
    (asserts! (validate-format initial-format) err-invalid-operation)
    
    ;; Register document
    (map-set documents
      { doc-id: doc-id }
      {
        owner: tx-sender,
        content-hash: content-hash,
        current-format: initial-format,
        created-at: stacks-block-height,
        last-modified: stacks-block-height
      }
    )
    
    ;; Initialize version
    (map-set document-versions
      { doc-id: doc-id, version: u1 }
      {
        content-hash: content-hash,
        format: initial-format,
        timestamp: stacks-block-height
      }
    )
    
    ;; Initialize version counter
    (map-set version-counters { doc-id: doc-id } { count: u1 })
    
    ;; Register user ownership
    (map-set user-documents
      { user: tx-sender, doc-id: doc-id }
      { active: true }
    )
    
    ;; Increment total documents
    (var-set total-documents (+ (var-get total-documents) u1))
    
    (ok true)
  )
)

(define-public (transpile-document (doc-id uint) (new-format uint) (new-content-hash (buff 32)))
  (let
    (
      (doc (unwrap! (map-get? documents { doc-id: doc-id }) err-not-found))
      (current-format (get current-format doc))
    )
    (asserts! (is-eq (get owner doc) tx-sender) err-unauthorized)
    (asserts! (validate-format new-format) err-invalid-operation)
    (asserts! (not (is-eq current-format new-format)) err-invalid-operation)
    
    ;; Update document
    (map-set documents
      { doc-id: doc-id }
      {
        owner: (get owner doc),
        content-hash: new-content-hash,
        current-format: new-format,
        created-at: (get created-at doc),
        last-modified: stacks-block-height
      }
    )
    
    ;; Create new version
    (let
      (
        (new-version (increment-version-counter doc-id))
      )
      (map-set document-versions
        { doc-id: doc-id, version: new-version }
        {
          content-hash: new-content-hash,
          format: new-format,
          timestamp: stacks-block-height
        }
      )
    )
    
    ;; Record transpilation
    (record-transpilation doc-id current-format new-format)
    
    ;; Update metadata migration count
    (match (map-get? document-metadata { doc-id: doc-id })
      metadata (map-set document-metadata
                  { doc-id: doc-id }
                  {
                    title: (get title metadata),
                    tags: (get tags metadata),
                    migration-count: (+ (get migration-count metadata) u1)
                  })
      true
    )
    
    (ok true)
  )
)

(define-public (batch-transpile (doc-ids (list 10 uint)) (target-format uint))
  (begin
    (asserts! (validate-format target-format) err-invalid-operation)
    (ok (map process-batch-transpile doc-ids))
  )
)

(define-private (process-batch-transpile (doc-id uint))
  (match (map-get? documents { doc-id: doc-id })
    doc (if (is-eq (get owner doc) tx-sender)
            (begin
              (record-transpilation doc-id (get current-format doc) (var-get active-format))
              true
            )
            false
        )
    false
  )
)

(define-public (set-format-rule (from-format uint) (to-format uint) (enabled bool) (priority uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (validate-format from-format) err-invalid-operation)
    (asserts! (validate-format to-format) err-invalid-operation)
    
    (map-set format-rules
      { from-format: from-format, to-format: to-format }
      { enabled: enabled, priority: priority }
    )
    (ok true)
  )
)

(define-public (set-active-format (format-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (validate-format format-id) err-invalid-operation)
    (var-set active-format format-id)
    (ok true)
  )
)

(define-public (update-document-metadata (doc-id uint) (title (string-ascii 100)) (tags (list 5 (string-ascii 20))))
  (let
    (
      (doc (unwrap! (map-get? documents { doc-id: doc-id }) err-not-found))
    )
    (asserts! (is-eq (get owner doc) tx-sender) err-unauthorized)
    
    (map-set document-metadata
      { doc-id: doc-id }
      {
        title: title,
        tags: tags,
        migration-count: (default-to u0 (get migration-count (map-get? document-metadata { doc-id: doc-id })))
      }
    )
    (ok true)
  )
)

(define-public (transfer-document-ownership (doc-id uint) (new-owner principal))
  (let
    (
      (doc (unwrap! (map-get? documents { doc-id: doc-id }) err-not-found))
    )
    (asserts! (is-eq (get owner doc) tx-sender) err-unauthorized)
    
    ;; Update document owner
    (map-set documents
      { doc-id: doc-id }
      {
        owner: new-owner,
        content-hash: (get content-hash doc),
        current-format: (get current-format doc),
        created-at: (get created-at doc),
        last-modified: stacks-block-height
      }
    )
    
    ;; Deactivate old owner
    (map-set user-documents
      { user: tx-sender, doc-id: doc-id }
      { active: false }
    )
    
    ;; Activate new owner
    (map-set user-documents
      { user: new-owner, doc-id: doc-id }
      { active: true }
    )
    
    (ok true)
  )
)

