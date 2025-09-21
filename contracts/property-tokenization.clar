;; Property Tokenization Smart Contract
;; A blockchain platform for tokenizing real estate assets into fractional ownership shares

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PROPERTY_NOT_FOUND (err u101))
(define-constant ERR_INSUFFICIENT_TOKENS (err u102))
(define-constant ERR_PROPERTY_ALREADY_EXISTS (err u103))
(define-constant ERR_INVALID_AMOUNT (err u104))
(define-constant ERR_TRANSFER_FAILED (err u105))
(define-constant ERR_PROPERTY_NOT_ACTIVE (err u106))
(define-constant ERR_INVALID_PRICE (err u107))
(define-constant MAX_SUPPLY u1000000)
(define-constant MIN_TOKEN_AMOUNT u1)

;; Data Variables
(define-data-var property-counter uint u0)
(define-data-var total-properties uint u0)
(define-data-var platform-fee-rate uint u250) ;; 2.5% in basis points

;; Data Maps
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    address: (string-ascii 256),
    total-tokens: uint,
    token-price: uint,
    property-value: uint,
    is-active: bool,
    created-at: uint,
    property-type: (string-ascii 50)
  }
)

(define-map token-balances
  { property-id: uint, holder: principal }
  { balance: uint }
)

(define-map token-holders
  { property-id: uint }
  { holders: (list 100 principal) }
)

(define-map property-metadata
  { property-id: uint }
  {
    bedrooms: uint,
    bathrooms: uint,
    square-feet: uint,
    year-built: uint,
    description: (string-ascii 500)
  }
)

(define-map authorized-operators
  { operator: principal }
  { is-authorized: bool }
)

;; Public Functions

;; Register a new property for tokenization
(define-public (register-property
  (property-address (string-ascii 256))
  (total-tokens uint)
  (token-price uint)
  (property-value uint)
  (property-type (string-ascii 50))
  (bedrooms uint)
  (bathrooms uint)
  (square-feet uint)
  (year-built uint)
  (description (string-ascii 500))
)
  (let
    (
      (property-id (+ (var-get property-counter) u1))
      (current-block-height stacks-block-height)
    )
    (asserts! (> total-tokens u0) ERR_INVALID_AMOUNT)
    (asserts! (> token-price u0) ERR_INVALID_PRICE)
    (asserts! (<= total-tokens MAX_SUPPLY) ERR_INVALID_AMOUNT)
    
    ;; Store property details
    (map-set properties
      { property-id: property-id }
      {
        owner: tx-sender,
        address: property-address,
        total-tokens: total-tokens,
        token-price: token-price,
        property-value: property-value,
        is-active: true,
        created-at: current-block-height,
        property-type: property-type
      }
    )
    
    ;; Store property metadata
    (map-set property-metadata
      { property-id: property-id }
      {
        bedrooms: bedrooms,
        bathrooms: bathrooms,
        square-feet: square-feet,
        year-built: year-built,
        description: description
      }
    )
    
    ;; Initialize token holders list
    (map-set token-holders
      { property-id: property-id }
      { holders: (list tx-sender) }
    )
    
    ;; Assign all tokens to property owner initially
    (map-set token-balances
      { property-id: property-id, holder: tx-sender }
      { balance: total-tokens }
    )
    
    ;; Update counters
    (var-set property-counter property-id)
    (var-set total-properties (+ (var-get total-properties) u1))
    
    (ok property-id)
  )
)

;; Purchase property tokens
(define-public (purchase-tokens (property-id uint) (token-amount uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
      (owner-balance (default-to u0 (get balance (map-get? token-balances { property-id: property-id, holder: (get owner property-data) }))))
      (buyer-balance (default-to u0 (get balance (map-get? token-balances { property-id: property-id, holder: tx-sender }))))
      (total-cost (* token-amount (get token-price property-data)))
      (platform-fee (/ (* total-cost (var-get platform-fee-rate)) u10000))
      (owner-payment (- total-cost platform-fee))
    )
    (asserts! (get is-active property-data) ERR_PROPERTY_NOT_ACTIVE)
    (asserts! (> token-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= owner-balance token-amount) ERR_INSUFFICIENT_TOKENS)
    
    ;; Transfer payment to property owner
    (try! (stx-transfer? owner-payment tx-sender (get owner property-data)))
    
    ;; Transfer platform fee to contract owner
    (try! (stx-transfer? platform-fee tx-sender CONTRACT_OWNER))
    
    ;; Update token balances
    (map-set token-balances
      { property-id: property-id, holder: (get owner property-data) }
      { balance: (- owner-balance token-amount) }
    )
    
    (map-set token-balances
      { property-id: property-id, holder: tx-sender }
      { balance: (+ buyer-balance token-amount) }
    )
    
    ;; Add buyer to holders list if not already present
    (if (is-eq buyer-balance u0)
      (let
        (
          (current-holders (default-to (list) (get holders (map-get? token-holders { property-id: property-id }))))
        )
        (map-set token-holders
          { property-id: property-id }
          { holders: (unwrap! (as-max-len? (append current-holders tx-sender) u100) ERR_TRANSFER_FAILED) }
        )
      )
      true
    )
    
    (ok token-amount)
  )
)

;; Transfer tokens between holders
(define-public (transfer-tokens (property-id uint) (recipient principal) (token-amount uint))
  (let
    (
      (sender-balance (default-to u0 (get balance (map-get? token-balances { property-id: property-id, holder: tx-sender }))))
      (recipient-balance (default-to u0 (get balance (map-get? token-balances { property-id: property-id, holder: recipient }))))
    )
    (asserts! (> token-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= sender-balance token-amount) ERR_INSUFFICIENT_TOKENS)
    (asserts! (is-some (map-get? properties { property-id: property-id })) ERR_PROPERTY_NOT_FOUND)
    
    ;; Update balances
    (map-set token-balances
      { property-id: property-id, holder: tx-sender }
      { balance: (- sender-balance token-amount) }
    )
    
    (map-set token-balances
      { property-id: property-id, holder: recipient }
      { balance: (+ recipient-balance token-amount) }
    )
    
    ;; Add recipient to holders list if not already present
    (if (is-eq recipient-balance u0)
      (let
        (
          (current-holders (default-to (list) (get holders (map-get? token-holders { property-id: property-id }))))
        )
        (map-set token-holders
          { property-id: property-id }
          { holders: (unwrap! (as-max-len? (append current-holders recipient) u100) ERR_TRANSFER_FAILED) }
        )
      )
      true
    )
    
    (ok true)
  )
)

;; Update property status
(define-public (update-property-status (property-id uint) (is-active bool))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner property-data)) ERR_UNAUTHORIZED)
    
    (map-set properties
      { property-id: property-id }
      (merge property-data { is-active: is-active })
    )
    
    (ok true)
  )
)

;; Update token price
(define-public (update-token-price (property-id uint) (new-price uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner property-data)) ERR_UNAUTHORIZED)
    (asserts! (> new-price u0) ERR_INVALID_PRICE)
    
    (map-set properties
      { property-id: property-id }
      (merge property-data { token-price: new-price })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get property details
(define-read-only (get-property (property-id uint))
  (map-get? properties { property-id: property-id })
)

;; Get property metadata
(define-read-only (get-property-metadata (property-id uint))
  (map-get? property-metadata { property-id: property-id })
)

;; Get token balance for a holder
(define-read-only (get-token-balance (property-id uint) (holder principal))
  (default-to u0 (get balance (map-get? token-balances { property-id: property-id, holder: holder })))
)

;; Get all token holders for a property
(define-read-only (get-token-holders (property-id uint))
  (default-to (list) (get holders (map-get? token-holders { property-id: property-id })))
)

;; Get total number of properties
(define-read-only (get-total-properties)
  (var-get total-properties)
)

;; Get ownership percentage for a holder
(define-read-only (get-ownership-percentage (property-id uint) (holder principal))
  (let
    (
      (property-data (map-get? properties { property-id: property-id }))
      (holder-balance (get-token-balance property-id holder))
    )
    (match property-data
      property-info
        (if (> (get total-tokens property-info) u0)
          (/ (* holder-balance u10000) (get total-tokens property-info)) ;; Return as basis points
          u0
        )
      u0
    )
  )
)

;; Get platform fee rate
(define-read-only (get-platform-fee-rate)
  (var-get platform-fee-rate)
)

;; Check if property exists
(define-read-only (property-exists (property-id uint))
  (is-some (map-get? properties { property-id: property-id }))
)

