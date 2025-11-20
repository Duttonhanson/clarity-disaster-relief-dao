;; title: aid-disbursement-governance
;; version: 1.0.0
;; summary: Disaster Relief DAO - Manages proposals, voting, fund disbursement, and emergency relief
;; description: Comprehensive governance contract for transparent humanitarian aid distribution
;;              with community validation, voting mechanisms, and audit trails

;; ========================================
;; Constants
;; ========================================

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-PROPOSAL (err u101))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-VOTED (err u103))
(define-constant ERR-VOTING-CLOSED (err u104))
(define-constant ERR-INSUFFICIENT-QUORUM (err u105))
(define-constant ERR-PROPOSAL-NOT-APPROVED (err u106))
(define-constant ERR-ALREADY-EXECUTED (err u107))
(define-constant ERR-INSUFFICIENT-FUNDS (err u108))
(define-constant ERR-INVALID-AMOUNT (err u109))
(define-constant ERR-INVALID-VALIDATOR (err u110))
(define-constant ERR-ROUND-CLOSED (err u111))
(define-constant ERR-ALREADY-VALIDATED (err u112))
(define-constant ERR-VALIDATION-REQUIRED (err u113))

;; Governance parameters
(define-constant VOTING-PERIOD u1440) ;; ~10 days in blocks
(define-constant QUORUM-THRESHOLD u51) ;; 51% quorum required
(define-constant APPROVAL-THRESHOLD u60) ;; 60% approval required
(define-constant MIN-VALIDATION-COUNT u3) ;; Minimum validators required
(define-constant EMERGENCY-THRESHOLD u75) ;; 75% for emergency fast-track
(define-constant MAX-PROPOSAL-AMOUNT u1000000000000) ;; Max 1M STX per proposal

;; ========================================
;; Data Variables
;; ========================================

(define-data-var proposal-nonce uint u0)
(define-data-var funding-round-nonce uint u0)
(define-data-var total-governance-tokens uint u1000000) ;; Total voting power
(define-data-var treasury-balance uint u0)
(define-data-var emergency-mode bool false)
(define-data-var pause-disbursements bool false)

;; ========================================
;; Data Maps
;; ========================================

;; Proposal structure
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    beneficiary: principal,
    amount: uint,
    title: (string-ascii 100),
    description: (string-ascii 500),
    start-block: uint,
    end-block: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    executed: bool,
    approved: bool,
    is-emergency: bool,
    validation-count: uint,
    funding-round-id: uint
  }
)

;; Track individual votes
(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, voting-power: uint }
)

;; Member voting power
(define-map member-tokens
  { member: principal }
  { balance: uint }
)

;; Authorized validators
(define-map validators
  { validator: principal }
  { active: bool, validations-completed: uint }
)

;; Validation records
(define-map proposal-validations
  { proposal-id: uint, validator: principal }
  { validated: bool, timestamp: uint }
)

;; Funding rounds
(define-map funding-rounds
  { round-id: uint }
  {
    name: (string-ascii 50),
    total-allocated: uint,
    total-disbursed: uint,
    start-block: uint,
    end-block: uint,
    active: bool
  }
)

;; Disbursement records for audit trail
(define-map disbursements
  { disbursement-id: uint }
  {
    proposal-id: uint,
    beneficiary: principal,
    amount: uint,
    timestamp: uint,
    round-id: uint
  }
)

(define-data-var disbursement-nonce uint u0)

;; ========================================
;; Public Functions - Proposal Management
;; ========================================

;; Create a new relief proposal
(define-public (create-proposal 
  (beneficiary principal)
  (amount uint)
  (title (string-ascii 100))
  (description (string-ascii 500))
  (is-emergency bool)
  (round-id uint))
  (let
    (
      (proposal-id (+ (var-get proposal-nonce) u1))
      (threshold (if is-emergency EMERGENCY-THRESHOLD APPROVAL-THRESHOLD))
    )
    ;; Validation checks
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= amount MAX-PROPOSAL-AMOUNT) ERR-INVALID-AMOUNT)
    
    ;; Store proposal
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: tx-sender,
        beneficiary: beneficiary,
        amount: amount,
        title: title,
        description: description,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height VOTING-PERIOD),
        votes-for: u0,
        votes-against: u0,
        total-voters: u0,
        executed: false,
        approved: false,
        is-emergency: is-emergency,
        validation-count: u0,
        funding-round-id: round-id
      }
    )
    
    (var-set proposal-nonce proposal-id)
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
      (voter-tokens (get-voting-power tx-sender))
      (current-votes-for (get votes-for proposal))
      (current-votes-against (get votes-against proposal))
      (current-total-voters (get total-voters proposal))
    )
    ;; Validation
    (asserts! (> voter-tokens u0) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: tx-sender })) ERR-ALREADY-VOTED)
    (asserts! (<= stacks-block-height (get end-block proposal)) ERR-VOTING-CLOSED)
    
    ;; Record vote
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote-for, voting-power: voter-tokens }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        votes-for: (if vote-for (+ current-votes-for voter-tokens) current-votes-for),
        votes-against: (if vote-for current-votes-against (+ current-votes-against voter-tokens)),
        total-voters: (+ current-total-voters u1)
      })
    )
    
    (ok true)
  )
)

;; Validate a proposal (for validators)
(define-public (validate-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
      (validator-data (unwrap! (map-get? validators { validator: tx-sender }) ERR-INVALID-VALIDATOR))
      (current-validations (get validation-count proposal))
    )
    ;; Check validator is authorized and active
    (asserts! (get active validator-data) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? proposal-validations { proposal-id: proposal-id, validator: tx-sender })) ERR-ALREADY-VALIDATED)
    
    ;; Record validation
    (map-set proposal-validations
      { proposal-id: proposal-id, validator: tx-sender }
      { validated: true, timestamp: stacks-block-height }
    )
    
    ;; Update proposal validation count
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { validation-count: (+ current-validations u1) })
    )
    
    ;; Update validator stats
    (map-set validators
      { validator: tx-sender }
      (merge validator-data { validations-completed: (+ (get validations-completed validator-data) u1) })
    )
    
    (ok true)
  )
)

;; Execute approved proposal and disburse funds
(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (total-supply (var-get total-governance-tokens))
      (quorum-met (>= (* total-votes u100) (* total-supply QUORUM-THRESHOLD)))
      (approval-threshold (if (get is-emergency proposal) EMERGENCY-THRESHOLD APPROVAL-THRESHOLD))
      (approved (>= (* (get votes-for proposal) u100) (* total-votes approval-threshold)))
      (disbursement-id (+ (var-get disbursement-nonce) u1))
    )
    ;; Validation checks
    (asserts! (not (get executed proposal)) ERR-ALREADY-EXECUTED)
    (asserts! (> stacks-block-height (get end-block proposal)) ERR-VOTING-CLOSED)
    (asserts! quorum-met ERR-INSUFFICIENT-QUORUM)
    (asserts! approved ERR-PROPOSAL-NOT-APPROVED)
    (asserts! (>= (get validation-count proposal) MIN-VALIDATION-COUNT) ERR-VALIDATION-REQUIRED)
    (asserts! (not (var-get pause-disbursements)) ERR-NOT-AUTHORIZED)
    (asserts! (>= (var-get treasury-balance) (get amount proposal)) ERR-INSUFFICIENT-FUNDS)
    
    ;; Mark as executed and approved
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { executed: true, approved: true })
    )
    
    ;; Record disbursement for audit
    (map-set disbursements
      { disbursement-id: disbursement-id }
      {
        proposal-id: proposal-id,
        beneficiary: (get beneficiary proposal),
        amount: (get amount proposal),
        timestamp: stacks-block-height,
        round-id: (get funding-round-id proposal)
      }
    )
    
    (var-set disbursement-nonce disbursement-id)
    
    ;; Update treasury
    (var-set treasury-balance (- (var-get treasury-balance) (get amount proposal)))
    
    ;; Transfer funds to beneficiary
    (try! (as-contract (stx-transfer? (get amount proposal) tx-sender (get beneficiary proposal))))
    
    (ok true)
  )
)

;; ========================================
;; Public Functions - Governance
;; ========================================

;; Add funds to treasury
(define-public (deposit-to-treasury (amount uint))
  (begin
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    (ok true)
  )
)

;; Allocate governance tokens to members
(define-public (allocate-tokens (member principal) (amount uint))
  (let
    ((current-balance (default-to { balance: u0 } (map-get? member-tokens { member: member }))))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set member-tokens
      { member: member }
      { balance: (+ (get balance current-balance) amount) }
    )
    (ok true)
  )
)

;; Add or update validator
(define-public (manage-validator (validator principal) (active bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (ok (map-set validators
      { validator: validator }
      { active: active, validations-completed: u0 }
    ))
  )
)

;; Create a funding round
(define-public (create-funding-round 
  (name (string-ascii 50))
  (allocated-amount uint)
  (duration uint))
  (let
    ((round-id (+ (var-get funding-round-nonce) u1)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set funding-rounds
      { round-id: round-id }
      {
        name: name,
        total-allocated: allocated-amount,
        total-disbursed: u0,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height duration),
        active: true
      }
    )
    (var-set funding-round-nonce round-id)
    (ok round-id)
  )
)

;; Emergency controls
(define-public (toggle-emergency-mode)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set emergency-mode (not (var-get emergency-mode)))
    (ok true)
  )
)

(define-public (toggle-pause-disbursements)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set pause-disbursements (not (var-get pause-disbursements)))
    (ok true)
  )
)

;; ========================================
;; Read-Only Functions
;; ========================================

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-voting-power (member principal))
  (get balance (default-to { balance: u0 } (map-get? member-tokens { member: member })))
)

(define-read-only (get-validator-info (validator principal))
  (map-get? validators { validator: validator })
)

(define-read-only (get-funding-round (round-id uint))
  (map-get? funding-rounds { round-id: round-id })
)

(define-read-only (get-disbursement (disbursement-id uint))
  (map-get? disbursements { disbursement-id: disbursement-id })
)

(define-read-only (get-treasury-balance)
  (ok (var-get treasury-balance))
)

(define-read-only (get-proposal-count)
  (ok (var-get proposal-nonce))
)

(define-read-only (is-emergency-mode)
  (ok (var-get emergency-mode))
)

(define-read-only (get-validation-status (proposal-id uint) (validator principal))
  (map-get? proposal-validations { proposal-id: proposal-id, validator: validator })
)
