;; title: relief-validator
;; version: 1.0.0
;; summary: Relief Validator - Manages disaster event verification and beneficiary validation
;; description: Handles parametric trigger verification, beneficiary registration,
;;              and validation workflows for disaster relief distribution

;; ========================================
;; Constants
;; ========================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-DISASTER-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-REGISTERED (err u202))
(define-constant ERR-BENEFICIARY-NOT-FOUND (err u203))
(define-constant ERR-INVALID-SEVERITY (err u204))
(define-constant ERR-ALREADY-VERIFIED (err u205))
(define-constant ERR-INSUFFICIENT-VERIFICATIONS (err u206))
(define-constant ERR-EXPIRED (err u207))
(define-constant ERR-INVALID-STATUS (err u208))
(define-constant ERR-DUPLICATE-VERIFICATION (err u209))
(define-constant ERR-NOT-VALIDATOR (err u210))

;; Disaster severity levels
(define-constant SEVERITY-LOW u1)
(define-constant SEVERITY-MEDIUM u2)
(define-constant SEVERITY-HIGH u3)
(define-constant SEVERITY-CRITICAL u4)

;; Verification thresholds
(define-constant MIN-VERIFIERS u3)
(define-constant VERIFICATION-WINDOW u2880) ;; ~20 days

;; Beneficiary status codes
(define-constant STATUS-PENDING u1)
(define-constant STATUS-VERIFIED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-DISBURSED u4)

;; ========================================
;; Data Variables
;; ========================================

(define-data-var disaster-event-nonce uint u0)
(define-data-var beneficiary-nonce uint u0)
(define-data-var total-validators uint u0)
(define-data-var validation-active bool true)

;; ========================================
;; Data Maps
;; ========================================

;; Disaster event records
(define-map disaster-events
  { event-id: uint }
  {
    event-type: (string-ascii 50),
    location: (string-ascii 100),
    severity: uint,
    timestamp: uint,
    verified: bool,
    verification-count: uint,
    reported-by: principal,
    parametric-data: (string-ascii 200),
    active: bool
  }
)

;; Disaster verifications
(define-map disaster-verifications
  { event-id: uint, verifier: principal }
  { verified: bool, timestamp: uint, notes: (string-ascii 200) }
)

;; Beneficiary registry
(define-map beneficiaries
  { beneficiary-id: uint }
  {
    wallet: principal,
    event-id: uint,
    registration-date: uint,
    verification-status: uint,
    verifier-count: uint,
    impact-level: uint,
    documentation: (string-ascii 300),
    disbursement-received: bool
  }
)

;; Beneficiary verifications
(define-map beneficiary-verifications
  { beneficiary-id: uint, verifier: principal }
  { approved: bool, timestamp: uint, notes: (string-ascii 200) }
)

;; Validator registry
(define-map authorized-validators
  { validator: principal }
  {
    active: bool,
    reputation-score: uint,
    total-verifications: uint,
    joined-at: uint
  }
)

;; Validation metrics per validator
(define-map validator-metrics
  { validator: principal, event-id: uint }
  { verifications-performed: uint, accuracy-score: uint }
)

;; Impact assessments
(define-map impact-assessments
  { event-id: uint }
  {
    estimated-affected: uint,
    confirmed-affected: uint,
    funds-required: uint,
    funds-allocated: uint,
    assessment-complete: bool
  }
)

;; ========================================
;; Public Functions - Disaster Management
;; ========================================

;; Report a new disaster event
(define-public (report-disaster
  (event-type (string-ascii 50))
  (location (string-ascii 100))
  (severity uint)
  (parametric-data (string-ascii 200)))
  (let
    ((event-id (+ (var-get disaster-event-nonce) u1)))
    ;; Validate severity
    (asserts! (and (>= severity SEVERITY-LOW) (<= severity SEVERITY-CRITICAL)) ERR-INVALID-SEVERITY)
    
    ;; Create disaster event
    (map-set disaster-events
      { event-id: event-id }
      {
        event-type: event-type,
        location: location,
        severity: severity,
        timestamp: stacks-block-height,
        verified: false,
        verification-count: u0,
        reported-by: tx-sender,
        parametric-data: parametric-data,
        active: true
      }
    )
    
    ;; Initialize impact assessment
    (map-set impact-assessments
      { event-id: event-id }
      {
        estimated-affected: u0,
        confirmed-affected: u0,
        funds-required: u0,
        funds-allocated: u0,
        assessment-complete: false
      }
    )
    
    (var-set disaster-event-nonce event-id)
    (ok event-id)
  )
)

;; Verify a disaster event
(define-public (verify-disaster
  (event-id uint)
  (notes (string-ascii 200)))
  (let
    (
      (event (unwrap! (map-get? disaster-events { event-id: event-id }) ERR-DISASTER-NOT-FOUND))
      (validator (unwrap! (map-get? authorized-validators { validator: tx-sender }) ERR-NOT-VALIDATOR))
      (current-verifications (get verification-count event))
    )
    ;; Validate
    (asserts! (get active validator) ERR-NOT-AUTHORIZED)
    (asserts! (var-get validation-active) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? disaster-verifications { event-id: event-id, verifier: tx-sender })) ERR-DUPLICATE-VERIFICATION)
    (asserts! (<= (- stacks-block-height (get timestamp event)) VERIFICATION-WINDOW) ERR-EXPIRED)
    
    ;; Record verification
    (map-set disaster-verifications
      { event-id: event-id, verifier: tx-sender }
      { verified: true, timestamp: stacks-block-height, notes: notes }
    )
    
    ;; Update event verification count
    (let ((new-count (+ current-verifications u1)))
      (map-set disaster-events
        { event-id: event-id }
        (merge event {
          verification-count: new-count,
          verified: (>= new-count MIN-VERIFIERS)
        })
      )
    )
    
    ;; Update validator metrics
    (map-set authorized-validators
      { validator: tx-sender }
      (merge validator {
        total-verifications: (+ (get total-verifications validator) u1),
        reputation-score: (+ (get reputation-score validator) u10)
      })
    )
    
    (ok true)
  )
)

;; ========================================
;; Public Functions - Beneficiary Management
;; ========================================

;; Register a beneficiary
(define-public (register-beneficiary
  (wallet principal)
  (event-id uint)
  (impact-level uint)
  (documentation (string-ascii 300)))
  (let
    (
      (beneficiary-id (+ (var-get beneficiary-nonce) u1))
      (event (unwrap! (map-get? disaster-events { event-id: event-id }) ERR-DISASTER-NOT-FOUND))
    )
    ;; Validate event is verified
    (asserts! (get verified event) ERR-INVALID-STATUS)
    (asserts! (and (>= impact-level u1) (<= impact-level u5)) ERR-INVALID-SEVERITY)
    
    ;; Register beneficiary
    (map-set beneficiaries
      { beneficiary-id: beneficiary-id }
      {
        wallet: wallet,
        event-id: event-id,
        registration-date: stacks-block-height,
        verification-status: STATUS-PENDING,
        verifier-count: u0,
        impact-level: impact-level,
        documentation: documentation,
        disbursement-received: false
      }
    )
    
    (var-set beneficiary-nonce beneficiary-id)
    (ok beneficiary-id)
  )
)

;; Verify a beneficiary
(define-public (verify-beneficiary
  (beneficiary-id uint)
  (approved bool)
  (notes (string-ascii 200)))
  (let
    (
      (beneficiary (unwrap! (map-get? beneficiaries { beneficiary-id: beneficiary-id }) ERR-BENEFICIARY-NOT-FOUND))
      (validator (unwrap! (map-get? authorized-validators { validator: tx-sender }) ERR-NOT-VALIDATOR))
      (current-verifier-count (get verifier-count beneficiary))
    )
    ;; Validate
    (asserts! (get active validator) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? beneficiary-verifications { beneficiary-id: beneficiary-id, verifier: tx-sender })) ERR-DUPLICATE-VERIFICATION)
    (asserts! (is-eq (get verification-status beneficiary) STATUS-PENDING) ERR-INVALID-STATUS)
    
    ;; Record verification
    (map-set beneficiary-verifications
      { beneficiary-id: beneficiary-id, verifier: tx-sender }
      { approved: approved, timestamp: stacks-block-height, notes: notes }
    )
    
    ;; Update beneficiary status
    (let ((new-verifier-count (+ current-verifier-count u1)))
      (map-set beneficiaries
        { beneficiary-id: beneficiary-id }
        (merge beneficiary {
          verifier-count: new-verifier-count,
          verification-status: (if (and approved (>= new-verifier-count MIN-VERIFIERS))
            STATUS-VERIFIED
            (get verification-status beneficiary)
          )
        })
      )
    )
    
    ;; Update validator metrics
    (map-set authorized-validators
      { validator: tx-sender }
      (merge validator {
        total-verifications: (+ (get total-verifications validator) u1)
      })
    )
    
    (ok true)
  )
)

;; Mark beneficiary as disbursed
(define-public (mark-disbursement-complete (beneficiary-id uint))
  (let
    ((beneficiary (unwrap! (map-get? beneficiaries { beneficiary-id: beneficiary-id }) ERR-BENEFICIARY-NOT-FOUND)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get verification-status beneficiary) STATUS-VERIFIED) ERR-INVALID-STATUS)
    
    (map-set beneficiaries
      { beneficiary-id: beneficiary-id }
      (merge beneficiary {
        disbursement-received: true,
        verification-status: STATUS-DISBURSED
      })
    )
    (ok true)
  )
)

;; ========================================
;; Public Functions - Validator Management
;; ========================================

;; Add a new validator
(define-public (add-validator (validator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? authorized-validators { validator: validator })) ERR-ALREADY-REGISTERED)
    
    (map-set authorized-validators
      { validator: validator }
      {
        active: true,
        reputation-score: u100,
        total-verifications: u0,
        joined-at: stacks-block-height
      }
    )
    
    (var-set total-validators (+ (var-get total-validators) u1))
    (ok true)
  )
)

;; Update validator status
(define-public (update-validator-status (validator principal) (active bool))
  (let
    ((validator-data (unwrap! (map-get? authorized-validators { validator: validator }) ERR-NOT-VALIDATOR)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set authorized-validators
      { validator: validator }
      (merge validator-data { active: active })
    )
    (ok true)
  )
)

;; ========================================
;; Public Functions - Impact Assessment
;; ========================================

;; Update impact assessment
(define-public (update-impact-assessment
  (event-id uint)
  (estimated-affected uint)
  (confirmed-affected uint)
  (funds-required uint))
  (let
    (
      (assessment (unwrap! (map-get? impact-assessments { event-id: event-id }) ERR-DISASTER-NOT-FOUND))
      (validator (unwrap! (map-get? authorized-validators { validator: tx-sender }) ERR-NOT-VALIDATOR))
    )
    (asserts! (get active validator) ERR-NOT-AUTHORIZED)
    
    (map-set impact-assessments
      { event-id: event-id }
      (merge assessment {
        estimated-affected: estimated-affected,
        confirmed-affected: confirmed-affected,
        funds-required: funds-required
      })
    )
    (ok true)
  )
)

;; Finalize impact assessment
(define-public (finalize-assessment (event-id uint))
  (let
    ((assessment (unwrap! (map-get? impact-assessments { event-id: event-id }) ERR-DISASTER-NOT-FOUND)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set impact-assessments
      { event-id: event-id }
      (merge assessment { assessment-complete: true })
    )
    (ok true)
  )
)

;; ========================================
;; Public Functions - Admin Controls
;; ========================================

(define-public (toggle-validation-active)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set validation-active (not (var-get validation-active)))
    (ok true)
  )
)

(define-public (deactivate-event (event-id uint))
  (let
    ((event (unwrap! (map-get? disaster-events { event-id: event-id }) ERR-DISASTER-NOT-FOUND)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set disaster-events
      { event-id: event-id }
      (merge event { active: false })
    )
    (ok true)
  )
)

;; ========================================
;; Read-Only Functions
;; ========================================

(define-read-only (get-disaster-event (event-id uint))
  (map-get? disaster-events { event-id: event-id })
)

(define-read-only (get-beneficiary (beneficiary-id uint))
  (map-get? beneficiaries { beneficiary-id: beneficiary-id })
)

(define-read-only (get-validator-info (validator principal))
  (map-get? authorized-validators { validator: validator })
)

(define-read-only (get-disaster-verification (event-id uint) (verifier principal))
  (map-get? disaster-verifications { event-id: event-id, verifier: verifier })
)

(define-read-only (get-beneficiary-verification (beneficiary-id uint) (verifier principal))
  (map-get? beneficiary-verifications { beneficiary-id: beneficiary-id, verifier: verifier })
)

(define-read-only (get-impact-assessment (event-id uint))
  (map-get? impact-assessments { event-id: event-id })
)

(define-read-only (get-total-validators)
  (ok (var-get total-validators))
)

(define-read-only (get-disaster-count)
  (ok (var-get disaster-event-nonce))
)

(define-read-only (get-beneficiary-count)
  (ok (var-get beneficiary-nonce))
)

(define-read-only (is-validation-active)
  (ok (var-get validation-active))
)
