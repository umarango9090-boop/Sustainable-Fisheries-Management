;; Quota Management Contract
;; Dynamic fishing quota allocation based on stock assessments and sustainability metrics

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INSUFFICIENT-QUOTA (err u201))
(define-constant ERR-QUOTA-NOT-FOUND (err u202))
(define-constant ERR-VESSEL-NOT-FOUND (err u203))
(define-constant ERR-INVALID-AMOUNT (err u204))
(define-constant ERR-QUOTA-EXPIRED (err u205))
(define-constant ERR-TRANSFER-DENIED (err u206))
(define-constant ERR-SEASON-CLOSED (err u207))
(define-constant ERR-SPECIES-NOT-ALLOWED (err u208))
(define-constant ERR-COMPLIANCE-VIOLATION (err u209))

;; Quota limits and multipliers
(define-constant BASE-QUOTA-AMOUNT u10000) ;; Base quota in kg
(define-constant COMPLIANCE-BONUS-MULTIPLIER u120) ;; 120% for good compliance
(define-constant COMPLIANCE-PENALTY-MULTIPLIER u80) ;; 80% for poor compliance
(define-constant MIN-TRANSFER-AMOUNT u100) ;; Minimum transfer amount in kg
(define-constant TRANSFER-FEE u50) ;; Transfer fee in microSTX

;; Data Variables
(define-data-var next-quota-id uint u1)
(define-data-var current-season uint u1)
(define-data-var season-start-block uint u0)
(define-data-var season-duration uint u52560) ;; Approximately 1 year in blocks (10 min blocks)
(define-data-var total-allowable-catch uint u1000000) ;; Total allowable catch for current season
(define-data-var allocated-quota uint u0)
(define-data-var management-fee uint u1000) ;; Management fee in microSTX

;; Species Stock Assessment
(define-map species-stock
  { species: (string-ascii 20) }
  {
    current-stock: uint,
    msy: uint, ;; Maximum Sustainable Yield
    fishing-mortality: uint,
    biomass-index: uint,
    status: (string-ascii 20), ;; "healthy", "overfished", "recovering"
    last-assessment: uint
  }
)

;; Vessel Quotas
(define-map vessel-quotas
  { vessel-id: uint, species: (string-ascii 20), season: uint }
  {
    allocated-amount: uint,
    used-amount: uint,
    remaining-amount: uint,
    allocation-date: uint,
    expiry-block: uint,
    transferable: bool,
    compliance-score: uint
  }
)

;; Quota Transfers
(define-map quota-transfers
  { transfer-id: uint }
  {
    from-vessel: uint,
    to-vessel: uint,
    species: (string-ascii 20),
    amount: uint,
    price: uint,
    transfer-date: uint,
    season: uint,
    status: (string-ascii 20) ;; "pending", "completed", "cancelled"
  }
)

;; Compliance Records
(define-map vessel-compliance
  { vessel-id: uint, season: uint }
  {
    quota-utilization: uint, ;; Percentage of quota used
    violations: uint,
    penalties: uint,
    bonus-points: uint,
    overall-score: uint, ;; Out of 100
    last-updated: uint
  }
)

;; Season Configuration
(define-map fishing-seasons
  { season: uint }
  {
    start-block: uint,
    end-block: uint,
    total-allowable-catch: uint,
    species-quotas: (list 10 { species: (string-ascii 20), quota: uint }),
    is-active: bool,
    regulations: (string-ascii 100)
  }
)

;; Quota Marketplace
(define-map quota-listings
  { listing-id: uint }
  {
    vessel-id: uint,
    species: (string-ascii 20),
    amount: uint,
    price-per-kg: uint,
    expiry-block: uint,
    is-active: bool,
    season: uint
  }
)

;; Public Functions

;; Allocate fishing quotas to vessels
(define-public (allocate-quota (vessel-id uint) (species (string-ascii 20)) (base-amount uint))
  (let
    ((quota-id (var-get next-quota-id))
     (current-season-val (var-get current-season))
     (compliance-data (map-get? vessel-compliance { vessel-id: vessel-id, season: (- current-season-val u1) }))
     (species-data (map-get? species-stock { species: species }))
     (season-end (+ (var-get season-start-block) (var-get season-duration)))
     (final-amount (calculate-quota-with-compliance base-amount compliance-data)))
    
    ;; Only contract owner can allocate quotas
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    ;; Validate amount
    (asserts! (> base-amount u0) ERR-INVALID-AMOUNT)
    
    ;; Check if species exists and is healthy enough for quotas
    (match species-data
      stock (asserts! (not (is-eq (get status stock) "overfished")) ERR-SPECIES-NOT-ALLOWED)
      (asserts! false ERR-SPECIES-NOT-ALLOWED)
    )
    
    ;; Check if we haven't exceeded total allowable catch
    (asserts! (<= (+ (var-get allocated-quota) final-amount) (var-get total-allowable-catch)) ERR-INSUFFICIENT-QUOTA)
    
    ;; Allocate quota
    (map-set vessel-quotas
      { vessel-id: vessel-id, species: species, season: current-season-val }
      {
        allocated-amount: final-amount,
        used-amount: u0,
        remaining-amount: final-amount,
        allocation-date: stacks-block-height,
        expiry-block: season-end,
        transferable: true,
        compliance-score: (get-compliance-score compliance-data)
      }
    )
    
    ;; Update allocated quota counter
    (var-set allocated-quota (+ (var-get allocated-quota) final-amount))
    (var-set next-quota-id (+ quota-id u1))
    
    (ok quota-id)
  )
)

;; Transfer quota between vessels
(define-public (transfer-quota (to-vessel uint) (species (string-ascii 20)) (amount uint) (price uint))
  (let
    ((current-season-val (var-get current-season))
     (from-quota (unwrap! (map-get? vessel-quotas { vessel-id: u1, species: species, season: current-season-val }) ERR-QUOTA-NOT-FOUND)) ;; Simplified vessel lookup
     (transfer-id (var-get next-quota-id)))
    
    ;; Validate transfer amount
    (asserts! (>= amount MIN-TRANSFER-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (>= (get remaining-amount from-quota) amount) ERR-INSUFFICIENT-QUOTA)
    
    ;; Check if quota is transferable
    (asserts! (get transferable from-quota) ERR-TRANSFER-DENIED)
    
    ;; Check quota hasn't expired
    (asserts! (< stacks-block-height (get expiry-block from-quota)) ERR-QUOTA-EXPIRED)
    
    ;; Create transfer record
    (map-set quota-transfers
      { transfer-id: transfer-id }
      {
        from-vessel: u1, ;; Simplified - would use actual vessel ID
        to-vessel: to-vessel,
        species: species,
        amount: amount,
        price: price,
        transfer-date: stacks-block-height,
        season: current-season-val,
        status: "completed"
      }
    )
    
    ;; Update from-vessel quota
    (map-set vessel-quotas
      { vessel-id: u1, species: species, season: current-season-val }
      (merge from-quota {
        remaining-amount: (- (get remaining-amount from-quota) amount)
      })
    )
    
    ;; Update to-vessel quota (or create if doesn't exist)
    (let
      ((to-quota (map-get? vessel-quotas { vessel-id: to-vessel, species: species, season: current-season-val })))
      (match to-quota
        existing-quota (map-set vessel-quotas
                        { vessel-id: to-vessel, species: species, season: current-season-val }
                        (merge existing-quota {
                          allocated-amount: (+ (get allocated-amount existing-quota) amount),
                          remaining-amount: (+ (get remaining-amount existing-quota) amount)
                        }))
        ;; Create new quota entry for recipient
        (map-set vessel-quotas
          { vessel-id: to-vessel, species: species, season: current-season-val }
          {
            allocated-amount: amount,
            used-amount: u0,
            remaining-amount: amount,
            allocation-date: stacks-block-height,
            expiry-block: (get expiry-block from-quota),
            transferable: true,
            compliance-score: u100
          })
      )
    )
    
    (ok transfer-id)
  )
)

;; Record quota usage (called when catch is reported)
(define-public (use-quota (vessel-id uint) (species (string-ascii 20)) (amount uint))
  (let
    ((current-season-val (var-get current-season))
     (quota-data (unwrap! (map-get? vessel-quotas { vessel-id: vessel-id, species: species, season: current-season-val }) ERR-QUOTA-NOT-FOUND)))
    
    ;; Validate sufficient quota
    (asserts! (>= (get remaining-amount quota-data) amount) ERR-INSUFFICIENT-QUOTA)
    
    ;; Check quota hasn't expired
    (asserts! (< stacks-block-height (get expiry-block quota-data)) ERR-QUOTA-EXPIRED)
    
    ;; Update quota usage
    (map-set vessel-quotas
      { vessel-id: vessel-id, species: species, season: current-season-val }
      (merge quota-data {
        used-amount: (+ (get used-amount quota-data) amount),
        remaining-amount: (- (get remaining-amount quota-data) amount)
      })
    )
    
    (ok true)
  )
)

;; Monitor quota usage and check compliance
(define-public (check-compliance (vessel-id uint))
  (let
    ((current-season-val (var-get current-season))
     (compliance-data (default-to 
                       { quota-utilization: u0, violations: u0, penalties: u0, bonus-points: u0, overall-score: u100, last-updated: u0 }
                       (map-get? vessel-compliance { vessel-id: vessel-id, season: current-season-val }))))
    
    ;; Calculate compliance score based on quota utilization and violations
    (let
      ((utilization-score (if (<= (get quota-utilization compliance-data) u80) u100 u50))
       (violation-penalty (* (get violations compliance-data) u10))
       (final-score (if (>= utilization-score violation-penalty) 
                      (- utilization-score violation-penalty) 
                      u0)))
      
      ;; Update compliance record
      (map-set vessel-compliance
        { vessel-id: vessel-id, season: current-season-val }
        (merge compliance-data {
          overall-score: final-score,
          last-updated: stacks-block-height
        })
      )
      
      (ok final-score)
    )
  )
)

;; Update stock assessment data
(define-public (update-stock-assessment (species (string-ascii 20)) (current-stock uint) (msy uint) (fishing-mortality uint) (biomass-index uint) (status (string-ascii 20)))
  (begin
    ;; Only contract owner can update stock assessments
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set species-stock
      { species: species }
      {
        current-stock: current-stock,
        msy: msy,
        fishing-mortality: fishing-mortality,
        biomass-index: biomass-index,
        status: status,
        last-assessment: stacks-block-height
      }
    )
    
    (ok true)
  )
)

;; Create a new fishing season
(define-public (create-season (season uint) (start-block uint) (duration uint) (total-catch uint) (regulations (string-ascii 100)))
  (begin
    ;; Only contract owner can create seasons
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set fishing-seasons
      { season: season }
      {
        start-block: start-block,
        end-block: (+ start-block duration),
        total-allowable-catch: total-catch,
        species-quotas: (list),
        is-active: true,
        regulations: regulations
      }
    )
    
    ;; Update current season if this is the active one
    (if (>= stacks-block-height start-block)
      (begin
        (var-set current-season season)
        (var-set season-start-block start-block)
        (var-set season-duration duration)
        (var-set total-allowable-catch total-catch)
        (var-set allocated-quota u0)
      )
      true
    )
    
    (ok true)
  )
)

;; List quota for sale in marketplace
(define-public (list-quota-for-sale (species (string-ascii 20)) (amount uint) (price-per-kg uint) (duration uint))
  (let
    ((listing-id (var-get next-quota-id))
     (current-season-val (var-get current-season))
     (vessel-id u1) ;; Simplified - would get from tx-sender mapping
     (quota-data (unwrap! (map-get? vessel-quotas { vessel-id: vessel-id, species: species, season: current-season-val }) ERR-QUOTA-NOT-FOUND)))
    
    ;; Validate sufficient quota
    (asserts! (>= (get remaining-amount quota-data) amount) ERR-INSUFFICIENT-QUOTA)
    
    ;; Create marketplace listing
    (map-set quota-listings
      { listing-id: listing-id }
      {
        vessel-id: vessel-id,
        species: species,
        amount: amount,
        price-per-kg: price-per-kg,
        expiry-block: (+ stacks-block-height duration),
        is-active: true,
        season: current-season-val
      }
    )
    
    (ok listing-id)
  )
)

;; Read-only Functions

;; Get vessel quota information
(define-read-only (get-vessel-quota (vessel-id uint) (species (string-ascii 20)) (season uint))
  (map-get? vessel-quotas { vessel-id: vessel-id, species: species, season: season })
)

;; Get species stock information
(define-read-only (get-species-stock (species (string-ascii 20)))
  (map-get? species-stock { species: species })
)

;; Get compliance record
(define-read-only (get-compliance-record (vessel-id uint) (season uint))
  (map-get? vessel-compliance { vessel-id: vessel-id, season: season })
)

;; Get transfer information
(define-read-only (get-transfer-info (transfer-id uint))
  (map-get? quota-transfers { transfer-id: transfer-id })
)

;; Get current season info
(define-read-only (get-current-season)
  (ok {
    season: (var-get current-season),
    start-block: (var-get season-start-block),
    duration: (var-get season-duration),
    total-allowable-catch: (var-get total-allowable-catch),
    allocated-quota: (var-get allocated-quota)
  })
)

;; Get fishing season details
(define-read-only (get-fishing-season (season uint))
  (map-get? fishing-seasons { season: season })
)

;; Get quota marketplace listing
(define-read-only (get-quota-listing (listing-id uint))
  (map-get? quota-listings { listing-id: listing-id })
)

;; Check if vessel has sufficient quota
(define-read-only (has-sufficient-quota (vessel-id uint) (species (string-ascii 20)) (amount uint))
  (let
    ((quota-data (map-get? vessel-quotas { vessel-id: vessel-id, species: species, season: (var-get current-season) })))
    (match quota-data
      quota (ok (>= (get remaining-amount quota) amount))
      (ok false)
    )
  )
)

;; Private Functions

;; Calculate quota amount with compliance adjustments
(define-private (calculate-quota-with-compliance (base-amount uint) (compliance-data (optional { quota-utilization: uint, violations: uint, penalties: uint, bonus-points: uint, overall-score: uint, last-updated: uint })))
  (match compliance-data
    compliance (let
                 ((score (get overall-score compliance))
                  (multiplier (if (>= score u90) COMPLIANCE-BONUS-MULTIPLIER
                              (if (< score u50) COMPLIANCE-PENALTY-MULTIPLIER u100))))
                 (/ (* base-amount multiplier) u100))
    base-amount
  )
)

;; Get compliance score from compliance data
(define-private (get-compliance-score (compliance-data (optional { quota-utilization: uint, violations: uint, penalties: uint, bonus-points: uint, overall-score: uint, last-updated: uint })))
  (match compliance-data
    compliance (get overall-score compliance)
    u100
  )
)
