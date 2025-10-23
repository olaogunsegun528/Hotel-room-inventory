;; Occupancy Rate Optimizer Smart Contract
;; Sets prices dynamically based on demand forecasts, manages room inventory,
;; prevents overbooking, and coordinates with booking partners

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_HOTEL_NOT_FOUND (err u101))
(define-constant ERR_ROOM_TYPE_NOT_FOUND (err u102))
(define-constant ERR_INVALID_PRICE (err u103))
(define-constant ERR_INSUFFICIENT_ROOMS (err u104))
(define-constant ERR_BOOKING_NOT_FOUND (err u105))
(define-constant ERR_INVALID_DATES (err u106))
(define-constant ERR_ALREADY_CHECKED_IN (err u107))
(define-constant ERR_ALREADY_CHECKED_OUT (err u108))
(define-constant ERR_INVALID_MULTIPLIER (err u109))
(define-constant ERR_HOTEL_EXISTS (err u110))

;; Booking Status
(define-constant STATUS_PENDING u0)
(define-constant STATUS_CONFIRMED u1)
(define-constant STATUS_CHECKED_IN u2)
(define-constant STATUS_CHECKED_OUT u3)
(define-constant STATUS_CANCELLED u4)

;; Data Variables
(define-data-var hotel-nonce uint u0)
(define-data-var booking-nonce uint u0)
(define-data-var min-price-multiplier uint u50) ;; 50% of base
(define-data-var max-price-multiplier uint u300) ;; 300% of base

;; Data Maps
(define-map hotels
  { hotel-id: uint }
  {
    name: (string-ascii 100),
    owner: principal,
    total-rooms: uint,
    occupied-rooms: uint,
    revenue: uint,
    is-active: bool
  }
)

(define-map room-types
  { hotel-id: uint, room-type-id: uint }
  {
    name: (string-ascii 50),
    base-price: uint,
    current-price: uint,
    total-rooms: uint,
    available-rooms: uint,
    amenities: (string-ascii 200)
  }
)

(define-map room-type-count
  { hotel-id: uint }
  { count: uint }
)

(define-map bookings
  { booking-id: uint }
  {
    hotel-id: uint,
    room-type-id: uint,
    guest: principal,
    check-in-date: uint,
    check-out-date: uint,
    num-rooms: uint,
    total-price: uint,
    status: uint,
    created-at: uint
  }
)

(define-map pricing-rules
  { hotel-id: uint }
  {
    low-occupancy-threshold: uint,
    high-occupancy-threshold: uint,
    low-occupancy-multiplier: uint,
    high-occupancy-multiplier: uint,
    weekend-multiplier: uint
  }
)

(define-map booking-partners
  { hotel-id: uint, partner: principal }
  {
    commission-rate: uint,
    total-bookings: uint,
    total-revenue: uint,
    is-active: bool
  }
)

(define-map hotel-stats
  { hotel-id: uint }
  {
    total-bookings: uint,
    total-revenue: uint,
    total-nights-sold: uint,
    average-occupancy: uint
  }
)

;; Private Functions

(define-private (calculate-occupancy-rate (hotel-id uint))
  (let
    (
      (hotel (unwrap! (map-get? hotels { hotel-id: hotel-id }) (err u0)))
    )
    (if (> (get total-rooms hotel) u0)
      (ok (/ (* (get occupied-rooms hotel) u100) (get total-rooms hotel)))
      (ok u0)
    )
  )
)

(define-private (calculate-dynamic-price (hotel-id uint) (base-price uint))
  (let
    (
      (occupancy (unwrap! (calculate-occupancy-rate hotel-id) base-price))
      (rules (default-to
        { low-occupancy-threshold: u30, high-occupancy-threshold: u80,
          low-occupancy-multiplier: u80, high-occupancy-multiplier: u150,
          weekend-multiplier: u120 }
        (map-get? pricing-rules { hotel-id: hotel-id })
      ))
    )
    (if (< occupancy (get low-occupancy-threshold rules))
      (/ (* base-price (get low-occupancy-multiplier rules)) u100)
      (if (> occupancy (get high-occupancy-threshold rules))
        (/ (* base-price (get high-occupancy-multiplier rules)) u100)
        base-price
      )
    )
  )
)

(define-private (calculate-nights (check-in-date uint) (check-out-date uint))
  (if (> check-out-date check-in-date)
    (- check-out-date check-in-date)
    u1
  )
)

;; Public Functions

;; Register a new hotel
(define-public (register-hotel (name (string-ascii 100)) (total-rooms uint))
  (let
    (
      (hotel-id (+ (var-get hotel-nonce) u1))
    )
    (asserts! (> total-rooms u0) ERR_INVALID_PRICE)
    
    (map-set hotels
      { hotel-id: hotel-id }
      {
        name: name,
        owner: tx-sender,
        total-rooms: total-rooms,
        occupied-rooms: u0,
        revenue: u0,
        is-active: true
      }
    )
    
    (map-set room-type-count
      { hotel-id: hotel-id }
      { count: u0 }
    )
    
    (map-set hotel-stats
      { hotel-id: hotel-id }
      {
        total-bookings: u0,
        total-revenue: u0,
        total-nights-sold: u0,
        average-occupancy: u0
      }
    )
    
    ;; Set default pricing rules
    (map-set pricing-rules
      { hotel-id: hotel-id }
      {
        low-occupancy-threshold: u30,
        high-occupancy-threshold: u80,
        low-occupancy-multiplier: u80,
        high-occupancy-multiplier: u150,
        weekend-multiplier: u120
      }
    )
    
    (var-set hotel-nonce hotel-id)
    (ok hotel-id)
  )
)

;; Add a room type to a hotel
(define-public (add-room-type
  (hotel-id uint)
  (name (string-ascii 50))
  (base-price uint)
  (total-rooms uint)
  (amenities (string-ascii 200))
)
  (let
    (
      (hotel (unwrap! (map-get? hotels { hotel-id: hotel-id }) ERR_HOTEL_NOT_FOUND))
      (count-data (unwrap! (map-get? room-type-count { hotel-id: hotel-id }) ERR_HOTEL_NOT_FOUND))
      (room-type-id (+ (get count count-data) u1))
    )
    (asserts! (is-eq tx-sender (get owner hotel)) ERR_UNAUTHORIZED)
    (asserts! (> base-price u0) ERR_INVALID_PRICE)
    (asserts! (> total-rooms u0) ERR_INVALID_PRICE)
    
    (map-set room-types
      { hotel-id: hotel-id, room-type-id: room-type-id }
      {
        name: name,
        base-price: base-price,
        current-price: base-price,
        total-rooms: total-rooms,
        available-rooms: total-rooms,
        amenities: amenities
      }
    )
    
    (map-set room-type-count
      { hotel-id: hotel-id }
      { count: room-type-id }
    )
    
    (ok room-type-id)
  )
)

;; Update pricing rules
(define-public (update-pricing-rules
  (hotel-id uint)
  (low-threshold uint)
  (high-threshold uint)
  (low-multiplier uint)
  (high-multiplier uint)
  (weekend-multiplier uint)
)
  (let
    (
      (hotel (unwrap! (map-get? hotels { hotel-id: hotel-id }) ERR_HOTEL_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner hotel)) ERR_UNAUTHORIZED)
    (asserts! (< low-threshold high-threshold) ERR_INVALID_PRICE)
    (asserts! (and 
      (>= low-multiplier (var-get min-price-multiplier))
      (<= high-multiplier (var-get max-price-multiplier))
    ) ERR_INVALID_MULTIPLIER)
    
    (map-set pricing-rules
      { hotel-id: hotel-id }
      {
        low-occupancy-threshold: low-threshold,
        high-occupancy-threshold: high-threshold,
        low-occupancy-multiplier: low-multiplier,
        high-occupancy-multiplier: high-multiplier,
        weekend-multiplier: weekend-multiplier
      }
    )
    
    (ok true)
  )
)

;; Update room prices based on occupancy
(define-public (update-dynamic-pricing (hotel-id uint) (room-type-id uint))
  (let
    (
      (hotel (unwrap! (map-get? hotels { hotel-id: hotel-id }) ERR_HOTEL_NOT_FOUND))
      (room-type (unwrap! (map-get? room-types { hotel-id: hotel-id, room-type-id: room-type-id }) ERR_ROOM_TYPE_NOT_FOUND))
      (new-price (calculate-dynamic-price hotel-id (get base-price room-type)))
    )
    (asserts! (is-eq tx-sender (get owner hotel)) ERR_UNAUTHORIZED)
    
    (map-set room-types
      { hotel-id: hotel-id, room-type-id: room-type-id }
      (merge room-type { current-price: new-price })
    )
    
    (ok new-price)
  )
)

;; Create a booking
(define-public (create-booking
  (hotel-id uint)
  (room-type-id uint)
  (check-in-date uint)
  (check-out-date uint)
  (num-rooms uint)
)
  (let
    (
      (booking-id (+ (var-get booking-nonce) u1))
      (hotel (unwrap! (map-get? hotels { hotel-id: hotel-id }) ERR_HOTEL_NOT_FOUND))
      (room-type (unwrap! (map-get? room-types { hotel-id: hotel-id, room-type-id: room-type-id }) ERR_ROOM_TYPE_NOT_FOUND))
      (nights (calculate-nights check-in-date check-out-date))
      (total-price (* (* (get current-price room-type) nights) num-rooms))
      (hotel-stats-data (unwrap! (map-get? hotel-stats { hotel-id: hotel-id }) ERR_HOTEL_NOT_FOUND))
    )
    (asserts! (> check-out-date check-in-date) ERR_INVALID_DATES)
    (asserts! (>= (get available-rooms room-type) num-rooms) ERR_INSUFFICIENT_ROOMS)
    (asserts! (> num-rooms u0) ERR_INVALID_PRICE)
    
    ;; Create booking
    (map-set bookings
      { booking-id: booking-id }
      {
        hotel-id: hotel-id,
        room-type-id: room-type-id,
        guest: tx-sender,
        check-in-date: check-in-date,
        check-out-date: check-out-date,
        num-rooms: num-rooms,
        total-price: total-price,
        status: STATUS_CONFIRMED,
        created-at: stacks-block-height
      }
    )
    
    ;; Update room availability
    (map-set room-types
      { hotel-id: hotel-id, room-type-id: room-type-id }
      (merge room-type { available-rooms: (- (get available-rooms room-type) num-rooms) })
    )
    
    ;; Update hotel occupancy
    (map-set hotels
      { hotel-id: hotel-id }
      (merge hotel { occupied-rooms: (+ (get occupied-rooms hotel) num-rooms) })
    )
    
    ;; Update hotel stats
    (map-set hotel-stats
      { hotel-id: hotel-id }
      {
        total-bookings: (+ (get total-bookings hotel-stats-data) u1),
        total-revenue: (+ (get total-revenue hotel-stats-data) total-price),
        total-nights-sold: (+ (get total-nights-sold hotel-stats-data) (* nights num-rooms)),
        average-occupancy: (get average-occupancy hotel-stats-data)
      }
    )
    
    (var-set booking-nonce booking-id)
    (ok booking-id)
  )
)

;; Check in a booking
(define-public (check-in (booking-id uint))
  (let
    (
      (booking (unwrap! (map-get? bookings { booking-id: booking-id }) ERR_BOOKING_NOT_FOUND))
      (hotel (unwrap! (map-get? hotels { hotel-id: (get hotel-id booking) }) ERR_HOTEL_NOT_FOUND))
    )
    (asserts! (or
      (is-eq tx-sender (get guest booking))
      (is-eq tx-sender (get owner hotel))
    ) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status booking) STATUS_CONFIRMED) ERR_ALREADY_CHECKED_IN)
    
    (map-set bookings
      { booking-id: booking-id }
      (merge booking { status: STATUS_CHECKED_IN })
    )
    
    (ok true)
  )
)

;; Check out a booking
(define-public (check-out (booking-id uint))
  (let
    (
      (booking (unwrap! (map-get? bookings { booking-id: booking-id }) ERR_BOOKING_NOT_FOUND))
      (hotel (unwrap! (map-get? hotels { hotel-id: (get hotel-id booking) }) ERR_HOTEL_NOT_FOUND))
      (room-type (unwrap! (map-get? room-types { hotel-id: (get hotel-id booking), room-type-id: (get room-type-id booking) }) ERR_ROOM_TYPE_NOT_FOUND))
    )
    (asserts! (or
      (is-eq tx-sender (get guest booking))
      (is-eq tx-sender (get owner hotel))
    ) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status booking) STATUS_CHECKED_IN) ERR_ALREADY_CHECKED_OUT)
    
    ;; Update booking status
    (map-set bookings
      { booking-id: booking-id }
      (merge booking { status: STATUS_CHECKED_OUT })
    )
    
    ;; Release rooms
    (map-set room-types
      { hotel-id: (get hotel-id booking), room-type-id: (get room-type-id booking) }
      (merge room-type { available-rooms: (+ (get available-rooms room-type) (get num-rooms booking)) })
    )
    
    ;; Update hotel occupancy
    (map-set hotels
      { hotel-id: (get hotel-id booking) }
      (merge hotel { 
        occupied-rooms: (- (get occupied-rooms hotel) (get num-rooms booking)),
        revenue: (+ (get revenue hotel) (get total-price booking))
      })
    )
    
    (ok true)
  )
)

;; Cancel a booking
(define-public (cancel-booking (booking-id uint))
  (let
    (
      (booking (unwrap! (map-get? bookings { booking-id: booking-id }) ERR_BOOKING_NOT_FOUND))
      (hotel (unwrap! (map-get? hotels { hotel-id: (get hotel-id booking) }) ERR_HOTEL_NOT_FOUND))
      (room-type (unwrap! (map-get? room-types { hotel-id: (get hotel-id booking), room-type-id: (get room-type-id booking) }) ERR_ROOM_TYPE_NOT_FOUND))
    )
    (asserts! (or
      (is-eq tx-sender (get guest booking))
      (is-eq tx-sender (get owner hotel))
    ) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status booking) STATUS_CONFIRMED) ERR_ALREADY_CHECKED_IN)
    
    ;; Update booking status
    (map-set bookings
      { booking-id: booking-id }
      (merge booking { status: STATUS_CANCELLED })
    )
    
    ;; Release rooms
    (map-set room-types
      { hotel-id: (get hotel-id booking), room-type-id: (get room-type-id booking) }
      (merge room-type { available-rooms: (+ (get available-rooms room-type) (get num-rooms booking)) })
    )
    
    ;; Update hotel occupancy
    (map-set hotels
      { hotel-id: (get hotel-id booking) }
      (merge hotel { occupied-rooms: (- (get occupied-rooms hotel) (get num-rooms booking)) })
    )
    
    (ok true)
  )
)

;; Add booking partner
(define-public (add-booking-partner (hotel-id uint) (partner principal) (commission-rate uint))
  (let
    (
      (hotel (unwrap! (map-get? hotels { hotel-id: hotel-id }) ERR_HOTEL_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner hotel)) ERR_UNAUTHORIZED)
    (asserts! (<= commission-rate u50) ERR_INVALID_PRICE) ;; Max 50% commission
    
    (map-set booking-partners
      { hotel-id: hotel-id, partner: partner }
      {
        commission-rate: commission-rate,
        total-bookings: u0,
        total-revenue: u0,
        is-active: true
      }
    )
    
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-hotel (hotel-id uint))
  (map-get? hotels { hotel-id: hotel-id })
)

(define-read-only (get-room-type (hotel-id uint) (room-type-id uint))
  (map-get? room-types { hotel-id: hotel-id, room-type-id: room-type-id })
)

(define-read-only (get-booking (booking-id uint))
  (map-get? bookings { booking-id: booking-id })
)

(define-read-only (get-pricing-rules (hotel-id uint))
  (map-get? pricing-rules { hotel-id: hotel-id })
)

(define-read-only (get-hotel-stats (hotel-id uint))
  (map-get? hotel-stats { hotel-id: hotel-id })
)

(define-read-only (get-occupancy-rate (hotel-id uint))
  (calculate-occupancy-rate hotel-id)
)

(define-read-only (get-booking-partner (hotel-id uint) (partner principal))
  (map-get? booking-partners { hotel-id: hotel-id, partner: partner })
)

(define-read-only (get-hotel-count)
  (var-get hotel-nonce)
)

(define-read-only (get-booking-count)
  (var-get booking-nonce)
)

;; title: occupancy-rate-optimizer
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

