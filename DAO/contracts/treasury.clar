;; Bitcoin Treasury DAO Smart Contract
;; A decentralized autonomous organization for managing Bitcoin treasury

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_BALANCE (err u101))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_VOTED (err u103))
(define-constant ERR_PROPOSAL_EXPIRED (err u104))
(define-constant ERR_PROPOSAL_NOT_PASSED (err u105))
(define-constant ERR_ALREADY_EXECUTED (err u106))
(define-constant ERR_INVALID_AMOUNT (err u107))
(define-constant ERR_MEMBER_EXISTS (err u108))
(define-constant ERR_NOT_MEMBER (err u109))
(define-constant ERR_INVALID_QUORUM (err u110))

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var quorum-percentage uint u51)
(define-data-var voting-period uint u1440)
(define-data-var total-members uint u0)

;; Data Maps
(define-map members principal bool)
(define-map member-voting-power principal uint)
(define-map proposals
  uint
  {
    proposer: principal,
    recipient: principal,
    amount: uint,
    description: (string-ascii 256),
    yes-votes: uint,
    no-votes: uint,
    executed: bool,
    created-at: uint,
    expires-at: uint
  }
)
(define-map votes {proposal-id: uint, voter: principal} bool)
(define-map member-proposals principal (list 50 uint))

;; Read-only functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-member-status (account principal))
  (default-to false (map-get? members account))
)

(define-read-only (get-voting-power (account principal))
  (default-to u0 (map-get? member-voting-power account))
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (default-to false (map-get? votes {proposal-id: proposal-id, voter: voter}))
)

(define-read-only (get-treasury-balance)
  (stx-get-balance (as-contract tx-sender))
)

(define-read-only (get-quorum)
  (var-get quorum-percentage)
)

(define-read-only (get-voting-period)
  (var-get voting-period)
)

(define-read-only (get-total-members)
  (var-get total-members)
)

(define-read-only (calculate-quorum-votes)
  (let ((total-power (var-get total-members)))
    (/ (* total-power (var-get quorum-percentage)) u100)
  )
)

(define-read-only (is-proposal-passed (proposal-id uint))
  (match (get-proposal proposal-id)
    proposal
    (let (
      (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
      (required-quorum (calculate-quorum-votes))
    )
      (and
        (>= total-votes required-quorum)
        (> (get yes-votes proposal) (get no-votes proposal))
      )
    )
    false
  )
)

;; Public functions
(define-public (add-member (new-member principal) (voting-power uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (get-member-status new-member)) ERR_MEMBER_EXISTS)
    (asserts! (> voting-power u0) ERR_INVALID_AMOUNT)
    (map-set members new-member true)
    (map-set member-voting-power new-member voting-power)
    (var-set total-members (+ (var-get total-members) u1))
    (ok true)
  )
)

(define-public (remove-member (member principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (get-member-status member) ERR_NOT_MEMBER)
    (map-delete members member)
    (map-delete member-voting-power member)
    (var-set total-members (- (var-get total-members) u1))
    (ok true)
  )
)

(define-public (deposit (amount uint))
  (begin
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (ok true)
  )
)

(define-public (create-proposal (recipient principal) (amount uint) (description (string-ascii 256)))
  (let (
    (proposal-id (+ (var-get proposal-counter) u1))
    (current-block block-height)
    (expires-at (+ current-block (var-get voting-period)))
  )
    (asserts! (get-member-status tx-sender) ERR_NOT_MEMBER)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= amount (get-treasury-balance)) ERR_INSUFFICIENT_BALANCE)
    (map-set proposals proposal-id {
      proposer: tx-sender,
      recipient: recipient,
      amount: amount,
      description: description,
      yes-votes: u0,
      no-votes: u0,
      executed: false,
      created-at: current-block,
      expires-at: expires-at
    })
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

(define-public (vote (proposal-id uint) (support bool))
  (let (
    (proposal (unwrap! (get-proposal proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (voter-power (get-voting-power tx-sender))
  )
    (asserts! (get-member-status tx-sender) ERR_NOT_MEMBER)
    (asserts! (not (has-voted proposal-id tx-sender)) ERR_ALREADY_VOTED)
    (asserts! (<= block-height (get expires-at proposal)) ERR_PROPOSAL_EXPIRED)
    (map-set votes {proposal-id: proposal-id, voter: tx-sender} true)
    (if support
      (map-set proposals proposal-id (merge proposal {yes-votes: (+ (get yes-votes proposal) voter-power)}))
      (map-set proposals proposal-id (merge proposal {no-votes: (+ (get no-votes proposal) voter-power)}))
    )
    (ok true)
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (get-proposal proposal-id) ERR_PROPOSAL_NOT_FOUND))
  )
    (asserts! (get-member-status tx-sender) ERR_NOT_MEMBER)
    (asserts! (> block-height (get expires-at proposal)) ERR_PROPOSAL_EXPIRED)
    (asserts! (not (get executed proposal)) ERR_ALREADY_EXECUTED)
    (asserts! (is-proposal-passed proposal-id) ERR_PROPOSAL_NOT_PASSED)
    (try! (as-contract (stx-transfer? (get amount proposal) tx-sender (get recipient proposal))))
    (map-set proposals proposal-id (merge proposal {executed: true}))
    (ok true)
  )
)

(define-public (update-quorum (new-quorum uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (and (> new-quorum u0) (<= new-quorum u100)) ERR_INVALID_QUORUM)
    (var-set quorum-percentage new-quorum)
    (ok true)
  )
)

(define-public (update-voting-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> new-period u0) ERR_INVALID_AMOUNT)
    (var-set voting-period new-period)
    (ok true)
  )
)

;; Emergency withdraw (only owner)
(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= amount (get-treasury-balance)) ERR_INSUFFICIENT_BALANCE)
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (ok true)
  )
)

;; Initialize contract with initial member
(begin
  (map-set members CONTRACT_OWNER true)
  (map-set member-voting-power CONTRACT_OWNER u1)
  (var-set total-members u1)
)