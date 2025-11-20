;; CRF Completion Monitor Contract
;; Tracks CRF submissions, identifies missing data, sends reminders, and ensures data quality

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-invalid-params (err u105))
(define-constant err-deadline-passed (err u106))

;; Status constants
(define-constant status-not-started u1)
(define-constant status-in-progress u2)
(define-constant status-completed u3)
(define-constant status-overdue u4)
(define-constant status-query-open u5)

;; Reminder priority
(define-constant priority-low u1)
(define-constant priority-medium u2)
(define-constant priority-high u3)
(define-constant priority-urgent u4)

;; Data Variables
(define-data-var crf-id-nonce uint u0)
(define-data-var participant-id-nonce uint u0)
(define-data-var submission-id-nonce uint u0)
(define-data-var reminder-id-nonce uint u0)
(define-data-var site-id-nonce uint u0)

;; Study Sites
(define-map study-sites
  { site-id: uint }
  {
    site-name: (string-ascii 100),
    site-coordinator: principal,
    active: bool,
    registered-at: uint
  }
)

;; CRF Definitions
(define-map crf-forms
  { crf-id: uint }
  {
    form-name: (string-ascii 100),
    form-version: (string-ascii 20),
    visit-name: (string-ascii 50),
    required-fields: uint,
    deadline-days: uint,
    created-by: principal,
    created-at: uint,
    active: bool
  }
)

;; Study Participants
(define-map participants
  { participant-id: uint }
  {
    participant-code: (string-ascii 50),
    site-id: uint,
    enrollment-date: uint,
    active: bool
  }
)

;; Expected CRF Submissions
(define-map expected-submissions
  { participant-id: uint, crf-id: uint }
  {
    visit-date: uint,
    deadline: uint,
    status: uint,
    assigned-to: principal
  }
)

;; CRF Submissions
(define-map crf-submissions
  { submission-id: uint }
  {
    participant-id: uint,
    crf-id: uint,
    submitted-by: principal,
    submission-date: uint,
    completed-fields: uint,
    missing-fields: uint,
    is-complete: bool,
    has-queries: bool
  }
)

;; Missing Data Records
(define-map missing-data
  { submission-id: uint, field-id: uint }
  {
    field-name: (string-ascii 100),
    identified-at: uint,
    identified-by: principal,
    resolved: bool
  }
)

;; Completion Reminders
(define-map reminders
  { reminder-id: uint }
  {
    participant-id: uint,
    crf-id: uint,
    reminder-type: (string-ascii 50),
    priority: uint,
    sent-to: principal,
    sent-at: uint,
    acknowledged: bool,
    acknowledged-at: (optional uint)
  }
)

;; Data Quality Queries
(define-map data-queries
  { submission-id: uint, query-id: uint }
  {
    query-description: (string-ascii 200),
    raised-by: principal,
    raised-at: uint,
    resolved: bool,
    resolution-note: (optional (string-ascii 200)),
    resolved-at: (optional uint)
  }
)

;; Authorized coordinators
(define-map authorized-coordinators
  { coordinator: principal }
  { authorized: bool, site-id: uint }
)

;; Read-only functions

(define-read-only (get-site (site-id uint))
  (map-get? study-sites { site-id: site-id })
)

(define-read-only (get-crf-form (crf-id uint))
  (map-get? crf-forms { crf-id: crf-id })
)

(define-read-only (get-participant (participant-id uint))
  (map-get? participants { participant-id: participant-id })
)

(define-read-only (get-expected-submission (participant-id uint) (crf-id uint))
  (map-get? expected-submissions { participant-id: participant-id, crf-id: crf-id })
)

(define-read-only (get-submission (submission-id uint))
  (map-get? crf-submissions { submission-id: submission-id })
)

(define-read-only (get-missing-data (submission-id uint) (field-id uint))
  (map-get? missing-data { submission-id: submission-id, field-id: field-id })
)

(define-read-only (get-reminder (reminder-id uint))
  (map-get? reminders { reminder-id: reminder-id })
)

(define-read-only (get-query (submission-id uint) (query-id uint))
  (map-get? data-queries { submission-id: submission-id, query-id: query-id })
)

(define-read-only (is-coordinator (address principal))
  (is-some (map-get? authorized-coordinators { coordinator: address }))
)

(define-read-only (get-coordinator-site (address principal))
  (get site-id (default-to { authorized: false, site-id: u0 } 
    (map-get? authorized-coordinators { coordinator: address })))
)

(define-read-only (get-site-count)
  (var-get site-id-nonce)
)

(define-read-only (get-crf-count)
  (var-get crf-id-nonce)
)

(define-read-only (get-participant-count)
  (var-get participant-id-nonce)
)

(define-read-only (get-submission-count)
  (var-get submission-id-nonce)
)

(define-read-only (get-reminder-count)
  (var-get reminder-id-nonce)
)

;; Private functions

(define-private (is-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (check-coordinator)
  (or (is-owner) (is-coordinator tx-sender))
)

(define-private (calculate-deadline (visit-date uint) (deadline-days uint))
  (+ visit-date deadline-days)
)

;; Public functions

;; Site management
(define-public (register-site
  (site-name (string-ascii 100))
  (site-coordinator principal)
)
  (let
    (
      (new-site-id (+ (var-get site-id-nonce) u1))
    )
    (asserts! (is-owner) err-owner-only)
    (map-set study-sites
      { site-id: new-site-id }
      {
        site-name: site-name,
        site-coordinator: site-coordinator,
        active: true,
        registered-at: block-height
      }
    )
    (map-set authorized-coordinators
      { coordinator: site-coordinator }
      { authorized: true, site-id: new-site-id }
    )
    (var-set site-id-nonce new-site-id)
    (ok new-site-id)
  )
)

(define-public (deactivate-site (site-id uint))
  (let
    (
      (site-data (unwrap! (get-site site-id) err-not-found))
    )
    (asserts! (is-owner) err-owner-only)
    (map-set study-sites
      { site-id: site-id }
      (merge site-data { active: false })
    )
    (ok true)
  )
)

;; CRF management
(define-public (register-crf
  (form-name (string-ascii 100))
  (form-version (string-ascii 20))
  (visit-name (string-ascii 50))
  (required-fields uint)
  (deadline-days uint)
)
  (let
    (
      (new-crf-id (+ (var-get crf-id-nonce) u1))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (asserts! (> required-fields u0) err-invalid-params)
    (asserts! (> deadline-days u0) err-invalid-params)
    (map-set crf-forms
      { crf-id: new-crf-id }
      {
        form-name: form-name,
        form-version: form-version,
        visit-name: visit-name,
        required-fields: required-fields,
        deadline-days: deadline-days,
        created-by: tx-sender,
        created-at: block-height,
        active: true
      }
    )
    (var-set crf-id-nonce new-crf-id)
    (ok new-crf-id)
  )
)

(define-public (deactivate-crf (crf-id uint))
  (let
    (
      (crf-data (unwrap! (get-crf-form crf-id) err-not-found))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (map-set crf-forms
      { crf-id: crf-id }
      (merge crf-data { active: false })
    )
    (ok true)
  )
)

;; Participant management
(define-public (enroll-participant
  (participant-code (string-ascii 50))
  (site-id uint)
)
  (let
    (
      (new-participant-id (+ (var-get participant-id-nonce) u1))
      (site-data (unwrap! (get-site site-id) err-not-found))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (asserts! (get active site-data) err-invalid-params)
    (map-set participants
      { participant-id: new-participant-id }
      {
        participant-code: participant-code,
        site-id: site-id,
        enrollment-date: block-height,
        active: true
      }
    )
    (var-set participant-id-nonce new-participant-id)
    (ok new-participant-id)
  )
)

(define-public (deactivate-participant (participant-id uint))
  (let
    (
      (participant-data (unwrap! (get-participant participant-id) err-not-found))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (map-set participants
      { participant-id: participant-id }
      (merge participant-data { active: false })
    )
    (ok true)
  )
)

;; Expected submission tracking
(define-public (schedule-crf-submission
  (participant-id uint)
  (crf-id uint)
  (visit-date uint)
  (assigned-to principal)
)
  (let
    (
      (participant-data (unwrap! (get-participant participant-id) err-not-found))
      (crf-data (unwrap! (get-crf-form crf-id) err-not-found))
      (deadline (calculate-deadline visit-date (get deadline-days crf-data)))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (asserts! (get active participant-data) err-invalid-params)
    (asserts! (get active crf-data) err-invalid-params)
    (map-set expected-submissions
      { participant-id: participant-id, crf-id: crf-id }
      {
        visit-date: visit-date,
        deadline: deadline,
        status: status-not-started,
        assigned-to: assigned-to
      }
    )
    (ok true)
  )
)

(define-public (update-submission-status
  (participant-id uint)
  (crf-id uint)
  (new-status uint)
)
  (let
    (
      (expected-data (unwrap! (get-expected-submission participant-id crf-id) err-not-found))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (asserts! (<= new-status status-query-open) err-invalid-params)
    (map-set expected-submissions
      { participant-id: participant-id, crf-id: crf-id }
      (merge expected-data { status: new-status })
    )
    (ok true)
  )
)

;; CRF submission
(define-public (submit-crf
  (participant-id uint)
  (crf-id uint)
  (completed-fields uint)
  (missing-fields uint)
)
  (let
    (
      (new-submission-id (+ (var-get submission-id-nonce) u1))
      (crf-data (unwrap! (get-crf-form crf-id) err-not-found))
      (expected-data (unwrap! (get-expected-submission participant-id crf-id) err-not-found))
      (is-complete (is-eq missing-fields u0))
    )
    (asserts! (get active crf-data) err-invalid-params)
    (asserts! (is-eq (+ completed-fields missing-fields) (get required-fields crf-data)) err-invalid-params)
    (map-set crf-submissions
      { submission-id: new-submission-id }
      {
        participant-id: participant-id,
        crf-id: crf-id,
        submitted-by: tx-sender,
        submission-date: block-height,
        completed-fields: completed-fields,
        missing-fields: missing-fields,
        is-complete: is-complete,
        has-queries: false
      }
    )
    (map-set expected-submissions
      { participant-id: participant-id, crf-id: crf-id }
      (merge expected-data { 
        status: (if is-complete status-completed status-in-progress)
      })
    )
    (var-set submission-id-nonce new-submission-id)
    (ok new-submission-id)
  )
)

;; Missing data management
(define-public (record-missing-data
  (submission-id uint)
  (field-id uint)
  (field-name (string-ascii 100))
)
  (begin
    (asserts! (check-coordinator) err-unauthorized)
    (asserts! (is-some (get-submission submission-id)) err-not-found)
    (map-set missing-data
      { submission-id: submission-id, field-id: field-id }
      {
        field-name: field-name,
        identified-at: block-height,
        identified-by: tx-sender,
        resolved: false
      }
    )
    (ok true)
  )
)

(define-public (resolve-missing-data
  (submission-id uint)
  (field-id uint)
)
  (let
    (
      (missing-data-record (unwrap! (get-missing-data submission-id field-id) err-not-found))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (map-set missing-data
      { submission-id: submission-id, field-id: field-id }
      (merge missing-data-record { resolved: true })
    )
    (ok true)
  )
)

;; Reminder management
(define-public (send-completion-reminder
  (participant-id uint)
  (crf-id uint)
  (reminder-type (string-ascii 50))
  (priority uint)
  (recipient principal)
)
  (let
    (
      (new-reminder-id (+ (var-get reminder-id-nonce) u1))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (asserts! (is-some (get-expected-submission participant-id crf-id)) err-not-found)
    (asserts! (and (>= priority priority-low) (<= priority priority-urgent)) err-invalid-params)
    (map-set reminders
      { reminder-id: new-reminder-id }
      {
        participant-id: participant-id,
        crf-id: crf-id,
        reminder-type: reminder-type,
        priority: priority,
        sent-to: recipient,
        sent-at: block-height,
        acknowledged: false,
        acknowledged-at: none
      }
    )
    (var-set reminder-id-nonce new-reminder-id)
    (ok new-reminder-id)
  )
)

(define-public (acknowledge-reminder (reminder-id uint))
  (let
    (
      (reminder-data (unwrap! (get-reminder reminder-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get sent-to reminder-data)) err-unauthorized)
    (map-set reminders
      { reminder-id: reminder-id }
      (merge reminder-data {
        acknowledged: true,
        acknowledged-at: (some block-height)
      })
    )
    (ok true)
  )
)

;; Data quality queries
(define-public (raise-data-query
  (submission-id uint)
  (query-id uint)
  (query-description (string-ascii 200))
)
  (let
    (
      (submission-data (unwrap! (get-submission submission-id) err-not-found))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (map-set data-queries
      { submission-id: submission-id, query-id: query-id }
      {
        query-description: query-description,
        raised-by: tx-sender,
        raised-at: block-height,
        resolved: false,
        resolution-note: none,
        resolved-at: none
      }
    )
    (map-set crf-submissions
      { submission-id: submission-id }
      (merge submission-data { has-queries: true })
    )
    (ok true)
  )
)

(define-public (resolve-data-query
  (submission-id uint)
  (query-id uint)
  (resolution-note (string-ascii 200))
)
  (let
    (
      (query-data (unwrap! (get-query submission-id query-id) err-not-found))
    )
    (asserts! (check-coordinator) err-unauthorized)
    (map-set data-queries
      { submission-id: submission-id, query-id: query-id }
      (merge query-data {
        resolved: true,
        resolution-note: (some resolution-note),
        resolved-at: (some block-height)
      })
    )
    (ok true)
  )
)

