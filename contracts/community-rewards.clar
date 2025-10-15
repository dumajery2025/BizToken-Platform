;; Community Rewards - Customer Reward Distribution & Redemption System
;; Manages customer rewards, redemption campaigns, and community engagement

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INSUFFICIENT-TOKENS (err u201))
(define-constant ERR-CAMPAIGN-NOT-FOUND (err u202))
(define-constant ERR-CAMPAIGN-EXPIRED (err u203))
(define-constant ERR-CAMPAIGN-INACTIVE (err u204))
(define-constant ERR-INVALID-AMOUNT (err u205))
(define-constant ERR-REWARD-NOT-FOUND (err u206))
(define-constant ERR-ALREADY-CLAIMED (err u207))
(define-constant ERR-BUSINESS-NOT-FOUND (err u208))
(define-constant ERR-INVALID-REDEMPTION (err u209))

;; Contract owner and settings
(define-data-var contract-owner principal tx-sender)
(define-data-var community-fund-rate uint u100) ;; 1% goes to community fund

;; Campaign and reward constants
(define-constant MAX-CAMPAIGN-DURATION u525600) ;; ~1 year in blocks
(define-constant MIN-REWARD-AMOUNT u10)
(define-constant MAX-REWARD-AMOUNT u100000)
(define-constant MAX-CAMPAIGNS-PER-BUSINESS u20)

;; Global counters
(define-data-var campaign-counter uint u0)
(define-data-var redemption-counter uint u0)
(define-data-var total-community-fund uint u0)

;; Reward campaigns created by businesses
(define-map reward-campaigns uint {
    business: principal,
    name: (string-ascii 50),
    description: (string-ascii 200),
    reward-type: (string-ascii 30), ;; "discount", "product", "service", "cashback"
    token-cost: uint,
    reward-value: uint,
    max-redemptions: uint,
    current-redemptions: uint,
    start-height: uint,
    end-height: uint,
    is-active: bool,
    created-at: uint
})

;; Customer redemption history
(define-map customer-redemptions uint {
    customer: principal,
    business: principal,
    campaign-id: uint,
    tokens-used: uint,
    reward-value: uint,
    redemption-date: uint,
    status: (string-ascii 20) ;; "pending", "completed", "cancelled"
})

;; Community engagement tracking
(define-map community-engagement principal {
    total-tokens-earned: uint,
    total-tokens-spent: uint,
    total-redemptions: uint,
    favorite-businesses: (list 5 principal),
    community-level: uint,
    last-activity: uint
})

;; Business campaign statistics
(define-map business-campaign-stats principal {
    total-campaigns: uint,
    active-campaigns: uint,
    total-redemptions: uint,
    total-rewards-given: uint,
    customer-satisfaction: uint
})

;; Special community rewards and bonuses
(define-map community-bonuses uint {
    bonus-type: (string-ascii 30), ;; "referral", "milestone", "loyalty", "community"
    description: (string-ascii 100),
    bonus-amount: uint,
    eligibility-criteria: uint,
    max-claims: uint,
    current-claims: uint,
    is-active: bool
})

;; Customer bonus claim tracking
(define-map customer-bonus-claims { customer: principal, bonus-id: uint } bool)

;; Admin functions
(define-public (set-contract-owner (new-owner principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)

(define-public (set-community-fund-rate (new-rate uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-rate u500) ERR-INVALID-AMOUNT) ;; Max 5% to community fund
        (var-set community-fund-rate new-rate)
        (ok true)
    )
)

;; Campaign management functions
(define-public (create-reward-campaign
    (name (string-ascii 50))
    (description (string-ascii 200))
    (reward-type (string-ascii 30))
    (token-cost uint)
    (reward-value uint)
    (max-redemptions uint)
    (duration uint)
)
    (let (
        (business tx-sender)
        (campaign-id (var-get campaign-counter))
        (current-stats (default-to {
            total-campaigns: u0,
            active-campaigns: u0,
            total-redemptions: u0,
            total-rewards-given: u0,
            customer-satisfaction: u0
        } (map-get? business-campaign-stats business)))
    )
        ;; Validation
        (asserts! (and (>= token-cost MIN-REWARD-AMOUNT) 
                      (<= token-cost MAX-REWARD-AMOUNT)) ERR-INVALID-AMOUNT)
        (asserts! (> reward-value u0) ERR-INVALID-AMOUNT)
        (asserts! (> max-redemptions u0) ERR-INVALID-AMOUNT)
        (asserts! (and (> duration u0) (<= duration MAX-CAMPAIGN-DURATION)) ERR-INVALID-AMOUNT)
        (asserts! (< (get active-campaigns current-stats) MAX-CAMPAIGNS-PER-BUSINESS) ERR-INVALID-AMOUNT)
        
        ;; Create campaign
        (map-set reward-campaigns campaign-id {
            business: business,
            name: name,
            description: description,
            reward-type: reward-type,
            token-cost: token-cost,
            reward-value: reward-value,
            max-redemptions: max-redemptions,
            current-redemptions: u0,
            start-height: u0,
            end-height: (+ u0 duration),
            is-active: true,
            created-at: u0
        })
        
        ;; Update business stats
        (map-set business-campaign-stats business (merge current-stats {
            total-campaigns: (+ (get total-campaigns current-stats) u1),
            active-campaigns: (+ (get active-campaigns current-stats) u1)
        }))
        
        (var-set campaign-counter (+ campaign-id u1))
        (ok campaign-id)
    )
)

(define-public (toggle-campaign-status (campaign-id uint))
    (let (
        (campaign (unwrap! (map-get? reward-campaigns campaign-id) ERR-CAMPAIGN-NOT-FOUND))
        (business (get business campaign))
        (current-stats (unwrap! (map-get? business-campaign-stats business) ERR-BUSINESS-NOT-FOUND))
    )
        (asserts! (is-eq tx-sender business) ERR-NOT-AUTHORIZED)
        
        (let ((new-status (not (get is-active campaign))))
            (map-set reward-campaigns campaign-id (merge campaign {
                is-active: new-status
            }))
            
            ;; Update active campaign count
            (map-set business-campaign-stats business (merge current-stats {
                active-campaigns: (if new-status
                                    (+ (get active-campaigns current-stats) u1)
                                    (- (get active-campaigns current-stats) u1))
            }))
            
            (ok new-status)
        )
    )
)

;; Reward redemption functions
(define-public (redeem-reward (campaign-id uint) (business principal))
    (let (
        (customer tx-sender)
        (campaign (unwrap! (map-get? reward-campaigns campaign-id) ERR-CAMPAIGN-NOT-FOUND))
        (redemption-id (var-get redemption-counter))
        (current-engagement (default-to {
            total-tokens-earned: u0,
            total-tokens-spent: u0,
            total-redemptions: u0,
            favorite-businesses: (list),
            community-level: u1,
            last-activity: u0
        } (map-get? community-engagement customer)))
        (business-stats (default-to {
            total-campaigns: u0,
            active-campaigns: u0,
            total-redemptions: u0,
            total-rewards-given: u0,
            customer-satisfaction: u0
        } (map-get? business-campaign-stats business)))
    )
        ;; Validation
        (asserts! (is-eq (get business campaign) business) ERR-INVALID-REDEMPTION)
        (asserts! (get is-active campaign) ERR-CAMPAIGN-INACTIVE)
        (asserts! (< (get current-redemptions campaign) (get max-redemptions campaign)) ERR-CAMPAIGN-EXPIRED)
        
        ;; Note: In a real implementation, you'd check customer's token balance here
        ;; For this demo, we'll assume the customer has sufficient tokens
        
        ;; Create redemption record
        (map-set customer-redemptions redemption-id {
            customer: customer,
            business: business,
            campaign-id: campaign-id,
            tokens-used: (get token-cost campaign),
            reward-value: (get reward-value campaign),
            redemption-date: u0,
            status: "pending"
        })
        
        ;; Update campaign redemption count
        (map-set reward-campaigns campaign-id (merge campaign {
            current-redemptions: (+ (get current-redemptions campaign) u1)
        }))
        
        ;; Update customer engagement
        (map-set community-engagement customer (merge current-engagement {
            total-tokens-spent: (+ (get total-tokens-spent current-engagement) (get token-cost campaign)),
            total-redemptions: (+ (get total-redemptions current-engagement) u1),
            last-activity: u0
        }))
        
        ;; Update business stats
        (map-set business-campaign-stats business (merge business-stats {
            total-redemptions: (+ (get total-redemptions business-stats) u1),
            total-rewards-given: (+ (get total-rewards-given business-stats) (get reward-value campaign))
        }))
        
        ;; Contribute to community fund
        (let ((community-contribution (/ (* (get token-cost campaign) (var-get community-fund-rate)) u10000)))
            (var-set total-community-fund (+ (var-get total-community-fund) community-contribution))
        )
        
        (var-set redemption-counter (+ redemption-id u1))
        (ok redemption-id)
    )
)

(define-public (complete-redemption (redemption-id uint))
    (let (
        (redemption (unwrap! (map-get? customer-redemptions redemption-id) ERR-REWARD-NOT-FOUND))
        (business (get business redemption))
    )
        (asserts! (is-eq tx-sender business) ERR-NOT-AUTHORIZED)
        
        (map-set customer-redemptions redemption-id (merge redemption {
            status: "completed"
        }))
        
        (ok true)
    )
)

;; Community bonus management
(define-public (create-community-bonus
    (bonus-type (string-ascii 30))
    (description (string-ascii 100))
    (bonus-amount uint)
    (eligibility-criteria uint)
    (max-claims uint)
)
    (let (
        (bonus-id (var-get campaign-counter))
    )
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (asserts! (> bonus-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> max-claims u0) ERR-INVALID-AMOUNT)
        
        (map-set community-bonuses bonus-id {
            bonus-type: bonus-type,
            description: description,
            bonus-amount: bonus-amount,
            eligibility-criteria: eligibility-criteria,
            max-claims: max-claims,
            current-claims: u0,
            is-active: true
        })
        
        (ok bonus-id)
    )
)

(define-public (claim-community-bonus (bonus-id uint))
    (let (
        (customer tx-sender)
        (bonus (unwrap! (map-get? community-bonuses bonus-id) ERR-REWARD-NOT-FOUND))
        (already-claimed (default-to false (map-get? customer-bonus-claims { customer: customer, bonus-id: bonus-id })))
        (current-engagement (default-to {
            total-tokens-earned: u0,
            total-tokens-spent: u0,
            total-redemptions: u0,
            favorite-businesses: (list),
            community-level: u1,
            last-activity: u0
        } (map-get? community-engagement customer)))
    )
        ;; Validation
        (asserts! (not already-claimed) ERR-ALREADY-CLAIMED)
        (asserts! (get is-active bonus) ERR-CAMPAIGN-INACTIVE)
        (asserts! (< (get current-claims bonus) (get max-claims bonus)) ERR-CAMPAIGN-EXPIRED)
        
        ;; Check eligibility (simplified - could be more complex)
        (asserts! (>= (get total-redemptions current-engagement) (get eligibility-criteria bonus)) ERR-NOT-AUTHORIZED)
        
        ;; Mark as claimed
        (map-set customer-bonus-claims { customer: customer, bonus-id: bonus-id } true)
        
        ;; Update bonus claims
        (map-set community-bonuses bonus-id (merge bonus {
            current-claims: (+ (get current-claims bonus) u1)
        }))
        
        ;; Update customer engagement
        (map-set community-engagement customer (merge current-engagement {
            total-tokens-earned: (+ (get total-tokens-earned current-engagement) (get bonus-amount bonus)),
            community-level: (if (< (+ (get community-level current-engagement) u1) u10)
                              (+ (get community-level current-engagement) u1)
                              u10),
            last-activity: u0
        }))
        
        (ok (get bonus-amount bonus))
    )
)

;; Read-only functions
(define-read-only (get-campaign (campaign-id uint))
    (map-get? reward-campaigns campaign-id)
)

(define-read-only (get-redemption (redemption-id uint))
    (map-get? customer-redemptions redemption-id)
)

(define-read-only (get-community-engagement (customer principal))
    (map-get? community-engagement customer)
)

(define-read-only (get-business-campaign-stats (business principal))
    (map-get? business-campaign-stats business)
)

(define-read-only (get-community-bonus (bonus-id uint))
    (map-get? community-bonuses bonus-id)
)

(define-read-only (has-claimed-bonus (customer principal) (bonus-id uint))
    (default-to false (map-get? customer-bonus-claims { customer: customer, bonus-id: bonus-id }))
)

(define-read-only (get-total-community-fund)
    (var-get total-community-fund)
)

(define-read-only (get-campaign-counter)
    (var-get campaign-counter)
)

(define-read-only (get-redemption-counter)
    (var-get redemption-counter)
)

(define-read-only (get-contract-owner)
    (var-get contract-owner)
)

(define-read-only (get-community-fund-rate)
    (var-get community-fund-rate)
)

