;; Sentinel Guardian Protocol - A progressive trust-based social recovery wallet system
;; with guardian validation, emergency protocols, and decentralized identity management

;; Constants
(define-constant protocol-overseer tx-sender)
(define-constant recovery-status-inactive u0)
(define-constant recovery-status-initiated u1)
(define-constant recovery-status-validated u2)
(define-constant recovery-status-completed u3)
(define-constant recovery-status-disputed u4)

;; Error constants
(define-constant ERROR_UNAUTHORIZED_GUARDIAN (err u100))
(define-constant ERROR_INVALID_RECOVERY_STATUS (err u101))
(define-constant ERROR_INSUFFICIENT_ENDORSEMENTS (err u102))
(define-constant ERROR_WALLET_ALREADY_EXISTS (err u103))
(define-constant ERROR_WALLET_NOT_FOUND (err u104))
(define-constant ERROR_INVALID_GUARDIAN_INDEX (err u105))
(define-constant ERROR_INVALID_INPUT (err u106))
(define-constant ERROR_INVALID_GUARDIAN_ADDRESS (err u107))
(define-constant ERROR_INVALID_GUARDIAN_CONFIG (err u108))

;; Data structures
(define-map wallet-registry
    { wallet-id: uint }
    {
        recovery-coordinator: principal,
        owner-address: principal,
        endorsement-threshold: uint,
        recovery-status: uint,
        initiation-block: uint,
        validation-deadline: uint,
        dispute-window: uint,
        guardian-circle: (list 5 {
            guardian-address: principal,
            trust-weight: uint,
            guardian-endorsed: bool
        })
    }
)

(define-map trust-vault
    { wallet-id: uint }
    { accumulated-trust: uint }
)

(define-map recovery-disputes
    { wallet-id: uint }
    {
        dispute-rationale: (string-utf8 200),
        disputer-address: principal,
        overseer-ruling: (optional (string-utf8 200))
    }
)

;; Read-only functions
(define-read-only (get-wallet-details (wallet-id uint))
    (map-get? wallet-registry { wallet-id: wallet-id })
)

(define-read-only (get-trust-accumulation (wallet-id uint))
    (default-to { accumulated-trust: u0 }
        (map-get? trust-vault { wallet-id: wallet-id })
    )
)

(define-read-only (get-dispute-details (wallet-id uint))
    (map-get? recovery-disputes { wallet-id: wallet-id })
)

;; Private functions
(define-private (verify-wallet-stakeholder (wallet-id uint))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) false)))
        (or
            (is-eq tx-sender protocol-overseer)
            (is-eq tx-sender (get recovery-coordinator wallet-data))
            (is-eq tx-sender (get owner-address wallet-data))
        )
    )
)

(define-private (guardian-endorsed? (guardian {
    guardian-address: principal,
    trust-weight: uint,
    guardian-endorsed: bool
}))
    (get guardian-endorsed guardian))

(define-private (calculate-trust-consensus (guardian-circle (list 5 {
        guardian-address: principal,
        trust-weight: uint,
        guardian-endorsed: bool
    })))
    (let ((endorsed-trust-sum (+
            (if (guardian-endorsed? (unwrap-panic (element-at guardian-circle u0)))
                (get trust-weight (unwrap-panic (element-at guardian-circle u0)))
                u0)
            (if (guardian-endorsed? (unwrap-panic (element-at guardian-circle u1)))
                (get trust-weight (unwrap-panic (element-at guardian-circle u1)))
                u0)
            (if (guardian-endorsed? (unwrap-panic (element-at guardian-circle u2)))
                (get trust-weight (unwrap-panic (element-at guardian-circle u2)))
                u0)
            (if (guardian-endorsed? (unwrap-panic (element-at guardian-circle u3)))
                (get trust-weight (unwrap-panic (element-at guardian-circle u3)))
                u0)
            (if (guardian-endorsed? (unwrap-panic (element-at guardian-circle u4)))
                (get trust-weight (unwrap-panic (element-at guardian-circle u4)))
                u0))))
        endorsed-trust-sum
    )
)

(define-private (validate-recovery-coordinator (coordinator principal))
    (and 
        (not (is-eq coordinator tx-sender))  ;; Coordinator cannot be the owner
        (not (is-eq coordinator protocol-overseer))  ;; Coordinator cannot be the protocol overseer
        (not (is-eq coordinator (as-contract tx-sender)))  ;; Coordinator cannot be the contract itself
    )
)

(define-private (validate-guardian-configuration (guardians (list 5 {
        guardian-address: principal,
        trust-weight: uint,
        guardian-endorsed: bool
    })) 
    (threshold uint))
    (let ((total-trust-weights (+ 
            (get trust-weight (unwrap-panic (element-at guardians u0)))
            (get trust-weight (unwrap-panic (element-at guardians u1)))
            (get trust-weight (unwrap-panic (element-at guardians u2)))
            (get trust-weight (unwrap-panic (element-at guardians u3)))
            (get trust-weight (unwrap-panic (element-at guardians u4)))
        )))
        (and 
            (is-eq total-trust-weights u100)  ;; Total trust weights must equal 100%
            (<= threshold u100)  ;; Threshold cannot exceed 100%
            (> threshold u50)  ;; Threshold must be greater than 50% for security
            ;; Validate guardian addresses are unique and valid
            (not (is-eq (get guardian-address (unwrap-panic (element-at guardians u0))) 
                       (get guardian-address (unwrap-panic (element-at guardians u1)))))
            (not (is-eq (get guardian-address (unwrap-panic (element-at guardians u0))) tx-sender))
            (not (is-eq (get guardian-address (unwrap-panic (element-at guardians u1))) tx-sender))
        )
    )
)

(define-private (update-guardian-endorsement-at-index 
    (guardian {
        guardian-address: principal,
        trust-weight: uint,
        guardian-endorsed: bool
    })
    (target-index uint)
    (index uint))
    {
        guardian-address: (get guardian-address guardian),
        trust-weight: (get trust-weight guardian),
        guardian-endorsed: (if (is-eq index target-index) 
                             true 
                             (get guardian-endorsed guardian))
    }
)

(define-private (is-guardian-authorized (guardian-address principal) (guardian-circle (list 5 {
        guardian-address: principal,
        trust-weight: uint,
        guardian-endorsed: bool
    })))
    (or
        (is-eq guardian-address (get guardian-address (unwrap-panic (element-at guardian-circle u0))))
        (is-eq guardian-address (get guardian-address (unwrap-panic (element-at guardian-circle u1))))
        (is-eq guardian-address (get guardian-address (unwrap-panic (element-at guardian-circle u2))))
        (is-eq guardian-address (get guardian-address (unwrap-panic (element-at guardian-circle u3))))
        (is-eq guardian-address (get guardian-address (unwrap-panic (element-at guardian-circle u4))))
    )
)

;; Public functions
(define-public (establish-wallet-guardian (wallet-id uint) 
                           (recovery-coordinator principal)
                           (endorsement-threshold uint)
                           (recovery-duration uint)
                           (guardian-circle (list 5 {
                               guardian-address: principal,
                               trust-weight: uint,
                               guardian-endorsed: bool
                           })))
    (let ((current-block block-height))
        (asserts! (is-none (get-wallet-details wallet-id)) ERROR_WALLET_ALREADY_EXISTS)
        (asserts! (> endorsement-threshold u50) ERROR_INSUFFICIENT_ENDORSEMENTS)
        (asserts! (> recovery-duration u0) ERROR_INVALID_INPUT)
        (asserts! (validate-recovery-coordinator recovery-coordinator) ERROR_INVALID_GUARDIAN_ADDRESS)
        (asserts! (validate-guardian-configuration guardian-circle endorsement-threshold) ERROR_INVALID_GUARDIAN_CONFIG)
        
        (map-set wallet-registry
            { wallet-id: wallet-id }
            {
                recovery-coordinator: recovery-coordinator,
                owner-address: tx-sender,
                endorsement-threshold: endorsement-threshold,
                recovery-status: recovery-status-inactive,
                initiation-block: current-block,
                validation-deadline: (+ current-block recovery-duration),
                dispute-window: (+ (+ current-block recovery-duration) u288), ;; ~2 days after deadline
                guardian-circle: guardian-circle
            }
        )
        
        (map-set trust-vault
            { wallet-id: wallet-id }
            { accumulated-trust: u0 }
        )
        
        (ok true)
    )
)

(define-public (initiate-recovery-protocol (wallet-id uint))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) ERROR_WALLET_NOT_FOUND)))
        
        (asserts! (is-eq tx-sender (get recovery-coordinator wallet-data)) ERROR_UNAUTHORIZED_GUARDIAN)
        (asserts! (is-eq (get recovery-status wallet-data) recovery-status-inactive) ERROR_INVALID_RECOVERY_STATUS)
        
        (map-set wallet-registry
            { wallet-id: wallet-id }
            (merge wallet-data { 
                recovery-status: recovery-status-initiated,
                initiation-block: block-height 
            })
        )
        
        (ok true)
    )
)

(define-public (provide-guardian-endorsement (wallet-id uint) (guardian-index uint))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) ERROR_WALLET_NOT_FOUND)))
        (asserts! (is-eq (get recovery-status wallet-data) recovery-status-initiated) ERROR_INVALID_RECOVERY_STATUS)
        (asserts! (< guardian-index (len (get guardian-circle wallet-data))) ERROR_INVALID_GUARDIAN_INDEX)
        (asserts! (is-guardian-authorized tx-sender (get guardian-circle wallet-data)) ERROR_UNAUTHORIZED_GUARDIAN)
        
        (let ((guardians (get guardian-circle wallet-data))
              (updated-guardian-circle 
                (list 
                    (update-guardian-endorsement-at-index (unwrap-panic (element-at guardians u0)) guardian-index u0)
                    (update-guardian-endorsement-at-index (unwrap-panic (element-at guardians u1)) guardian-index u1)
                    (update-guardian-endorsement-at-index (unwrap-panic (element-at guardians u2)) guardian-index u2)
                    (update-guardian-endorsement-at-index (unwrap-panic (element-at guardians u3)) guardian-index u3)
                    (update-guardian-endorsement-at-index (unwrap-panic (element-at guardians u4)) guardian-index u4)
                )))
            
            (let ((trust-consensus (calculate-trust-consensus updated-guardian-circle)))
                (map-set trust-vault
                    { wallet-id: wallet-id }
                    { accumulated-trust: trust-consensus }
                )
                
                (map-set wallet-registry
                    { wallet-id: wallet-id }
                    (merge wallet-data { guardian-circle: updated-guardian-circle })
                )
                
                (if (>= trust-consensus (get endorsement-threshold wallet-data))
                    (map-set wallet-registry
                        { wallet-id: wallet-id }
                        (merge wallet-data { 
                            recovery-status: recovery-status-validated,
                            guardian-circle: updated-guardian-circle 
                        })
                    )
                    true
                )
                
                (ok true)
            )
        )
    )
)

(define-public (execute-wallet-recovery (wallet-id uint) (new-owner-address principal))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) ERROR_WALLET_NOT_FOUND)))
        
        (asserts! (is-eq tx-sender (get recovery-coordinator wallet-data)) ERROR_UNAUTHORIZED_GUARDIAN)
        (asserts! (is-eq (get recovery-status wallet-data) recovery-status-validated) ERROR_INVALID_RECOVERY_STATUS)
        (asserts! (not (is-eq new-owner-address (get owner-address wallet-data))) ERROR_INVALID_INPUT)
        
        (map-set wallet-registry
            { wallet-id: wallet-id }
            (merge wallet-data { 
                owner-address: new-owner-address,
                recovery-status: recovery-status-completed 
            })
        )
        
        (ok true)
    )
)

(define-public (challenge-recovery-attempt (wallet-id uint) (dispute-rationale (string-utf8 200)))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) ERROR_WALLET_NOT_FOUND)))
        (asserts! (verify-wallet-stakeholder wallet-id) ERROR_UNAUTHORIZED_GUARDIAN)
        (asserts! (< block-height (get dispute-window wallet-data)) ERROR_INVALID_RECOVERY_STATUS)
        (asserts! (> (len dispute-rationale) u0) ERROR_INVALID_INPUT)
        
        (map-set recovery-disputes
            { wallet-id: wallet-id }
            {
                dispute-rationale: dispute-rationale,
                disputer-address: tx-sender,
                overseer-ruling: none
            }
        )
        
        (map-set wallet-registry
            { wallet-id: wallet-id }
            (merge wallet-data { recovery-status: recovery-status-disputed })
        )
        
        (ok true)
    )
)

(define-public (issue-overseer-ruling (wallet-id uint) 
                                     (ruling-details (string-utf8 200))
                                     (recovery-approved bool))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) ERROR_WALLET_NOT_FOUND)))
        
        (asserts! (is-eq tx-sender protocol-overseer) ERROR_UNAUTHORIZED_GUARDIAN)
        (asserts! (is-eq (get recovery-status wallet-data) recovery-status-disputed) ERROR_INVALID_RECOVERY_STATUS)
        (asserts! (> (len ruling-details) u0) ERROR_INVALID_INPUT)
        
        ;; Update dispute ruling
        (let ((dispute-data (unwrap! (get-dispute-details wallet-id) ERROR_WALLET_NOT_FOUND)))
            (map-set recovery-disputes
                { wallet-id: wallet-id }
                (merge dispute-data { overseer-ruling: (some ruling-details) })
            )
        )
        
        ;; Update wallet status based on ruling
        (map-set wallet-registry
            { wallet-id: wallet-id }
            (merge wallet-data { 
                recovery-status: (if recovery-approved recovery-status-completed recovery-status-inactive)
            })
        )
        
        (ok true)
    )
)

(define-public (reset-guardian-configuration (wallet-id uint) 
                                            (new-guardian-circle (list 5 {
                                                guardian-address: principal,
                                                trust-weight: uint,
                                                guardian-endorsed: bool
                                            }))
                                            (new-threshold uint))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) ERROR_WALLET_NOT_FOUND)))
        
        (asserts! (is-eq tx-sender (get owner-address wallet-data)) ERROR_UNAUTHORIZED_GUARDIAN)
        (asserts! (is-eq (get recovery-status wallet-data) recovery-status-inactive) ERROR_INVALID_RECOVERY_STATUS)
        (asserts! (validate-guardian-configuration new-guardian-circle new-threshold) ERROR_INVALID_GUARDIAN_CONFIG)
        
        (map-set wallet-registry
            { wallet-id: wallet-id }
            (merge wallet-data { 
                guardian-circle: new-guardian-circle,
                endorsement-threshold: new-threshold 
            })
        )
        
        ;; Reset trust accumulation
        (map-set trust-vault
            { wallet-id: wallet-id }
            { accumulated-trust: u0 }
        )
        
        (ok true)
    )
)

(define-public (emergency-lockdown (wallet-id uint))
    (let ((wallet-data (unwrap! (get-wallet-details wallet-id) ERROR_WALLET_NOT_FOUND)))
        
        (asserts! (or 
            (is-eq tx-sender (get owner-address wallet-data))
            (is-guardian-authorized tx-sender (get guardian-circle wallet-data))
        ) ERROR_UNAUTHORIZED_GUARDIAN)
        
        (map-set wallet-registry
            { wallet-id: wallet-id }
            (merge wallet-data { recovery-status: recovery-status-disputed })
        )
        
        ;; Reset trust accumulation during emergency
        (map-set trust-vault
            { wallet-id: wallet-id }
            { accumulated-trust: u0 }
        )
        
        (ok true)
    )
)