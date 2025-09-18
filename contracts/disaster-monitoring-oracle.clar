;; =====================================================================
;; DISASTER MONITORING ORACLE CONTRACT
;; =====================================================================
;;
;; Earthquake, hurricane, and flood data integration from USGS and NOAA
;; Provides validated disaster intensity measurements for parametric insurance
;;

;; =====================================================================
;; CONSTANTS AND ERROR CODES
;; =====================================================================

(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_DATA (err u101))
(define-constant ERR_DATA_NOT_FOUND (err u102))
(define-constant ERR_INVALID_COORDINATES (err u103))
(define-constant ERR_INVALID_TIMESTAMP (err u104))
(define-constant ERR_DUPLICATE_EVENT (err u105))
(define-constant ERR_INVALID_SOURCE (err u106))

;; Disaster type constants
(define-constant DISASTER_EARTHQUAKE u1)
(define-constant DISASTER_HURRICANE u2)
(define-constant DISASTER_FLOOD u3)

;; Data source validation
(define-constant SOURCE_USGS "USGS")
(define-constant SOURCE_NOAA "NOAA")

;; Maximum coordinate values (latitude: -90 to 90, longitude: -180 to 180)
(define-constant MAX_LATITUDE 90000000)  ;; 90.000000 * 1000000 for precision
(define-constant MIN_LATITUDE -90000000)
(define-constant MAX_LONGITUDE 180000000) ;; 180.000000 * 1000000 for precision
(define-constant MIN_LONGITUDE -180000000)

;; =====================================================================
;; DATA VARIABLES AND MAPS
;; =====================================================================

;; Counter for disaster event IDs
(define-data-var event-counter uint u0)

;; Authorized oracle operators
(define-map authorized-oracles principal bool)

;; Disaster event data structure
(define-map disaster-events
    uint  ;; event-id
    {
        disaster-type: uint,
        intensity: uint,
        latitude: int,
        longitude: int,
        timestamp: uint,
        data-source: (string-ascii 64),
        event-id-external: (string-ascii 128),
        magnitude: (optional uint),
        wind-speed: (optional uint),
        water-level: (optional uint),
        verified: bool,
        operator: principal
    }
)

;; Geographic region tracking for quick lookups
(define-map region-events
    {latitude-zone: int, longitude-zone: int}  ;; Divided into zones for efficient lookup
    (list 100 uint)  ;; List of event IDs in this region
)

;; Event verification status
(define-map event-verification
    uint  ;; event-id
    {
        verified-by: principal,
        verification-timestamp: uint,
        confidence-score: uint  ;; 0-100 scale
    }
)

;; =====================================================================
;; PRIVATE HELPER FUNCTIONS
;; =====================================================================

;; Validate GPS coordinates with precision (stored as integers * 1000000)
(define-private (validate-coordinates (lat int) (lon int))
    (and 
        (>= lat MIN_LATITUDE)
        (<= lat MAX_LATITUDE)
        (>= lon MIN_LONGITUDE)
        (<= lon MAX_LONGITUDE)
    )
)

;; Calculate geographic zone for region mapping
(define-private (get-latitude-zone (lat int))
    (/ lat 1000000)  ;; Group by degree
)

(define-private (get-longitude-zone (lon int))
    (/ lon 1000000)  ;; Group by degree
)

;; Validate data source
(define-private (validate-data-source (source (string-ascii 64)))
    (or (is-eq source SOURCE_USGS) (is-eq source SOURCE_NOAA))
)

;; Validate disaster type specific data
(define-private (validate-disaster-data (disaster-type uint) (intensity uint) (magnitude (optional uint)) (wind-speed (optional uint)) (water-level (optional uint)))
    (if (is-eq disaster-type DISASTER_EARTHQUAKE)
        (and 
            (>= intensity u10)  ;; Minimum reportable magnitude 1.0 (stored as integer * 10)
            (<= intensity u100)  ;; Maximum magnitude 10.0
            (is-some magnitude)
        )
        (if (is-eq disaster-type DISASTER_HURRICANE)
            (and 
                (>= intensity u740)  ;; Minimum hurricane wind speed 74 mph
                (<= intensity u2000)  ;; Maximum theoretical wind speed 200 mph
                (is-some wind-speed)
            )
            (if (is-eq disaster-type DISASTER_FLOOD)
                (and 
                    (>= intensity u1)  ;; Minimum flood level 0.1 ft (stored as integer * 10)
                    (<= intensity u500)  ;; Maximum flood level 50.0 ft
                    (is-some water-level)
                )
                false
            )
        )
    )
)

;; =====================================================================
;; AUTHORIZATION FUNCTIONS
;; =====================================================================

;; Add authorized oracle operator
(define-public (add-oracle-operator (operator principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set authorized-oracles operator true)
        (ok true)
    )
)

;; Remove oracle operator authorization
(define-public (remove-oracle-operator (operator principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-delete authorized-oracles operator)
        (ok true)
    )
)

;; Check if operator is authorized
(define-read-only (is-authorized-oracle (operator principal))
    (default-to false (map-get? authorized-oracles operator))
)

;; =====================================================================
;; CORE DISASTER DATA FUNCTIONS
;; =====================================================================

;; Submit disaster event data
(define-public (submit-disaster-event 
    (disaster-type uint)
    (intensity uint)
    (latitude int)
    (longitude int)
    (data-source (string-ascii 64))
    (event-id-external (string-ascii 128))
    (magnitude (optional uint))
    (wind-speed (optional uint))
    (water-level (optional uint))
)
    (let (
        (event-id (+ (var-get event-counter) u1))
        (current-block-height stacks-block-height)
    )
        ;; Validate authorization
        (asserts! (is-authorized-oracle tx-sender) ERR_UNAUTHORIZED)
        
        ;; Validate coordinates
        (asserts! (validate-coordinates latitude longitude) ERR_INVALID_COORDINATES)
        
        ;; Validate data source
        (asserts! (validate-data-source data-source) ERR_INVALID_SOURCE)
        
        ;; Validate disaster-specific data
        (asserts! (validate-disaster-data disaster-type intensity magnitude wind-speed water-level) ERR_INVALID_DATA)
        
        ;; Store event data
        (map-set disaster-events event-id {
            disaster-type: disaster-type,
            intensity: intensity,
            latitude: latitude,
            longitude: longitude,
            timestamp: current-block-height,
            data-source: data-source,
            event-id-external: event-id-external,
            magnitude: magnitude,
            wind-speed: wind-speed,
            water-level: water-level,
            verified: false,
            operator: tx-sender
        })
        
        ;; Update event counter
        (var-set event-counter event-id)
        
        ;; Add to regional tracking
        (let (
            (lat-zone (get-latitude-zone latitude))
            (lon-zone (get-longitude-zone longitude))
            (current-events (default-to (list) (map-get? region-events {latitude-zone: lat-zone, longitude-zone: lon-zone})))
        )
            (map-set region-events 
                {latitude-zone: lat-zone, longitude-zone: lon-zone}
                (unwrap! (as-max-len? (append current-events event-id) u100) ERR_INVALID_DATA)
            )
        )
        
        ;; Emit event
        (print {
            event: "disaster-reported",
            event-id: event-id,
            disaster-type: disaster-type,
            intensity: intensity,
            coordinates: {latitude: latitude, longitude: longitude},
            source: data-source
        })
        
        (ok event-id)
    )
)

;; Verify disaster event
(define-public (verify-disaster-event (event-id uint) (confidence-score uint))
    (let (
        (event-data (unwrap! (map-get? disaster-events event-id) ERR_DATA_NOT_FOUND))
    )
        ;; Validate authorization
        (asserts! (is-authorized-oracle tx-sender) ERR_UNAUTHORIZED)
        
        ;; Validate confidence score
        (asserts! (<= confidence-score u100) ERR_INVALID_DATA)
        
        ;; Update verification status
        (map-set event-verification event-id {
            verified-by: tx-sender,
            verification-timestamp: stacks-block-height,
            confidence-score: confidence-score
        })
        
        ;; Update event as verified
        (map-set disaster-events event-id (merge event-data {verified: true}))
        
        ;; Emit verification event
        (print {
            event: "disaster-verified",
            event-id: event-id,
            verified-by: tx-sender,
            confidence-score: confidence-score
        })
        
        (ok true)
    )
)

;; =====================================================================
;; DATA RETRIEVAL FUNCTIONS
;; =====================================================================

;; Get disaster event by ID
(define-read-only (get-disaster-event (event-id uint))
    (map-get? disaster-events event-id)
)

;; Get verification info for event
(define-read-only (get-event-verification (event-id uint))
    (map-get? event-verification event-id)
)

;; Get events in geographic region
(define-read-only (get-events-in-region (latitude-zone int) (longitude-zone int))
    (map-get? region-events {latitude-zone: latitude-zone, longitude-zone: longitude-zone})
)

;; Get current event counter
(define-read-only (get-event-counter)
    (var-get event-counter)
)

;; Check if specific coordinates are within disaster zone
(define-read-only (check-disaster-at-location 
    (check-latitude int) 
    (check-longitude int) 
    (disaster-type uint)
    (min-intensity uint)
    (time-window uint)
)
    (let (
        (lat-zone (get-latitude-zone check-latitude))
        (lon-zone (get-longitude-zone check-longitude))
        (regional-events (default-to (list) (map-get? region-events {latitude-zone: lat-zone, longitude-zone: lon-zone})))
        (current-height stacks-block-height)
    )
        ;; This would need additional filtering logic in a full implementation
        ;; For now, return the list of events to be processed by the caller
        regional-events
    )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-events: (var-get event-counter),
        contract-owner: CONTRACT_OWNER
    }
)

;; Initialize contract with owner as first oracle
(begin
    (map-set authorized-oracles CONTRACT_OWNER true)
)

;; title: disaster-monitoring-oracle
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

