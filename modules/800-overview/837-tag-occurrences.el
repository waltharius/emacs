;;; 837-tag-occurrences.el --- When a tag occurred, and at what intervals -*- lexical-binding: t; -*-

;; MyPKS-Requires: 205-notes
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/tag-occurrences-mode
;; Docs: ~/.emacs.d/function_helper.org::#tag-occurrences

;;; Commentary:
;; Some things in a life seem to happen by chance because they are too
;; rare for memory to notice a rhythm: an illness every eight months, a
;; bad week every winter.  `my/tag-occurrences' (C-c n f o) asks for a tag
;; of the journal notes and lists when it occurred:
;;
;;     From          To             Days  Interval  No data
;;     2026-10-02    2026-10-05        4       212       11
;;     2026-03-04                      1       198
;;     2025-08-18    2025-08-20        3
;;
;; and below the list the mean, median, shortest and longest interval,
;; the years by months, and how often dates placed at random come out as
;; even.  It shows what there is and leaves the judgement to the reader.
;;
;; WHAT IS COUNTED
;; ---------------
;; Days in a row are one occurrence, and an interval runs from first day
;; to first day.  Three days of illness every 43 days would otherwise be
;; intervals of 1, 1, 41, and the rhythm would disappear.
;;
;; Besides tags, a front matter field with chosen values can be asked for
;; (`my/tag-occurrences-fields'), such as `#+illness: significant'.
;;
;; A day without a journal note, or without the field asked for, is
;; UNKNOWN and not a day on which nothing happened.  Such days are counted
;; in the "No data" column: an interval of 90 days with 40 unknown ones may
;; hide an occurrence.
;;
;; The list is Emacs's `tabulated-list-mode', like 835-journal-gaps.el.
;; Optional helpers, each skipped when absent: 323-fixed-tabs.el for the
;; tab, 212-transient.el for the menu entry.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)

(declare-function my/journal-file-date "205-notes" (file))
(declare-function my/journal-keywords "205-notes" (file))
(declare-function my/fixed-tab-goto "101-ui" (name &optional position))

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my-tag-occurrences nil
  "When a tag occurred in the journal, and at what intervals."
  :tag "Tag occurrences"
  :group 'mypks-notes)

(defcustom my/tag-occurrences-fields
  '(("illness" "mild" "significant")
    ("illness" "significant"))
  "Front matter fields offered beside the tags, each with its values.
A day counts when the field holds one of the values.  The same field may
be listed more than once, with other values."
  :type '(repeat (cons (string :tag "Field, without #+")
                       (repeat :tag "Values that count" string)))
  :tag "Fields offered beside the tags"
  :group 'my-tag-occurrences)

(defcustom my/tag-occurrences-allowed-hole 0
  "Days without the tag that do not yet end an occurrence.
With 0 only days in a row are one occurrence.  With 1, an illness noted
on Monday and Wednesday but not on Tuesday is one occurrence too."
  :type 'natnum
  :tag "Days missing inside one occurrence"
  :group 'my-tag-occurrences)

(defcustom my/tag-occurrences-tab-name "Stats"
  "Tab the list opens in; nil for the current window."
  :type '(choice (const :tag "Current window" nil) string)
  :tag "Tab of the list"
  :group 'my-tag-occurrences)

(defconst my/tag-occurrences--least-for-chance 5
  "Occurrences needed before evenness is compared with chance.
Three intervals are easily alike by accident.")

(defconst my/tag-occurrences--draws 1000
  "How many random sets of dates evenness is compared with.")

;; ============================================================
;; READING THE JOURNAL
;; ============================================================

(defun my/tag-occurrences--scan ()
  "Return a record (DATE FILE TAGS FIELDS) for every journal note.
TAGS come from `#+filetags:', or from the file name of a note without
that line.  FIELDS is an alist of the fields of
`my/tag-occurrences-fields' the note has, with their values."
  (let ((names (seq-uniq (mapcar #'car my/tag-occurrences-fields)))
        records)
    (dolist (file (my/notes-files my-notes-journal "\\.org\\'") (nreverse records))
      (when-let* ((date (my/journal-file-date file)))
        (with-temp-buffer
          (insert-file-contents file nil 0 my/note-front-matter-limit)
          (push (list date file
                      (if-let* ((tags (my/note-keyword "filetags")))
                          (split-string tags ":" t "[ \t]+")
                        (my/journal-keywords file))
                      (delq nil (mapcar (lambda (name)
                                          (when-let* ((value (my/note-keyword name)))
                                            (cons name value)))
                                        names)))
                records))))))

;; A SUBJECT is what is asked for: a tag, as a string, or an entry of
;; `my/tag-occurrences-fields', as a list (FIELD VALUE...).

(defun my/tag-occurrences--label (subject)
  "Return SUBJECT as shown to the reader."
  (if (stringp subject)
      subject
    (format "#+%s: %s" (car subject) (string-join (cdr subject) ", "))))

(defun my/tag-occurrences--status (record subject)
  "Say whether SUBJECT occurred in the note of RECORD: `yes', `no' or nil.
Nil means unknown: the note does not have the field asked for."
  (pcase-let ((`(,_ ,_ ,tags ,fields) record))
    (if (stringp subject)
        (if (member subject tags) 'yes 'no)
      (when-let* ((value (cdr (assoc (car subject) fields))))
        (if (member value (cdr subject)) 'yes 'no)))))

(defun my/tag-occurrences--subjects (records)
  "Return an alist (SUBJECT . NOTES) of what RECORDS can be asked for.
NOTES is the number of notes it occurs in.  The tag every journal note
carries is left out."
  (let ((counts (make-hash-table :test #'equal))
        subjects)
    (dolist (record records)
      (dolist (tag (seq-uniq (nth 2 record)))
        (unless (equal tag "journal")
          (cl-incf (gethash tag counts 0))))
      (dolist (field my/tag-occurrences-fields)
        (when (eq (my/tag-occurrences--status record field) 'yes)
          (cl-incf (gethash field counts 0)))))
    (maphash (lambda (subject notes) (push (cons subject notes) subjects)) counts)
    (sort subjects (lambda (a b) (string< (my/tag-occurrences--label (car a))
                                          (my/tag-occurrences--label (car b)))))))

(defun my/tag-occurrences--read (records)
  "Ask which subject of RECORDS to show, and return it."
  (let* ((choices (mapcar (lambda (entry)
                            (cons (my/tag-occurrences--label (car entry)) entry))
                          (or (my/tag-occurrences--subjects records)
                              (user-error "No journal note has a tag"))))
         (completion-extra-properties
          (list :annotation-function
                (lambda (label)
                  (format "  %d" (cddr (assoc label choices)))))))
    (cadr (assoc (completing-read "When did it occur (tag): " choices nil t)
                 choices))))

;; ============================================================
;; OCCURRENCES AND INTERVALS
;; ============================================================

(defun my/tag-occurrences--known (records subject)
  "Return a hash of the days RECORDS say anything about SUBJECT on.
Keys are day numbers (`my/date-day-number')."
  (let ((known (make-hash-table)))
    (dolist (record records known)
      (when (my/tag-occurrences--status record subject)
        (puthash (my/date-day-number (car record)) t known)))))

(defun my/tag-occurrences--find (records subject)
  "Return the occurrences of SUBJECT in RECORDS, oldest first.
Each is a plist: :from and :to, the first and last day as dates; :first
and :last, the same as day numbers; :days, the days noted; :file, the
note of the first day; and, from the second occurrence on, :interval,
the days since the first day of the previous one, and :unknown, the
days in between that nothing is known about."
  (let ((known (my/tag-occurrences--known records subject))
        (days (sort (seq-uniq
                     (seq-filter (lambda (record)
                                   (eq (my/tag-occurrences--status record subject) 'yes))
                                 records)
                     (lambda (a b) (equal (car a) (car b))))
                    (lambda (a b) (string< (car a) (car b)))))
        found)
    (dolist (record days (nreverse found))
      (let* ((date (car record))
             (number (my/date-day-number date))
             (previous (car found)))
        (if (and previous
                 (<= (- number (plist-get previous :last) 1)
                     my/tag-occurrences-allowed-hole))
            (setcar found (thread-first previous
                                        (plist-put :to date)
                                        (plist-put :last number)
                                        (plist-put :days (1+ (plist-get previous :days)))))
          (push (append
                 (list :from date :to date :first number :last number
                       :days 1 :file (nth 1 record))
                 (when previous
                   (list :interval (- number (plist-get previous :first))
                         :unknown (cl-loop for day from (1+ (plist-get previous :last))
                                           below number
                                           count (not (gethash day known))))))
                found))))))

(defun my/tag-occurrences--median (numbers)
  "Return the median of NUMBERS, a list that is not empty."
  (let* ((sorted (sort (copy-sequence numbers) #'<))
         (middle (/ (length sorted) 2)))
    (if (cl-oddp (length sorted))
        (nth middle sorted)
      (/ (+ (nth (1- middle) sorted) (nth middle sorted)) 2.0))))

;; ============================================================
;; HOW EVEN IS EVEN
;; ============================================================
;; Even intervals also come up by accident, the more easily the fewer
;; there are.  The question asked here: with the first and the last
;; occurrence where they are, each as long as it was, and the others
;; placed anywhere between them, how often do the intervals come out at
;; least as even?
;;
;; The sum of the intervals is the same in every such placement, so the
;; sum of their squares orders the placements by evenness: the smaller,
;; the more even.  Random placements keep the hole that separates two
;; occurrences; without it they would hold intervals that merging makes
;; impossible, look less even than they can be, and every tag would seem
;; regular.

(defun my/tag-occurrences--random-parts (total parts state)
  "Return PARTS random non-negative integers whose sum is TOTAL.
Every such list is equally likely.  STATE is the random state used.
The dividers between the parts are a random subset of TOTAL + PARTS - 1
places, chosen by Floyd's algorithm."
  (let ((chosen (make-hash-table))
        (places (+ total parts -1))
        (before -1)
        result)
    (cl-loop for place from total below places
             for pick = (cl-random (1+ place) state)
             do (puthash (if (gethash pick chosen) place pick) t chosen))
    (dolist (divider (sort (hash-table-keys chosen) #'<))
      (push (- divider before 1) result)
      (setq before divider))
    (cons (- places before 1) result)))

(defun my/tag-occurrences--by-chance (occurrences)
  "Return how often random dates are at least as even as OCCURRENCES.
A share from 0 to 1, or nil with too few occurrences to tell.  The same
OCCURRENCES always give the same answer."
  (when (>= (length occurrences) my/tag-occurrences--least-for-chance)
    (let* ((intervals (delq nil (mapcar (lambda (o) (plist-get o :interval)) occurrences)))
           ;; The shortest interval that can follow each occurrence.
           (shortest (mapcar (lambda (o)
                               (+ (- (plist-get o :last) (plist-get o :first)) 2
                                  my/tag-occurrences-allowed-hole))
                             (butlast occurrences)))
           (free (- (apply #'+ intervals) (apply #'+ shortest)))
           (squares (lambda (numbers) (cl-loop for n in numbers sum (* n n))))
           (observed (funcall squares intervals))
           (state (cl-make-random-state 1)))
      (/ (cl-loop repeat my/tag-occurrences--draws
                  count (<= (funcall squares
                                     (cl-mapcar #'+ shortest
                                                (my/tag-occurrences--random-parts
                                                 free (length intervals) state)))
                            observed))
         (float my/tag-occurrences--draws)))))

;; ============================================================
;; THE TEXT UNDER THE LIST
;; ============================================================

(defconst my/tag-occurrences--months
  '("I" "II" "III" "IV" "V" "VI" "VII" "VIII" "IX" "X" "XI" "XII")
  "Month names of the strip, the same in every language.")

(defun my/tag-occurrences--plural (count noun)
  "Return COUNT with NOUN, in the plural unless COUNT is 1."
  (format "%d %s%s" count noun (if (= count 1) "" "s")))

(defun my/tag-occurrences--number (number)
  "Return NUMBER with one decimal, or none when it is whole."
  (string-remove-suffix ".0" (format "%.1f" number)))

(defun my/tag-occurrences--summary (label occurrences)
  "Return the lines about OCCURRENCES of the subject called LABEL."
  (let ((intervals (delq nil (mapcar (lambda (o) (plist-get o :interval)) occurrences)))
        (last (car (last occurrences))))
    (concat
     (format "%s: %s, %s in all\n" label
             (my/tag-occurrences--plural (length occurrences) "occurrence")
             (my/tag-occurrences--plural
              (apply #'+ (mapcar (lambda (o) (plist-get o :days)) occurrences)) "day"))
     (when intervals
       (format "Interval in days: mean %s, median %s, shortest %d, longest %d\n"
               (my/tag-occurrences--number
                (/ (apply #'+ intervals) (float (length intervals))))
               (my/tag-occurrences--number (my/tag-occurrences--median intervals))
               (apply #'min intervals) (apply #'max intervals)))
     (format "Last began on %s, %s ago\n" (plist-get last :from)
             (my/tag-occurrences--plural
              (my/date-days-between (plist-get last :from) (my/date-of)) "day")))))

(defun my/tag-occurrences--strip (occurrences known-months)
  "Return the years by months of OCCURRENCES, counted by their first day.
KNOWN-MONTHS are the months (\"YYYY-MM\") something is known about; the
others stay empty.  Several years get a last row with their sums."
  (let* ((months (mapcar (lambda (o) (substring (plist-get o :from) 0 7)) occurrences))
         (first-year (string-to-number (car months)))
         (this-year (max (string-to-number (my/date-of))
                         (string-to-number (car (last months)))))
         (row (lambda (name cells)
                (concat (string-trim-right
                         (apply #'concat (format "%-6s" name)
                                (mapcar (lambda (cell) (format "%-5s" cell)) cells)))
                        "\n"))))
    (concat
     (funcall row "" my/tag-occurrences--months)
     (cl-loop for year from first-year to this-year
              concat (funcall row year
                              (cl-loop for m from 1 to 12
                                       for month = (format "%04d-%02d" year m)
                                       for count = (seq-count (lambda (x) (equal x month))
                                                              months)
                                       collect (cond ((> count 1) count)
                                                     ((= count 1) "■")
                                                     ((member month known-months) "·")
                                                     (t "")))))
     (when (> this-year first-year)
       (funcall row "all"
                (cl-loop for m from 1 to 12
                         for month = (format "-%02d" m)
                         for count = (seq-count (lambda (x) (string-suffix-p month x))
                                                months)
                         collect (if (zerop count) "·" count))))
     "■ began in this month (a number: that many)   · none   empty: no data\n")))

(defun my/tag-occurrences--chance-line (occurrences)
  "Return the line comparing the evenness of OCCURRENCES with chance."
  (let ((share (my/tag-occurrences--by-chance occurrences)))
    (cond
     ((null share)
      (format "Chance: too few to tell (at least %d occurrences are needed)\n"
              my/tag-occurrences--least-for-chance))
     (t
      (format (concat "Chance: %s of random sets of dates are at least this even.\n"
                      "The lower, the less it looks like chance: a hint, not a proof.\n")
              (if (zerop share)
                  "fewer than 0.1%"
                (concat (my/tag-occurrences--number (* 100 share)) "%")))))))

;; ============================================================
;; THE LIST
;; ============================================================

(defvar-local my/tag-occurrences--subject nil
  "What the current list shows: a tag, or a field with its values.")

(defun my/tag-occurrences--entries (occurrences)
  "Return OCCURRENCES as `tabulated-list-entries', newest first."
  (mapcar
   (lambda (o)
     (let ((interval (plist-get o :interval))
           (unknown (plist-get o :unknown)))
       (list (plist-get o :file)
             (vector (plist-get o :from)
                     (if (= (plist-get o :first) (plist-get o :last)) "" (plist-get o :to))
                     (number-to-string (plist-get o :days))
                     (if interval (number-to-string interval) "")
                     (if (and unknown (> unknown 0)) (number-to-string unknown) "")))))
   (reverse occurrences)))

(defun my/tag-occurrences--fill (records)
  "Write into the current list what RECORDS say about its subject."
  (let* ((subject my/tag-occurrences--subject)
         (label (my/tag-occurrences--label subject))
         (occurrences (my/tag-occurrences--find records subject))
         (inhibit-read-only t))
    (setq tabulated-list-entries (my/tag-occurrences--entries occurrences))
    (tabulated-list-print t)
    (save-excursion
      (goto-char (point-max))
      (insert "\n"
              (if (null occurrences)
                  (format "%s: no occurrence\n" label)
                (concat
                 (my/tag-occurrences--summary label occurrences)
                 "\n"
                 (my/tag-occurrences--strip
                  occurrences
                  (seq-uniq
                   (cl-loop for record in records
                            when (my/tag-occurrences--status record subject)
                            collect (substring (car record) 0 7))))
                 "\n"
                 (my/tag-occurrences--chance-line occurrences)))))))

(defun my/tag-occurrences-refresh (&rest _)
  "Read the journal again and rebuild the list."
  (interactive nil my/tag-occurrences-list-mode)
  (my/tag-occurrences--fill (my/tag-occurrences--scan)))

(defun my/tag-occurrences--show ()
  "Show the note of the occurrence on this line in another window; return it."
  (display-buffer
   (find-file-noselect (or (tabulated-list-get-id)
                           (user-error "No occurrence on this line")))
   ;; The window used last, so that going through the list does not pile
   ;; up windows; a new one to the right when the list is alone.
   '((display-buffer-reuse-window display-buffer-use-some-window
                                  display-buffer-in-direction)
     (inhibit-same-window . t)
     (direction . right))))

(defun my/tag-occurrences-visit ()
  "Go to the note of the first day of the occurrence on this line."
  (interactive nil my/tag-occurrences-list-mode)
  (select-window (my/tag-occurrences--show)))

(defun my/tag-occurrences-preview ()
  "Show the note of the first day of this occurrence, staying in the list."
  (interactive nil my/tag-occurrences-list-mode)
  (my/tag-occurrences--show))

(defvar my/tag-occurrences-list-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") #'my/tag-occurrences-visit)
    (define-key map (kbd "SPC") #'my/tag-occurrences-preview)
    (define-key map (kbd "t")   #'my/tag-occurrences)
    (define-key map (kbd "g")   #'my/tag-occurrences-refresh)
    ;; Both print the list alone, without the text under it.
    (define-key map (kbd "{")   #'undefined)
    (define-key map (kbd "}")   #'undefined)
    map)
  "Keymap for `my/tag-occurrences-list-mode'.")

;; No column can be sorted by: an interval belongs to the row above and
;; the row below it.
(define-derived-mode my/tag-occurrences-list-mode tabulated-list-mode "Occurrences"
  "Major mode listing when a tag occurred.
\\{my/tag-occurrences-list-mode-map}"
  (setq tabulated-list-format
        [("From" 12 nil) ("To" 12 nil) ("Days" 6 nil :right-align t)
         ("Interval" 9 nil :right-align t) ("No data" 8 nil :right-align t)])
  (setq-local truncate-lines t)
  (setq-local revert-buffer-function #'my/tag-occurrences-refresh)
  (tabulated-list-init-header)
  (hl-line-mode 1))

;;;###autoload
(defun my/tag-occurrences ()
  "Ask for a tag of the journal notes and list when it occurred.
Each tag has a list of its own, so that two can stand side by side.

Keys in the list:
  RET  go to the note of the first day
  SPC  show that note, staying in the list
  t    another tag
  g    read the journal again"
  (interactive)
  (let* ((records (my/tag-occurrences--scan))
         (subject (my/tag-occurrences--read records))
         (buffer (get-buffer-create
                  (format "*Occurrences: %s*" (my/tag-occurrences--label subject)))))
    (with-current-buffer buffer
      (my/tag-occurrences-list-mode)
      (setq my/tag-occurrences--subject subject)
      (my/tag-occurrences--fill records)
      (goto-char (point-min)))
    (when (and my/tag-occurrences-tab-name (fboundp 'my/fixed-tab-goto))
      (my/fixed-tab-goto my/tag-occurrences-tab-name))
    (switch-to-buffer buffer)))

;; ============================================================
;; ON AND OFF
;; ============================================================

(defconst my/tag-occurrences--menu-entries
  '((insert my/notes-find-menu "q" ("o" "Occurrences of a tag" my/tag-occurrences)))
  "Menu entries of this module, for `my/transient-entries'.")

(define-minor-mode my/tag-occurrences-mode
  "Occurrences of a tag as a module, switched on and off.
On: o in the Find menu (C-c n f).  Off: the entry is gone and the command
remains for M-x.  Customize saves the position in this machine's
settings."
  :global t
  :init-value t
  :group 'my-tag-occurrences
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/tag-occurrences-mode my/tag-occurrences--menu-entries))))

(my/tag-occurrences-mode (if my/tag-occurrences-mode 1 -1))

(provide '837-tag-occurrences)
;;; 837-tag-occurrences.el ends here
