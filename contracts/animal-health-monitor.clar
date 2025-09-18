;; Animal Health Monitor Contract
;; Wearable sensor integration for vital signs and behavior pattern analysis

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-PARAMETERS (err u103))
(define-constant ERR-SENSOR-OFFLINE (err u104))
(define-constant ERR-DATA-VALIDATION-FAILED (err u105))

;; Data maps
(define-map animals
  { animal-id: (string-ascii 64) }
  {
    owner: principal,
    sensor-id: (string-ascii 64),
    registration-time: uint,
    species: (string-ascii 32),
    breed: (string-ascii 32),
    age-months: uint,
    health-score: uint,
    is-active: bool
  }
)

(define-map health-data
  { animal-id: (string-ascii 64), timestamp: uint }
  {
    heart-rate: uint,
    body-temperature: uint, ;; in celsius * 100 (e.g., 3850 = 38.5C)
    activity-level: uint, ;; scale 0-100
    rumination-time: uint, ;; minutes per day
    feeding-behavior: uint, ;; scale 0-100
    location-variance: uint, ;; movement pattern indicator
    stress-indicators: uint, ;; scale 0-100
    data-quality: uint ;; reliability score 0-100
  }
)

(define-map sensor-status
  { sensor-id: (string-ascii 64) }
  {
    last-ping: uint,
    battery-level: uint,
    signal-strength: uint,
    is-operational: bool,
    maintenance-due: uint
  }
)

(define-map health-alerts
  { alert-id: uint }
  {
    animal-id: (string-ascii 64),
    alert-type: (string-ascii 32),
    severity: uint, ;; 1-5 scale
    timestamp: uint,
    is-resolved: bool,
    notes: (string-ascii 256)
  }
)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-alert-id uint u1)
(define-data-var total-animals uint u0)
(define-data-var system-maintenance bool false)

;; Authorization functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-animal-owner (animal-id (string-ascii 64)))
  (match (map-get? animals { animal-id: animal-id })
    animal (is-eq tx-sender (get owner animal))
    false
  )
)

;; Validation functions
(define-private (is-valid-health-data (heart-rate uint) (temperature uint) (activity uint))
  (and
    (and (>= heart-rate u40) (<= heart-rate u200)) ;; Normal range for livestock
    (and (>= temperature u3500) (<= temperature u4200)) ;; 35-42C
    (and (>= activity u0) (<= activity u100))
  )
)

(define-private (calculate-health-score (heart-rate uint) (temperature uint) (activity uint) (stress uint))
  (let (
    (hr-score (if (and (>= heart-rate u60) (<= heart-rate u100)) u25 u10))
    (temp-score (if (and (>= temperature u3800) (<= temperature u3950)) u25 u10))
    (activity-score (if (>= activity u50) u25 u15))
    (stress-score (if (<= stress u30) u25 u10))
  )
    (+ hr-score temp-score activity-score stress-score)
  )
)

;; Public functions
(define-public (register-animal 
  (animal-id (string-ascii 64))
  (sensor-id (string-ascii 64))
  (species (string-ascii 32))
  (breed (string-ascii 32))
  (age-months uint)
)
  (begin
    (asserts! (not (var-get system-maintenance)) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? animals { animal-id: animal-id })) ERR-ALREADY-EXISTS)
    (asserts! (and (> (len animal-id) u0) (> (len sensor-id) u0)) ERR-INVALID-PARAMETERS)
    
    (map-set animals
      { animal-id: animal-id }
      {
        owner: tx-sender,
        sensor-id: sensor-id,
        registration-time: stacks-block-height,
        species: species,
        breed: breed,
        age-months: age-months,
        health-score: u70, ;; Initial neutral score
        is-active: true
      }
    )
    
    (map-set sensor-status
      { sensor-id: sensor-id }
      {
        last-ping: stacks-block-height,
        battery-level: u100,
        signal-strength: u100,
        is-operational: true,
        maintenance-due: (+ stacks-block-height u4320) ;; ~30 days
      }
    )
    
    (var-set total-animals (+ (var-get total-animals) u1))
    (ok true)
  )
)

(define-public (update-health-data
  (animal-id (string-ascii 64))
  (heart-rate uint)
  (body-temperature uint)
  (activity-level uint)
  (rumination-time uint)
  (feeding-behavior uint)
  (location-variance uint)
  (stress-indicators uint)
)
  (let (
    (animal-data (unwrap! (map-get? animals { animal-id: animal-id }) ERR-NOT-FOUND))
    (timestamp stacks-block-height)
    (health-score (calculate-health-score heart-rate body-temperature activity-level stress-indicators))
  )
    (begin
      (asserts! (not (var-get system-maintenance)) ERR-UNAUTHORIZED)
      (asserts! (or (is-animal-owner animal-id) (is-contract-owner)) ERR-UNAUTHORIZED)
      (asserts! (get is-active animal-data) ERR-UNAUTHORIZED)
      (asserts! (is-valid-health-data heart-rate body-temperature activity-level) ERR-DATA-VALIDATION-FAILED)
      
      ;; Store health data
      (map-set health-data
        { animal-id: animal-id, timestamp: timestamp }
        {
          heart-rate: heart-rate,
          body-temperature: body-temperature,
          activity-level: activity-level,
          rumination-time: rumination-time,
          feeding-behavior: feeding-behavior,
          location-variance: location-variance,
          stress-indicators: stress-indicators,
          data-quality: u95 ;; High quality for valid data
        }
      )
      
      ;; Update animal health score
      (map-set animals
        { animal-id: animal-id }
        (merge animal-data { health-score: health-score })
      )
      
      ;; Generate alerts if needed
      (if (or (> stress-indicators u70) (< health-score u40))
        (begin
          (try! (create-health-alert animal-id "HEALTH_CONCERN" u3 "Automated health monitoring alert"))
          true
        )
        true
      )
      
      (ok health-score)
    )
  )
)

(define-public (update-sensor-status
  (sensor-id (string-ascii 64))
  (battery-level uint)
  (signal-strength uint)
)
  (let (
    (current-status (unwrap! (map-get? sensor-status { sensor-id: sensor-id }) ERR-NOT-FOUND))
  )
    (begin
      (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
      (asserts! (and (<= battery-level u100) (<= signal-strength u100)) ERR-INVALID-PARAMETERS)
      
      (map-set sensor-status
        { sensor-id: sensor-id }
        (merge current-status {
          last-ping: stacks-block-height,
          battery-level: battery-level,
          signal-strength: signal-strength,
          is-operational: (and (> battery-level u10) (> signal-strength u20))
        })
      )
      
      ;; Create maintenance alert if needed
      (if (or (< battery-level u20) (< signal-strength u30))
        (begin
          (try! (create-health-alert sensor-id "SENSOR_MAINTENANCE" u2 "Sensor requires attention"))
          true
        )
        true
      )
      
      (ok true)
    )
  )
)

(define-public (create-health-alert
  (animal-id (string-ascii 64))
  (alert-type (string-ascii 32))
  (severity uint)
  (notes (string-ascii 256))
)
  (let (
    (alert-id (var-get next-alert-id))
  )
    (begin
      (asserts! (or (is-animal-owner animal-id) (is-contract-owner)) ERR-UNAUTHORIZED)
      (asserts! (and (>= severity u1) (<= severity u5)) ERR-INVALID-PARAMETERS)
      
      (map-set health-alerts
        { alert-id: alert-id }
        {
          animal-id: animal-id,
          alert-type: alert-type,
          severity: severity,
          timestamp: stacks-block-height,
          is-resolved: false,
          notes: notes
        }
      )
      
      (var-set next-alert-id (+ alert-id u1))
      (ok alert-id)
    )
  )
)

(define-public (resolve-alert (alert-id uint))
  (let (
    (alert (unwrap! (map-get? health-alerts { alert-id: alert-id }) ERR-NOT-FOUND))
    (animal-id (get animal-id alert))
  )
    (begin
      (asserts! (or (is-animal-owner animal-id) (is-contract-owner)) ERR-UNAUTHORIZED)
      
      (map-set health-alerts
        { alert-id: alert-id }
        (merge alert { is-resolved: true })
      )
      
      (ok true)
    )
  )
)

;; Read-only functions
(define-read-only (get-animal-info (animal-id (string-ascii 64)))
  (map-get? animals { animal-id: animal-id })
)

(define-read-only (get-latest-health-data (animal-id (string-ascii 64)) (timestamp uint))
  (map-get? health-data { animal-id: animal-id, timestamp: timestamp })
)

(define-read-only (get-sensor-status (sensor-id (string-ascii 64)))
  (map-get? sensor-status { sensor-id: sensor-id })
)

(define-read-only (get-health-alert (alert-id uint))
  (map-get? health-alerts { alert-id: alert-id })
)

(define-read-only (get-total-animals)
  (var-get total-animals)
)

(define-read-only (is-system-operational)
  (not (var-get system-maintenance))
)

;; Administrative functions
(define-public (set-system-maintenance (status bool))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (var-set system-maintenance status)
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

;; title: animal-health-monitor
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

