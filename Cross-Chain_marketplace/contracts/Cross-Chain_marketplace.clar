;; Cross-Chain Patent Licensing Marketplace
;; A decentralized marketplace for patent licensing with cross-chain support

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-price (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-insufficient-payment (err u105))
(define-constant err-license-expired (err u106))
(define-constant err-patent-not-active (err u107))
(define-constant err-invalid-duration (err u108))

;; Data Variables
(define-data-var platform-fee-rate uint u250) ;; 2.5% (250/10000)
(define-data-var next-patent-id uint u1)
(define-data-var next-license-id uint u1)
(define-data-var current-timestamp uint u1640995200) ;; Default timestamp (Jan 1, 2022)
(define-data-var block-counter uint u0)

;; Data Maps
(define-map patents
    { patent-id: uint }
    {
        owner: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        ipfs-hash: (string-ascii 100),
        license-price: uint,
        royalty-rate: uint, ;; basis points (e.g., 500 = 5%)
        is-active: bool,
        created-at: uint,
        cross-chain-address: (optional (string-ascii 100))
    }
)

(define-map licenses
    { license-id: uint }
    {
        patent-id: uint,
        licensee: principal,
        licensor: principal,
        price-paid: uint,
        start-timestamp: uint,
        duration-seconds: uint,
        is-active: bool,
        cross-chain-tx-hash: (optional (string-ascii 100))
    }
)

(define-map user-patents
    { user: principal, patent-id: uint }
    { is-owner: bool }
)

(define-map user-licenses
    { user: principal, license-id: uint }
    { has-license: bool }
)

(define-map cross-chain-mappings
    { stacks-patent-id: uint }
    { external-chain-id: (string-ascii 50), external-patent-id: (string-ascii 100) }
)

(define-map royalty-payments
    { patent-id: uint, payment-id: uint }
    {
        payer: principal,
        amount: uint,
        timestamp: uint,
        cross-chain-verified: bool
    }
)

;; Private Functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-rate)) u10000)
)

(define-private (increment-block-counter)
    (begin
        (var-set block-counter (+ (var-get block-counter) u1))
        (var-get block-counter)
    )
)

(define-private (get-current-time)
    ;; Use a combination of block hash entropy and manual timestamp
    ;; This creates a pseudo-timestamp that increments with each transaction
    (let
        (
            (base-time (var-get current-timestamp))
            (block-increment (* (increment-block-counter) u600)) ;; 10 minutes per "block"
        )
        (+ base-time block-increment)
    )
)

(define-private (is-license-valid (license-id uint))
    (match (map-get? licenses { license-id: license-id })
        license-data
        (and 
            (get is-active license-data)
            (< (get-current-time) (+ (get start-timestamp license-data) (get duration-seconds license-data)))
        )
        false
    )
)

(define-private (is-license-valid-readonly (license-id uint))
    (match (map-get? licenses { license-id: license-id })
        license-data
        (and 
            (get is-active license-data)
            (< (get-simulated-time) (+ (get start-timestamp license-data) (get duration-seconds license-data)))
        )
        false
    )
)

;; Public Functions

;; Admin function to update current timestamp (for testing/simulation)
(define-public (set-current-timestamp (new-timestamp uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set current-timestamp new-timestamp)
        (ok true)
    )
)

;; Register a new patent
(define-public (register-patent 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (ipfs-hash (string-ascii 100))
    (license-price uint)
    (royalty-rate uint)
    (cross-chain-address (optional (string-ascii 100)))
)
    (let 
        (
            (patent-id (var-get next-patent-id))
            (current-time (get-current-time))
        )
        (asserts! (> license-price u0) err-invalid-price)
        (asserts! (<= royalty-rate u10000) err-invalid-price) ;; Max 100%
        
        (map-set patents
            { patent-id: patent-id }
            {
                owner: tx-sender,
                title: title,
                description: description,
                ipfs-hash: ipfs-hash,
                license-price: license-price,
                royalty-rate: royalty-rate,
                is-active: true,
                created-at: current-time,
                cross-chain-address: cross-chain-address
            }
        )
        
        (map-set user-patents
            { user: tx-sender, patent-id: patent-id }
            { is-owner: true }
        )
        
        (var-set next-patent-id (+ patent-id u1))
        (ok patent-id)
    )
)

;; Purchase a license for a patent
(define-public (purchase-license 
    (patent-id uint)
    (duration-seconds uint)
    (cross-chain-tx-hash (optional (string-ascii 100)))
)
    (let
        (
            (patent-data (unwrap! (map-get? patents { patent-id: patent-id }) err-not-found))
            (license-id (var-get next-license-id))
            (license-price (get license-price patent-data))
            (platform-fee (calculate-platform-fee license-price))
            (licensor-amount (- license-price platform-fee))
            (current-time (get-current-time))
        )
        (asserts! (get is-active patent-data) err-patent-not-active)
        (asserts! (> duration-seconds u0) err-invalid-duration)
        (asserts! (not (is-eq tx-sender (get owner patent-data))) err-unauthorized)
        
        ;; Transfer payment
        (try! (stx-transfer? license-price tx-sender (get owner patent-data)))
        
        ;; Create license record
        (map-set licenses
            { license-id: license-id }
            {
                patent-id: patent-id,
                licensee: tx-sender,
                licensor: (get owner patent-data),
                price-paid: license-price,
                start-timestamp: current-time,
                duration-seconds: duration-seconds,
                is-active: true,
                cross-chain-tx-hash: cross-chain-tx-hash
            }
        )
        
        (map-set user-licenses
            { user: tx-sender, license-id: license-id }
            { has-license: true }
        )
        
        (var-set next-license-id (+ license-id u1))
        (ok license-id)
    )
)

;; Pay royalties for patent usage
(define-public (pay-royalties 
    (patent-id uint)
    (usage-amount uint)
    (payment-id uint)
    (cross-chain-verified bool)
)
    (let
        (
            (patent-data (unwrap! (map-get? patents { patent-id: patent-id }) err-not-found))
            (royalty-rate (get royalty-rate patent-data))
            (royalty-amount (/ (* usage-amount royalty-rate) u10000))
            (platform-fee (calculate-platform-fee royalty-amount))
            (owner-amount (- royalty-amount platform-fee))
            (current-time (get-current-time))
        )
        (asserts! (get is-active patent-data) err-patent-not-active)
        (asserts! (> usage-amount u0) err-invalid-price)
        
        ;; Transfer royalty payment
        (try! (stx-transfer? owner-amount tx-sender (get owner patent-data)))
        (try! (stx-transfer? platform-fee tx-sender contract-owner))
        
        ;; Record payment
        (map-set royalty-payments
            { patent-id: patent-id, payment-id: payment-id }
            {
                payer: tx-sender,
                amount: royalty-amount,
                timestamp: current-time,
                cross-chain-verified: cross-chain-verified
            }
        )
        
        (ok royalty-amount)
    )
)

;; Update patent status (owner only)
(define-public (update-patent-status (patent-id uint) (is-active bool))
    (let
        (
            (patent-data (unwrap! (map-get? patents { patent-id: patent-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner patent-data)) err-unauthorized)
        
        (map-set patents
            { patent-id: patent-id }
            (merge patent-data { is-active: is-active })
        )
        (ok true)
    )
)

;; Update patent pricing (owner only)
(define-public (update-patent-pricing 
    (patent-id uint) 
    (new-license-price uint) 
    (new-royalty-rate uint)
)
    (let
        (
            (patent-data (unwrap! (map-get? patents { patent-id: patent-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner patent-data)) err-unauthorized)
        (asserts! (> new-license-price u0) err-invalid-price)
        (asserts! (<= new-royalty-rate u10000) err-invalid-price)
        
        (map-set patents
            { patent-id: patent-id }
            (merge patent-data { 
                license-price: new-license-price,
                royalty-rate: new-royalty-rate 
            })
        )
        (ok true)
    )
)

;; Register cross-chain mapping
(define-public (register-cross-chain-mapping 
    (stacks-patent-id uint)
    (external-chain-id (string-ascii 50))
    (external-patent-id (string-ascii 100))
)
    (let
        (
            (patent-data (unwrap! (map-get? patents { patent-id: stacks-patent-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner patent-data)) err-unauthorized)
        
        (map-set cross-chain-mappings
            { stacks-patent-id: stacks-patent-id }
            { 
                external-chain-id: external-chain-id,
                external-patent-id: external-patent-id 
            }
        )
        (ok true)
    )
)

;; Revoke license (patent owner only)
(define-public (revoke-license (license-id uint))
    (let
        (
            (license-data (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
            (patent-data (unwrap! (map-get? patents { patent-id: (get patent-id license-data) }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner patent-data)) err-unauthorized)
        
        (map-set licenses
            { license-id: license-id }
            (merge license-data { is-active: false })
        )
        (ok true)
    )
)

;; Admin function to update platform fee
(define-public (set-platform-fee-rate (new-rate uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-rate u1000) err-invalid-price) ;; Max 10%
        (var-set platform-fee-rate new-rate)
        (ok true)
    )
)

;; Read-only Functions

(define-read-only (get-patent (patent-id uint))
    (map-get? patents { patent-id: patent-id })
)

(define-read-only (get-license (license-id uint))
    (map-get? licenses { license-id: license-id })
)

(define-read-only (get-cross-chain-mapping (stacks-patent-id uint))
    (map-get? cross-chain-mappings { stacks-patent-id: stacks-patent-id })
)

(define-read-only (is-user-patent-owner (user principal) (patent-id uint))
    (default-to false (get is-owner (map-get? user-patents { user: user, patent-id: patent-id })))
)

(define-read-only (has-user-license (user principal) (license-id uint))
    (and
        (default-to false (get has-license (map-get? user-licenses { user: user, license-id: license-id })))
        (is-license-valid-readonly license-id)
    )
)

(define-read-only (get-platform-fee-rate)
    (var-get platform-fee-rate)
)

(define-read-only (get-next-patent-id)
    (var-get next-patent-id)
)

(define-read-only (get-next-license-id)
    (var-get next-license-id)
)

(define-read-only (get-current-timestamp)
    (var-get current-timestamp)
)

(define-read-only (get-simulated-time)
    ;; Returns the simulated current time without incrementing counter
    (let
        (
            (base-time (var-get current-timestamp))
            (block-increment (* (var-get block-counter) u600))
        )
        (+ base-time block-increment)
    )
)

(define-read-only (calculate-royalty-amount (patent-id uint) (usage-amount uint))
    (match (map-get? patents { patent-id: patent-id })
        patent-data
        (let
            (
                (royalty-rate (get royalty-rate patent-data))
                (royalty-amount (/ (* usage-amount royalty-rate) u10000))
            )
            (ok royalty-amount)
        )
        err-not-found
    )
)

(define-read-only (get-royalty-payment (patent-id uint) (payment-id uint))
    (map-get? royalty-payments { patent-id: patent-id, payment-id: payment-id })
)