;; Tag Taxonomy Chaos Metrics Contract
;; Measures entropy of #inbox/#todo/#later/#someday tag organization

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-tag (err u101))
(define-constant err-not-found (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-value (err u104))

;; Tag categories
(define-constant TAG-INBOX u1)
(define-constant TAG-TODO u2)
(define-constant TAG-LATER u3)
(define-constant TAG-SOMEDAY u4)

;; Data Variables
(define-data-var total-notes uint u0)
(define-data-var total-entropy uint u0)
(define-data-var last-calculation-block uint u0)
(define-data-var chaos-threshold uint u5000) ;; Chaos level threshold (in basis points)

;; Data Maps

;; Track tag counts for each category
(define-map tag-counts
  { tag-id: uint }
  { count: uint, last-updated: uint }
)

;; Track individual note tags
(define-map note-tags
  { note-id: uint }
  { tag-id: uint, owner: principal, created-at: uint }
)

;; Historical entropy records
(define-map entropy-history
  { block-height: uint }
  { entropy-value: uint, note-count: uint, timestamp: uint }
)

;; User chaos scores
(define-map user-chaos-scores
  { user: principal }
  { score: uint, note-count: uint, last-updated: uint }
)

;; Tag migration history
(define-map tag-migrations
  { migration-id: uint }
  { note-id: uint, from-tag: uint, to-tag: uint, timestamp: uint }
)

(define-data-var migration-counter uint u0)

;; Read-only functions

(define-read-only (get-tag-count (tag-id uint))
  (ok (get count (default-to { count: u0, last-updated: u0 } (map-get? tag-counts { tag-id: tag-id }))))
)

(define-read-only (get-note-tag (note-id uint))
  (match (map-get? note-tags { note-id: note-id })
    note-data (ok note-data)
    err-not-found
  )
)

(define-read-only (get-total-notes)
  (ok (var-get total-notes))
)

(define-read-only (get-total-entropy)
  (ok (var-get total-entropy))
)

(define-read-only (get-chaos-threshold)
  (ok (var-get chaos-threshold))
)

(define-read-only (get-entropy-at-block (height uint))
  (match (map-get? entropy-history { block-height: height })
    history (ok history)
    err-not-found
  )
)

(define-read-only (get-user-chaos-score (user principal))
  (match (map-get? user-chaos-scores { user: user })
    score-data (ok score-data)
    (ok { score: u0, note-count: u0, last-updated: u0 })
  )
)

(define-read-only (calculate-distribution-entropy)
  (let
    (
      (inbox-count (default-to u0 (get count (map-get? tag-counts { tag-id: TAG-INBOX }))))
      (todo-count (default-to u0 (get count (map-get? tag-counts { tag-id: TAG-TODO }))))
      (later-count (default-to u0 (get count (map-get? tag-counts { tag-id: TAG-LATER }))))
      (someday-count (default-to u0 (get count (map-get? tag-counts { tag-id: TAG-SOMEDAY }))))
      (total (+ (+ inbox-count todo-count) (+ later-count someday-count)))
    )
    (if (is-eq total u0)
      (ok u0)
      (ok (calculate-entropy-value inbox-count todo-count later-count someday-count total))
    )
  )
)

(define-read-only (is-chaos-threshold-exceeded)
  (ok (>= (var-get total-entropy) (var-get chaos-threshold)))
)

;; Private functions

(define-private (calculate-entropy-value (inbox uint) (todo uint) (later uint) (someday uint) (total uint))
  (let
    (
      (inbox-ratio (if (> inbox u0) (/ (* inbox u10000) total) u0))
      (todo-ratio (if (> todo u0) (/ (* todo u10000) total) u0))
      (later-ratio (if (> later u0) (/ (* later u10000) total) u0))
      (someday-ratio (if (> someday u0) (/ (* someday u10000) total) u0))
      (variance (calculate-variance inbox-ratio todo-ratio later-ratio someday-ratio))
    )
    variance
  )
)

(define-private (calculate-variance (r1 uint) (r2 uint) (r3 uint) (r4 uint))
  (let
    (
      (mean (/ (+ (+ r1 r2) (+ r3 r4)) u4))
      (diff1 (if (> r1 mean) (- r1 mean) (- mean r1)))
      (diff2 (if (> r2 mean) (- r2 mean) (- mean r2)))
      (diff3 (if (> r3 mean) (- r3 mean) (- mean r3)))
      (diff4 (if (> r4 mean) (- r4 mean) (- mean r4)))
    )
    (/ (+ (+ diff1 diff2) (+ diff3 diff4)) u4)
  )
)

(define-private (validate-tag-id (tag-id uint))
  (or (is-eq tag-id TAG-INBOX)
      (or (is-eq tag-id TAG-TODO)
          (or (is-eq tag-id TAG-LATER)
              (is-eq tag-id TAG-SOMEDAY))))
)

;; Public functions

(define-public (add-note-tag (note-id uint) (tag-id uint))
  (begin
    (asserts! (validate-tag-id tag-id) err-invalid-tag)
    (asserts! (is-none (map-get? note-tags { note-id: note-id })) err-already-exists)
    
    ;; Add note tag
    (map-set note-tags
      { note-id: note-id }
      { tag-id: tag-id, owner: tx-sender, created-at: stacks-block-height }
    )
    
    ;; Update tag count
    (let
      (
        (current-count (default-to { count: u0, last-updated: u0 } (map-get? tag-counts { tag-id: tag-id })))
        (new-count (+ (get count current-count) u1))
      )
      (map-set tag-counts
        { tag-id: tag-id }
        { count: new-count, last-updated: stacks-block-height }
      )
    )
    
    ;; Increment total notes
    (var-set total-notes (+ (var-get total-notes) u1))
    
    ;; Update user chaos score
    (update-user-chaos-score tx-sender)
    
    (ok true)
  )
)

(define-public (migrate-note-tag (note-id uint) (new-tag-id uint))
  (let
    (
      (note-data (unwrap! (map-get? note-tags { note-id: note-id }) err-not-found))
      (old-tag-id (get tag-id note-data))
    )
    (asserts! (is-eq (get owner note-data) tx-sender) err-owner-only)
    (asserts! (validate-tag-id new-tag-id) err-invalid-tag)
    (asserts! (not (is-eq old-tag-id new-tag-id)) err-invalid-value)
    
    ;; Update note tag
    (map-set note-tags
      { note-id: note-id }
      { tag-id: new-tag-id, owner: tx-sender, created-at: (get created-at note-data) }
    )
    
    ;; Decrease old tag count
    (let
      (
        (old-count (default-to { count: u0, last-updated: u0 } (map-get? tag-counts { tag-id: old-tag-id })))
      )
      (map-set tag-counts
        { tag-id: old-tag-id }
        { count: (if (> (get count old-count) u0) (- (get count old-count) u1) u0), last-updated: stacks-block-height }
      )
    )
    
    ;; Increase new tag count
    (let
      (
        (new-count (default-to { count: u0, last-updated: u0 } (map-get? tag-counts { tag-id: new-tag-id })))
      )
      (map-set tag-counts
        { tag-id: new-tag-id }
        { count: (+ (get count new-count) u1), last-updated: stacks-block-height }
      )
    )
    
    ;; Record migration
    (let
      (
        (migration-id (var-get migration-counter))
      )
      (map-set tag-migrations
        { migration-id: migration-id }
        { note-id: note-id, from-tag: old-tag-id, to-tag: new-tag-id, timestamp: stacks-block-height }
      )
      (var-set migration-counter (+ migration-id u1))
    )
    
    ;; Update user chaos score
    (update-user-chaos-score tx-sender)
    
    (ok true)
  )
)

(define-public (record-entropy-snapshot)
  (let
    (
      (current-entropy (unwrap! (calculate-distribution-entropy) err-invalid-value))
      (current-height stacks-block-height)
    )
    (map-set entropy-history
      { block-height: current-height }
      { entropy-value: current-entropy, note-count: (var-get total-notes), timestamp: current-height }
    )
    (var-set total-entropy current-entropy)
    (var-set last-calculation-block current-height)
    (ok current-entropy)
  )
)

(define-public (update-chaos-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-threshold u0) err-invalid-value)
    (var-set chaos-threshold new-threshold)
    (ok true)
  )
)

(define-private (update-user-chaos-score (user principal))
  (let
    (
      (current-score (default-to { score: u0, note-count: u0, last-updated: u0 } (map-get? user-chaos-scores { user: user })))
      (current-entropy (unwrap-panic (calculate-distribution-entropy)))
      (new-score (/ (+ (get score current-score) current-entropy) u2))
      (new-note-count (+ (get note-count current-score) u1))
    )
    (map-set user-chaos-scores
      { user: user }
      { score: new-score, note-count: new-note-count, last-updated: stacks-block-height }
    )
    true
  )
)

