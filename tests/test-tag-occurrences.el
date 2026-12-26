;;; test-tag-occurrences.el --- ERT tests for 837-tag-occurrences -*- lexical-binding: t; -*-

;; Tests: 837-tag-occurrences

;;; Commentary:

;; Journal notes are written in a temporary folder and the list is asked
;; for through the command itself.  Checked: which days are one
;; occurrence, the intervals and the days nothing is known about, the
;; figures and the years by months under the list, and the comparison
;; with random dates, against a count of every placement.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-tag-occurrences.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "205-notes" "212-transient" "837-tag-occurrences")

(defmacro my/to-test--with-journal (&rest body)
  "Run BODY with an empty journal folder; the day is 2026-06-30."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (file-truename (make-temp-file "mypks-occ-" t))))
          (my-notes-dir root)
          (my-notes-journal (file-name-as-directory (expand-file-name "journal" root)))
          (my/tag-occurrences-tab-name nil)
          (my/tag-occurrences-allowed-hole 0)
          (date-of (symbol-function 'my/date-of))
          (inhibit-message t))
     (make-directory my-notes-journal t)
     (unwind-protect
         (cl-letf (((symbol-function 'my/date-of)
                    (lambda (&optional time) (if time (funcall date-of time) "2026-06-30"))))
           (save-window-excursion ,@body))
       (dolist (b (buffer-list))
         (when (or (string-prefix-p "*Occurrences:" (buffer-name b))
                   (string-prefix-p root (or (buffer-file-name b) "")))
           (with-current-buffer b (set-buffer-modified-p nil))
           (kill-buffer b)))
       (delete-directory root t))))

(defun my/to-test--note (date tags &rest fields)
  "Write the journal note of DATE with TAGS, a list, and FIELDS, lines.
TAGS nil leaves out the line `#+filetags:'."
  (let ((file (expand-file-name
               (format "%sT000000--%s__journal.org" (string-replace "-" "" date) date)
               my-notes-journal))
        (coding-system-for-write 'utf-8))
    (with-temp-file file
      (insert "#+title:      " date "\n")
      (when tags (insert "#+filetags:   :" (string-join (cons "journal" tags) ":") ":\n"))
      (dolist (line fields) (insert line "\n"))
      (insert "\nTekst.\n"))
    file))

(defun my/to-test--rows ()
  "Return the rows of the current list as lists of strings, newest first."
  (mapcar (lambda (entry) (append (cadr entry) nil)) tabulated-list-entries))

(defun my/to-test--ask (label)
  "Run the command, answer LABEL; the list is current afterwards."
  (cl-letf (((symbol-function 'completing-read)
             (lambda (_prompt choices &rest _)
               (should (assoc label choices))
               label)))
    (my/tag-occurrences)))

(defun my/to-test--choices ()
  "Return what the command offers, each with its note count."
  (let (offered)
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt choices &rest _)
                 (setq offered
                       (mapcar (lambda (c)
                                 (cons (car c)
                                       (string-trim
                                        (funcall (plist-get completion-extra-properties
                                                            :annotation-function)
                                                 (car c)))))
                               choices))
                 (caar choices))))
      (my/tag-occurrences))
    offered))

(ert-deftest my/to-test-days-in-a-row-are-one-occurrence ()
  "Days in a row are one row; the interval runs from first day to first
day; single days are occurrences of their own.  Newest first."
  (my/to-test--with-journal
    (dolist (date '("2026-01-30" "2026-01-31" "2026-02-01" "2026-03-15" "2026-03-17"))
      (my/to-test--note date '("choroba")))
    (my/to-test--ask "choroba")
    (should (equal (mapcar (lambda (row) (seq-take row 4)) (my/to-test--rows))
                   '(("2026-03-17" "" "1" "2")
                     ("2026-03-15" "" "1" "44")
                     ("2026-01-30" "2026-02-01" "3" ""))))))

(ert-deftest my/to-test-allowed-hole ()
  "With a hole of 1 allowed, a day missed inside does not end the
occurrence and is not counted among its days; two days missed do."
  (my/to-test--with-journal
    (let ((my/tag-occurrences-allowed-hole 1))
      (dolist (date '("2026-03-02" "2026-03-04" "2026-03-07"))
        (my/to-test--note date '("choroba")))
      (my/to-test--ask "choroba")
      (should (equal (mapcar (lambda (row) (seq-take row 4)) (my/to-test--rows))
                     '(("2026-03-07" "" "1" "5")
                       ("2026-03-02" "2026-03-04" "2" "")))))))

(ert-deftest my/to-test-days-without-a-note-are-unknown ()
  "The days of an interval without a journal note are counted, the days
with a note lacking the tag are not."
  (my/to-test--with-journal
    (my/to-test--note "2026-03-01" '("choroba"))
    (my/to-test--note "2026-03-02" nil)
    (my/to-test--note "2026-03-04" '("praca"))
    (my/to-test--note "2026-03-06" '("choroba"))
    (my/to-test--ask "choroba")
    (should (equal (mapcar (lambda (row) (nth 4 row)) (my/to-test--rows)) '("2" "")))))

(ert-deftest my/to-test-every-day-known-shows-no-count ()
  "An interval with a note on every day has an empty No data column."
  (my/to-test--with-journal
    (my/to-test--note "2026-03-01" '("choroba"))
    (my/to-test--note "2026-03-02" '("praca"))
    (my/to-test--note "2026-03-03" '("choroba"))
    (my/to-test--ask "choroba")
    (should (equal (nth 4 (car (my/to-test--rows))) ""))))

(ert-deftest my/to-test-field-missing-is-unknown-not-none ()
  "A field: none is a day without it, a note lacking the field is
unknown; each entry of the option counts its own values."
  (my/to-test--with-journal
    (my/to-test--note "2026-03-01" nil "#+illness:    significant")
    (my/to-test--note "2026-03-02" nil "#+illness:    none")
    (my/to-test--note "2026-03-03" nil)
    (my/to-test--note "2026-03-04" nil "#+illness:")
    (my/to-test--note "2026-03-05" nil "#+illness:    mild")
    (my/to-test--note "2026-03-06" nil "#+illness:    none")
    (my/to-test--note "2026-03-07" nil "#+illness:    significant")
    (my/to-test--ask "#+illness: mild, significant")
    (should (equal (my/to-test--rows)
                   '(("2026-03-07" "" "1" "2" "")
                     ("2026-03-05" "" "1" "4" "2")
                     ("2026-03-01" "" "1" "" ""))))
    (my/to-test--ask "#+illness: significant")
    (should (equal (my/to-test--rows)
                   '(("2026-03-07" "" "1" "6" "2")
                     ("2026-03-01" "" "1" "" ""))))))

(ert-deftest my/to-test-what-is-offered ()
  "Tags with the number of their notes, the fields that occur; the
keyword of every journal note and a field never matched are left out."
  (my/to-test--with-journal
    (my/to-test--note "2026-03-01" '("choroba" "praca") "#+illness:    mild")
    (my/to-test--note "2026-03-02" '("choroba"))
    (should (equal (my/to-test--choices)
                   '(("#+illness: mild, significant" . "1")
                     ("choroba" . "2") ("praca" . "1"))))))

(ert-deftest my/to-test-tags-of-the-front-matter-win ()
  "The line `#+filetags:' decides, not the file name; without the line
the file name does.  A note of another kind is not read."
  (my/to-test--with-journal
    (rename-file (my/to-test--note "2026-03-01" '("nowy"))
                 (expand-file-name "20260301T000000--2026-03-01__journal_stary.org"
                                   my-notes-journal))
    (rename-file (my/to-test--note "2026-03-02" nil)
                 (expand-file-name "20260302T000000--2026-03-02__journal_nazwa.org"
                                   my-notes-journal))
    (rename-file (my/to-test--note "2026-03-03" '("obcy"))
                 (expand-file-name "20260303T000000--2026-03-03__inne.org"
                                   my-notes-journal))
    (should (equal (mapcar #'car (my/to-test--choices)) '("nazwa" "nowy")))))

(ert-deftest my/to-test-figures-under-the-list ()
  "Mean, median, shortest, longest, days since the last beginning."
  (my/to-test--with-journal
    (dolist (date '("2026-01-01" "2026-01-11" "2026-01-31" "2026-03-02" "2026-06-10"
                    "2026-06-11"))
      (my/to-test--note date '("choroba")))
    (my/to-test--ask "choroba")
    (let ((text (buffer-string)))
      (should (string-search "choroba: 5 occurrences, 6 days in all\n" text))
      (should (string-search
               "Interval in days: mean 40, median 25, shortest 10, longest 100\n" text))
      (should (string-search "Last began on 2026-06-10, 20 days ago\n" text)))))

(ert-deftest my/to-test-median-of-an-odd-count ()
  "The middle one of an odd count, whatever the order."
  (should (equal (my/tag-occurrences--median '(9 1 4)) 4))
  (should (equal (my/tag-occurrences--median '(9 1 4 5)) 4.5)))

(ert-deftest my/to-test-years-by-months ()
  "One mark in the month an occurrence began, a number for several, a
dot where notes say nothing of it, nothing where there are no notes;
sums of the years below."
  (my/to-test--with-journal
    (my/to-test--note "2025-02-10" '("choroba"))
    (my/to-test--note "2025-03-10" '("praca"))
    (my/to-test--note "2025-12-31" '("choroba"))
    (my/to-test--note "2026-01-01" '("choroba"))
    (my/to-test--note "2026-02-05" '("choroba"))
    (my/to-test--note "2026-02-20" '("choroba"))
    (my/to-test--ask "choroba")
    (should (string-search
             (concat "      I    II   III  IV   V    VI   VII  VIII IX   X    XI   XII\n"
                     "2025       ■    ·                                            ■\n"
                     "2026  ·    2\n"
                     "all   ·    3    ·    ·    ·    ·    ·    ·    ·    ·    ·    1\n")
             (buffer-string)))))

(ert-deftest my/to-test-one-occurrence ()
  "A single occurrence is listed, without intervals and without a
comparison with chance."
  (my/to-test--with-journal
    (my/to-test--note "2026-06-29" '("choroba"))
    (my/to-test--ask "choroba")
    (let ((text (buffer-string)))
      (should (equal (my/to-test--rows) '(("2026-06-29" "" "1" "" ""))))
      (should (string-search "choroba: 1 occurrence, 1 day in all\n" text))
      (should (string-search "2026-06-29, 1 day ago" text))
      (should-not (string-search "Interval in days" text))
      (should (string-search "Chance: too few to tell" text)))))

;; ============================================================
;; CHANCE
;; ============================================================

(defun my/to-test--occurrences (spans)
  "Return occurrences for SPANS, a list of (FIRST . LAST) day numbers."
  (let (previous)
    (mapcar (lambda (span)
              (prog1 (list :first (car span) :last (cdr span)
                           :interval (and previous (- (car span) previous)))
                (setq previous (car span))))
            spans)))

(defun my/to-test--every-placement (spans hole)
  "Return the share of placements of SPANS at least as even as they are.
Every placement is tried: the first and the last span stay, the others
keep their order and length, with more than HOLE days between any two."
  (let* ((lengths (mapcar (lambda (s) (- (cdr s) (car s))) spans))
         (end (car (car (last spans))))
         (squares (lambda (starts)
                    (cl-loop for (a b) on starts while b sum (expt (- b a) 2))))
         (observed (funcall squares (mapcar #'car spans)))
         (all 0) (even 0))
    (cl-labels ((place (starts rest)
                  (let ((next (+ (car starts) (car rest) hole 2)))
                    (if (null (cddr rest))
                        (when (<= next end)
                          (cl-incf all)
                          (when (<= (funcall squares (reverse (cons end starts))) observed)
                            (cl-incf even)))
                      (cl-loop for start from next below end
                               do (place (cons start starts) (cdr rest)))))))
      (place (list (car (car spans))) lengths))
    (/ even (float all))))

(ert-deftest my/to-test-chance-agrees-with-every-placement ()
  "The share found by random placements is that of all placements, for
single days and for occurrences of several days."
  (dolist (case '((((0 . 0) (9 . 9) (20 . 20) (31 . 31) (40 . 40)) 0)
                  (((0 . 0) (3 . 3) (20 . 20) (24 . 24) (40 . 40)) 0)
                  (((0 . 4) (9 . 10) (20 . 27) (31 . 31) (40 . 42)) 0)
                  (((0 . 4) (9 . 10) (18 . 22) (31 . 31) (40 . 42)) 2)))
    (pcase-let* ((`(,spans ,hole) case)
                 (my/tag-occurrences-allowed-hole hole)
                 (exact (my/to-test--every-placement spans hole))
                 (found (my/tag-occurrences--by-chance (my/to-test--occurrences spans))))
      ;; Four standard errors of 1000 draws at most 0.063.
      (should (< (abs (- found exact)) 0.063)))))

(ert-deftest my/to-test-chance-of-a-rhythm-and-of-none ()
  "A rhythm of 43 days give or take 2 is hard to get by chance, dates in
two clumps are easy to beat; four occurrences are not compared."
  (let ((rhythm (my/to-test--occurrences
                 '((0 . 0) (43 . 43) (84 . 84) (129 . 129) (172 . 172) (213 . 213)))))
    (should (< (my/tag-occurrences--by-chance rhythm) 0.01))
    (should-not (my/tag-occurrences--by-chance (seq-take rhythm 4))))
  (should (> (my/tag-occurrences--by-chance
              (my/to-test--occurrences
               '((0 . 0) (2 . 2) (4 . 4) (209 . 209) (211 . 211) (213 . 213))))
             0.95)))

(ert-deftest my/to-test-chance-is-the-same-each-time ()
  "The same dates give the same share, as one refresh after another
would otherwise show other figures."
  (let ((dates (my/to-test--occurrences
                '((0 . 0) (30 . 30) (95 . 95) (130 . 130) (190 . 190) (240 . 240)))))
    (should (= (length (seq-uniq (cl-loop repeat 5
                                          collect (my/tag-occurrences--by-chance dates))))
               1))))

(ert-deftest my/to-test-chance-with-one-placement ()
  "Dates that leave no other placement are as even as every random one."
  (should (= (my/tag-occurrences--by-chance
              (my/to-test--occurrences '((0 . 0) (2 . 2) (4 . 4) (6 . 6) (8 . 8))))
             1.0)))

(ert-deftest my/to-test-random-parts ()
  "The parts are as many as asked for, none negative, and add up; with
nothing to share out all are 0."
  (let ((state (cl-make-random-state 7)))
    (dotimes (_ 50)
      (let ((parts (my/tag-occurrences--random-parts 12 5 state)))
        (should (= (length parts) 5))
        (should (= (apply #'+ parts) 12))
        (should (>= (apply #'min parts) 0))))
    (should (equal (my/tag-occurrences--random-parts 0 4 state) '(0 0 0 0)))))

;; ============================================================
;; THE BUFFER AND THE MENU
;; ============================================================

(ert-deftest my/to-test-keys-of-the-list ()
  "SPC shows the note of the first day and stays in the list, RET goes
there; under the list both say that there is no occurrence; g reads the
journal again and keeps the text below."
  (my/to-test--with-journal
    (delete-other-windows)
    (my/to-test--note "2026-03-01" '("choroba"))
    (let ((file (my/to-test--note "2026-05-01" '("choroba"))))
      (my/to-test--note "2026-05-02" '("choroba"))
      (my/to-test--ask "choroba")
      (let ((list (current-buffer)))
        (call-interactively (key-binding (kbd "SPC")))
        (should (eq (window-buffer (selected-window)) list))
        (should (get-buffer-window (get-file-buffer file)))
        (forward-line 1)
        (call-interactively (key-binding (kbd "SPC")))
        (should (= (count-windows) 2))
        (goto-char (point-min))
        (call-interactively (key-binding (kbd "RET")))
        (should (equal (buffer-file-name (window-buffer (selected-window))) file))
        (with-current-buffer list
          (goto-char (point-max))
          (should-error (my/tag-occurrences-visit) :type 'user-error)
          (my/to-test--note "2026-06-01" '("choroba"))
          (call-interactively (key-binding (kbd "g")))
          (should (= (length (my/to-test--rows)) 3))
          (should (string-search "choroba: 3 occurrences" (buffer-string))))))))

(ert-deftest my/to-test-two-tags-two-lists ()
  "Another tag opens a list of its own and leaves the first as it was."
  (my/to-test--with-journal
    (my/to-test--note "2026-03-01" '("choroba"))
    (my/to-test--note "2026-03-02" '("praca"))
    (my/to-test--ask "choroba")
    (my/to-test--ask "praca")
    (should (get-buffer "*Occurrences: praca*"))
    (with-current-buffer "*Occurrences: choroba*"
      (should (equal (caar (my/to-test--rows)) "2026-03-01")))))

(ert-deftest my/to-test-no-tag-at-all ()
  "A journal without tags says so instead of asking."
  (my/to-test--with-journal
    (my/to-test--note "2026-03-01" nil)
    (should-error (my/tag-occurrences) :type 'user-error)))

(ert-deftest my/to-test-switch ()
  "The switch takes the menu entry out and puts it back."
  (let ((entry (lambda () (ignore-errors (transient-get-suffix 'my/notes-find-menu "o")))))
    (should (funcall entry))
    (unwind-protect
        (progn (my/tag-occurrences-mode -1)
               (should-not (funcall entry)))
      (my/tag-occurrences-mode 1))
    (should (funcall entry))))

(provide 'test-tag-occurrences)
;;; test-tag-occurrences.el ends here
