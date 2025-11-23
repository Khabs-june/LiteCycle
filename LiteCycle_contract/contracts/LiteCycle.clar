;; title: LiteCycle
;; version: 1.0.0
;; summary: Glass manufacturing and recycling tracking system
;; description: Tracks glass manufacturing and recycling on-chain, minting tokens to represent materials in the circular economy.

;; traits
;;

;; token definitions
;; Glass Material Token (fungible token representing glass materials)
(define-fungible-token glass-material)

;; constants
;;
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-batch-not-found (err u103))
(define-constant err-already-recycled (err u104))
(define-constant err-insufficient-balance (err u105))

;; Material states
(define-constant state-raw u1)
(define-constant state-manufactured u2)
(define-constant state-distributed u3)
(define-constant state-collected u4)
(define-constant state-recycled u5)

;; data vars
;;
(define-data-var batch-id-nonce uint u0)
(define-data-var total-glass-manufactured uint u0)
(define-data-var total-glass-recycled uint u0)

;; data maps
;;
;; Track glass batches throughout the lifecycle
(define-map glass-batches
    { batch-id: uint }
    {
        manufacturer: principal,
        amount: uint,
        state: uint,
        created-at: uint,
        recycled-at: (optional uint),
        recycled-amount: uint
    }
)

;; Track authorized manufacturers
(define-map authorized-manufacturers principal bool)

;; Track authorized recyclers
(define-map authorized-recyclers principal bool)

;; Track recycling centers
(define-map recycling-centers
    { center-id: principal }
    {
        total-recycled: uint,
        active: bool
    }
)

;; public functions
;;

;; Initialize contract - only called once by deployer
(define-public (initialize)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (try! (add-authorized-manufacturer contract-owner))
        (try! (add-authorized-recycler contract-owner))
        (ok true)
    )
)

;; Add authorized manufacturer
(define-public (add-authorized-manufacturer (manufacturer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set authorized-manufacturers manufacturer true))
    )
)

;; Add authorized recycler
(define-public (add-authorized-recycler (recycler principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set authorized-recyclers recycler true))
    )
)

;; Register a recycling center
(define-public (register-recycling-center)
    (let
        (
            (caller tx-sender)
        )
        (asserts! (is-authorized-recycler caller) err-not-authorized)
        (ok (map-set recycling-centers
            { center-id: caller }
            {
                total-recycled: u0,
                active: true
            }
        ))
    )
)

;; Manufacture glass - creates new batch and mints tokens
(define-public (manufacture-glass (amount uint))
    (let
        (
            (new-batch-id (+ (var-get batch-id-nonce) u1))
            (caller tx-sender)
        )
        (asserts! (is-authorized-manufacturer caller) err-not-authorized)
        (asserts! (> amount u0) err-invalid-amount)

        ;; Create batch record
        (map-set glass-batches
            { batch-id: new-batch-id }
            {
                manufacturer: caller,
                amount: amount,
                state: state-manufactured,
                created-at: stacks-block-height,
                recycled-at: none,
                recycled-amount: u0
            }
        )

        ;; Mint tokens to manufacturer
        (try! (ft-mint? glass-material amount caller))

        ;; Update state
        (var-set batch-id-nonce new-batch-id)
        (var-set total-glass-manufactured (+ (var-get total-glass-manufactured) amount))

        (ok new-batch-id)
    )
)

;; Update batch state as it moves through the supply chain
(define-public (update-batch-state (batch-id uint) (new-state uint))
    (let
        (
            (batch (unwrap! (map-get? glass-batches { batch-id: batch-id }) err-batch-not-found))
            (caller tx-sender)
        )
        (asserts! (or
            (is-eq caller (get manufacturer batch))
            (is-eq caller contract-owner)
        ) err-not-authorized)

        (ok (map-set glass-batches
            { batch-id: batch-id }
            (merge batch { state: new-state })
        ))
    )
)

;; Recycle glass - processes collected glass and updates records
(define-public (recycle-glass (batch-id uint) (recycle-amount uint))
    (let
        (
            (batch (unwrap! (map-get? glass-batches { batch-id: batch-id }) err-batch-not-found))
            (caller tx-sender)
            (center (unwrap! (map-get? recycling-centers { center-id: caller }) err-not-authorized))
        )
        (asserts! (is-authorized-recycler caller) err-not-authorized)
        (asserts! (get active center) err-not-authorized)
        (asserts! (> recycle-amount u0) err-invalid-amount)
        (asserts! (<= recycle-amount (get amount batch)) err-invalid-amount)
        (asserts! (is-eq (get recycled-amount batch) u0) err-already-recycled)

        ;; Update batch as recycled
        (map-set glass-batches
            { batch-id: batch-id }
            (merge batch {
                state: state-recycled,
                recycled-at: (some stacks-block-height),
                recycled-amount: recycle-amount
            })
        )

        ;; Update recycling center stats
        (map-set recycling-centers
            { center-id: caller }
            (merge center {
                total-recycled: (+ (get total-recycled center) recycle-amount)
            })
        )

        ;; Update global stats
        (var-set total-glass-recycled (+ (var-get total-glass-recycled) recycle-amount))

        ;; Mint new tokens for recycled material (circular economy)
        (try! (ft-mint? glass-material recycle-amount caller))

        (ok true)
    )
)

;; Transfer glass material tokens
(define-public (transfer-glass-tokens (amount uint) (recipient principal))
    (begin
        (asserts! (> amount u0) err-invalid-amount)
        (try! (ft-transfer? glass-material amount tx-sender recipient))
        (ok true)
    )
)

;; Burn glass tokens (for waste/disposal scenarios)
(define-public (burn-glass-tokens (amount uint))
    (begin
        (asserts! (> amount u0) err-invalid-amount)
        (try! (ft-burn? glass-material amount tx-sender))
        (ok true)
    )
)

;; read only functions
;;

;; Get batch information
(define-read-only (get-batch-info (batch-id uint))
    (map-get? glass-batches { batch-id: batch-id })
)

;; Get token balance
(define-read-only (get-balance (account principal))
    (ok (ft-get-balance glass-material account))
)

;; Get total supply of glass tokens
(define-read-only (get-total-supply)
    (ok (ft-get-supply glass-material))
)

;; Check if manufacturer is authorized
(define-read-only (is-authorized-manufacturer (manufacturer principal))
    (default-to false (map-get? authorized-manufacturers manufacturer))
)

;; Check if recycler is authorized
(define-read-only (is-authorized-recycler (recycler principal))
    (default-to false (map-get? authorized-recyclers recycler))
)

;; Get recycling center information
(define-read-only (get-recycling-center-info (center-id principal))
    (map-get? recycling-centers { center-id: center-id })
)

;; Get current batch ID nonce
(define-read-only (get-current-batch-id)
    (ok (var-get batch-id-nonce))
)

;; Get total glass manufactured
(define-read-only (get-total-manufactured)
    (ok (var-get total-glass-manufactured))
)

;; Get total glass recycled
(define-read-only (get-total-recycled)
    (ok (var-get total-glass-recycled))
)

;; Calculate recycling rate (returns percentage * 100 to avoid decimals)
(define-read-only (get-recycling-rate)
    (let
        (
            (manufactured (var-get total-glass-manufactured))
            (recycled (var-get total-glass-recycled))
        )
        (if (is-eq manufactured u0)
            (ok u0)
            (ok (/ (* recycled u10000) manufactured))
        )
    )
)

;; private functions
;;
