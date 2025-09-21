;; Rental Agreement Smart Contract
;; Manages rental payments, tenant rights, deposits, and lease enforcement.

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_LEASE_NOT_FOUND (err u201))
(define-constant ERR_INVALID_RENT (err u202))
(define-constant ERR_INVALID_DURATION (err u203))
(define-constant ERR_INVALID_DEPOSIT (err u204))
(define-constant ERR_NOT_TENANT (err u205))
(define-constant ERR_NOT_LANDLORD (err u206))
(define-constant ERR_PAYMENT_TOO_EARLY (err u207))
(define-constant ERR_PAYMENT_DUE (err u208))
(define-constant ERR_ALREADY_TERMINATED (err u209))
(define-constant ERR_DEPOSIT_NOT_AVAILABLE (err u210))
(define-constant ERR_INVALID_STATUS (err u211))
(define-constant ERR_TRANSFER_FAILED (err u212))

(define-constant STATUS_ACTIVE u1)
(define-constant STATUS_TERMINATED u2)

;; Data Vars
(define-data-var lease-counter uint u0)

;; Data Maps
(define-map leases
  { lease-id: uint }
  {
    landlord: principal,
    tenant: principal,
    monthly-rent: uint,
    security-deposit: uint,
    start-height: uint,
    duration-months: uint,
    last-paid-height: (optional uint),
    status: uint,
    property-ref: (string-ascii 64)
  }
)

(define-map tenant-rights
  { lease-id: uint }
  {
    can-sublet: bool,
    can-keep-pets: bool,
    maintenance-responsibility: (string-ascii 64)
  }
)

(define-map maintenance-requests
  { lease-id: uint, request-id: uint }
  {
    description: (string-ascii 200),
    created-at: uint,
    resolved: bool
  }
)

(define-map rent-payments
  { lease-id: uint, period: uint }
  {
    amount: uint,
    paid-at: uint
  }
)

;; Public Functions

(define-public (create-lease
  (tenant principal)
  (monthly-rent uint)
  (security-deposit uint)
  (duration-months uint)
  (property-ref (string-ascii 64))
  (can-sublet bool)
  (can-keep-pets bool)
  (maintenance-responsibility (string-ascii 64))
)
  (let
    (
      (lease-id (+ (var-get lease-counter) u1))
      (start stacks-block-height)
    )
    (asserts! (> monthly-rent u0) ERR_INVALID_RENT)
    (asserts! (> duration-months u0) ERR_INVALID_DURATION)
    (asserts! (>= security-deposit monthly-rent) ERR_INVALID_DEPOSIT)

    ;; Transfer the security deposit from tenant to contract owner escrow
    (try! (stx-transfer? security-deposit tenant CONTRACT_OWNER))

    (map-set leases { lease-id: lease-id }
      {
        landlord: tx-sender,
        tenant: tenant,
        monthly-rent: monthly-rent,
        security-deposit: security-deposit,
        start-height: start,
        duration-months: duration-months,
        last-paid-height: none,
        status: STATUS_ACTIVE,
        property-ref: property-ref
      }
    )

    (map-set tenant-rights { lease-id: lease-id }
      {
        can-sublet: can-sublet,
        can-keep-pets: can-keep-pets,
        maintenance-responsibility: maintenance-responsibility
      }
    )

    (var-set lease-counter lease-id)
    (ok lease-id)
  )
)

(define-public (pay-rent (lease-id uint) (period uint))
  (let
    (
      (lease (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
      (now stacks-block-height)
      (due-height (+ (get start-height lease) (* u210240 period))) ;; ~1 month in blocks (approx 30 days * 7*24*60?) simplified
    )
    (asserts! (is-eq tx-sender (get tenant lease)) ERR_NOT_TENANT)
    (asserts! (is-eq (get status lease) STATUS_ACTIVE) ERR_INVALID_STATUS)
    (asserts! (>= now due-height) ERR_PAYMENT_TOO_EARLY)

    (try! (stx-transfer? (get monthly-rent lease) tx-sender (get landlord lease)))

    (map-set rent-payments { lease-id: lease-id, period: period }
      {
        amount: (get monthly-rent lease),
        paid-at: now
      }
    )

    (map-set leases { lease-id: lease-id }
      (merge lease { last-paid-height: (some now) })
    )

    (ok true)
  )
)

(define-public (terminate-lease (lease-id uint))
  (let
    (
      (lease (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get landlord lease)) ERR_NOT_LANDLORD)
    (asserts! (is-eq (get status lease) STATUS_ACTIVE) ERR_ALREADY_TERMINATED)

    (map-set leases { lease-id: lease-id }
      (merge lease { status: STATUS_TERMINATED })
    )

    (ok true)
  )
)

(define-public (return-deposit (lease-id uint) (to principal) (amount uint))
  (let
    (
      (lease (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get landlord lease)) ERR_NOT_LANDLORD)
    (asserts! (<= amount (get security-deposit lease)) ERR_DEPOSIT_NOT_AVAILABLE)

    (try! (stx-transfer? amount CONTRACT_OWNER to))

    (map-set leases { lease-id: lease-id }
      (merge lease { security-deposit: (- (get security-deposit lease) amount) })
    )

    (ok amount)
  )
)

(define-public (file-maintenance-request (lease-id uint) (description (string-ascii 200)) (request-id uint))
  (let
    (
      (lease (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get tenant lease)) ERR_NOT_TENANT)

    (map-set maintenance-requests { lease-id: lease-id, request-id: request-id }
      {
        description: description,
        created-at: stacks-block-height,
        resolved: false
      }
    )

    (ok request-id)
  )
)

(define-public (resolve-maintenance-request (lease-id uint) (request-id uint))
  (let
    (
      (lease (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
      (req (default-to { description: "", created-at: u0, resolved: false }
            (map-get? maintenance-requests { lease-id: lease-id, request-id: request-id })))
    )
    (asserts! (is-eq tx-sender (get landlord lease)) ERR_NOT_LANDLORD)

    (map-set maintenance-requests { lease-id: lease-id, request-id: request-id }
      (merge req { resolved: true })
    )

    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-lease (lease-id uint))
  (map-get? leases { lease-id: lease-id })
)

(define-read-only (get-tenant-rights (lease-id uint))
  (map-get? tenant-rights { lease-id: lease-id })
)

(define-read-only (get-payment (lease-id uint) (period uint))
  (map-get? rent-payments { lease-id: lease-id, period: period })
)

(define-read-only (get-maintenance-request (lease-id uint) (request-id uint))
  (map-get? maintenance-requests { lease-id: lease-id, request-id: request-id })
)

