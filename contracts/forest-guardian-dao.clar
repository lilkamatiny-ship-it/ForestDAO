;; Forest Guardian DAO - A decentralized organization for forest conservation
;; This contract implements governance, treasury management, conservation tracking, and membership

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u1))
(define-constant ERR-INVALID-PROPOSAL (err u2))
(define-constant ERR-PROPOSAL-NOT-ACTIVE (err u3))
(define-constant ERR-ALREADY-VOTED (err u4))
(define-constant ERR-INSUFFICIENT-FUNDS (err u5))
(define-constant ERR-PROPOSAL-NOT-PASSED (err u6))
(define-constant ERR-MEMBER-NOT-FOUND (err u7))
(define-constant ERR-FOREST-NOT-FOUND (err u8))
(define-constant ERR-INVALID-AMOUNT (err u9))
(define-constant ERR-VOTING-PERIOD-ENDED (err u10))
(define-constant ERR-ALREADY-MEMBER (err u11))
(define-constant ERR-MINIMUM-STAKE-NOT-MET (err u12))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant VOTING-PERIOD u144) ;; blocks (~24 hours)
(define-constant MINIMUM-STAKE u1000) ;; minimum tokens to join DAO
(define-constant QUORUM-PERCENTAGE u30) ;; 30% of members must vote
(define-constant APPROVAL-THRESHOLD u60) ;; 60% approval needed

;; Data variables
(define-data-var next-proposal-id uint u1)
(define-data-var next-forest-id uint u1)
(define-data-var treasury-balance uint u0)
(define-data-var total-members uint u0)
(define-data-var governance-token-supply uint u1000000) ;; 1M tokens

;; Member data structure
(define-map members
  principal
  {
    staked-tokens: uint,
    voting-power: uint,
    joined-at: uint,
    reputation-score: uint,
    proposals-created: uint,
    votes-cast: uint
  }
)

;; Proposal data structure
(define-map proposals
  uint
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposer: principal,
    funding-amount: uint,
    forest-id: (optional uint),
    created-at: uint,
    voting-ends-at: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    executed: bool,
    proposal-type: (string-ascii 20) ;; "funding", "policy", "forest-protection"
  }
)

;; Vote tracking
(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, voting-power: uint, timestamp: uint }
)

;; Forest registry
(define-map forests
  uint
  {
    name: (string-ascii 100),
    location: (string-ascii 200),
    size-hectares: uint,
    guardian: principal,
    protection-level: (string-ascii 20), ;; "critical", "moderate", "stable"
    funding-allocated: uint,
    projects-count: uint,
    registered-at: uint,
    last-updated: uint
  }
)

;; Conservation projects
(define-map conservation-projects
  { forest-id: uint, project-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 300),
    budget: uint,
    status: (string-ascii 20), ;; "proposed", "active", "completed", "cancelled"
    start-date: uint,
    completion-date: (optional uint),
    impact-score: uint
  }
)

;; Treasury contribution tracking
(define-map contributions
  { contributor: principal, contribution-id: uint }
  { amount: uint, timestamp: uint, recognition: (string-ascii 50) }
)

(define-data-var next-contribution-id uint u1)

;; Member management functions
(define-public (join-dao (stake-amount uint))
  (let (
    (sender tx-sender)
    (existing-member (map-get? members sender))
  )
    (asserts! (is-none existing-member) ERR-ALREADY-MEMBER)
    (asserts! (>= stake-amount MINIMUM-STAKE) ERR-MINIMUM-STAKE-NOT-MET)
    
    ;; Calculate voting power (1:1 with staked tokens for simplicity)
    (let ((voting-power stake-amount))
      (map-set members sender {
        staked-tokens: stake-amount,
        voting-power: voting-power,
        joined-at: stacks-block-height,
        reputation-score: u100, ;; Starting reputation
        proposals-created: u0,
        votes-cast: u0
      })
      
      ;; Update total members
      (var-set total-members (+ (var-get total-members) u1))
      
      (ok { member: sender, voting-power: voting-power })
    )
  )
)

(define-public (leave-dao)
  (let (
    (sender tx-sender)
    (member-data (unwrap! (map-get? members sender) ERR-MEMBER-NOT-FOUND))
  )
    ;; Remove member from map
    (map-delete members sender)
    
    ;; Update total members
    (var-set total-members (- (var-get total-members) u1))
    
    (ok { 
      member: sender, 
      refunded-stake: (get staked-tokens member-data)
    })
  )
)

;; Proposal management functions
(define-public (create-proposal 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (funding-amount uint)
  (forest-id (optional uint))
  (proposal-type (string-ascii 20))
)
  (let (
    (sender tx-sender)
    (member-data (unwrap! (map-get? members sender) ERR-MEMBER-NOT-FOUND))
    (proposal-id (var-get next-proposal-id))
    (voting-ends-at (+ stacks-block-height VOTING-PERIOD))
  )
    ;; Create the proposal
    (map-set proposals proposal-id {
      title: title,
      description: description,
      proposer: sender,
      funding-amount: funding-amount,
      forest-id: forest-id,
      created-at: stacks-block-height,
      voting-ends-at: voting-ends-at,
      votes-for: u0,
      votes-against: u0,
      total-voters: u0,
      executed: false,
      proposal-type: proposal-type
    })
    
    ;; Update member's proposal count
    (map-set members sender 
      (merge member-data { 
        proposals-created: (+ (get proposals-created member-data) u1),
        reputation-score: (+ (get reputation-score member-data) u10)
      })
    )
    
    ;; Increment proposal counter
    (var-set next-proposal-id (+ proposal-id u1))
    
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let (
    (sender tx-sender)
    (member-data (unwrap! (map-get? members sender) ERR-MEMBER-NOT-FOUND))
    (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-INVALID-PROPOSAL))
    (vote-key { proposal-id: proposal-id, voter: sender })
    (existing-vote (map-get? votes vote-key))
    (voting-power (get voting-power member-data))
  )
    ;; Check if proposal is still active
    (asserts! (<= stacks-block-height (get voting-ends-at proposal-data)) ERR-VOTING-PERIOD-ENDED)
    
    ;; Check if already voted
    (asserts! (is-none existing-vote) ERR-ALREADY-VOTED)
    
    ;; Record the vote
    (map-set votes vote-key {
      vote: vote,
      voting-power: voting-power,
      timestamp: stacks-block-height
    })
    
    ;; Update proposal vote counts
    (let (
      (new-votes-for (if vote 
        (+ (get votes-for proposal-data) voting-power)
        (get votes-for proposal-data)
      ))
      (new-votes-against (if vote
        (get votes-against proposal-data)
        (+ (get votes-against proposal-data) voting-power)
      ))
      (new-total-voters (+ (get total-voters proposal-data) u1))
    )
      (map-set proposals proposal-id 
        (merge proposal-data {
          votes-for: new-votes-for,
          votes-against: new-votes-against,
          total-voters: new-total-voters
        })
      )
    )
    
    ;; Update member's vote count
    (map-set members sender 
      (merge member-data { 
        votes-cast: (+ (get votes-cast member-data) u1),
        reputation-score: (+ (get reputation-score member-data) u5)
      })
    )
    
    (ok { proposal-id: proposal-id, vote: vote, voting-power: voting-power })
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-INVALID-PROPOSAL))
    (total-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
    (approval-rate (if (> total-votes u0)
      (/ (* (get votes-for proposal-data) u100) total-votes)
      u0
    ))
    (quorum-met (>= (get total-voters proposal-data) 
      (/ (* (var-get total-members) QUORUM-PERCENTAGE) u100)
    ))
  )
    ;; Check if voting period has ended
    (asserts! (> stacks-block-height (get voting-ends-at proposal-data)) ERR-PROPOSAL-NOT-ACTIVE)
    
    ;; Check if proposal hasn't been executed
    (asserts! (not (get executed proposal-data)) ERR-INVALID-PROPOSAL)
    
    ;; Check if proposal passed (quorum and approval threshold)
    (asserts! (and quorum-met (>= approval-rate APPROVAL-THRESHOLD)) ERR-PROPOSAL-NOT-PASSED)
    
    ;; Check if sufficient treasury funds for funding proposals
    (if (is-eq (get proposal-type proposal-data) "funding")
      (asserts! (>= (var-get treasury-balance) (get funding-amount proposal-data)) ERR-INSUFFICIENT-FUNDS)
      true
    )
    
    ;; Execute the proposal
    (if (is-eq (get proposal-type proposal-data) "funding")
      (var-set treasury-balance (- (var-get treasury-balance) (get funding-amount proposal-data)))
      true
    )
    
    ;; Mark proposal as executed
    (map-set proposals proposal-id (merge proposal-data { executed: true }))
    
    (ok {
      proposal-id: proposal-id,
      funding-allocated: (get funding-amount proposal-data),
      approval-rate: approval-rate
    })
  )
)

;; Treasury management functions
(define-public (contribute-to-treasury (amount uint))
  (let (
    (sender tx-sender)
    (contribution-id (var-get next-contribution-id))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Update treasury balance
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    
    ;; Record contribution
    (map-set contributions 
      { contributor: sender, contribution-id: contribution-id }
      {
        amount: amount,
        timestamp: stacks-block-height,
        recognition: "forest-protector"
      }
    )
    
    ;; Increment contribution counter
    (var-set next-contribution-id (+ contribution-id u1))
    
    ;; Reward contributor with reputation if they're a member
    (match (map-get? members sender)
      member-data (map-set members sender 
        (merge member-data { 
          reputation-score: (+ (get reputation-score member-data) (/ amount u10))
        })
      )
      true
    )
    
    (ok { contribution-id: contribution-id, amount: amount })
  )
)

;; Forest registry functions
(define-public (register-forest
  (name (string-ascii 100))
  (location (string-ascii 200))
  (size-hectares uint)
  (protection-level (string-ascii 20))
)
  (let (
    (sender tx-sender)
    (forest-id (var-get next-forest-id))
    (member-data (map-get? members sender))
  )
    ;; Only members can register forests
    (asserts! (is-some member-data) ERR-MEMBER-NOT-FOUND)
    
    (map-set forests forest-id {
      name: name,
      location: location,
      size-hectares: size-hectares,
      guardian: sender,
      protection-level: protection-level,
      funding-allocated: u0,
      projects-count: u0,
      registered-at: stacks-block-height,
      last-updated: stacks-block-height
    })
    
    ;; Increment forest counter
    (var-set next-forest-id (+ forest-id u1))
    
    (ok forest-id)
  )
)

(define-public (update-project-status
  (forest-id uint)
  (project-id uint)
  (status (string-ascii 20))
  (impact-score uint)
)
  (let (
    (sender tx-sender)
    (forest-data (unwrap! (map-get? forests forest-id) ERR-FOREST-NOT-FOUND))
    (project-key { forest-id: forest-id, project-id: project-id })
    (project-data (unwrap! (map-get? conservation-projects project-key) ERR-INVALID-PROPOSAL))
  )
    ;; Only forest guardian can update
    (asserts! (is-eq sender (get guardian forest-data)) ERR-UNAUTHORIZED)
    
    ;; Update project
    (map-set conservation-projects project-key
      (merge project-data {
        status: status,
        impact-score: impact-score,
        completion-date: (if (is-eq status "completed") (some stacks-block-height) none)
      })
    )
    
    ;; Update forest last-updated timestamp
    (map-set forests forest-id
      (merge forest-data { last-updated: stacks-block-height })
    )
    
    (ok { forest-id: forest-id, project-id: project-id, status: status })
  )
)

;; Read-only functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-member-info (member principal))
  (map-get? members member)
)

(define-read-only (get-treasury-balance)
  (ok (var-get treasury-balance))
)

(define-read-only (get-forest-info (forest-id uint))
  (map-get? forests forest-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-dao-stats)
  (ok {
    total-members: (var-get total-members),
    treasury-balance: (var-get treasury-balance),
    total-proposals: (- (var-get next-proposal-id) u1),
    total-forests: (- (var-get next-forest-id) u1),
    governance-token-supply: (var-get governance-token-supply)
  })
)

(define-read-only (calculate-quorum)
  (/ (* (var-get total-members) QUORUM-PERCENTAGE) u100)
)

(define-read-only (is-proposal-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data (and 
      (<= stacks-block-height (get voting-ends-at proposal-data))
      (not (get executed proposal-data))
    )
    false
  )
)

;; Emergency functions (only contract owner)
(define-public (emergency-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (ok true)
  )
)

;; Initialize contract with founder as first member
(map-set members CONTRACT-OWNER {
  staked-tokens: u10000,
  voting-power: u10000,
  joined-at: stacks-block-height,
  reputation-score: u1000,
  proposals-created: u0,
  votes-cast: u0
})

(var-set total-members u1)

;; title: forest-guardian-dao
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

