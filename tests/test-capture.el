;;; test-capture.el --- ERT tests for the ideas capture and its promotion of 306-capture -*- lexical-binding: t; -*-

;; Tests: 306-capture 000-core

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
;; The SOURCE link (since 2026-11-26): made by Org and taken literally,
;; a Markdown note named by its title, none from a buffer with no file;
;; `my/org-capture-origin' of 000-core.el, which 437-tasks shares.
;;
;; Filing under an existing heading (since 2026-11-26): the text goes
;; into the heading's own text, before its first subheading.
;;
;; Since 2026-11-27: the selection as a quote, the link to a heading,
;; and the names offered by 206-similar-names.el.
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
                ;; The silo prompt of a new note: RET takes its default,
                ;; the notes silo.
                ((symbol-function 'completing-read)
                 (lambda (prompt _collection &optional _p _r _i _h default &rest _)
                   (should (equal prompt "Save in: "))
                   default))
                ((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
        (my/capture-promote-to-note)))
    (let ((notes (directory-files my-notes-pks t "\\.org\\'")))
      (should (= (length notes) 1))
      (should (string-search "First idea." (my/capture-test--read (car notes)))))
    (let ((left (my/capture-test--read my-journal-captures)))
      (should-not (string-search "** One" left))
      (should (string-search "** Two" left)))))

(ert-deftest my/capture-test-promote-ignores-last-path ()
  "The promoted text goes into the note `denote' made, not into the note
`denote-last-path' names: only `denote-org-capture' sets that, so it can
name an older note still open (2026-12-12)."
  (my/capture-test--with-notes
    (my/capture-test--write my-journal-captures my/capture-test--captures)
    (let* ((older (my/capture-test--write
                   (expand-file-name "20261201T100000--older.org" my-notes-pks)
                   "#+title: Older\n"))
           (denote-last-path older))
      (find-file-noselect older)
      (with-current-buffer (find-file-noselect my-journal-captures)
        (org-mode)
        (goto-char (point-min))
        (re-search-forward "^First idea")
        (cl-letf (((symbol-function 'read-string) (lambda (_prompt &optional initial &rest _) initial))
                  ((symbol-function 'my/notes-read-keywords) (lambda (&rest _) nil))
                  ((symbol-function 'completing-read)
                   (lambda (_prompt _collection &optional _p _r _i _h default &rest _) default))
                  ((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
          (my/capture-promote-to-note)))
      (should (equal (my/capture-test--read older) "#+title: Older\n"))
      (let ((new (seq-remove (lambda (f) (equal f older))
                             (directory-files my-notes-pks t "\\.org\\'"))))
        (should (= (length new) 1))
        (should (string-search "First idea." (my/capture-test--read (car new))))))))

;; ============================================================
;; THE SOURCE LINK OF A CAPTURE (C-c n c i)
;; ============================================================

(defvar my/capture-test--prompt nil
  "The \"File under\" prompt of the last `my/capture-test--capture'.")

(defvar my/capture-test--collection nil
  "The completion collection of that prompt.")

(defun my/capture-test--capture (text &optional destination title keep)
  "Capture TEXT from the current buffer with C-c n c i and file it.
The link is kept (y) unless KEEP is the symbol `no'; DESTINATION is the answer to \"File under\", by
default empty (the capture stays under its own heading).  TITLE, when
given, is typed on the capture's `**' line first.  Returns the number
of minibuffer questions asked besides the destination, which should be
none."
  (let ((extra 0) (asked 0))
    (cl-letf (((symbol-function 'read-key) (lambda (&rest _) (if (eq keep 'no) ?n ?y)))
              ((symbol-function 'read-string)
               (lambda (&rest _) (cl-incf extra) ""))
              ((symbol-function 'completing-read)
               (lambda (prompt &optional collection &rest _)
                 (if (string-prefix-p "File " prompt)
                     (progn (cl-incf asked)
                            (setq my/capture-test--prompt prompt
                                  my/capture-test--collection collection)
                            (or destination ""))
                   (cl-incf extra)
                   ""))))
      (my/capture-idea)
      (insert text)
      (when title
        (save-excursion
          (goto-char (point-min))
          (end-of-line)
          (insert title)))
      (org-capture-finalize))
    (should (= asked 1))
    extra))

(defun my/capture-test--source ()
  "Return the SOURCE property of the last capture, or nil."
  (with-current-buffer (find-file-noselect my-journal-captures)
    (revert-buffer t t t)
    (org-mode)
    (goto-char (point-max))
    (re-search-backward "^\\*\\* ")
    (org-entry-get (point) "SOURCE")))

(ert-deftest my/capture-test-source-link-literal ()
  "A title ending in `]', holding `%^{...}', `%(...)' and `%U': the link
is whole, its description the title, no prompt opens and nothing is
evaluated (until 2026-11-26 the link ended early and `%^{x}' prompted)."
  (my/capture-test--with-notes
    (let* ((evaluated nil)
           (title "Kant 50%U %^{x} %(setq evaluated t) [KrV]")
           (note (my/capture-test--write
                  (expand-file-name "20261126T100000--kant.org" my-notes-pks)
                  (format "#+title: %s\n" title))))
      (ignore evaluated)
      (with-current-buffer (find-file-noselect note)
        (should (= (my/capture-test--capture "A thought.") 0)))
      (should-not evaluated)
      (should (equal (my/capture-test--source)
                     (org-link-make-string "denote:20261126T100000" title))))))

(ert-deftest my/capture-test-source-markdown-title ()
  "A Markdown note is named by the title in its front matter, not by
its whole file name."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100001--markdown-note__tag.md" my-notes-pks)
                 "---\ntitle:      \"Markdown note\"\n---\n\nText.\n")))
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "A thought."))
      (should (equal (my/capture-test--source)
                     "[[denote:20261126T100001][Markdown note]]")))))

(ert-deftest my/capture-test-source-none-without-file ()
  "From a buffer with no file: no SOURCE at all, so no link question."
  (my/capture-test--with-notes
    (with-temp-buffer
      (org-mode)
      (cl-letf (((symbol-function 'read-key)
                 (lambda (&rest _) (error "Asked about the link")))
                ((symbol-function 'completing-read) (lambda (&rest _) "")))
        (my/capture-idea)
        (insert "From nowhere.")
        (org-capture-finalize)))
    (should-not (my/capture-test--source))
    (should (string-search "From nowhere." (my/capture-test--read my-journal-captures)))))

(ert-deftest my/capture-test-link-question-leaves-point ()
  "The link question is asked with point where the writer left it.
Until 2026-11-26 the cursor stood on the capture's heading during it,
which read as an invitation to type a title there, and the first key
typed answered the question."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100005--c.org" my-notes-pks)
                 "#+title: Gamma\n"))
          expected seen)
      (with-current-buffer (find-file-noselect note)
        (cl-letf (((symbol-function 'read-key)
                   (lambda (&rest _) (setq seen (point)) ?n))
                  ((symbol-function 'completing-read) (lambda (&rest _) "")))
          (my/capture-idea)
          (insert "A thought.")
          (setq expected (point))
          (org-capture-finalize)))
      (should (equal seen expected))
      ;; n still drops the link.
      (should-not (my/capture-test--source)))))

(ert-deftest my/capture-test-origin-of-buffer ()
  "`my/org-capture-origin' (000-core.el): a Denote Org note, a file with
no identifier, and a buffer with no file."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100002--a.org" my-notes-pks)
                 "#+title: A note\n"))
          (plain (my/capture-test--write (expand-file-name "plain.txt" root) "x\n")))
      (should (equal (my/org-capture-origin (find-file-noselect note))
                     '("denote:20261126T100002" . "A note")))
      (should (equal (my/org-capture-origin (find-file-noselect plain))
                     (cons (concat "file:" (expand-file-name "plain.txt" root)) "plain")))
      (with-temp-buffer
        (should-not (my/org-capture-origin))))))

;; ============================================================
;; FILING UNDER AN EXISTING HEADING
;; ============================================================

(ert-deftest my/capture-test-file-under-heading-with-child ()
  "A heading with a subheading: the text goes at the end of the
heading's own text, before the subheading, not under the subheading
(until 2026-11-26).  The source line is compared with the heading's own
last one, so the same note adds none."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100003--a.org" my-notes-pks)
                 "#+title: Alpha\n")))
      (my/capture-test--write
       my-journal-captures
       (concat "#+title: Ideas\n\n* Ideas\n\n** Foo\n"
               ":PROPERTIES:\n:SOURCE: [[denote:20261126T100003][Alpha]]\n:END:\n\n"
               "First.\n\n*** Sub\n\nSource: [[denote:20261126T999999][Beta]]\n\nChild text.\n\n"
               "** Other\n\nX.\n"))
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "Second." "Foo"))
      (let ((text (my/capture-test--read my-journal-captures)))
        (should (string-search "First.\nSecond.\n\n*** Sub" text))
        (should (string-search "Child text.\n\n** Other" text))
        (with-temp-buffer
          (insert text)
          (should (= (how-many "^Source:" (point-min) (point-max)) 1)))))))

(ert-deftest my/capture-test-file-under-heading-without-child ()
  "A heading with no subheading: the text goes directly below its last
line, as before; a new source gets its own line."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100004--b.org" my-notes-pks)
                 "#+title: Beta\n")))
      (my/capture-test--write
       my-journal-captures
       "#+title: Ideas\n\n* Ideas\n\n** Foo\n\n- one\n\n** Other\n\nX.\n")
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "- two" "Foo"))
      ;; A blank line above a new source line, none below it
      ;; (2026-11-26).
      (should (string-search
               "- one\n\nSource: [[denote:20261126T100004][Beta]] — "
               (my/capture-test--read my-journal-captures)))
      (should (string-match-p
               "Source: \\[\\[denote:20261126T100004\\]\\[Beta\\]\\] — \\[[^]\n]+\\]\n- two"
               (my/capture-test--read my-journal-captures)))
      (should (string-search "- two\n\n** Other"
                             (my/capture-test--read my-journal-captures))))))

(defconst my/capture-test--threads
  (concat "#+title: Ideas\n\n* Ideas\n\n** Foo\n\nFirst.\n\n*** Sub\n\nChild text.\n\n"
          "** Other\n\nX.\n")
  "A captures file with a thread `Foo' holding a subheading, and `Other'.")

(ert-deftest my/capture-test-titled-under-existing-heading ()
  "A titled capture filed under an existing heading becomes its last
subheading, source line under the headline, then the text; the prompt
names the title.  Until 2026-11-26 the title became a paragraph."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100006--d.org" my-notes-pks)
                 "#+title: Delta\n")))
      (my/capture-test--write my-journal-captures my/capture-test--threads)
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "test1" "Foo" "Test 1"))
      (should (string-search "«Test 1»" my/capture-test--prompt))
      (let ((text (my/capture-test--read my-journal-captures)))
        (should (string-match-p
                 (concat "Child text\\.\n\n\\*\\*\\* Test 1\n"
                         "Source: \\[\\[denote:20261126T100006\\]\\[Delta\\]\\] — \\[[^]\n]+\\]\n"
                         "test1\n\n\\*\\* Other")
                 text))
        (should-not (string-match-p "^\\*\\* Test 1" text))
        (should (string-search "First.\n\n*** Sub" text))))))

(ert-deftest my/capture-test-titled-under-new-heading ()
  "A titled capture with a new name typed: a new `**' heading of that
name under Ideas, the capture as its subheading.  Until 2026-11-26 the
name replaced the title."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100007--e.org" my-notes-pks)
                 "#+title: Epsilon\n")))
      (my/capture-test--write my-journal-captures my/capture-test--threads)
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "test2" "New thread" "Test 2"))
      (let ((text (my/capture-test--read my-journal-captures)))
        (should (string-match-p
                 ;; No blank line under a heading with no text (2026-11-26f).
                 (concat "X\\.\n\n\\*\\* New thread\n\\*\\*\\* Test 2\n"
                         "Source: \\[\\[denote:20261126T100007\\]\\[Epsilon\\]\\] — \\[[^]\n]+\\]\n"
                         "test2\n\\'")
                 text))
        (should-not (string-match-p "^\\*\\* Test 2" text))))))

(ert-deftest my/capture-test-titled-alone-and-untitled-renamed ()
  "Unchanged cases: a titled capture with no answer stays `** title'
with its drawer; an untitled one with a name typed is named with it."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100008--f.org" my-notes-pks)
                 "#+title: Zeta\n")))
      (my/capture-test--write my-journal-captures my/capture-test--threads)
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "alone" "" "Test 3")
        (should (string-search "«Test 3»" my/capture-test--prompt))
        (my/capture-test--capture "named" "Named here")
        (should-not (string-search "«" my/capture-test--prompt)))
      (let ((text (my/capture-test--read my-journal-captures)))
        (should (string-match-p "\\*\\* Test 3\n:PROPERTIES:\n:SOURCE: " text))
        (should (string-match-p "\\*\\* Named here\n:PROPERTIES:\n:SOURCE: " text))))))

(ert-deftest my/capture-test-note-fragment-spacing ()
  "In a promoted note a source line has a blank line above it and its
text directly below; the same origin again is not labelled."
  (should (equal (my/--note-fragment
                  '(("[[denote:1][A]] — [d1]" . "one")
                    ("[[denote:1][A]] — [d2]" . "\ntwo")
                    ("[[denote:2][B]] — [d3]" . "- three")))
                 "Source: [[denote:1][A]] — [d1]\none\n\ntwo\n\nSource: [[denote:2][B]] — [d3]\n- three\n")))

(defun my/capture-test--annotation (heading)
  "Return the note shown beside HEADING in the last \"File under\" prompt."
  (let ((collection my/capture-test--collection))
    (when (functionp collection)
      (when-let* ((annotate (alist-get 'annotation-function
                                       (cdr (funcall collection "" nil 'metadata)))))
        (funcall annotate heading)))))

(ert-deftest my/capture-test-no-blank-under-empty-heading ()
  "Under a heading with no text (a drawer is not text), neither a titled
capture nor an untitled one with a source line gets a blank line
above it; under one with text both do."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100009--g.org" my-notes-pks)
                 "#+title: Eta\n")))
      (my/capture-test--write
       my-journal-captures
       (concat "#+title: Ideas\n\n* Ideas\n\n** Empty\n\n"
               "** Drawer only\n:PROPERTIES:\n:CAPTURED: [2026-11-26 Thu 10:00]\n:END:\n\n"
               "** Texted\n\nSome text.\n"))
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "one" "Empty" "T1")
        (my/capture-test--capture "two" "Drawer only")
        (my/capture-test--capture "three" "Texted" "T3"))
      (let ((text (my/capture-test--read my-journal-captures)))
        (should (string-search "** Empty\n*** T1\nSource: " text))
        (should (string-search ":END:\nSource: [[denote:20261126T100009][Eta]]" text))
        (should (string-search "Some text.\n\n*** T3\nSource: " text))))))

(ert-deftest my/capture-test-prompt-notes-headings-with-the-link ()
  "Headings already linking to the note are noted in the prompt (a
SOURCE of their own, a Source: line, a subheading's), in file order;
none when the link was dropped."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100010--h.org" my-notes-pks)
                 "#+title: Theta\n")))
      (my/capture-test--write
       my-journal-captures
       (concat "#+title: Ideas\n\n* Ideas\n\n"
               "** Alpha\n\nNo link.\n\n"
               "** Foo\n:PROPERTIES:\n:SOURCE: [[denote:20261126T100010][Old title]]\n:END:\n\nA.\n\n"
               "Source: [[denote:20261126T100010][Theta]] — [2026-11-26 Thu 10:00]\nB.\n\n"
               "** Bar\n\n*** Sub\nSource: [[denote:20261126T100010][Theta]] — [2026-11-26 Thu 11:00]\nC.\n"))
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "x" ""))
      (should (equal (all-completions "" my/capture-test--collection)
                     '("Alpha" "Foo" "Bar")))
      (should-not (my/capture-test--annotation "Alpha"))
      (should (string-search "has a link to this note  [2]"
                             (my/capture-test--annotation "Foo")))
      (should (string-search "has a link to this note"
                             (my/capture-test--annotation "Bar")))
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "y" "" nil 'no))
      (should-not (my/capture-test--annotation "Foo")))))

(ert-deftest my/capture-test-titled-into-same-titled-subheading ()
  "A titled capture filed under a heading that already has a subheading
of that title adds its text there, as an untitled one does under a
`**' (until 2026-11-26: a second `*** T1').  The next heading keeps a
blank line above it."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100011--i.org" my-notes-pks)
                 "#+title: Iota\n")))
      (my/capture-test--write
       my-journal-captures
       (concat "#+title: Ideas\n\n* Ideas\n\n** New thread\n*** T1\n*** T2\n"
               "Source: [[denote:20261126T999999][Other]] — [2026-11-26 Thu 10:00]\nkolejny\n"))
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "Doda pod T1" "New thread" "T1")
        (my/capture-test--capture "Again" "New thread" "T1"))
      (let ((text (my/capture-test--read my-journal-captures)))
        (should (= (with-temp-buffer (insert text) (how-many "^\\*\\*\\* T1$" (point-min) (point-max))) 1))
        (should (string-match-p
                 (concat "\\*\\*\\* T1\nSource: \\[\\[denote:20261126T100011\\]\\[Iota\\]\\] — \\[[^]\n]+\\]\n"
                         "Doda pod T1\nAgain\n\n\\*\\*\\* T2\n")
                 text))))))

(ert-deftest my/capture-test-destination-is-the-level-2-heading ()
  "The heading chosen is the `**' of that name under Ideas, not a `***'
of the same name earlier in the file."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100012--j.org" my-notes-pks)
                 "#+title: Kappa\n")))
      (my/capture-test--write
       my-journal-captures
       "#+title: Ideas\n\n* Ideas\n\n** A\n\n*** Foo\n\nx\n\n** Foo\n\ny\n")
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "z" "Foo" nil 'no))
      (should (string-search "*** Foo\n\nx\n\n** Foo\n\ny\nz\n"
                             (my/capture-test--read my-journal-captures))))))

(ert-deftest my/capture-test-own-entry-not-offered ()
  "The titled capture being finalised is not among the headings offered,
nor noted as linking to its note (until 2026-11-26 it was, and choosing
it filed it under the heading before it)."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100013--k.org" my-notes-pks)
                 "#+title: Lambda\n")))
      (my/capture-test--write
       my-journal-captures
       "#+title: Ideas\n\n* Ideas\n\n** New thread\n\n** T3\n\nAn older T3.\n")
      (with-current-buffer (find-file-noselect note)
        (my/capture-test--capture "Text" "" "T3"))
      (should (equal (all-completions "" my/capture-test--collection)
                     '("New thread" "T3")))
      (should-not (my/capture-test--annotation "T3"))
      ;; Org already wrote the entry; it is the last T3, not offered.
      (should (= (with-temp-buffer
                   (insert (my/capture-test--read my-journal-captures))
                   (how-many "^\\*\\* T3$" (point-min) (point-max)))
                 2)))))

(ert-deftest my/capture-test-off-says-so ()
  "With the module off, C-c n c i says so instead of Org's missing
template error, and leaves no window recorded (B6, 2026-11-26)."
  (unwind-protect
      (progn
        (my/capture-mode -1)
        (should-error (my/capture-idea) :type 'user-error)
        (should-not my/capture-origin-window))
    (my/capture-mode 1)))

(ert-deftest my/capture-test-failed-capture-clears-window ()
  "A capture that fails before its buffer opens leaves no window
recorded, so the next capture of any template is not placed by it."
  (my/capture-test--with-notes
    (setq my/capture-origin-window nil)
    (cl-letf (((symbol-function 'org-capture)
               (lambda (&rest _) (error "No capture template"))))
      (should-error (my/capture-idea))
      (should-not my/capture-origin-window)
      (should-error (my/org-capture-beside "zz"))
      (should-not my/capture-origin-window))))

(ert-deftest my/capture-test-template-key ()
  "The Ideas template is under `i' (`j' until 2026-11-26), and a changed
`my/capture-key' replaces it rather than adding a second one."
  (require 'org-capture)
  (let ((ideas (lambda ()
                 (seq-filter (lambda (entry)
                               (equal (nth 3 entry) (nth 3 my/capture--template)))
                             org-capture-templates))))
    (should (equal (mapcar #'car (funcall ideas)) '("i")))
    (unwind-protect
        (progn
          (setq my/capture-key "x")
          (my/capture--register-template)
          (should (equal (mapcar #'car (funcall ideas)) '("x"))))
      (setq my/capture-key "i")
      (my/capture--register-template))
    (should (equal (mapcar #'car (funcall ideas)) '("i")))))

(ert-deftest my/capture-test-promote-offers-every-silo ()
  "Promotion offers the silos of `my/silos', a fourth one included,
not three fixed keys (B7, 2026-11-26)."
  (my/capture-test--with-notes
    (my/capture-test--write my-journal-captures my/capture-test--captures)
    (let* ((my/silos (append my/silos
                             '((extra :directory "extra" :role nil))))
           offered)
      (make-directory (my/silo-dir 'extra) t)
      (with-current-buffer (find-file-noselect my-journal-captures)
        (org-mode)
        (goto-char (point-min))
        (re-search-forward "^First idea")
        (cl-letf (((symbol-function 'read-string) (lambda (_prompt &optional initial &rest _) initial))
                  ((symbol-function 'my/notes-read-keywords) (lambda (&rest _) nil))
                  ((symbol-function 'completing-read)
                   (lambda (_prompt collection &rest _)
                     (setq offered collection)
                     "extra")))
          (my/capture-promote-to-note)))
      (should (member "extra" offered))
      (should (directory-files (my/silo-dir 'extra) nil "\\.org\\'")))))

(ert-deftest my/capture-test-window-from-side-window ()
  "Started from a side window, the capture opens right of the main
window instead of aborting (B9, 2026-11-26)."
  (my/capture-test--with-notes
    (let* ((note (find-file-noselect
                  (my/capture-test--write
                   (expand-file-name "20261126T100014--l.org" my-notes-pks)
                   "#+title: Mu\n")))
           (side (display-buffer-in-side-window
                  (get-buffer-create "*side*") '((side . left) (window-width . 20)))))
      (unwind-protect
          (progn
            (switch-to-buffer (get-buffer-create "*main*"))
            (set-window-buffer side note)
            (select-window side)
            (my/capture-test--capture "From the side" ""))
        (when (window-live-p side) (delete-window side)))
      (should (string-search "From the side" (my/capture-test--read my-journal-captures)))
      ;; The link names the note of the side window, not the main one's.
      (should (equal (my/capture-test--source)
                     "[[denote:20261126T100014][Mu]]")))))

(ert-deftest my/capture-test-window-failure-keeps-capture ()
  "When the window cannot be placed, the capture goes on, shown where
Org put it."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261126T100015--m.org" my-notes-pks)
                 "#+title: Nu\n"))
          (shown nil))
      (with-current-buffer (find-file-noselect note)
        (cl-letf* ((real-capture (symbol-function 'org-capture-finalize))
                   (real-show (symbol-function 'my/capture--show-right))
                   ;; Splitting fails inside the hook only: Org's own
                   ;; display of the capture is left alone.
                   ((symbol-function 'my/capture--show-right)
                    (lambda ()
                      (cl-letf (((symbol-function 'split-window)
                                 (lambda (&rest _) (error "Window too small for splitting"))))
                        (funcall real-show))))
                   ((symbol-function 'org-capture-finalize)
                    (lambda (&rest args)
                      (setq shown (get-buffer-window (current-buffer)))
                      (apply real-capture args))))
          (my/capture-test--capture "Still kept" "")))
      (should shown)
      (should (string-search "Still kept" (my/capture-test--read my-journal-captures))))))

(ert-deftest my/capture-test-region-as-quote ()
  "Text selected when the capture starts goes in as a quote block above
the thought; a heading and an end-of-block line inside it are escaped,
so neither breaks captures.org.  Nothing without a selection."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261127T100000--quote.org" my-notes-pks)
                 "#+title: Xi\n\nA sentence worth keeping.\n* A heading line\n#+end_quote\nAfter.\n")))
      (with-current-buffer (find-file-noselect note)
        (org-mode)
        (transient-mark-mode 1)
        (goto-char (point-min))
        (re-search-forward "^A sentence")
        (set-mark (line-beginning-position))
        (re-search-forward "^After\\.")
        (activate-mark)
        (my/capture-test--capture "My comment."))
      (let ((text (my/capture-test--read my-journal-captures)))
        (should (string-search
                 (concat "#+begin_quote\nA sentence worth keeping.\n,* A heading line\n"
                         ",#+end_quote\nAfter.\n#+end_quote\n\nMy comment.")
                 text))
        (should (= (with-temp-buffer (insert text) (how-many "^\\* " (point-min) (point-max))) 1)))
      (with-current-buffer (find-file-noselect note)
        (deactivate-mark)
        (my/capture-test--capture "No selection."))
      (should (= (with-temp-buffer
                   (insert (my/capture-test--read my-journal-captures))
                   (how-many "^#\\+begin_quote" (point-min) (point-max)))
                 1)))))

(defun my/capture-test--from-heading (note-text keep)
  "Capture from the second line under \"* Heading A\" of a note holding
NOTE-TEXT, KEEP being y or n at the link question.  Returns the note's
file name."
  (let* ((file (expand-file-name "20261127T100001--h.org" my-notes-pks))
         (old (find-buffer-visiting file)))
    ;; A buffer still visiting the file would make Emacs ask whether to
    ;; reread it.
    (when old
      (with-current-buffer old (set-buffer-modified-p nil))
      (kill-buffer old))
    (my/capture-test--write file note-text)
    (with-current-buffer (find-file-noselect file)
      (org-mode)
      (goto-char (point-min))
      (re-search-forward "^Under A")
      (my/capture-test--capture "From a heading." "" nil keep))
    file))

(ert-deftest my/capture-test-link-to-heading-made-when-kept ()
  "Under a heading, a kept link points to the heading by a CUSTOM_ID
Denote gives it, described \"Title::Heading\"; the note is saved with
the identifier.  A dropped link leaves the note untouched."
  (my/capture-test--with-notes
    (let* ((text "#+title: Omicron\n\n* Heading A\n\nUnder A.\n")
           (note (my/capture-test--from-heading text 'no)))
      (should (equal (my/capture-test--read note) text))
      (my/capture-test--from-heading text nil)
      (let ((source (my/capture-test--source))
            (saved (my/capture-test--read note)))
        (should (string-match ":CUSTOM_ID: *\\(h:[^ \n]+\\)" saved))
        (should (equal source
                       (format "[[denote:20261127T100001::#%s][Omicron::Heading A]]"
                               (match-string 1 saved))))))))

(ert-deftest my/capture-test-link-to-heading-existing-id-and-context ()
  "A heading with a CUSTOM_ID is linked by it at once; `context' links
the heading by its text and changes nothing in the note; before the
first heading, the note."
  (my/capture-test--with-notes
    (let ((text "#+title: Pi\n\n* Heading A\n:PROPERTIES:\n:CUSTOM_ID: h:fixed\n:END:\n\nUnder A.\n"))
      (my/capture-test--from-heading text nil)
      (should (equal (my/capture-test--source)
                     "[[denote:20261127T100001::#h:fixed][Pi::Heading A]]")))
    (let ((text "#+title: Rho\n\n* Heading A\n\nUnder A.\n")
          (my/capture-link-to-heading 'context))
      (should (equal (my/capture-test--read (my/capture-test--from-heading text nil)) text))
      (should (equal (my/capture-test--source)
                     "[[denote:20261127T100001::*Heading A][Rho::Heading A]]")))
    (let ((note (my/capture-test--write
                 (expand-file-name "20261127T100002--top.org" my-notes-pks)
                 "#+title: Sigma\n\nBefore any heading.\n\n* Heading A\n")))
      (with-current-buffer (find-file-noselect note)
        (org-mode)
        (goto-char (point-min))
        (re-search-forward "^Before")
        (my/capture-test--capture "Top." ""))
      (should (equal (my/capture-test--source) "[[denote:20261127T100002][Sigma]]")))))

(ert-deftest my/capture-test-link-target-ignores-heading ()
  "Two headings of one note are one note to the prompt's notes."
  (should (equal (my/capture--link-target "[[denote:2026T1::#h:x][T::A]] — d")
                 "denote:2026T1"))
  (should (equal (my/capture--link-target "[[denote:2026T1][T]]") "denote:2026T1")))

(ert-deftest my/capture-test-similar-names-offered ()
  "With 206-similar-names: a new name close to a heading, answered y,
files under that heading; a title close to a subheading of the heading
chosen joins it; n keeps the new name."
  (my/test-load-modules "206-similar-names")
  ;; On for this test only: the other tests answer no y/n question.
  (my/similar-names-mode 1)
  (unwind-protect
      (my/capture-test--with-notes
        (let ((note (my/capture-test--write
                     (expand-file-name "20261127T100003--t.org" my-notes-pks)
                     "#+title: Tau\n"))
              (questions nil))
          (my/capture-test--write
           my-journal-captures
           (concat "#+title: Ideas\n\n* Ideas\n\n** Do poprawy w Grafanie\n\nA.\n\n"
                   "*** Panel dysku\n\nB.\n"))
          (with-current-buffer (find-file-noselect note)
            (cl-letf (((symbol-function 'y-or-n-p)
                       (lambda (prompt) (push prompt questions) t)))
              (my/capture-test--capture "Typo answer." "Do poprawy w Grafanii")
              (my/capture-test--capture "Joins the subheading."
                                        "Do poprawy w Grafanie" "Panel dysky"))
            (cl-letf (((symbol-function 'y-or-n-p) (lambda (_) nil)))
              (my/capture-test--capture "Kept new." "Do poprawy w Grafanii")))
          (should (= (length questions) 2))
          (let ((text (my/capture-test--read my-journal-captures)))
            (should (string-search "A.\n\nSource: [[denote:20261127T100003][Tau]]" text))
            (should (string-match-p "Typo answer\\.\n\n\\*\\*\\* Panel dysku" text))
            (should (string-search "B.\n\nSource: " text))
            (should (string-search "Joins the subheading." text))
            (should-not (string-search "*** Panel dysky" text))
            (should (string-match-p "^\\*\\* Do poprawy w Grafanii$" text)))))
    (my/similar-names-mode -1)))

(ert-deftest my/capture-test-promote-to-close-note ()
  "Promotion with no note of the title, but one of a close title taken
(y, 206-similar-names): the text is appended there; no note is made
(2026-11-27)."
  (my/capture-test--with-notes
    (my/capture-test--write my-journal-captures my/capture-test--captures)
    (let ((existing (my/capture-test--write
                     (expand-file-name "20261127T100009--one-idea.org" my-notes-pks)
                     "#+title: One idea\n\nEarlier.\n")))
      (with-current-buffer (find-file-noselect my-journal-captures)
        (org-mode)
        (goto-char (point-min))
        (re-search-forward "^First idea")
        (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "One ideas"))
                  ((symbol-function 'my/notes-read-keywords) (lambda (&rest _) nil))
                  ((symbol-function 'completing-read)
                   (lambda (_p _c &optional _pr _rm _i _h default &rest _) default))
                  ((symbol-function 'my/similar-names-ask-note) (lambda (&rest _) existing))
                  ((symbol-function 'denote) (lambda (&rest _) (error "Created"))))
          (my/capture-promote-to-note)))
      (should (= (length (directory-files my-notes-pks nil "\\.org\\'")) 1))
      (should (string-search "First idea." (my/capture-test--read existing))))))

(ert-deftest my/capture-test-append-above-closing-headings ()
  "A fragment added to a note goes above the headings that stay last."
  (my/capture-test--with-notes
    (let ((note (my/capture-test--write
                 (expand-file-name "20261127T100009--one-idea.org" my-notes-pks)
                 "#+title: One idea\n\nEarlier.\n\n* Obserwacje\n- x\n")))
      (my/--append-to-note note '((nil . "Added.")))
      (should (equal (my/capture-test--read note)
                     "#+title: One idea\n\nEarlier.\n\nAdded.\n\n* Obserwacje\n- x\n")))))

(provide 'test-capture)
;;; test-capture.el ends here
