;; LockBox: Vote-Escrowed Token Power System

;; Errors
(define-constant ERR_UNAUTHORIZED (err u600))
(define-constant ERR_LOCK_NOT_FOUND (err u601))
(define-constant ERR_LOCK_EXISTS (err u602))
(define-constant ERR_LOCK_EXPIRED (err u603))
(define-constant ERR_LOCK_ACTIVE (err u604))
(define-constant ERR_DURATION_TOO_SHORT (err u605))
(define-constant ERR_DURATION_TOO_LONG (err u606))
(define-constant ERR_ZERO_AMOUNT (err u607))
(define-constant ERR_BELOW_MINIMUM (err u608))
(define-constant ERR_ALREADY_WITHDRAWN (err u609))
(define-constant ERR_EXTENSION_TOO_SHORT (err u610))
(define-constant ERR_REWARDS_EMPTY (err u611))

;; Escrow Configuration
(define-constant MIN_LOCK_DURATION u1008)
(define-constant MAX_LOCK_DURATION u105120)
(define-constant MAX_MULTIPLIER u4)
(define-constant BLOCKS_PER_YEAR u52560)
(define-constant MIN_LOCK_AMOUNT u1000000)
(define-constant REWARD_PRECISION u1000000)

;; State
(define-data-var administrator principal tx-sender)
(define-data-var total-locked-stx uint u0)
(define-data-var total-vote-power uint u0)
(define-data-var global-reward-index uint u0)
(define-data-var undistributed-rewards uint u0)
(define-data-var lock-counter uint u0)

(define-map lock-positions
  { locker: principal }
  {
    lock-id: uint,
    locked-amount: uint,
    unlock-block: uint,
    lock-start: uint,
    vote-power: uint,
    reward-debt: uint,
    extra-data: (string-ascii 64),
    withdrawn: bool
  }
)

(define-map power-snapshots
  { locker: principal, snapshot-block: uint }
  { vote-power: uint }
)

(define-map delegations
  { locker: principal }
  { delegate: principal, delegated-at: uint }
)

(define-map delegated-power
  { delegate: principal }
  { total-power: uint }
)

;; Helpers

(define-private (is-admin)
  (is-eq tx-sender (var-get administrator))
)

(define-private (compute-vote-power (amount uint) (lock-duration uint))
  (let (
    (clamped-duration (if (> lock-duration MAX_LOCK_DURATION) MAX_LOCK_DURATION lock-duration))
    (multiplier-numerator (+ u1 (* (- MAX_MULTIPLIER u1) clamped-duration)))
    (multiplier-denominator MAX_LOCK_DURATION)
  )
    (/ (* amount multiplier-numerator) multiplier-denominator)
  )
)

(define-private (pending-rewards (locker principal) (position-vote-power uint) (reward-debt uint))
  (let (
    (accumulated (var-get global-reward-index))
    (power (var-get total-vote-power))
  )
    (if (is-eq power u0)
      u0
      (let ((accrued-per-unit (- accumulated reward-debt)))
        (/ (* position-vote-power accrued-per-unit) REWARD_PRECISION)
      )
    )
  )
)

(define-private (remove-from-total-power (amount uint))
  (let ((current (var-get total-vote-power)))
    (var-set total-vote-power (if (>= current amount) (- current amount) u0))
  )
)

;; Admin Functions

(define-public (deposit-rewards (amount uint))
  (let (
    (power (var-get total-vote-power))
  )
    (asserts! (> amount u0) ERR_ZERO_AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (if (> power u0)
      (var-set global-reward-index
        (+ (var-get global-reward-index) (/ (* amount REWARD_PRECISION) power)))
      (var-set undistributed-rewards (+ (var-get undistributed-rewards) amount))
    )
    (ok true)
  )
)

(define-public (flush-undistributed-rewards)
  (let (
    (power (var-get total-vote-power))
    (undistributed (var-get undistributed-rewards))
  )
    (asserts! (is-admin) ERR_UNAUTHORIZED)
    (asserts! (> undistributed u0) ERR_REWARDS_EMPTY)
    (asserts! (> power u0) ERR_REWARDS_EMPTY)
    (var-set global-reward-index
      (+ (var-get global-reward-index) (/ (* undistributed REWARD_PRECISION) power)))
    (var-set undistributed-rewards u0)
    (ok true)
  )
)

(define-public (transfer-admin (new-admin principal))
  (begin
    (asserts! (is-admin) ERR_UNAUTHORIZED)
    (var-set administrator new-admin)
    (ok true)
  )
)

;; Core Lock Functions

(define-public (create-lock (amount uint) (lock-duration uint) (memo (string-ascii 64)))
  (let (
    (new-lock-id (+ (var-get lock-counter) u1))
    (unlock-at (+ block-height lock-duration))
    (vote-power (compute-vote-power amount lock-duration))
  )
    (asserts! (is-none (map-get? lock-positions { locker: tx-sender })) ERR_LOCK_EXISTS)
    (asserts! (>= amount MIN_LOCK_AMOUNT) ERR_BELOW_MINIMUM)
    (asserts! (>= lock-duration MIN_LOCK_DURATION) ERR_DURATION_TOO_SHORT)
    (asserts! (<= lock-duration MAX_LOCK_DURATION) ERR_DURATION_TOO_LONG)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set lock-positions
      { locker: tx-sender }
      {
        lock-id: new-lock-id,
        locked-amount: amount,
        unlock-block: unlock-at,
        lock-start: block-height,
        vote-power: vote-power,
        reward-debt: (var-get global-reward-index),
        extra-data: memo,
        withdrawn: false
      }
    )
    (map-set power-snapshots { locker: tx-sender, snapshot-block: block-height } { vote-power: vote-power })
    (var-set total-locked-stx (+ (var-get total-locked-stx) amount))
    (var-set total-vote-power (+ (var-get total-vote-power) vote-power))
    (var-set lock-counter new-lock-id)
    (ok { lock-id: new-lock-id, vote-power: vote-power, unlock-block: unlock-at })
  )
)

(define-public (increase-lock-amount (additional-amount uint))
  (let (
    (position (unwrap! (map-get? lock-positions { locker: tx-sender }) ERR_LOCK_NOT_FOUND))
  )
    (asserts! (not (get withdrawn position)) ERR_ALREADY_WITHDRAWN)
    (asserts! (> (get unlock-block position) block-height) ERR_LOCK_EXPIRED)
    (asserts! (>= additional-amount MIN_LOCK_AMOUNT) ERR_BELOW_MINIMUM)
    (let (
      (owed (pending-rewards tx-sender (get vote-power position) (get reward-debt position)))
      (new-total (+ (get locked-amount position) additional-amount))
      (remaining-duration (- (get unlock-block position) block-height))
      (new-power (compute-vote-power new-total remaining-duration))
      (old-power (get vote-power position))
    )
      (try! (stx-transfer? additional-amount tx-sender (as-contract tx-sender)))
      (if (> owed u0)
        (try! (as-contract (stx-transfer? owed tx-sender tx-sender)))
        true
      )
      (remove-from-total-power old-power)
      (var-set total-vote-power (+ (var-get total-vote-power) new-power))
      (var-set total-locked-stx (+ (var-get total-locked-stx) additional-amount))
      (map-set lock-positions
        { locker: tx-sender }
        (merge position {
          locked-amount: new-total,
          vote-power: new-power,
          reward-debt: (var-get global-reward-index)
        })
      )
      (ok new-power)
    )
  )
)

(define-public (extend-lock (additional-blocks uint))
  (let (
    (position (unwrap! (map-get? lock-positions { locker: tx-sender }) ERR_LOCK_NOT_FOUND))
  )
    (asserts! (not (get withdrawn position)) ERR_ALREADY_WITHDRAWN)
    (asserts! (> (get unlock-block position) block-height) ERR_LOCK_EXPIRED)
    (asserts! (>= additional-blocks MIN_LOCK_DURATION) ERR_EXTENSION_TOO_SHORT)
    (let (
      (new-unlock (+ (get unlock-block position) additional-blocks))
      (new-remaining (- new-unlock block-height))
      (new-power (compute-vote-power (get locked-amount position) new-remaining))
      (old-power (get vote-power position))
      (owed (pending-rewards tx-sender old-power (get reward-debt position)))
    )
      (asserts! (<= (- new-unlock block-height) MAX_LOCK_DURATION) ERR_DURATION_TOO_LONG)
      (if (> owed u0)
        (try! (as-contract (stx-transfer? owed tx-sender tx-sender)))
        true
      )
      (remove-from-total-power old-power)
      (var-set total-vote-power (+ (var-get total-vote-power) new-power))
      (map-set lock-positions
        { locker: tx-sender }
        (merge position {
          unlock-block: new-unlock,
          vote-power: new-power,
          reward-debt: (var-get global-reward-index)
        })
      )
      (map-set power-snapshots { locker: tx-sender, snapshot-block: block-height } { vote-power: new-power })
      (ok { new-unlock-block: new-unlock, new-vote-power: new-power })
    )
  )
)

(define-public (collect-rewards)
  (let (
    (position (unwrap! (map-get? lock-positions { locker: tx-sender }) ERR_LOCK_NOT_FOUND))
    (owed (pending-rewards tx-sender (get vote-power position) (get reward-debt position)))
  )
    (asserts! (not (get withdrawn position)) ERR_ALREADY_WITHDRAWN)
    (asserts! (> owed u0) ERR_REWARDS_EMPTY)
    (map-set lock-positions
      { locker: tx-sender }
      (merge position { reward-debt: (var-get global-reward-index) })
    )
    (try! (as-contract (stx-transfer? owed tx-sender tx-sender)))
    (ok owed)
  )
)

(define-public (withdraw)
  (let (
    (position (unwrap! (map-get? lock-positions { locker: tx-sender }) ERR_LOCK_NOT_FOUND))
  )
    (asserts! (not (get withdrawn position)) ERR_ALREADY_WITHDRAWN)
    (asserts! (>= block-height (get unlock-block position)) ERR_LOCK_ACTIVE)
    (let (
      (owed (pending-rewards tx-sender (get vote-power position) (get reward-debt position)))
      (to-return (+ (get locked-amount position) owed))
    )
      (remove-from-total-power (get vote-power position))
      (var-set total-locked-stx (- (var-get total-locked-stx) (get locked-amount position)))
      (map-set lock-positions { locker: tx-sender } (merge position { withdrawn: true, vote-power: u0 }))
      (match (map-get? delegations { locker: tx-sender })
        delegation
          (let ((del-data (default-to { total-power: u0 } (map-get? delegated-power { delegate: (get delegate delegation) }))))
            (map-set delegated-power
              { delegate: (get delegate delegation) }
              { total-power: (if (>= (get total-power del-data) (get vote-power position)) (- (get total-power del-data) (get vote-power position)) u0) }
            )
          )
        true
      )
      (try! (as-contract (stx-transfer? to-return tx-sender tx-sender)))
      (ok to-return)
    )
  )
)

(define-public (delegate-to (delegate principal))
  (let (
    (position (unwrap! (map-get? lock-positions { locker: tx-sender }) ERR_LOCK_NOT_FOUND))
    (power (get vote-power position))
  )
    (asserts! (not (get withdrawn position)) ERR_ALREADY_WITHDRAWN)
    (asserts! (> (get unlock-block position) block-height) ERR_LOCK_EXPIRED)
    (match (map-get? delegations { locker: tx-sender })
      old-del
        (let ((old-data (default-to { total-power: u0 } (map-get? delegated-power { delegate: (get delegate old-del) }))))
          (map-set delegated-power
            { delegate: (get delegate old-del) }
            { total-power: (if (>= (get total-power old-data) power) (- (get total-power old-data) power) u0) }
          )
        )
      true
    )
    (let ((new-data (default-to { total-power: u0 } (map-get? delegated-power { delegate: delegate }))))
      (map-set delegated-power { delegate: delegate } { total-power: (+ (get total-power new-data) power) })
    )
    (map-set delegations { locker: tx-sender } { delegate: delegate, delegated-at: block-height })
    (ok true)
  )
)

;; Read-Only

(define-read-only (get-lock (locker principal))
  (map-get? lock-positions { locker: locker })
)

(define-read-only (get-pending-rewards (locker principal))
  (match (map-get? lock-positions { locker: locker })
    position (ok (pending-rewards locker (get vote-power position) (get reward-debt position)))
    ERR_LOCK_NOT_FOUND
  )
)


(define-read-only (get-power-snapshot (locker principal) (snapshot-block uint))
  (map-get? power-snapshots { locker: locker, snapshot-block: snapshot-block })
)

(define-read-only (get-delegation (locker principal))
  (map-get? delegations { locker: locker })
)

(define-read-only (get-protocol-totals)
  (ok {
    total-locked-stx: (var-get total-locked-stx),
    total-vote-power: (var-get total-vote-power),
    global-reward-index: (var-get global-reward-index),
    undistributed-rewards: (var-get undistributed-rewards)
  })
)