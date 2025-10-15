;; Product Provenance Registry Contract
;; Record product origins and manufacturing details, track custody changes throughout supply chain,
;; verify certifications and compliance, maintain immutable audit trails, and enable consumer verification

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_PRODUCT (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INVALID_CUSTODIAN (err u104))
(define-constant ERR_INVALID_STATUS (err u105))
(define-constant ERR_CERTIFICATION_EXPIRED (err u106))

;; Data Variables
(define-data-var next-product-id uint u1)
(define-data-var total-products uint u0)
(define-data-var total-transfers uint u0)
(define-data-var total-certifications uint u0)

;; Product Status
(define-constant STATUS_MANUFACTURED u1)
(define-constant STATUS_IN_TRANSIT u2)
(define-constant STATUS_WAREHOUSE u3)
(define-constant STATUS_RETAIL u4)
(define-constant STATUS_CONSUMER u5)
(define-constant STATUS_RECALLED u6)

;; Product Information
(define-map products
  { product-id: uint }
  {
    manufacturer: principal,
    product-name: (string-ascii 128),
    product-type: (string-ascii 64),
    batch-number: (string-ascii 64),
    manufacture-date: uint,
    expiry-date: (optional uint),
    origin-country: (string-ascii 32),
    current-custodian: principal,
    current-status: uint,
    created-at: uint,
    metadata-uri: (string-ascii 256)
  }
)

;; Custody Chain Records
(define-map custody-records
  { transfer-id: uint }
  {
    product-id: uint,
    from-custodian: principal,
    to-custodian: principal,
    transfer-date: uint,
    location: (string-ascii 128),
    transfer-type: (string-ascii 32),
    conditions: (string-ascii 256),
    verified: bool,
    verifier: (optional principal)
  }
)

;; Product Certifications
(define-map certifications
  { certification-id: uint }
  {
    product-id: uint,
    certification-type: (string-ascii 64),
    certifying-body: (string-ascii 128),
    issued-date: uint,
    expiry-date: uint,
    certificate-number: (string-ascii 64),
    is-valid: bool,
    metadata-uri: (string-ascii 256)
  }
)

;; Supply Chain Participants
(define-map participants
  { participant: principal }
  {
    company-name: (string-ascii 128),
    participant-type: (string-ascii 32),
    country: (string-ascii 32),
    certifications: (list 10 (string-ascii 64)),
    verified: bool,
    registration-date: uint
  }
)

;; Audit Trail Events
(define-map audit-events
  { event-id: uint }
  {
    product-id: uint,
    event-type: (string-ascii 32),
    actor: principal,
    timestamp: uint,
    location: (string-ascii 128),
    description: (string-ascii 256),
    data-hash: (string-ascii 64)
  }
)

;; Consumer Verifications
(define-map consumer-verifications
  { verification-id: uint }
  {
    product-id: uint,
    consumer: principal,
    verification-date: uint,
    verification-method: (string-ascii 32),
    authentic: bool
  }
)

(define-data-var next-transfer-id uint u1)
(define-data-var next-certification-id uint u1)
(define-data-var next-event-id uint u1)
(define-data-var next-verification-id uint u1)

;; Register Supply Chain Participant
(define-public (register-participant
  (company-name (string-ascii 128))
  (participant-type (string-ascii 32))
  (country (string-ascii 32))
  (participant-certifications (list 10 (string-ascii 64)))
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set participants
      { participant: tx-sender }
      {
        company-name: company-name,
        participant-type: participant-type,
        country: country,
        certifications: participant-certifications,
        verified: false,
        registration-date: burn-block-height
      }
    )
    
    (ok true)
  )
)

;; Verify Participant
(define-public (verify-participant (participant principal))
  (let
    (
      (participant-data (unwrap! (map-get? participants { participant: participant }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set participants
      { participant: participant }
      (merge participant-data { verified: true })
    )
    
    (ok true)
  )
)

;; Register Product
(define-public (register-product
  (product-name (string-ascii 128))
  (product-type (string-ascii 64))
  (batch-number (string-ascii 64))
  (manufacture-date uint)
  (expiry-date (optional uint))
  (origin-country (string-ascii 32))
  (metadata-uri (string-ascii 256))
)
  (let
    (
      (product-id (var-get next-product-id))
      (current-block burn-block-height)
      (participant-data (map-get? participants { participant: tx-sender }))
    )
    ;; Verify manufacturer is registered
    (asserts! (is-some participant-data) ERR_UNAUTHORIZED)
    (asserts! (get verified (unwrap-panic participant-data)) ERR_UNAUTHORIZED)
    
    ;; Create product record
    (map-set products
      { product-id: product-id }
      {
        manufacturer: tx-sender,
        product-name: product-name,
        product-type: product-type,
        batch-number: batch-number,
        manufacture-date: manufacture-date,
        expiry-date: expiry-date,
        origin-country: origin-country,
        current-custodian: tx-sender,
        current-status: STATUS_MANUFACTURED,
        created-at: current-block,
        metadata-uri: metadata-uri
      }
    )
    
    ;; Create initial audit event
    (create-audit-event product-id "MANUFACTURED" tx-sender "Manufacturing facility" "Product manufactured and registered")
    
    ;; Update counters
    (var-set next-product-id (+ product-id u1))
    (var-set total-products (+ (var-get total-products) u1))
    
    (ok product-id)
  )
)

;; Transfer Custody
(define-public (transfer-custody
  (product-id uint)
  (to-custodian principal)
  (location (string-ascii 128))
  (transfer-type (string-ascii 32))
  (conditions (string-ascii 256))
)
  (let
    (
      (product-data (unwrap! (map-get? products { product-id: product-id }) ERR_NOT_FOUND))
      (transfer-id (var-get next-transfer-id))
      (current-block burn-block-height)
      (to-participant (map-get? participants { participant: to-custodian }))
    )
    ;; Verify current custodian and recipient
    (asserts! (is-eq tx-sender (get current-custodian product-data)) ERR_UNAUTHORIZED)
    (asserts! (is-some to-participant) ERR_INVALID_CUSTODIAN)
    (asserts! (get verified (unwrap-panic to-participant)) ERR_INVALID_CUSTODIAN)
    
    ;; Record custody transfer
    (map-set custody-records
      { transfer-id: transfer-id }
      {
        product-id: product-id,
        from-custodian: tx-sender,
        to-custodian: to-custodian,
        transfer-date: current-block,
        location: location,
        transfer-type: transfer-type,
        conditions: conditions,
        verified: false,
        verifier: none
      }
    )
    
    ;; Update product custody
    (map-set products
      { product-id: product-id }
      (merge product-data {
        current-custodian: to-custodian,
        current-status: STATUS_IN_TRANSIT
      })
    )
    
    ;; Create audit event
    (create-audit-event product-id "CUSTODY_TRANSFER" tx-sender location "Custody transferred")
    
    ;; Update counters
    (var-set next-transfer-id (+ transfer-id u1))
    (var-set total-transfers (+ (var-get total-transfers) u1))
    
    (ok transfer-id)
  )
)

;; Verify Transfer
(define-public (verify-transfer (transfer-id uint))
  (let
    (
      (transfer-data (unwrap! (map-get? custody-records { transfer-id: transfer-id }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get to-custodian transfer-data)) ERR_UNAUTHORIZED)
    (asserts! (not (get verified transfer-data)) ERR_ALREADY_EXISTS)
    
    ;; Mark transfer as verified
    (map-set custody-records
      { transfer-id: transfer-id }
      (merge transfer-data {
        verified: true,
        verifier: (some tx-sender)
      })
    )
    
    ;; Update product status
    (let
      (
        (product-data (unwrap! (map-get? products { product-id: (get product-id transfer-data) }) ERR_NOT_FOUND))
      )
      (map-set products
        { product-id: (get product-id transfer-data) }
        (merge product-data { current-status: STATUS_WAREHOUSE })
      )
    )
    
    (ok true)
  )
)

;; Add Certification
(define-public (add-certification
  (product-id uint)
  (certification-type (string-ascii 64))
  (certifying-body (string-ascii 128))
  (expiry-date uint)
  (certificate-number (string-ascii 64))
  (metadata-uri (string-ascii 256))
)
  (let
    (
      (certification-id (var-get next-certification-id))
      (current-block burn-block-height)
      (product-data (unwrap! (map-get? products { product-id: product-id }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> expiry-date current-block) ERR_CERTIFICATION_EXPIRED)
    
    ;; Create certification record
    (map-set certifications
      { certification-id: certification-id }
      {
        product-id: product-id,
        certification-type: certification-type,
        certifying-body: certifying-body,
        issued-date: current-block,
        expiry-date: expiry-date,
        certificate-number: certificate-number,
        is-valid: true,
        metadata-uri: metadata-uri
      }
    )
    
    ;; Create audit event
    (create-audit-event product-id "CERTIFICATION" tx-sender "Certification authority" "Product certified")
    
    ;; Update counters
    (var-set next-certification-id (+ certification-id u1))
    (var-set total-certifications (+ (var-get total-certifications) u1))
    
    (ok certification-id)
  )
)

;; Update Product Status
(define-public (update-product-status
  (product-id uint)
  (new-status uint)
  (location (string-ascii 128))
  (description (string-ascii 256))
)
  (let
    (
      (product-data (unwrap! (map-get? products { product-id: product-id }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get current-custodian product-data)) ERR_UNAUTHORIZED)
    (asserts! (and (>= new-status u1) (<= new-status u6)) ERR_INVALID_STATUS)
    
    ;; Update product status
    (map-set products
      { product-id: product-id }
      (merge product-data { current-status: new-status })
    )
    
    ;; Create audit event
    (create-audit-event product-id "STATUS_UPDATE" tx-sender location description)
    
    (ok true)
  )
)

;; Consumer Verification
(define-public (verify-product-authenticity
  (product-id uint)
  (verification-method (string-ascii 32))
)
  (let
    (
      (product-data (map-get? products { product-id: product-id }))
      (verification-id (var-get next-verification-id))
      (current-block burn-block-height)
      (is-authentic (is-some product-data))
    )
    ;; Record consumer verification
    (map-set consumer-verifications
      { verification-id: verification-id }
      {
        product-id: product-id,
        consumer: tx-sender,
        verification-date: current-block,
        verification-method: verification-method,
        authentic: is-authentic
      }
    )
    
    ;; Create audit event if product exists
    (if is-authentic
      (begin
        (create-audit-event product-id "CONSUMER_VERIFICATION" tx-sender "Consumer" "Product verified by consumer")
        true
      )
      true
    )
    
    (var-set next-verification-id (+ verification-id u1))
    
    (ok { authentic: is-authentic, verification-id: verification-id })
  )
)

;; Private helper function to create audit events
(define-private (create-audit-event
  (product-id uint)
  (event-type (string-ascii 32))
  (actor principal)
  (location (string-ascii 128))
  (description (string-ascii 256))
)
  (let
    (
      (event-id (var-get next-event-id))
      (current-block burn-block-height)
      (data-hash "hash-placeholder") ;; In production, would use actual hash
    )
    (map-set audit-events
      { event-id: event-id }
      {
        product-id: product-id,
        event-type: event-type,
        actor: actor,
        timestamp: current-block,
        location: location,
        description: description,
        data-hash: data-hash
      }
    )
    
    (var-set next-event-id (+ event-id u1))
    
    event-id
  )
)

;; Read-only Functions

(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

(define-read-only (get-participant (participant principal))
  (map-get? participants { participant: participant })
)

(define-read-only (get-custody-record (transfer-id uint))
  (map-get? custody-records { transfer-id: transfer-id })
)

(define-read-only (get-certification (certification-id uint))
  (map-get? certifications { certification-id: certification-id })
)

(define-read-only (get-audit-event (event-id uint))
  (map-get? audit-events { event-id: event-id })
)

(define-read-only (get-consumer-verification (verification-id uint))
  (map-get? consumer-verifications { verification-id: verification-id })
)

(define-read-only (get-product-custody-chain (product-id uint))
  ;; Note: In a full implementation, this would return a list of all transfers
  ;; For simplicity, returning the product data which includes current custodian
  (map-get? products { product-id: product-id })
)

(define-read-only (is-product-authentic (product-id uint))
  (is-some (map-get? products { product-id: product-id }))
)

(define-read-only (get-contract-stats)
  {
    total-products: (var-get total-products),
    total-transfers: (var-get total-transfers),
    total-certifications: (var-get total-certifications),
    next-product-id: (var-get next-product-id)
  }
)

