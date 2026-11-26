;;; test-capture.el --- ERT tests for the ideas capture and its promotion of 306-capture -*- lexical-binding: t; -*-

;; Tests: 306-capture

;;; Commentary:

;; 306-capture.el moves a note made from a capture into a silo
;; (`my/--move-note-to-silo').  Until 2026-10-24 a file of the same name
;; there was replaced after Emacs's general question, for good (outside
;; audits of 2026-10-24).
;;
;; Promotion (`my/capture-promote-to-note', since 2026-11-26): the
;; container heading of the captures file is refused, a heading outside
;; that file asks first, and a capture is promoted as before.
;;
;; On real files in a temporary folder.  Not covered yet: the questions
;; at C-c C-c (TESTPLAN.org), the key and menu (weekly switch tests).
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-capture.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "205-notes" "306-capture")

(defmacro my/capture-test--with-silos (&rest body)
  "Run BODY with folders `from' and `to' in a fresh temporary folder."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-capture-" t)))
          (from (file-name-as-directory (expand-file-name "inbox" root)))
          (to (file-name-as-directory (expand-file-name "pks" root)))
          ;; The silos lie in the notes folder, which is where a missing
          ;; silo folder is created (`my/notes-ensure-directory-of').
          (my-notes-dir root)
          (inhibit-message t))
     (make-directory from t)
     (unwind-protect
         (progn ,@body)
       (dolist (b (buffer-list))
         (let ((f (buffer-file-name b)))
           (when (and f (string-prefix-p root f))
             (with-current-buffer b (set-buffer-modified-p nil))
             (kill-buffer b))))
       (delete-directory root t))))

(defun my/capture-test--write (file text)
  "Write TEXT to FILE, creating its folder; return FILE."
  (make-directory (file-name-directory file) t)
  (with-temp-file file (insert text))
  file)

(defun my/capture-test--read (file)
  "Return the contents of FILE."
  (with-temp-buffer (insert-file-contents file) (buffer-string)))

(ert-deftest my/capture-test-move-to-silo ()
  "The note moves into the silo, its text unchanged, and a buffer
visiting it follows it to the new name."
  (my/capture-test--with-silos
    (let* ((note (my/capture-test--write (expand-file-name "20261024T100000--a.org" from) "Text.\n"))
           (buf (find-file-noselect note))
           (moved (my/--move-note-to-silo note to)))
      (should (equal moved (expand-file-name "20261024T100000--a.org" to)))
      (should-not (file-exists-p note))
      (should (equal (my/capture-test--read moved) "Text.\n"))
      (should (equal (buffer-file-name buf) moved)))))

(ert-deftest my/capture-test-move-never-replaces ()
  "A file of the same name in the silo: refused before anything moves,
both files as they were, no question asked."
  (my/capture-test--with-silos
    (let ((note (my/capture-test--write (expand-file-name "20261024T100000--a.org" from) "New.\n"))
          (other (my/capture-test--write (expand-file-name "20261024T100000--a.org" to) "Old.\n")))
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) (error "Asked")))
                ((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
        (should-error (my/--move-note-to-silo note to) :type 'user-error))
      (should (equal (my/capture-test--read note) "New.\n"))
      (should (equal (my/capture-test--read other) "Old.\n")))))

;; ============================================================
;; PROMOTION (C-c n c m)
;; ============================================================

(defmacro my/capture-test--with-notes (&rest body)
  "Run BODY with a fresh notes folder: silos and a captures file in it.
Binds `root', and the silo and captures variables to folders in it."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-capture-" t)))
          (my-notes-dir root)
          (my-notes-journal (my/silo-dir-by-role 'journal))
          (my-notes-pks (my/silo-dir-by-role 'notes))
          (my-notes-docu (my/silo-dir-by-role 'docs))
          (my-journal-captures (expand-file-name "captures.org" my-notes-journal))
          (inhibit-message t))
     (dolist (dir (list my-notes-journal my-notes-pks my-notes-docu))
       (make-directory dir t))
     (unwind-protect
         (progn ,@body)
       (dolist (b (buffer-list))
         (let ((f (buffer-file-name (or (buffer-base-buffer b) b))))
           (when (and f (string-prefix-p root f))
             (with-current-buffer b (set-buffer-modified-p nil))
             (kill-buffer b))))
       (delete-directory root t))))

(defconst my/capture-test--captures
  "#+title: Ideas\n\n* Ideas\n\n** One\n:PROPERTIES:\n:CAPTURED: [2026-11-26 Thu 10:00]\n:END:\n\nFirst idea.\n\n** Two\n\nSecond idea.\n"
  "A captures file with two captures.")

(defmacro my/capture-test--no-questions (&rest body)
  "Run BODY failing on any question promotion could ask."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'read-string) (lambda (&rest _) (error "Asked")))
             ((symbol-function 'read-char-choice) (lambda (&rest _) (error "Asked")))
             ((symbol-function 'completing-read) (lambda (&rest _) (error "Asked")))
             ((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked")))
             ((symbol-function 'my/notes-read-keywords) (lambda (&rest _) (error "Asked"))))
     ,@body))

(ert-deftest my/capture-test-promote-refuses-container ()
  "Point on `* Ideas', or on the blank line below it: refused before
any question, the captures file as it was (until 2026-11-26 every
capture went into one note and all were deleted)."
  (my/capture-test--with-notes
    (my/capture-test--write my-journal-captures my/capture-test--captures)
    (with-current-buffer (find-file-noselect my-journal-captures)
      (org-mode)
      (dolist (place '("^\\* Ideas" "^\\* Ideas\n"))
        (goto-char (point-min))
        (re-search-forward place)
        (my/capture-test--no-questions
          (should-error (my/capture-promote-to-note) :type 'user-error))))
    (should (equal (my/capture-test--read my-journal-captures)
                   my/capture-test--captures))
    (should-not (directory-files my-notes-pks nil "\\.org\\'"))))

(ert-deftest my/capture-test-promote-outside-captures-asks ()
  "A heading of another note: asked once; no leaves the note as it was."
  (my/capture-test--with-notes
    (let* ((text "#+title: Other\n\n* A heading\n\nIts text.\n")
           (note (my/capture-test--write
                  (expand-file-name "20261126T100000--other.org" my-notes-pks) text))
           (asked 0))
      (with-current-buffer (find-file-noselect note)
        (org-mode)
        (goto-char (point-min))
        (re-search-forward "^\\* A heading")
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) nil))
                  ((symbol-function 'read-string) (lambda (&rest _) (error "Asked")))
                  ((symbol-function 'my/notes-read-keywords) (lambda (&rest _) (error "Asked"))))
          (should-error (my/capture-promote-to-note) :type 'user-error)))
      (should (= asked 1))
      (should (equal (my/capture-test--read note) text)))))

(ert-deftest my/capture-test-promote-capture-still-works ()
  "A capture in the captures file is promoted as before, with no extra
question: a new note in the silo chosen holds its text, and the capture
is gone while the other stays."
  (my/capture-test--with-notes
    (my/capture-test--write my-journal-captures my/capture-test--captures)
    (with-current-buffer (find-file-noselect my-journal-captures)
      (org-mode)
      (goto-char (point-min))
      (re-search-forward "^First idea")
      (cl-letf (((symbol-function 'read-string) (lambda (_prompt &optional initial &rest _) initial))
                ((symbol-function 'my/notes-read-keywords) (lambda (&rest _) nil))
                ((symbol-function 'read-char-choice) (lambda (&rest _) ?p))
                ((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
        (my/capture-promote-to-note)))
    (let ((notes (directory-files my-notes-pks t "\\.org\\'")))
      (should (= (length notes) 1))
      (should (string-search "First idea." (my/capture-test--read (car notes)))))
    (let ((left (my/capture-test--read my-journal-captures)))
      (should-not (string-search "** One" left))
      (should (string-search "** Two" left)))))

(provide 'test-capture)
;;; test-capture.el ends here
