;; Catch Tracking Oracle Contract
;; IoT and satellite data integration for real-time fishing activity monitoring

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-VESSEL (err u101))
(define-constant ERR-INVALID-LOCATION (err u102))
(define-constant ERR-CATCH-NOT-FOUND (err u103))
(define-constant ERR-INVALID-SPECIES (err u104))
(define-constant ERR-VESSEL-NOT-FOUND (err u105))
(define-constant ERR-INVALID-WEIGHT (err u106))
(define-constant ERR-ZONE-RESTRICTED (err u107))

;; Maximum values for validation
(define-constant MAX-LATITUDE 90000000)  ;; 90 degrees * 1e6 for precision
(define-constant MIN-LATITUDE -90000000) ;; -90 degrees * 1e6 for precision
(define-constant MAX-LONGITUDE 180000000) ;; 180 degrees * 1e6 for precision
(define-constant MIN-LONGITUDE -180000000) ;; -180 degrees * 1e6 for precision
(define-constant MAX-CATCH-WEIGHT u1000000) ;; Maximum catch weight in kg

;; Data Variables
(define-data-var next-catch-id uint u1)
(define-data-var next-vessel-id uint u1)
(define-data-var oracle-fee uint u1000) ;; Fee in microSTX
(define-data-var authorized-oracles (list 10 principal) (list))

;; Vessel Information
(define-map vessels
  { vessel-id: uint }
  {
    owner: principal,
    name: (string-ascii 50),
    registration: (string-ascii 20),
    vessel-type: (string-ascii 20),
    length: uint,
    is-active: bool,
    last-ping: uint
  }
)

;; Fishing Zones
(define-map fishing-zones
  { zone-id: uint }
  {
    name: (string-ascii 30),
    min-lat: int,
    max-lat: int,
    min-lon: int,
    max-lon: int,
    is-restricted: bool,
    species-allowed: (list 10 (string-ascii 20))
  }
)

;; Catch Records
(define-map catch-records
  { catch-id: uint }
  {
    vessel-id: uint,
    timestamp: uint,
    latitude: int,
    longitude: int,
    species: (string-ascii 20),
    weight: uint,
    fishing-method: (string-ascii 20),
    zone-id: uint,
    verified: bool,
    oracle: principal
  }
)

;; Vessel Status Tracking
(define-map vessel-status
  { vessel-id: uint }
  {
    current-lat: int,
    current-lon: int,
    status: (string-ascii 20),
    speed: uint,
    heading: uint,
    last-updated: uint,
    gear-deployed: bool
  }
)

;; Environmental Data
(define-map environmental-data
  { location-hash: (buff 32) }
  {
    sea-temp: uint,
    wind-speed: uint,
    wave-height: uint,
    weather-condition: (string-ascii 20),
    timestamp: uint
  }
)

;; Public Functions

;; Register a new fishing vessel
(define-public (register-vessel (name (string-ascii 50)) (registration (string-ascii 20)) (vessel-type (string-ascii 20)) (length uint))
  (let
    ((vessel-id (var-get next-vessel-id)))
    (asserts! (> (len name) u0) ERR-INVALID-VESSEL)
    (asserts! (> (len registration) u0) ERR-INVALID-VESSEL)
    (asserts! (> length u0) ERR-INVALID-VESSEL)
    
    (map-set vessels
      { vessel-id: vessel-id }
      {
        owner: tx-sender,
        name: name,
        registration: registration,
        vessel-type: vessel-type,
        length: length,
        is-active: true,
        last-ping: stacks-block-height
      }
    )
    
    (var-set next-vessel-id (+ vessel-id u1))
    (ok vessel-id)
  )
)

;; Record fishing catch with location and species data
(define-public (record-catch (vessel-id uint) (latitude int) (longitude int) (species (string-ascii 20)) (weight uint) (fishing-method (string-ascii 20)) (zone-id uint))
  (let
    ((catch-id (var-get next-catch-id))
     (vessel-data (unwrap! (map-get? vessels { vessel-id: vessel-id }) ERR-VESSEL-NOT-FOUND))
     (zone-data (map-get? fishing-zones { zone-id: zone-id })))
    
    ;; Validate vessel ownership
    (asserts! (is-eq (get owner vessel-data) tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Validate vessel is active
    (asserts! (get is-active vessel-data) ERR-INVALID-VESSEL)
    
    ;; Validate location coordinates
    (asserts! (and (>= latitude MIN-LATITUDE) (<= latitude MAX-LATITUDE)) ERR-INVALID-LOCATION)
    (asserts! (and (>= longitude MIN-LONGITUDE) (<= longitude MAX-LONGITUDE)) ERR-INVALID-LOCATION)
    
    ;; Validate catch weight
    (asserts! (and (> weight u0) (<= weight MAX-CATCH-WEIGHT)) ERR-INVALID-WEIGHT)
    
    ;; Validate species
    (asserts! (> (len species) u0) ERR-INVALID-SPECIES)
    
    ;; Check if zone is restricted (if zone exists)
    (match zone-data
      zone (asserts! (not (get is-restricted zone)) ERR-ZONE-RESTRICTED)
      true
    )
    
    ;; Record the catch
    (map-set catch-records
      { catch-id: catch-id }
      {
        vessel-id: vessel-id,
        timestamp: stacks-block-height,
        latitude: latitude,
        longitude: longitude,
        species: species,
        weight: weight,
        fishing-method: fishing-method,
        zone-id: zone-id,
        verified: false,
        oracle: tx-sender
      }
    )
    
    (var-set next-catch-id (+ catch-id u1))
    (ok catch-id)
  )
)

;; Update vessel operational status
(define-public (update-vessel-status (vessel-id uint) (latitude int) (longitude int) (status (string-ascii 20)) (speed uint) (heading uint) (gear-deployed bool))
  (let
    ((vessel-data (unwrap! (map-get? vessels { vessel-id: vessel-id }) ERR-VESSEL-NOT-FOUND)))
    
    ;; Validate vessel ownership
    (asserts! (is-eq (get owner vessel-data) tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Validate location coordinates
    (asserts! (and (>= latitude MIN-LATITUDE) (<= latitude MAX-LATITUDE)) ERR-INVALID-LOCATION)
    (asserts! (and (>= longitude MIN-LONGITUDE) (<= longitude MAX-LONGITUDE)) ERR-INVALID-LOCATION)
    
    ;; Update vessel status
    (map-set vessel-status
      { vessel-id: vessel-id }
      {
        current-lat: latitude,
        current-lon: longitude,
        status: status,
        speed: speed,
        heading: heading,
        last-updated: stacks-block-height,
        gear-deployed: gear-deployed
      }
    )
    
    ;; Update vessel last ping
    (map-set vessels
      { vessel-id: vessel-id }
      (merge (unwrap-panic (map-get? vessels { vessel-id: vessel-id }))
             { last-ping: stacks-block-height })
    )
    
    (ok true)
  )
)

;; Verify catch record (for authorized oracles)
(define-public (verify-catch (catch-id uint) (verified bool))
  (let
    ((catch-data (unwrap! (map-get? catch-records { catch-id: catch-id }) ERR-CATCH-NOT-FOUND)))
    
    ;; Check if sender is authorized oracle or contract owner
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER)
                  (is-some (index-of (var-get authorized-oracles) tx-sender))) ERR-NOT-AUTHORIZED)
    
    ;; Update verification status
    (map-set catch-records
      { catch-id: catch-id }
      (merge catch-data { verified: verified })
    )
    
    (ok true)
  )
)

;; Create fishing zone
(define-public (create-fishing-zone (zone-id uint) (name (string-ascii 30)) (min-lat int) (max-lat int) (min-lon int) (max-lon int) (is-restricted bool) (species-allowed (list 10 (string-ascii 20))))
  (begin
    ;; Only contract owner can create zones
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    ;; Validate coordinates
    (asserts! (and (>= min-lat MIN-LATITUDE) (<= min-lat MAX-LATITUDE)) ERR-INVALID-LOCATION)
    (asserts! (and (>= max-lat MIN-LATITUDE) (<= max-lat MAX-LATITUDE)) ERR-INVALID-LOCATION)
    (asserts! (and (>= min-lon MIN-LONGITUDE) (<= min-lon MAX-LONGITUDE)) ERR-INVALID-LOCATION)
    (asserts! (and (>= max-lon MIN-LONGITUDE) (<= max-lon MAX-LONGITUDE)) ERR-INVALID-LOCATION)
    (asserts! (< min-lat max-lat) ERR-INVALID-LOCATION)
    (asserts! (< min-lon max-lon) ERR-INVALID-LOCATION)
    
    (map-set fishing-zones
      { zone-id: zone-id }
      {
        name: name,
        min-lat: min-lat,
        max-lat: max-lat,
        min-lon: min-lon,
        max-lon: max-lon,
        is-restricted: is-restricted,
        species-allowed: species-allowed
      }
    )
    
    (ok true)
  )
)

;; Add authorized oracle
(define-public (add-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set authorized-oracles (unwrap! (as-max-len? (append (var-get authorized-oracles) oracle) u10) ERR-NOT-AUTHORIZED))
    (ok true)
  )
)

;; Read-only Functions

;; Get catch history for a vessel
(define-read-only (get-catch-history (vessel-id uint) (limit uint))
  (ok vessel-id) ;; Simplified for demo - would iterate through catches in production
)

;; Validate if location is in allowed fishing zone
(define-read-only (validate-location (latitude int) (longitude int) (zone-id uint))
  (let
    ((zone-data (map-get? fishing-zones { zone-id: zone-id })))
    (match zone-data
      zone (ok (and
                 (>= latitude (get min-lat zone))
                 (<= latitude (get max-lat zone))
                 (>= longitude (get min-lon zone))
                 (<= longitude (get max-lon zone))
                 (not (get is-restricted zone))))
      (ok false)
    )
  )
)

;; Get vessel information
(define-read-only (get-vessel-info (vessel-id uint))
  (map-get? vessels { vessel-id: vessel-id })
)

;; Get catch record
(define-read-only (get-catch-record (catch-id uint))
  (map-get? catch-records { catch-id: catch-id })
)

;; Get vessel status
(define-read-only (get-vessel-status (vessel-id uint))
  (map-get? vessel-status { vessel-id: vessel-id })
)

;; Get fishing zone info
(define-read-only (get-fishing-zone (zone-id uint))
  (map-get? fishing-zones { zone-id: zone-id })
)

;; Get current catch ID
(define-read-only (get-next-catch-id)
  (var-get next-catch-id)
)

;; Get current vessel ID
(define-read-only (get-next-vessel-id)
  (var-get next-vessel-id)
)

;; Check if principal is authorized oracle
(define-read-only (is-authorized-oracle (oracle principal))
  (is-some (index-of (var-get authorized-oracles) oracle))
)
