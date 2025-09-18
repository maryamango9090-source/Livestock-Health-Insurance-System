;; Mortality Claim Processor Contract
;; Automated claim processing for livestock mortality based on health data

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u300))
(define-constant ERR-NOT-FOUND (err u301))
(define-constant ERR-ALREADY-EXISTS (err u302))
(define-constant ERR-INVALID-PARAMETERS (err u303))
(define-constant ERR-CLAIM-ALREADY-PROCESSED (err u304))
(define-constant ERR-POLICY-EXPIRED (err u305))
(define-constant ERR-INSUFFICIENT-EVIDENCE (err u306))
(define-constant ERR-CLAIM-DENIED (err u307))
(define-constant ERR-PAYOUT-FAILED (err u308))

;; Data maps
(define-map insurance-policies
  { policy-id: uint }
  {
    policy-holder: principal,
    animal-id: (string-ascii 64),
    coverage-amount: uint, ;; in microSTX
    premium-paid: uint,
    policy-start: uint,
    policy-end: uint,
    coverage-type: (string-ascii 32), ;; "MORTALITY", "DISEASE", "COMPREHENSIVE"
    deductible: uint,
    is-active: bool,
    risk-factors: uint ;; risk score 0-100
  }
)

(define-map mortality-claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    animal-id: (string-ascii 64),
    claim-amount: uint,
    date-of-death: uint,
    cause-of-death: (string-ascii 64),
    veterinary-report: (string-ascii 256),
    evidence-score: uint, ;; reliability of evidence 0-100
    claim-status: (string-ascii 32), ;; "PENDING", "INVESTIGATING", "APPROVED", "DENIED", "PAID"
    filed-at: uint,
    processed-at: uint,
    payout-amount: uint,
    investigation-notes: (string-ascii 512)
  }
)

(define-map claim-evidence
  { claim-id: uint, evidence-type: (string-ascii 32) }
  {
    evidence-data: (string-ascii 256),
    submitted-by: principal,
    verification-status: (string-ascii 32), ;; "PENDING", "VERIFIED", "REJECTED"
    reliability-score: uint,
    submission-time: uint
  }
)

(define-map automated-triggers
  { trigger-id: uint }
  {
    trigger-type: (string-ascii 32), ;; "HEALTH_DECLINE", "OUTBREAK", "SENSOR_OFFLINE"
    policy-id: uint,
    animal-id: (string-ascii 64),
    trigger-data: (string-ascii 256),
    confidence-level: uint, ;; 0-100
    triggered-at: uint,
    is-processed: bool
  }
)

(define-map claim-adjusters
  { adjuster-id: principal }
  {
    name: (string-ascii 64),
    license-number: (string-ascii 32),
    specialization: (string-ascii 64),
    approval-authority: uint, ;; max claim amount they can approve
    active-cases: uint,
    success-rate: uint, ;; percentage * 100
    is-certified: bool
  }
)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-policy-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var next-trigger-id uint u1)
(define-data-var total-claims uint u0)
(define-data-var total-payouts uint u0)
(define-data-var system-paused bool false)
(define-data-var minimum-evidence-score uint u70)
(define-data-var maximum-payout-per-claim uint u1000000000) ;; 1000 STX

;; Authorization functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-policy-holder (policy-id uint))
  (match (map-get? insurance-policies { policy-id: policy-id })
    policy (is-eq tx-sender (get policy-holder policy))
    false
  )
)

(define-private (is-certified-adjuster)
  (match (map-get? claim-adjusters { adjuster-id: tx-sender })
    adjuster (get is-certified adjuster)
    false
  )
)

;; Validation functions
(define-private (is-policy-valid (policy-id uint))
  (match (map-get? insurance-policies { policy-id: policy-id })
    policy (and
      (get is-active policy)
      (>= stacks-block-height (get policy-start policy))
      (<= stacks-block-height (get policy-end policy))
    )
    false
  )
)

(define-private (calculate-evidence-score (health-data-score uint) (vet-report-score uint) (sensor-data-score uint))
  (let (
    (weighted-health (* health-data-score u4))
    (weighted-vet (* vet-report-score u3))
    (weighted-sensor (* sensor-data-score u3))
    (total-weight u10)
  )
    (/ (+ weighted-health weighted-vet weighted-sensor) total-weight)
  )
)

(define-private (calculate-payout-amount (coverage-amount uint) (evidence-score uint) (deductible uint))
  (let (
    (base-payout (- coverage-amount deductible))
    (evidence-multiplier (/ evidence-score u100))
    (adjusted-payout (* base-payout evidence-multiplier))
    (max-payout (var-get maximum-payout-per-claim))
  )
    (if (<= adjusted-payout max-payout) adjusted-payout max-payout)
  )
)

;; Public functions
(define-public (create-policy
  (animal-id (string-ascii 64))
  (coverage-amount uint)
  (coverage-type (string-ascii 32))
  (policy-duration uint) ;; in blocks
  (premium-amount uint)
)
  (let (
    (policy-id (var-get next-policy-id))
    (policy-start stacks-block-height)
    (policy-end (+ stacks-block-height policy-duration))
    (deductible (/ coverage-amount u10)) ;; 10% deductible
  )
    (begin
      (asserts! (not (var-get system-paused)) ERR-UNAUTHORIZED)
      (asserts! (> coverage-amount u0) ERR-INVALID-PARAMETERS)
      (asserts! (> policy-duration u0) ERR-INVALID-PARAMETERS)
      
      ;; Premium payment would be handled here
      ;; For this example, we assume payment is made
      
      (map-set insurance-policies
        { policy-id: policy-id }
        {
          policy-holder: tx-sender,
          animal-id: animal-id,
          coverage-amount: coverage-amount,
          premium-paid: premium-amount,
          policy-start: policy-start,
          policy-end: policy-end,
          coverage-type: coverage-type,
          deductible: deductible,
          is-active: true,
          risk-factors: u50 ;; Default moderate risk
        }
      )
      
      (var-set next-policy-id (+ policy-id u1))
      (ok policy-id)
    )
  )
)

(define-public (file-mortality-claim
  (policy-id uint)
  (animal-id (string-ascii 64))
  (date-of-death uint)
  (cause-of-death (string-ascii 64))
  (veterinary-report (string-ascii 256))
)
  (let (
    (claim-id (var-get next-claim-id))
    (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-NOT-FOUND))
    (claim-amount (get coverage-amount policy))
  )
    (begin
      (asserts! (not (var-get system-paused)) ERR-UNAUTHORIZED)
      (asserts! (is-policy-holder policy-id) ERR-UNAUTHORIZED)
      (asserts! (is-policy-valid policy-id) ERR-POLICY-EXPIRED)
      (asserts! (is-eq animal-id (get animal-id policy)) ERR-INVALID-PARAMETERS)
      (asserts! (<= date-of-death stacks-block-height) ERR-INVALID-PARAMETERS)
      
      (map-set mortality-claims
        { claim-id: claim-id }
        {
          policy-id: policy-id,
          claimant: tx-sender,
          animal-id: animal-id,
          claim-amount: claim-amount,
          date-of-death: date-of-death,
          cause-of-death: cause-of-death,
          veterinary-report: veterinary-report,
          evidence-score: u0, ;; Will be calculated during investigation
          claim-status: "PENDING",
          filed-at: stacks-block-height,
          processed-at: u0,
          payout-amount: u0,
          investigation-notes: ""
        }
      )
      
      ;; Trigger automated investigation
      (unwrap-panic (initiate-automated-investigation claim-id))
      
      (var-set next-claim-id (+ claim-id u1))
      (var-set total-claims (+ (var-get total-claims) u1))
      
      (ok claim-id)
    )
  )
)

(define-public (submit-claim-evidence
  (claim-id uint)
  (evidence-type (string-ascii 32))
  (evidence-data (string-ascii 256))
)
  (let (
    (claim (unwrap! (map-get? mortality-claims { claim-id: claim-id }) ERR-NOT-FOUND))
  )
    (begin
      (asserts! (not (var-get system-paused)) ERR-UNAUTHORIZED)
      (asserts! (or (is-eq tx-sender (get claimant claim)) (is-certified-adjuster)) ERR-UNAUTHORIZED)
      (asserts! (not (is-eq (get claim-status claim) "PAID")) ERR-CLAIM-ALREADY-PROCESSED)
      
      (map-set claim-evidence
        { claim-id: claim-id, evidence-type: evidence-type }
        {
          evidence-data: evidence-data,
          submitted-by: tx-sender,
          verification-status: "PENDING",
          reliability-score: u75, ;; Default score, would be analyzed
          submission-time: stacks-block-height
        }
      )
      
      ;; Update claim status to investigating
      (map-set mortality-claims
        { claim-id: claim-id }
        (merge claim { claim-status: "INVESTIGATING" })
      )
      
      (ok true)
    )
  )
)

(define-public (process-automated-claim (claim-id uint))
  (let (
    (claim (unwrap! (map-get? mortality-claims { claim-id: claim-id }) ERR-NOT-FOUND))
    (policy (unwrap! (map-get? insurance-policies { policy-id: (get policy-id claim) }) ERR-NOT-FOUND))
    (evidence-score (calculate-evidence-score u80 u75 u70)) ;; Simplified scoring
    (payout-amount (calculate-payout-amount (get coverage-amount policy) evidence-score (get deductible policy)))
  )
    (begin
      (asserts! (not (var-get system-paused)) ERR-UNAUTHORIZED)
      (asserts! (or (is-contract-owner) (is-certified-adjuster)) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get claim-status claim) "INVESTIGATING") ERR-INVALID-PARAMETERS)
      
      ;; Check if evidence meets minimum threshold
      (if (>= evidence-score (var-get minimum-evidence-score))
        (begin
          ;; Approve claim
          (map-set mortality-claims
            { claim-id: claim-id }
            (merge claim {
              evidence-score: evidence-score,
              claim-status: "APPROVED",
              processed-at: stacks-block-height,
              payout-amount: payout-amount,
              investigation-notes: "Automated approval based on evidence score"
            })
          )
          
          ;; Process payout (simplified - would involve actual STX transfer)
          (try! (execute-payout claim-id payout-amount))
          (ok payout-amount)
        )
        (begin
          ;; Deny claim
          (map-set mortality-claims
            { claim-id: claim-id }
            (merge claim {
              evidence-score: evidence-score,
              claim-status: "DENIED",
              processed-at: stacks-block-height,
              investigation-notes: "Insufficient evidence for automated approval"
            })
          )
          ERR-INSUFFICIENT-EVIDENCE
        )
      )
    )
  )
)

(define-public (execute-payout (claim-id uint) (amount uint))
  (let (
    (claim (unwrap! (map-get? mortality-claims { claim-id: claim-id }) ERR-NOT-FOUND))
    (recipient (get claimant claim))
  )
    (begin
      (asserts! (is-eq (get claim-status claim) "APPROVED") ERR-UNAUTHORIZED)
      (asserts! (> amount u0) ERR-INVALID-PARAMETERS)
      
      ;; In a real implementation, this would transfer STX tokens
      ;; For now, we'll just update the status
      (map-set mortality-claims
        { claim-id: claim-id }
        (merge claim { claim-status: "PAID" })
      )
      
      (var-set total-payouts (+ (var-get total-payouts) amount))
      (ok true)
    )
  )
)

(define-public (create-automated-trigger
  (trigger-type (string-ascii 32))
  (policy-id uint)
  (animal-id (string-ascii 64))
  (trigger-data (string-ascii 256))
  (confidence-level uint)
)
  (let (
    (trigger-id (var-get next-trigger-id))
  )
    (begin
      (asserts! (not (var-get system-paused)) ERR-UNAUTHORIZED)
      (asserts! (or (is-contract-owner) (is-certified-adjuster)) ERR-UNAUTHORIZED)
      (asserts! (<= confidence-level u100) ERR-INVALID-PARAMETERS)
      
      (map-set automated-triggers
        { trigger-id: trigger-id }
        {
          trigger-type: trigger-type,
          policy-id: policy-id,
          animal-id: animal-id,
          trigger-data: trigger-data,
          confidence-level: confidence-level,
          triggered-at: stacks-block-height,
          is-processed: false
        }
      )
      
      (var-set next-trigger-id (+ trigger-id u1))
      
      ;; If confidence is high, automatically file a claim
      (if (>= confidence-level u85)
        (try! (initiate-automatic-claim-filing policy-id animal-id trigger-type))
        true
      )
      
      (ok trigger-id)
    )
  )
)

(define-public (initiate-automatic-claim-filing
  (policy-id uint)
  (animal-id (string-ascii 64))
  (trigger-type (string-ascii 32))
)
  (let (
    (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-NOT-FOUND))
  )
    (begin
      (asserts! (is-policy-valid policy-id) ERR-POLICY-EXPIRED)
      
      ;; This would trigger an automatic claim filing process
      ;; For now, we'll create a pending investigation
      (ok true)
    )
  )
)

(define-private (initiate-automated-investigation (claim-id uint))
  (begin
    ;; This would start automated evidence collection
    ;; Including health data analysis, sensor verification, etc.
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-policy-info (policy-id uint))
  (map-get? insurance-policies { policy-id: policy-id })
)

(define-read-only (get-claim-info (claim-id uint))
  (map-get? mortality-claims { claim-id: claim-id })
)

(define-read-only (get-claim-evidence (claim-id uint) (evidence-type (string-ascii 32)))
  (map-get? claim-evidence { claim-id: claim-id, evidence-type: evidence-type })
)

(define-read-only (get-automated-trigger (trigger-id uint))
  (map-get? automated-triggers { trigger-id: trigger-id })
)

(define-read-only (get-claim-adjuster (adjuster-id principal))
  (map-get? claim-adjusters { adjuster-id: adjuster-id })
)

(define-read-only (get-total-claims)
  (var-get total-claims)
)

(define-read-only (get-total-payouts)
  (var-get total-payouts)
)

(define-read-only (is-system-operational)
  (not (var-get system-paused))
)

;; Administrative functions
(define-public (register-claim-adjuster
  (adjuster-id principal)
  (name (string-ascii 64))
  (license-number (string-ascii 32))
  (specialization (string-ascii 64))
  (approval-authority uint)
)
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? claim-adjusters { adjuster-id: adjuster-id })) ERR-ALREADY-EXISTS)
    
    (map-set claim-adjusters
      { adjuster-id: adjuster-id }
      {
        name: name,
        license-number: license-number,
        specialization: specialization,
        approval-authority: approval-authority,
        active-cases: u0,
        success-rate: u0,
        is-certified: false ;; Requires manual certification
      }
    )
    
    (ok true)
  )
)

(define-public (certify-adjuster (adjuster-id principal))
  (let (
    (adjuster (unwrap! (map-get? claim-adjusters { adjuster-id: adjuster-id }) ERR-NOT-FOUND))
  )
    (begin
      (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
      
      (map-set claim-adjusters
        { adjuster-id: adjuster-id }
        (merge adjuster { is-certified: true })
      )
      
      (ok true)
    )
  )
)

(define-public (set-minimum-evidence-score (new-score uint))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (asserts! (<= new-score u100) ERR-INVALID-PARAMETERS)
    
    (var-set minimum-evidence-score new-score)
    (ok true)
  )
)

(define-public (pause-system (paused bool))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (var-set system-paused paused)
    (ok true)
  )
)

(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; title: mortality-claim-processor
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

