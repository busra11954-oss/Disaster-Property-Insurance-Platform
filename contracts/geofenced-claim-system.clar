;; =====================================================================
;; GEOFENCED CLAIM SYSTEM CONTRACT
;; =====================================================================
;;
;; Location-based automated payouts triggered by disaster intensity thresholds
;; Integrates with disaster monitoring oracle for real-time claim processing
;;

;; =====================================================================
;; CONSTANTS AND ERROR CODES
;; =====================================================================

(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_POLICY_NOT_FOUND (err u201))
(define-constant ERR_INVALID_AMOUNT (err u202))
(define-constant ERR_INSUFFICIENT_FUNDS (err u203))
(define-constant ERR_POLICY_EXPIRED (err u204))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u205))
(define-constant ERR_INVALID_COORDINATES (err u206))
(define-constant ERR_INVALID_COVERAGE_TYPE (err u207))
(define-constant ERR_INVALID_THRESHOLD (err u208))
(define-constant ERR_POLICY_INACTIVE (err u209))
(define-constant ERR_PREMIUM_OVERDUE (err u210))

;; Policy status constants
(define-constant POLICY_ACTIVE u1)
(define-constant POLICY_EXPIRED u2)
(define-constant POLICY_SUSPENDED u3)
(define-constant POLICY_CLAIMED u4)

;; Coverage type constants
(define-constant COVERAGE_EARTHQUAKE u1)
(define-constant COVERAGE_HURRICANE u2)
(define-constant COVERAGE_FLOOD u3)
(define-constant COVERAGE_COMPREHENSIVE u4)

;; Coordinate precision and validation
(define-constant MAX_LATITUDE 90000000)
(define-constant MIN_LATITUDE -90000000)
(define-constant MAX_LONGITUDE 180000000)
(define-constant MIN_LONGITUDE -180000000)

;; Minimum and maximum policy values (in microSTX)
(define-constant MIN_POLICY_VALUE u1000000)  ;; 1 STX
(define-constant MAX_POLICY_VALUE u1000000000000)  ;; 1M STX

;; Premium calculation constants
(define-constant ANNUAL_BLOCKS u52560)  ;; Approximate blocks per year
(define-constant BASE_PREMIUM_RATE u100)  ;; 1% base rate

;; =====================================================================
;; DATA VARIABLES AND MAPS
;; =====================================================================

;; Contract balance for payouts
(define-data-var contract-balance uint u0)

;; Policy counter
(define-data-var policy-counter uint u0)

;; Authorized administrators
(define-map authorized-admins principal bool)

;; Insurance policies
(define-map insurance-policies
    uint  ;; policy-id
    {
        policyholder: principal,
        property-latitude: int,
        property-longitude: int,
        coverage-type: uint,
        coverage-amount: uint,
        premium-amount: uint,
        premium-frequency: uint,  ;; blocks between premium payments
        policy-start: uint,
        policy-end: uint,
        last-premium-payment: uint,
        next-premium-due: uint,
        earthquake-threshold: uint,
        hurricane-threshold: uint,
        flood-threshold: uint,
        status: uint,
        claims-paid: uint
    }
)

;; Policy holder lookup
(define-map policyholder-policies principal (list 50 uint))

;; Geographic coverage zones
(define-map coverage-zones
    {latitude-zone: int, longitude-zone: int}
    (list 100 uint)  ;; List of policy IDs in this zone
)

;; Claim processing records
(define-map processed-claims
    {policy-id: uint, disaster-event-id: uint}
    {
        claim-amount: uint,
        processed-at: uint,
        disaster-intensity: uint,
        payout-successful: bool
    }
)

;; Premium payment history
(define-map premium-payments
    {policy-id: uint, payment-sequence: uint}
    {
        amount: uint,
        payment-block: uint,
        paid-by: principal
    }
)

;; =====================================================================
;; PRIVATE HELPER FUNCTIONS
;; =====================================================================

;; Validate GPS coordinates
(define-private (validate-coordinates (lat int) (lon int))
    (and 
        (>= lat MIN_LATITUDE)
        (<= lat MAX_LATITUDE)
        (>= lon MIN_LONGITUDE)
        (<= lon MAX_LONGITUDE)
    )
)

;; Calculate geographic zone
(define-private (get-zone-coordinates (lat int) (lon int))
    {
        latitude-zone: (/ lat 1000000),
        longitude-zone: (/ lon 1000000)
    }
)

;; Calculate premium based on coverage and risk factors
(define-private (calculate-premium (coverage-amount uint) (coverage-type uint) (latitude int))
    (let (
        (base-premium (/ (* coverage-amount BASE_PREMIUM_RATE) u10000))
        (risk-multiplier (if (is-eq coverage-type COVERAGE_COMPREHENSIVE)
                           u150  ;; 50% higher for comprehensive
                           u100))
        (zone-risk (if (and (>= latitude -30000000) (<= latitude 30000000))
                     u120  ;; 20% higher for tropical zones
                     u100))
    )
        (/ (* (* base-premium risk-multiplier) zone-risk) u10000)
    )
)

;; Check if policy is active and premium is current
(define-private (is-policy-current (policy-data {policyholder: principal, property-latitude: int, property-longitude: int, coverage-type: uint, coverage-amount: uint, premium-amount: uint, premium-frequency: uint, policy-start: uint, policy-end: uint, last-premium-payment: uint, next-premium-due: uint, earthquake-threshold: uint, hurricane-threshold: uint, flood-threshold: uint, status: uint, claims-paid: uint}))
    (and 
        (is-eq (get status policy-data) POLICY_ACTIVE)
        (> (get policy-end policy-data) stacks-block-height)
        (> (get next-premium-due policy-data) stacks-block-height)
    )
)

;; Determine payout amount based on disaster intensity and thresholds
(define-private (calculate-payout (policy-data {policyholder: principal, property-latitude: int, property-longitude: int, coverage-type: uint, coverage-amount: uint, premium-amount: uint, premium-frequency: uint, policy-start: uint, policy-end: uint, last-premium-payment: uint, next-premium-due: uint, earthquake-threshold: uint, hurricane-threshold: uint, flood-threshold: uint, status: uint, claims-paid: uint}) (disaster-type uint) (intensity uint))
    (let (
        (threshold (if (is-eq disaster-type u1)
                     (get earthquake-threshold policy-data)
                     (if (is-eq disaster-type u2)
                         (get hurricane-threshold policy-data)
                         (get flood-threshold policy-data))))
        (coverage (get coverage-amount policy-data))
        (payout-percentage (if (>= intensity (* threshold u2))
                            u100  ;; Full payout for 2x threshold
                            (if (>= intensity (/ (* threshold u15) u10))
                                u75   ;; 75% payout for 1.5x threshold
                                (if (>= intensity threshold)
                                    u50   ;; 50% payout for meeting threshold
                                    u0))))
    )
        (/ (* coverage payout-percentage) u100)
    )
)

;; =====================================================================
;; ADMINISTRATION FUNCTIONS
;; =====================================================================

;; Add authorized administrator
(define-public (add-admin (admin principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set authorized-admins admin true)
        (ok true)
    )
)

;; Remove administrator authorization
(define-public (remove-admin (admin principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-delete authorized-admins admin)
        (ok true)
    )
)

;; Check if user is authorized admin
(define-read-only (is-authorized-admin (admin principal))
    (or (is-eq admin CONTRACT_OWNER) (default-to false (map-get? authorized-admins admin)))
)

;; Deposit funds to contract for payouts
(define-public (deposit-funds (amount uint))
    (begin
        (asserts! (is-authorized-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        
        ;; Transfer STX to contract
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update contract balance
        (var-set contract-balance (+ (var-get contract-balance) amount))
        
        (print {
            event: "funds-deposited",
            amount: amount,
            new-balance: (var-get contract-balance),
            deposited-by: tx-sender
        })
        
        (ok true)
    )
)

;; =====================================================================
;; POLICY MANAGEMENT FUNCTIONS
;; =====================================================================

;; Create new insurance policy
(define-public (create-policy
    (property-latitude int)
    (property-longitude int)
    (coverage-type uint)
    (coverage-amount uint)
    (policy-duration uint)  ;; in blocks
    (premium-frequency uint)  ;; blocks between payments
    (earthquake-threshold uint)
    (hurricane-threshold uint)
    (flood-threshold uint)
)
    (let (
        (policy-id (+ (var-get policy-counter) u1))
        (premium-amount (calculate-premium coverage-amount coverage-type property-latitude))
        (zone-coords (get-zone-coordinates property-latitude property-longitude))
        (current-policies (default-to (list) (map-get? policyholder-policies tx-sender)))
        (zone-policies (default-to (list) (map-get? coverage-zones zone-coords)))
    )
        ;; Validate inputs
        (asserts! (validate-coordinates property-latitude property-longitude) ERR_INVALID_COORDINATES)
        (asserts! (and (<= coverage-type u4) (> coverage-type u0)) ERR_INVALID_COVERAGE_TYPE)
        (asserts! (and (>= coverage-amount MIN_POLICY_VALUE) (<= coverage-amount MAX_POLICY_VALUE)) ERR_INVALID_AMOUNT)
        (asserts! (> policy-duration u0) ERR_INVALID_AMOUNT)
        (asserts! (> premium-frequency u0) ERR_INVALID_AMOUNT)
        
        ;; Validate thresholds
        (asserts! (> earthquake-threshold u0) ERR_INVALID_THRESHOLD)
        (asserts! (> hurricane-threshold u0) ERR_INVALID_THRESHOLD)
        (asserts! (> flood-threshold u0) ERR_INVALID_THRESHOLD)
        
        ;; Transfer initial premium
        (try! (stx-transfer? premium-amount tx-sender (as-contract tx-sender)))
        
        ;; Create policy
        (map-set insurance-policies policy-id {
            policyholder: tx-sender,
            property-latitude: property-latitude,
            property-longitude: property-longitude,
            coverage-type: coverage-type,
            coverage-amount: coverage-amount,
            premium-amount: premium-amount,
            premium-frequency: premium-frequency,
            policy-start: stacks-block-height,
            policy-end: (+ stacks-block-height policy-duration),
            last-premium-payment: stacks-block-height,
            next-premium-due: (+ stacks-block-height premium-frequency),
            earthquake-threshold: earthquake-threshold,
            hurricane-threshold: hurricane-threshold,
            flood-threshold: flood-threshold,
            status: POLICY_ACTIVE,
            claims-paid: u0
        })
        
        ;; Update policy counter
        (var-set policy-counter policy-id)
        
        ;; Add to policyholder tracking
        (map-set policyholder-policies tx-sender 
                 (unwrap! (as-max-len? (append current-policies policy-id) u50) ERR_INVALID_AMOUNT))
        
        ;; Add to zone tracking
        (map-set coverage-zones zone-coords
                 (unwrap! (as-max-len? (append zone-policies policy-id) u100) ERR_INVALID_AMOUNT))
        
        ;; Record premium payment
        (map-set premium-payments {policy-id: policy-id, payment-sequence: u1} {
            amount: premium-amount,
            payment-block: stacks-block-height,
            paid-by: tx-sender
        })
        
        ;; Update contract balance
        (var-set contract-balance (+ (var-get contract-balance) premium-amount))
        
        (print {
            event: "policy-created",
            policy-id: policy-id,
            policyholder: tx-sender,
            coverage-amount: coverage-amount,
            premium-amount: premium-amount
        })
        
        (ok policy-id)
    )
)

;; Pay premium for existing policy
(define-public (pay-premium (policy-id uint))
    (let (
        (policy-data (unwrap! (map-get? insurance-policies policy-id) ERR_POLICY_NOT_FOUND))
    )
        ;; Validate policy ownership
        (asserts! (is-eq tx-sender (get policyholder policy-data)) ERR_UNAUTHORIZED)
        
        ;; Check if premium is due
        (asserts! (<= (get next-premium-due policy-data) stacks-block-height) ERR_INVALID_AMOUNT)
        
        ;; Transfer premium
        (try! (stx-transfer? (get premium-amount policy-data) tx-sender (as-contract tx-sender)))
        
        ;; Update policy
        (map-set insurance-policies policy-id (merge policy-data {
            last-premium-payment: stacks-block-height,
            next-premium-due: (+ stacks-block-height (get premium-frequency policy-data)),
            status: POLICY_ACTIVE
        }))
        
        ;; Update contract balance
        (var-set contract-balance (+ (var-get contract-balance) (get premium-amount policy-data)))
        
        (print {
            event: "premium-paid",
            policy-id: policy-id,
            amount: (get premium-amount policy-data),
            next-due: (+ stacks-block-height (get premium-frequency policy-data))
        })
        
        (ok true)
    )
)

;; =====================================================================
;; CLAIM PROCESSING FUNCTIONS
;; =====================================================================

;; Process automatic claim based on disaster event
(define-public (process-disaster-claim (policy-id uint) (disaster-event-id uint) (disaster-type uint) (disaster-intensity uint))
    (let (
        (policy-data (unwrap! (map-get? insurance-policies policy-id) ERR_POLICY_NOT_FOUND))
        (existing-claim (map-get? processed-claims {policy-id: policy-id, disaster-event-id: disaster-event-id}))
        (payout-amount (calculate-payout policy-data disaster-type disaster-intensity))
    )
        ;; Validate authorization (admin or automated system)
        (asserts! (is-authorized-admin tx-sender) ERR_UNAUTHORIZED)
        
        ;; Check if claim already processed
        (asserts! (is-none existing-claim) ERR_CLAIM_ALREADY_PROCESSED)
        
        ;; Validate policy status
        (asserts! (is-policy-current policy-data) ERR_POLICY_INACTIVE)
        
        ;; Check if payout is warranted
        (asserts! (> payout-amount u0) ERR_INVALID_AMOUNT)
        
        ;; Check contract has sufficient funds
        (asserts! (>= (var-get contract-balance) payout-amount) ERR_INSUFFICIENT_FUNDS)
        
        ;; Process payout
        (let (
            (payout-result (as-contract (stx-transfer? payout-amount tx-sender (get policyholder policy-data))))
        )
            (match payout-result
                success (begin
                    ;; Record successful claim
                    (map-set processed-claims {policy-id: policy-id, disaster-event-id: disaster-event-id} {
                        claim-amount: payout-amount,
                        processed-at: stacks-block-height,
                        disaster-intensity: disaster-intensity,
                        payout-successful: true
                    })
                    
                    ;; Update policy
                    (map-set insurance-policies policy-id (merge policy-data {
                        claims-paid: (+ (get claims-paid policy-data) payout-amount)
                    }))
                    
                    ;; Update contract balance
                    (var-set contract-balance (- (var-get contract-balance) payout-amount))
                    
                    (print {
                        event: "claim-processed",
                        policy-id: policy-id,
                        disaster-event-id: disaster-event-id,
                        payout-amount: payout-amount,
                        policyholder: (get policyholder policy-data)
                    })
                    
                    (ok payout-amount)
                )
                error (begin
                    ;; Record failed payout attempt
                    (map-set processed-claims {policy-id: policy-id, disaster-event-id: disaster-event-id} {
                        claim-amount: payout-amount,
                        processed-at: stacks-block-height,
                        disaster-intensity: disaster-intensity,
                        payout-successful: false
                    })
                    ERR_INSUFFICIENT_FUNDS
                )
            )
        )
    )
)

;; =====================================================================
;; DATA RETRIEVAL FUNCTIONS
;; =====================================================================

;; Get policy details
(define-read-only (get-policy (policy-id uint))
    (map-get? insurance-policies policy-id)
)

;; Get policies for policyholder
(define-read-only (get-policyholder-policies (holder principal))
    (map-get? policyholder-policies holder)
)

;; Get policies in geographic zone
(define-read-only (get-zone-policies (latitude-zone int) (longitude-zone int))
    (map-get? coverage-zones {latitude-zone: latitude-zone, longitude-zone: longitude-zone})
)

;; Get claim information
(define-read-only (get-claim-info (policy-id uint) (disaster-event-id uint))
    (map-get? processed-claims {policy-id: policy-id, disaster-event-id: disaster-event-id})
)

;; Get contract balance
(define-read-only (get-contract-balance)
    (var-get contract-balance)
)

;; Get policy statistics
(define-read-only (get-policy-stats)
    {
        total-policies: (var-get policy-counter),
        contract-balance: (var-get contract-balance)
    }
)

;; Initialize contract with owner as first admin
(begin
    (map-set authorized-admins CONTRACT_OWNER true)
)

;; title: geofenced-claim-system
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

