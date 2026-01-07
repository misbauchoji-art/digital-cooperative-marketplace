;; Digital Cooperative Marketplace
;; A decentralized platform for local producers to trade directly using community tokens

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-listing-inactive (err u106))
(define-constant err-invalid-commission (err u107))
(define-constant err-insufficient-stock (err u108))
(define-constant err-self-purchase (err u109))
(define-constant err-invalid-status (err u110))

;; Data Variables
(define-data-var total-members uint u0)
(define-data-var total-listings uint u0)
(define-data-var total-transactions uint u0)
(define-data-var commission-pool uint u0)
(define-data-var default-commission-rate uint u250) ;; 2.5% (basis points)
(define-data-var max-commission-rate uint u1000) ;; 10%

;; Data Maps

;; Member registration and profiles
(define-map members
  principal
  {
    member-id: uint,
    is-producer: bool,
    reputation-score: uint,
    total-sales: uint,
    total-purchases: uint,
    commission-rate: uint,
    joined-at: uint,
    active: bool
  }
)

;; Community token balances
(define-map token-balances
  principal
  uint
)

;; Product/service listings
(define-map listings
  uint
  {
    listing-id: uint,
    producer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    price: uint,
    stock-quantity: uint,
    category: (string-ascii 50),
    active: bool,
    created-at: uint,
    updated-at: uint
  }
)

;; Transaction records
(define-map transactions
  uint
  {
    transaction-id: uint,
    listing-id: uint,
    buyer: principal,
    seller: principal,
    quantity: uint,
    total-price: uint,
    commission-paid: uint,
    timestamp: uint,
    status: (string-ascii 20)
  }
)

;; Producer-specific data
(define-map producer-listings
  { producer: principal, listing-id: uint }
  bool
)

;; Member transaction history
(define-map member-transactions
  { member: principal, transaction-id: uint }
  bool
)

;; Read-only functions

(define-read-only (get-member (member principal))
  (map-get? members member)
)

(define-read-only (get-token-balance (account principal))
  (default-to u0 (map-get? token-balances account))
)

(define-read-only (get-listing (listing-id uint))
  (map-get? listings listing-id)
)

(define-read-only (get-transaction (transaction-id uint))
  (map-get? transactions transaction-id)
)

(define-read-only (get-commission-pool)
  (ok (var-get commission-pool))
)

(define-read-only (get-total-members)
  (ok (var-get total-members))
)

(define-read-only (get-total-listings)
  (ok (var-get total-listings))
)

(define-read-only (get-total-transactions)
  (ok (var-get total-transactions))
)

(define-read-only (get-default-commission-rate)
  (ok (var-get default-commission-rate))
)

(define-read-only (is-member-registered (member principal))
  (is-some (map-get? members member))
)

(define-read-only (check-if-producer (member principal))
  (match (map-get? members member)
    member-data (ok (get is-producer member-data))
    (ok false)
  )
)

(define-read-only (calculate-commission (price uint) (rate uint))
  (ok (/ (* price rate) u10000))
)

(define-read-only (is-listing-active (listing-id uint))
  (match (map-get? listings listing-id)
    listing-data (ok (get active listing-data))
    (ok false)
  )
)

;; Private functions

(define-public (mint-tokens-internal (recipient principal) (amount uint))
  (let
    (
      (current-balance (get-token-balance recipient))
      (new-balance (+ current-balance amount))
    )
    (begin
      (map-set token-balances recipient new-balance)
      (ok new-balance)
    )
  )
)

(define-public (transfer-tokens-internal (sender principal) (recipient principal) (amount uint))
  (let
    (
      (sender-balance (get-token-balance sender))
      (recipient-balance (get-token-balance recipient))
    )
    (begin
      (asserts! (>= sender-balance amount) err-insufficient-balance)
      (map-set token-balances sender (- sender-balance amount))
      (map-set token-balances recipient (+ recipient-balance amount))
      (ok true)
    )
  )
)

(define-public (add-to-commission-pool-internal (amount uint))
  (begin
    (var-set commission-pool (+ (var-get commission-pool) amount))
    (ok true)
  )
)

;; Public functions

;; Register a new member
(define-public (register-member (is-producer bool) (initial-tokens uint))
  (let
    (
      (member-id (+ (var-get total-members) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (is-member-registered tx-sender)) err-already-exists)
    (asserts! (> initial-tokens u0) err-invalid-amount)
    
    (map-set members tx-sender {
      member-id: member-id,
      is-producer: is-producer,
      reputation-score: u100,
      total-sales: u0,
      total-purchases: u0,
      commission-rate: (var-get default-commission-rate),
      joined-at: current-block,
      active: true
    })
    
    (unwrap-panic (mint-tokens-internal tx-sender initial-tokens))
    (var-set total-members member-id)
    (ok member-id)
  )
)

;; Update member profile
(define-public (update-member-status (active bool))
  (let
    (
      (member-data (unwrap! (map-get? members tx-sender) err-not-found))
    )
    (map-set members tx-sender (merge member-data { active: active }))
    (ok true)
  )
)

;; Set custom commission rate for producer
(define-public (set-commission-rate (rate uint))
  (let
    (
      (member-data (unwrap! (map-get? members tx-sender) err-not-found))
    )
    (asserts! (get is-producer member-data) err-unauthorized)
    (asserts! (<= rate (var-get max-commission-rate)) err-invalid-commission)
    
    (map-set members tx-sender (merge member-data { commission-rate: rate }))
    (ok true)
  )
)

;; Create a new listing
(define-public (create-listing 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (price uint)
    (stock-quantity uint)
    (category (string-ascii 50))
  )
  (let
    (
      (listing-id (+ (var-get total-listings) u1))
      (member-data (unwrap! (map-get? members tx-sender) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (get is-producer member-data) err-unauthorized)
    (asserts! (get active member-data) err-unauthorized)
    (asserts! (> price u0) err-invalid-amount)
    (asserts! (> stock-quantity u0) err-invalid-amount)
    
    (map-set listings listing-id {
      listing-id: listing-id,
      producer: tx-sender,
      title: title,
      description: description,
      price: price,
      stock-quantity: stock-quantity,
      category: category,
      active: true,
      created-at: current-block,
      updated-at: current-block
    })
    
    (map-set producer-listings { producer: tx-sender, listing-id: listing-id } true)
    (var-set total-listings listing-id)
    (ok listing-id)
  )
)

;; Update listing details
(define-public (update-listing
    (listing-id uint)
    (price uint)
    (stock-quantity uint)
    (active bool)
  )
  (let
    (
      (listing-data (unwrap! (map-get? listings listing-id) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (is-eq tx-sender (get producer listing-data)) err-unauthorized)
    (asserts! (> price u0) err-invalid-amount)
    
    (map-set listings listing-id (merge listing-data {
      price: price,
      stock-quantity: stock-quantity,
      active: active,
      updated-at: current-block
    }))
    (ok true)
  )
)

;; Deactivate a listing
(define-public (deactivate-listing (listing-id uint))
  (let
    (
      (listing-data (unwrap! (map-get? listings listing-id) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (is-eq tx-sender (get producer listing-data)) err-unauthorized)
    
    (map-set listings listing-id (merge listing-data {
      active: false,
      updated-at: current-block
    }))
    (ok true)
  )
)

;; Purchase a product/service
(define-public (purchase-listing (listing-id uint) (quantity uint))
  (let
    (
      (listing-data (unwrap! (map-get? listings listing-id) err-not-found))
      (buyer-data (unwrap! (map-get? members tx-sender) err-not-found))
      (seller-data (unwrap! (map-get? members (get producer listing-data)) err-not-found))
      (transaction-id (+ (var-get total-transactions) u1))
      (unit-price (get price listing-data))
      (total-price (* unit-price quantity))
      (commission-rate (get commission-rate seller-data))
      (commission-amount (unwrap! (calculate-commission total-price commission-rate) err-invalid-amount))
      (seller-amount (- total-price commission-amount))
      (current-block stacks-block-height)
    )
    ;; Validations
    (asserts! (get active listing-data) err-listing-inactive)
    (asserts! (not (is-eq tx-sender (get producer listing-data))) err-self-purchase)
    (asserts! (> quantity u0) err-invalid-amount)
    (asserts! (>= (get stock-quantity listing-data) quantity) err-insufficient-stock)
    (asserts! (>= (get-token-balance tx-sender) total-price) err-insufficient-balance)
    
    ;; Transfer tokens
    (unwrap-panic (transfer-tokens-internal tx-sender (get producer listing-data) seller-amount))
    (unwrap-panic (transfer-tokens-internal tx-sender contract-owner commission-amount))
    (unwrap-panic (add-to-commission-pool-internal commission-amount))
    
    ;; Update stock
    (map-set listings listing-id (merge listing-data {
      stock-quantity: (- (get stock-quantity listing-data) quantity),
      updated-at: current-block
    }))
    
    ;; Record transaction
    (map-set transactions transaction-id {
      transaction-id: transaction-id,
      listing-id: listing-id,
      buyer: tx-sender,
      seller: (get producer listing-data),
      quantity: quantity,
      total-price: total-price,
      commission-paid: commission-amount,
      timestamp: current-block,
      status: "completed"
    })
    
    (map-set member-transactions { member: tx-sender, transaction-id: transaction-id } true)
    (map-set member-transactions { member: (get producer listing-data), transaction-id: transaction-id } true)
    
    ;; Update member statistics
    (map-set members tx-sender (merge buyer-data {
      total-purchases: (+ (get total-purchases buyer-data) u1)
    }))
    
    (map-set members (get producer listing-data) (merge seller-data {
      total-sales: (+ (get total-sales seller-data) u1),
      reputation-score: (+ (get reputation-score seller-data) u1)
    }))
    
    (var-set total-transactions transaction-id)
    (ok transaction-id)
  )
)

;; Add tokens to account (for testing/initial distribution)
(define-public (mint-community-tokens (amount uint))
  (begin
    (asserts! (is-member-registered tx-sender) err-not-found)
    (asserts! (> amount u0) err-invalid-amount)
    (mint-tokens-internal tx-sender amount)
  )
)

;; Transfer tokens between members
(define-public (transfer-community-tokens (recipient principal) (amount uint))
  (begin
    (asserts! (is-member-registered tx-sender) err-not-found)
    (asserts! (is-member-registered recipient) err-not-found)
    (asserts! (> amount u0) err-invalid-amount)
    (transfer-tokens-internal tx-sender recipient amount)
  )
)

;; Update reputation score (simplified version)
(define-public (update-reputation (member principal) (score-change int))
  (let
    (
      (member-data (unwrap! (map-get? members member) err-not-found))
      (current-score (get reputation-score member-data))
      (new-score (if (> score-change 0)
                    (+ current-score (to-uint score-change))
                    (if (>= current-score (to-uint (* score-change -1)))
                        (- current-score (to-uint (* score-change -1)))
                        u0)))
    )
    (asserts! (is-member-registered tx-sender) err-not-found)
    (map-set members member (merge member-data { reputation-score: new-score }))
    (ok new-score)
  )
)

;; Administrative functions

(define-public (set-default-commission-rate (rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= rate (var-get max-commission-rate)) err-invalid-commission)
    (var-set default-commission-rate rate)
    (ok true)
  )
)

(define-public (set-max-commission-rate (rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= rate u10000) err-invalid-commission)
    (var-set max-commission-rate rate)
    (ok true)
  )
)

(define-public (withdraw-commission-pool (amount uint))
  (let
    (
      (pool-balance (var-get commission-pool))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount pool-balance) err-insufficient-balance)
    (var-set commission-pool (- pool-balance amount))
    (ok true)
  )
)

;; title: cooperative-marketplace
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

