;; BizToken Manager - Small Business Token Creation & Management
;; Enables local businesses to create and manage their community tokens

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-BUSINESS-EXISTS (err u101))
(define-constant ERR-BUSINESS-NOT-FOUND (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-INSUFFICIENT-BALANCE (err u104))
(define-constant ERR-TOKEN-NOT-ACTIVE (err u105))
(define-constant ERR-INVALID-RATE (err u106))
(define-constant ERR-MAX-SUPPLY-EXCEEDED (err u107))
(define-constant ERR-INVALID-BUSINESS-INFO (err u108))

;; Contract owner
(define-data-var contract-owner principal tx-sender)
(define-data-var platform-fee-rate uint u500) ;; 5% platform fee (500 basis points)

;; Business and token constants
(define-constant MAX-REWARD-RATE u2000) ;; 20% maximum reward rate
(define-constant MIN-REWARD-RATE u50)   ;; 0.5% minimum reward rate
(define-constant MAX-TOKEN-SUPPLY u1000000000) ;; 1 billion max tokens per business
(define-constant MIN-BUSINESS-NAME-LENGTH u3)
(define-constant MAX-BUSINESS-NAME-LENGTH u50)

;; Global counters
(define-data-var total-businesses uint u0)
(define-data-var total-tokens-issued uint u0)

;; Business registry - stores business information and token metadata
(define-map business-registry principal {
    name: (string-ascii 50),
    category: (string-ascii 30),
    location: (string-ascii 100),
    token-symbol: (string-ascii 10),
    reward-rate: uint, ;; basis points (100 = 1%)
    max-supply: uint,
    current-supply: uint,
    tokens-minted: uint,
    is-active: bool,
    registration-date: uint,
    last-activity: uint
})

;; Token balances for each business token
(define-map token-balances { business: principal, customer: principal } uint)

;; Business statistics and analytics
(define-map business-stats principal {
    total-customers: uint,
    total-purchases: uint,
    total-rewards-issued: uint,
    average-purchase: uint,
    customer-retention-rate: uint
})

;; Customer engagement with businesses
(define-map customer-business-engagement { customer: principal, business: principal } {
    total-tokens-earned: uint,
    total-purchases: uint,
    last-purchase: uint,
    loyalty-level: uint
})

;; Token transaction history
(define-map token-transactions uint {
    business: principal,
    customer: principal,
    amount: uint,
    transaction-type: (string-ascii 20), ;; "mint", "transfer", "redeem"
    timestamp: uint
})

(define-data-var transaction-counter uint u0)

;; Admin functions
(define-public (set-contract-owner (new-owner principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)

(define-public (set-platform-fee-rate (new-rate uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-rate u1000) ERR-INVALID-RATE) ;; Max 10% platform fee
        (var-set platform-fee-rate new-rate)
        (ok true)
    )
)

;; Business registration and management
(define-public (register-business 
    (name (string-ascii 50))
    (category (string-ascii 30))
    (location (string-ascii 100))
    (token-symbol (string-ascii 10))
    (reward-rate uint)
    (max-supply uint)
)
    (let (
        (business-principal tx-sender)
        (name-length (len name))
    )
        ;; Input validation
        (asserts! (is-none (map-get? business-registry business-principal)) ERR-BUSINESS-EXISTS)
        (asserts! (and (>= name-length MIN-BUSINESS-NAME-LENGTH) 
                      (<= name-length MAX-BUSINESS-NAME-LENGTH)) ERR-INVALID-BUSINESS-INFO)
        (asserts! (and (>= reward-rate MIN-REWARD-RATE) 
                      (<= reward-rate MAX-REWARD-RATE)) ERR-INVALID-RATE)
        (asserts! (and (> max-supply u0) (<= max-supply MAX-TOKEN-SUPPLY)) ERR-INVALID-AMOUNT)
        
        ;; Register the business
        (map-set business-registry business-principal {
            name: name,
            category: category,
            location: location,
            token-symbol: token-symbol,
            reward-rate: reward-rate,
            max-supply: max-supply,
            current-supply: u0,
            tokens-minted: u0,
            is-active: true,
            registration-date: u0,
            last-activity: u0
        })
        
        ;; Initialize business stats
        (map-set business-stats business-principal {
            total-customers: u0,
            total-purchases: u0,
            total-rewards-issued: u0,
            average-purchase: u0,
            customer-retention-rate: u0
        })
        
        ;; Update global counter
        (var-set total-businesses (+ (var-get total-businesses) u1))
        
        (ok business-principal)
    )
)

(define-public (update-business-info
    (name (string-ascii 50))
    (category (string-ascii 30))
    (location (string-ascii 100))
    (reward-rate uint)
)
    (let (
        (business-principal tx-sender)
        (current-business (unwrap! (map-get? business-registry business-principal) ERR-BUSINESS-NOT-FOUND))
    )
        (asserts! (and (>= reward-rate MIN-REWARD-RATE) 
                      (<= reward-rate MAX-REWARD-RATE)) ERR-INVALID-RATE)
        
        (map-set business-registry business-principal (merge current-business {
            name: name,
            category: category,
            location: location,
            reward-rate: reward-rate,
            last-activity: u0
        }))
        
        (ok true)
    )
)

(define-public (toggle-business-status)
    (let (
        (business-principal tx-sender)
        (current-business (unwrap! (map-get? business-registry business-principal) ERR-BUSINESS-NOT-FOUND))
        (new-status (not (get is-active current-business)))
    )
        (map-set business-registry business-principal (merge current-business {
            is-active: new-status,
            last-activity: u0
        }))
        
        (ok new-status)
    )
)

;; Token minting and management
(define-public (mint-tokens-for-customer (customer principal) (amount uint) (purchase-amount uint))
    (let (
        (business-principal tx-sender)
        (business-data (unwrap! (map-get? business-registry business-principal) ERR-BUSINESS-NOT-FOUND))
        (current-balance (default-to u0 (map-get? token-balances { business: business-principal, customer: customer })))
        (business-stats-data (unwrap! (map-get? business-stats business-principal) ERR-BUSINESS-NOT-FOUND))
        (customer-engagement (default-to {
            total-tokens-earned: u0,
            total-purchases: u0,
            last-purchase: u0,
            loyalty-level: u1
        } (map-get? customer-business-engagement { customer: customer, business: business-principal })))
        (transaction-id (var-get transaction-counter))
    )
        ;; Validation
        (asserts! (get is-active business-data) ERR-TOKEN-NOT-ACTIVE)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> purchase-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= (+ (get current-supply business-data) amount) (get max-supply business-data)) ERR-MAX-SUPPLY-EXCEEDED)
        
        ;; Update token balance
        (map-set token-balances 
            { business: business-principal, customer: customer }
            (+ current-balance amount)
        )
        
        ;; Update business data
        (map-set business-registry business-principal (merge business-data {
            current-supply: (+ (get current-supply business-data) amount),
            tokens-minted: (+ (get tokens-minted business-data) amount),
            last-activity: u0
        }))
        
        ;; Update business statistics
        (let (
            (new-total-purchases (+ (get total-purchases business-stats-data) u1))
            (is-new-customer (is-eq (get total-purchases customer-engagement) u0))
        )
            (map-set business-stats business-principal (merge business-stats-data {
                total-customers: (if is-new-customer 
                                   (+ (get total-customers business-stats-data) u1)
                                   (get total-customers business-stats-data)),
                total-purchases: new-total-purchases,
                total-rewards-issued: (+ (get total-rewards-issued business-stats-data) amount),
                average-purchase: (if (> new-total-purchases u0)
                                    (/ (+ (* (get average-purchase business-stats-data) 
                                            (get total-purchases business-stats-data)) purchase-amount) 
                                       new-total-purchases)
                                    purchase-amount)
            }))
        )
        
        ;; Update customer engagement
        (map-set customer-business-engagement 
            { customer: customer, business: business-principal }
            (merge customer-engagement {
                total-tokens-earned: (+ (get total-tokens-earned customer-engagement) amount),
                total-purchases: (+ (get total-purchases customer-engagement) u1),
                last-purchase: u0,
                loyalty-level: (if (< (+ (get loyalty-level customer-engagement) u1) u10)
                              (+ (get loyalty-level customer-engagement) u1)
                              u10)
            })
        )
        
        ;; Log transaction
        (map-set token-transactions transaction-id {
            business: business-principal,
            customer: customer,
            amount: amount,
            transaction-type: "mint",
            timestamp: u0
        })
        
        ;; Update counters
        (var-set transaction-counter (+ transaction-id u1))
        (var-set total-tokens-issued (+ (var-get total-tokens-issued) amount))
        
        (ok amount)
    )
)

(define-public (transfer-tokens (recipient principal) (amount uint) (business principal))
    (let (
        (sender tx-sender)
        (sender-balance (default-to u0 (map-get? token-balances { business: business, customer: sender })))
        (recipient-balance (default-to u0 (map-get? token-balances { business: business, customer: recipient })))
        (business-data (unwrap! (map-get? business-registry business) ERR-BUSINESS-NOT-FOUND))
        (transaction-id (var-get transaction-counter))
    )
        ;; Validation
        (asserts! (get is-active business-data) ERR-TOKEN-NOT-ACTIVE)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-BALANCE)
        (asserts! (not (is-eq sender recipient)) ERR-INVALID-AMOUNT)
        
        ;; Update balances
        (map-set token-balances 
            { business: business, customer: sender }
            (- sender-balance amount)
        )
        (map-set token-balances 
            { business: business, customer: recipient }
            (+ recipient-balance amount)
        )
        
        ;; Log transaction
        (map-set token-transactions transaction-id {
            business: business,
            customer: sender,
            amount: amount,
            transaction-type: "transfer",
            timestamp: u0
        })
        
        (var-set transaction-counter (+ transaction-id u1))
        (ok true)
    )
)

;; Read-only functions
(define-read-only (get-business-info (business principal))
    (map-get? business-registry business)
)

(define-read-only (get-token-balance (business principal) (customer principal))
    (default-to u0 (map-get? token-balances { business: business, customer: customer }))
)

(define-read-only (get-business-stats (business principal))
    (map-get? business-stats business)
)

(define-read-only (get-customer-engagement (customer principal) (business principal))
    (map-get? customer-business-engagement { customer: customer, business: business })
)

(define-read-only (get-transaction (transaction-id uint))
    (map-get? token-transactions transaction-id)
)

(define-read-only (get-total-businesses)
    (var-get total-businesses)
)

(define-read-only (get-total-tokens-issued)
    (var-get total-tokens-issued)
)

(define-read-only (get-platform-fee-rate)
    (var-get platform-fee-rate)
)

(define-read-only (get-contract-owner)
    (var-get contract-owner)
)

(define-read-only (is-business-registered (business principal))
    (is-some (map-get? business-registry business))
)

