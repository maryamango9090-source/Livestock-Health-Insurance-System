;; Disease Outbreak Oracle Contract
;; Regional disease surveillance data integration for epidemic triggers

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-EXISTS (err u202))
(define-constant ERR-INVALID-PARAMETERS (err u203))
(define-constant ERR-OUTBREAK-ACTIVE (err u204))
(define-constant ERR-INSUFFICIENT-DATA (err u205))

;; Data maps
(define-map outbreak-reports
  { outbreak-id: uint }
  {
    region: (string-ascii 64),
    disease-type: (string-ascii 64),
    severity-level: uint, ;; 1-5 scale (1=low, 5=critical)
    affected-species: (string-ascii 32),
    reported-by: principal,
    report-timestamp: uint,
    confirmed-cases: uint,
    suspected-cases: uint,
    mortality-rate: uint, ;; percentage * 100 (e.g., 1500 = 15%)
    is-active: bool,
    containment-status: (string-ascii 32)
  }
)

(define-map regional-risk-levels
  { region: (string-ascii 64) }
  {
    current-risk-score: uint, ;; 0-100 scale
    last-updated: uint,
    active-outbreaks: uint,
    historical-incidents: uint,
    environmental-factors: uint, ;; weather, season, etc.
    vaccination-coverage: uint, ;; percentage * 100
    surveillance-quality: uint ;; data reliability score
  }
)

(define-map disease-patterns
  { disease-type: (string-ascii 64), region: (string-ascii 64) }
  {
    seasonal-peak: uint, ;; month (1-12)
    typical-duration: uint, ;; days
    transmission-rate: uint, ;; R0 * 100
    mortality-rate: uint, ;; percentage * 100
    economic-impact: uint, ;; severity score 1-10
    prevention-measures: (string-ascii 256)
  }
)

(define-map surveillance-sources
  { source-id: (string-ascii 64) }
  {
    source-name: (string-ascii 128),
    authority: principal,
    reliability-score: uint, ;; 0-100
    last-report: uint,
    coverage-area: (string-ascii 128),
    is-verified: bool,
    data-frequency: uint ;; reports per month
  }
)

(define-map outbreak-alerts
  { alert-id: uint }
  {
    outbreak-id: uint,
    alert-level: uint, ;; 1-5 scale
    affected-regions: (string-ascii 256),
    recommended-actions: (string-ascii 256),
    created-at: uint,
    expires-at: uint,
    is-active: bool
  }
)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-outbreak-id uint u1)
(define-data-var next-alert-id uint u1)
(define-data-var total-outbreaks uint u0)
(define-data-var system-active bool true)
(define-data-var global-risk-threshold uint u70)

;; Authorization functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-authorized-reporter (source-id (string-ascii 64)))
  (match (map-get? surveillance-sources { source-id: source-id })
    source (and (get is-verified source) (is-eq tx-sender (get authority source)))
    false
  )
)

;; Validation functions
(define-private (is-valid-severity (severity uint))
  (and (>= severity u1) (<= severity u5))
)

(define-private (is-valid-coordinates (region (string-ascii 64)))
  (and (> (len region) u0) (<= (len region) u64))
)

(define-private (calculate-risk-score (active-outbreaks uint) (historical-incidents uint) (environmental-factors uint))
  (let (
    (outbreak-score (* active-outbreaks u20))
    (history-score (if (<= (* historical-incidents u5) u30) (* historical-incidents u5) u30))
    (env-score environmental-factors)
    (total-score (+ outbreak-score history-score env-score))
  )
    (if (<= total-score u100) total-score u100)
  )
)

;; Public functions
(define-public (register-surveillance-source
  (source-id (string-ascii 64))
  (source-name (string-ascii 128))
  (authority principal)
  (coverage-area (string-ascii 128))
)
  (begin
    (asserts! (var-get system-active) ERR-UNAUTHORIZED)
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? surveillance-sources { source-id: source-id })) ERR-ALREADY-EXISTS)
    (asserts! (> (len source-id) u0) ERR-INVALID-PARAMETERS)
    
    (map-set surveillance-sources
      { source-id: source-id }
      {
        source-name: source-name,
        authority: authority,
        reliability-score: u50, ;; Initial moderate score
        last-report: stacks-block-height,
        coverage-area: coverage-area,
        is-verified: false, ;; Requires manual verification
        data-frequency: u0
      }
    )
    
    (ok true)
  )
)

(define-public (verify-surveillance-source (source-id (string-ascii 64)) (reliability-score uint))
  (let (
    (source (unwrap! (map-get? surveillance-sources { source-id: source-id }) ERR-NOT-FOUND))
  )
    (begin
      (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
      (asserts! (<= reliability-score u100) ERR-INVALID-PARAMETERS)
      
      (map-set surveillance-sources
        { source-id: source-id }
        (merge source {
          reliability-score: reliability-score,
          is-verified: true
        })
      )
      
      (ok true)
    )
  )
)

(define-public (report-outbreak
  (source-id (string-ascii 64))
  (region (string-ascii 64))
  (disease-type (string-ascii 64))
  (severity-level uint)
  (affected-species (string-ascii 32))
  (confirmed-cases uint)
  (suspected-cases uint)
  (mortality-rate uint)
)
  (let (
    (outbreak-id (var-get next-outbreak-id))
    (source (unwrap! (map-get? surveillance-sources { source-id: source-id }) ERR-NOT-FOUND))
  )
    (begin
      (asserts! (var-get system-active) ERR-UNAUTHORIZED)
      (asserts! (is-authorized-reporter source-id) ERR-UNAUTHORIZED)
      (asserts! (is-valid-severity severity-level) ERR-INVALID-PARAMETERS)
      (asserts! (is-valid-coordinates region) ERR-INVALID-PARAMETERS)
      (asserts! (<= mortality-rate u10000) ERR-INVALID-PARAMETERS) ;; Max 100%
      
      ;; Record outbreak
      (map-set outbreak-reports
        { outbreak-id: outbreak-id }
        {
          region: region,
          disease-type: disease-type,
          severity-level: severity-level,
          affected-species: affected-species,
          reported-by: tx-sender,
          report-timestamp: stacks-block-height,
          confirmed-cases: confirmed-cases,
          suspected-cases: suspected-cases,
          mortality-rate: mortality-rate,
          is-active: true,
          containment-status: "INVESTIGATING"
        }
      )
      
      ;; Update regional risk
      (try! (update-regional-risk region))
      
      ;; Update source statistics
      (map-set surveillance-sources
        { source-id: source-id }
        (merge source {
          last-report: stacks-block-height,
          data-frequency: (+ (get data-frequency source) u1)
        })
      )
      
      ;; Create alert if high severity
      (if (>= severity-level u4)
        (begin
          (try! (create-outbreak-alert outbreak-id severity-level region "Immediate attention required"))
          true
        )
        true
      )
      
      (var-set next-outbreak-id (+ outbreak-id u1))
      (var-set total-outbreaks (+ (var-get total-outbreaks) u1))
      
      (ok outbreak-id)
    )
  )
)

(define-public (update-outbreak-status
  (outbreak-id uint)
  (containment-status (string-ascii 32))
  (confirmed-cases uint)
  (suspected-cases uint)
  (is-active bool)
)
  (let (
    (outbreak (unwrap! (map-get? outbreak-reports { outbreak-id: outbreak-id }) ERR-NOT-FOUND))
    (region (get region outbreak))
  )
    (begin
      (asserts! (var-get system-active) ERR-UNAUTHORIZED)
      (asserts! (or (is-contract-owner) (is-eq tx-sender (get reported-by outbreak))) ERR-UNAUTHORIZED)
      
      (map-set outbreak-reports
        { outbreak-id: outbreak-id }
        (merge outbreak {
          confirmed-cases: confirmed-cases,
          suspected-cases: suspected-cases,
          containment-status: containment-status,
          is-active: is-active
        })
      )
      
      ;; Update regional risk after status change
      (try! (update-regional-risk region))
      
      (ok true)
    )
  )
)

(define-public (update-regional-risk (region (string-ascii 64)))
  (let (
    ;; Count active outbreaks in region
    (active-count u1) ;; Simplified - would require iteration in real implementation
    (environmental-score u30) ;; Could be fed from weather/seasonal data
    (risk-score (calculate-risk-score active-count u5 environmental-score))
  )
    (begin
      (asserts! (var-get system-active) ERR-UNAUTHORIZED)
      
      (map-set regional-risk-levels
        { region: region }
        {
          current-risk-score: risk-score,
          last-updated: stacks-block-height,
          active-outbreaks: active-count,
          historical-incidents: u5, ;; Simplified
          environmental-factors: environmental-score,
          vaccination-coverage: u7500, ;; 75% default
          surveillance-quality: u80
        }
      )
      
      ;; Create alert if risk exceeds threshold
      (if (> risk-score (var-get global-risk-threshold))
        (begin
          (unwrap-panic (create-regional-risk-alert region risk-score))
          true
        )
        true
      )
      
      (ok risk-score)
    )
  )
)

(define-public (create-outbreak-alert
  (outbreak-id uint)
  (alert-level uint)
  (affected-regions (string-ascii 256))
  (recommended-actions (string-ascii 256))
)
  (let (
    (alert-id (var-get next-alert-id))
    (expires-at (+ stacks-block-height u1440)) ;; 10 days
  )
    (begin
      (asserts! (var-get system-active) ERR-UNAUTHORIZED)
      (asserts! (or (is-contract-owner) (is-some (map-get? outbreak-reports { outbreak-id: outbreak-id }))) ERR-UNAUTHORIZED)
      (asserts! (is-valid-severity alert-level) ERR-INVALID-PARAMETERS)
      
      (map-set outbreak-alerts
        { alert-id: alert-id }
        {
          outbreak-id: outbreak-id,
          alert-level: alert-level,
          affected-regions: affected-regions,
          recommended-actions: recommended-actions,
          created-at: stacks-block-height,
          expires-at: expires-at,
          is-active: true
        }
      )
      
      (var-set next-alert-id (+ alert-id u1))
      (ok alert-id)
    )
  )
)

(define-public (create-regional-risk-alert (region (string-ascii 64)) (risk-score uint))
  (let (
    (alert-id (var-get next-alert-id))
  )
    (begin
      (map-set outbreak-alerts
        { alert-id: alert-id }
        {
          outbreak-id: u0, ;; General regional alert
          alert-level: u3,
          affected-regions: region,
          recommended-actions: "Monitor livestock closely and report symptoms",
          created-at: stacks-block-height,
          expires-at: (+ stacks-block-height u720), ;; 5 days
          is-active: true
        }
      )
      
      (var-set next-alert-id (+ alert-id u1))
      (ok alert-id)
    )
  )
)

;; Read-only functions
(define-read-only (get-outbreak-info (outbreak-id uint))
  (map-get? outbreak-reports { outbreak-id: outbreak-id })
)

(define-read-only (get-regional-risk (region (string-ascii 64)))
  (map-get? regional-risk-levels { region: region })
)

(define-read-only (get-surveillance-source (source-id (string-ascii 64)))
  (map-get? surveillance-sources { source-id: source-id })
)

(define-read-only (get-outbreak-alert (alert-id uint))
  (map-get? outbreak-alerts { alert-id: alert-id })
)

(define-read-only (get-disease-pattern (disease-type (string-ascii 64)) (region (string-ascii 64)))
  (map-get? disease-patterns { disease-type: disease-type, region: region })
)

(define-read-only (is-outbreak-active (region (string-ascii 64)))
  (match (map-get? regional-risk-levels { region: region })
    risk-data (> (get active-outbreaks risk-data) u0)
    false
  )
)

(define-read-only (get-risk-threshold)
  (var-get global-risk-threshold)
)

(define-read-only (get-total-outbreaks)
  (var-get total-outbreaks)
)

;; Administrative functions
(define-public (set-risk-threshold (new-threshold uint))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (asserts! (<= new-threshold u100) ERR-INVALID-PARAMETERS)
    
    (var-set global-risk-threshold new-threshold)
    (ok true)
  )
)

(define-public (deactivate-alert (alert-id uint))
  (let (
    (alert (unwrap! (map-get? outbreak-alerts { alert-id: alert-id }) ERR-NOT-FOUND))
  )
    (begin
      (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
      
      (map-set outbreak-alerts
        { alert-id: alert-id }
        (merge alert { is-active: false })
      )
      
      (ok true)
    )
  )
)

(define-public (set-system-status (active bool))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (var-set system-active active)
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

;; title: disease-outbreak-oracle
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

