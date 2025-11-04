;; agenda-evaporator
;; A smart contract that manages meeting agendas with temporal decay mechanics
;; Action items automatically dissolve as meetings approach their end time

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-time (err u103))
(define-constant err-meeting-ended (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-status (err u106))

;; Data Variables
(define-data-var meeting-counter uint u0)
(define-data-var action-item-counter uint u0)
(define-data-var evaporation-threshold uint u300) ;; 5 minutes in seconds

;; Meeting status types
(define-constant status-scheduled u1)
(define-constant status-active u2)
(define-constant status-ended u3)
(define-constant status-evaporated u4)

;; Data Maps
(define-map meetings
  { meeting-id: uint }
  {
    organizer: principal,
    title: (string-ascii 100),
    start-time: uint,
    end-time: uint,
    status: uint,
    entropy-score: uint,
    created-at: uint
  }
)

(define-map action-items
  { action-id: uint }
  {
    meeting-id: uint,
    description: (string-ascii 200),
    assigned-to: principal,
    created-at: uint,
    evaporated: bool,
    evaporation-time: (optional uint),
    priority: uint
  }
)

(define-map meeting-action-count
  { meeting-id: uint }
  { count: uint, evaporated-count: uint }
)

(define-map user-meetings
  { user: principal, meeting-id: uint }
  { role: (string-ascii 20) }
)

;; Read-only functions
(define-read-only (get-meeting (meeting-id uint))
  (map-get? meetings { meeting-id: meeting-id })
)

(define-read-only (get-action-item (action-id uint))
  (map-get? action-items { action-id: action-id })
)

(define-read-only (get-meeting-stats (meeting-id uint))
  (map-get? meeting-action-count { meeting-id: meeting-id })
)

(define-read-only (get-evaporation-threshold)
  (ok (var-get evaporation-threshold))
)

(define-read-only (calculate-entropy-score (meeting-id uint))
  (let
    (
      (stats (default-to { count: u0, evaporated-count: u0 }
                (map-get? meeting-action-count { meeting-id: meeting-id })))
    )
    (ok (get evaporated-count stats))
  )
)

(define-read-only (should-evaporate (meeting-id uint) (current-time uint))
  (match (map-get? meetings { meeting-id: meeting-id })
    meeting-data
      (let
        (
          (time-until-end (if (> (get end-time meeting-data) current-time)
                              (- (get end-time meeting-data) current-time)
                              u0))
        )
        (ok (<= time-until-end (var-get evaporation-threshold)))
      )
    (err err-not-found)
  )
)

(define-read-only (get-meeting-counter)
  (ok (var-get meeting-counter))
)

(define-read-only (get-action-counter)
  (ok (var-get action-item-counter))
)

;; Public functions
(define-public (create-meeting (title (string-ascii 100)) (start-time uint) (end-time uint))
  (let
    (
      (new-meeting-id (+ (var-get meeting-counter) u1))
    )
    (asserts! (> end-time start-time) err-invalid-time)
    (asserts! (> start-time burn-block-height) err-invalid-time)
    
    (map-set meetings
      { meeting-id: new-meeting-id }
      {
        organizer: tx-sender,
        title: title,
        start-time: start-time,
        end-time: end-time,
        status: status-scheduled,
        entropy-score: u0,
        created-at: burn-block-height
      }
    )
    
    (map-set meeting-action-count
      { meeting-id: new-meeting-id }
      { count: u0, evaporated-count: u0 }
    )
    
    (map-set user-meetings
      { user: tx-sender, meeting-id: new-meeting-id }
      { role: "organizer" }
    )
    
    (var-set meeting-counter new-meeting-id)
    (ok new-meeting-id)
  )
)

(define-public (add-action-item (meeting-id uint) (description (string-ascii 200)) (assigned-to principal) (priority uint))
  (let
    (
      (new-action-id (+ (var-get action-item-counter) u1))
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (stats (default-to { count: u0, evaporated-count: u0 }
               (map-get? meeting-action-count { meeting-id: meeting-id })))
    )
    (asserts! (is-eq (get organizer meeting) tx-sender) err-unauthorized)
    (asserts! (not (is-eq (get status meeting) status-ended)) err-meeting-ended)
    
    (map-set action-items
      { action-id: new-action-id }
      {
        meeting-id: meeting-id,
        description: description,
        assigned-to: assigned-to,
        created-at: burn-block-height,
        evaporated: false,
        evaporation-time: none,
        priority: priority
      }
    )
    
    (map-set meeting-action-count
      { meeting-id: meeting-id }
      { count: (+ (get count stats) u1), evaporated-count: (get evaporated-count stats) }
    )
    
    (var-set action-item-counter new-action-id)
    (ok new-action-id)
  )
)

(define-public (evaporate-action-item (action-id uint))
  (let
    (
      (action (unwrap! (map-get? action-items { action-id: action-id }) err-not-found))
      (meeting (unwrap! (map-get? meetings { meeting-id: (get meeting-id action) }) err-not-found))
      (stats (unwrap! (map-get? meeting-action-count { meeting-id: (get meeting-id action) }) err-not-found))
      (should-evap (unwrap! (should-evaporate (get meeting-id action) burn-block-height) err-invalid-time))
    )
    (asserts! should-evap err-invalid-time)
    (asserts! (not (get evaporated action)) err-invalid-status)
    
    (map-set action-items
      { action-id: action-id }
      (merge action { evaporated: true, evaporation-time: (some burn-block-height) })
    )
    
    (map-set meeting-action-count
      { meeting-id: (get meeting-id action) }
      { count: (get count stats), evaporated-count: (+ (get evaporated-count stats) u1) }
    )
    
    (map-set meetings
      { meeting-id: (get meeting-id action) }
      (merge meeting { entropy-score: (+ (get entropy-score meeting) u1) })
    )
    
    (ok true)
  )
)

(define-public (end-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
    )
    (asserts! (is-eq (get organizer meeting) tx-sender) err-unauthorized)
    (asserts! (>= burn-block-height (get end-time meeting)) err-invalid-time)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting { status: status-ended })
    )
    
    (ok true)
  )
)

(define-public (update-evaporation-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set evaporation-threshold new-threshold)
    (ok true)
  )
)

(define-public (bulk-evaporate-meeting (meeting-id uint))
  (let
    (
      (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
      (should-evap (unwrap! (should-evaporate meeting-id burn-block-height) err-invalid-time))
    )
    (asserts! should-evap err-invalid-time)
    (asserts! (is-eq (get organizer meeting) tx-sender) err-unauthorized)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting { status: status-evaporated })
    )
    
    (ok true)
  )
)

;; title: agenda-evaporator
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

