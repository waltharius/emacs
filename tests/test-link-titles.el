;;; test-link-titles.el --- ERT tests for 334-link-titles -*- lexical-binding: t; -*-

;; Tests: 334-link-titles

;;; Commentary:

;; 334-link-titles.el rewrites the text of a `denote:' link to the
;; current title of the note it opens, when the text is a title the note
;; has had.  These tests write notes into a temporary notes folder, most
;; of them in a git repository where a note is renamed in a second
;; commit, and check: a text holding the old title is updated on disk
;; and in an open buffer, both saved; a text written on purpose is left
;; and counted; signature and title stay signature and title; without
;; git the front-matter title still counts, an old file name does not;
;; links to headings, without a text and inside blocks are never
;; touched; broken links and shared identifiers are reported, not
;; changed; a note open with unsaved changes is left out of the all-notes
;; run; a second run finds nothing (a title with brackets included); an
;; attachment's slug does not replace its link's words; the command on
;; this note and the one on the link at point; the switch with its menu
;; column.  The question of the all-notes run is answered by replacing
;; `y-or-n-p' (TESTING.org, rule 13).
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-link-titles.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "227-denote-identifiers" "212-transient" "334-link-titles")

;; ============================================================
;; FIXTURE
;; ============================================================

(defmacro my/lt-test--with-notes (&rest body)
  "Run BODY in a fresh notes folder: the silo pks and a staging inbox.
Binds `root', `pks', `inbox'.  The silos are `my/silos' (pks alone),
as 000-core.el gives them; the inbox is no silo."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-lt-" t)))
          (pks (file-name-as-directory (expand-file-name "pks" root)))
          (inbox (file-name-as-directory (expand-file-name "inbox" root)))
          (my-notes-dir root)
          (my/silos '((pks :directory "pks/" :role notes)))
          (denote-directory root)
          (denote-excluded-directories-regexp nil)
          (my/link-titles-git-history t)
          (inhibit-message t))
     (make-directory pks t)
     (make-directory inbox t)
     (unwind-protect
         (save-window-excursion (progn ,@body))
       (dolist (b (buffer-list))
         (let ((f (buffer-file-name b)))
           (when (and f (string-prefix-p root f))
             (with-current-buffer b (set-buffer-modified-p nil))
             (kill-buffer b))))
       (when (get-buffer my/link-titles-report-buffer)
         (kill-buffer my/link-titles-report-buffer))
       (delete-directory root t))))

(defun my/lt-test--note (dir name title &optional body)
  "Write the note NAME (a file name) in DIR with TITLE and BODY; return it."
  (let ((file (expand-file-name name dir)))
    (with-temp-file file
      (insert (format "#+title:      %s\n\n%s" title (or body ""))))
    file))

(defun my/lt-test--read (file)
  "Return the contents of FILE."
  (with-temp-buffer (insert-file-contents file) (buffer-string)))

(defun my/lt-test--git (&rest args)
  "Run git with ARGS in `my-notes-dir'; signal when it fails."
  (let ((default-directory my-notes-dir))
    (unless (eq 0 (apply #'call-process "git" nil nil nil
                         "-c" "user.name=Test" "-c" "user.email=test@example.org"
                         "-c" "commit.gpgsign=false" args))
      (error "git %S failed" args))))

(defun my/lt-test--rename (file new-name new-title)
  "Rename FILE to NEW-NAME, give it NEW-TITLE; return the new file."
  (let ((new (expand-file-name new-name (file-name-directory file))))
    (rename-file file new)
    (with-temp-buffer
      (insert-file-contents new)
      (goto-char (point-min))
      (re-search-forward "^#\\+title:.*$")
      (replace-match (concat "#+title:      " new-title) t t)
      (write-region nil nil new nil 'silent))
    new))

(defmacro my/lt-test--with-renamed (&rest body)
  "Run BODY in a notes git repository where one note was renamed.
The note 20261010T101500, \"Stary tytuł\" in the first commit, is
\"Nowy tytuł\" in the second.  Binds `target' (its file now)."
  (declare (indent 0))
  `(my/lt-test--with-notes
     (skip-unless (executable-find "git"))
     (my/lt-test--git "init" "-q")
     (let ((target (my/lt-test--note pks "20261010T101500--stary-tytuł__pks.org" "Stary tytuł")))
       (my/lt-test--git "add" "-A")
       (my/lt-test--git "commit" "-q" "-m" "first")
       (setq target (my/lt-test--rename target "20261010T101500--nowy-tytuł__pks.org" "Nowy tytuł"))
       (my/lt-test--git "add" "-A")
       (my/lt-test--git "commit" "-q" "-m" "renamed")
       ,@body)))

(defun my/lt-test--run-all (answer)
  "Run the all-notes command, answering its question with ANSWER."
  (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) answer)))
    (my/link-titles-refresh-all)))

(defun my/lt-test--findings (&optional files)
  "The findings of a scan of FILES (default every note), fresh context."
  (let ((context (my/link-titles--context)))
    (seq-mapcat (lambda (f) (car (my/link-titles--scan-file f context)))
                (or files (my/denote-all-files)))))

(defun my/lt-test--report ()
  "The text of the report buffer."
  (with-current-buffer my/link-titles-report-buffer (buffer-string)))

;; ============================================================
;; WHICH TEXTS CHANGE
;; ============================================================

(ert-deftest my/lt-test-old-title-from-git-updated ()
  "A text holding a title the note had (in git) becomes the new title,
on disk; a text written on purpose stays and is counted."
  (my/lt-test--with-renamed
    (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                               (concat "See [[denote:20261010T101500][Stary tytuł]].\n"
                                       "And [[denote:20261010T101500][ten argument]].\n"
                                       "- Poniedziałek 2026-12-14 [[denote:20261010T101500][Poniedziałek 2026-12-14]]\n"))))
      (my/lt-test--run-all t)
      (let ((text (my/lt-test--read a)))
        (should (string-match-p (regexp-quote "[[denote:20261010T101500][Nowy tytuł]]") text))
        (should-not (string-match-p "Stary tytuł" text))
        (should (string-match-p (regexp-quote "[[denote:20261010T101500][ten argument]]") text))
        (should (string-match-p (regexp-quote "[[denote:20261010T101500][Poniedziałek 2026-12-14]]") text)))
      (should (string-match-p "Left as written: 2 link" (my/lt-test--report)))
      (should (string-match-p "Done: 1 link(s) updated in 1 note(s)" (my/lt-test--report))))))

(ert-deftest my/lt-test-answer-no-changes-nothing ()
  "Answering no to the all-notes question writes nothing."
  (my/lt-test--with-renamed
    (let* ((body "See [[denote:20261010T101500][Stary tytuł]].\n")
           (a (my/lt-test--note pks "20261011T090000--a__pks.org" "A" body)))
      (my/lt-test--run-all nil)
      (should (string-match-p (regexp-quote body) (my/lt-test--read a)))
      (should (string-match-p "To update: 1 link" (my/lt-test--report))))))

(ert-deftest my/lt-test-signature-shape-kept ()
  "Signature and title stay signature and title; the title alone stays
the title alone."
  (my/lt-test--with-notes
    (skip-unless (executable-find "git"))
    (my/lt-test--git "init" "-q")
    (let ((target (my/lt-test--note pks "20261010T101500==11a--kant__pks.org" "Kant")))
      (my/lt-test--git "add" "-A")
      (my/lt-test--git "commit" "-q" "-m" "first")
      (my/lt-test--rename target "20261010T101500==11a--kant-etyka__pks.org" "Kant: etyka")
      (my/lt-test--git "add" "-A")
      (my/lt-test--git "commit" "-q" "-m" "renamed")
      (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                                 (concat "[[denote:20261010T101500][11a  Kant]]\n"
                                         "[[denote:20261010T101500][Kant]]\n"))))
        (my/lt-test--run-all t)
        (let ((text (my/lt-test--read a)))
          (should (string-match-p (regexp-quote "[[denote:20261010T101500][11a  Kant: etyka]]") text))
          (should (string-match-p (regexp-quote "[[denote:20261010T101500][Kant: etyka]]\n") text)))))))

(ert-deftest my/lt-test-front-matter-title-without-git ()
  "Without git history, a title changed in the front matter while the
file kept its name still counts: the file name holds the old title."
  (my/lt-test--with-notes
    (let ((my/link-titles-git-history nil))
      (my/lt-test--note pks "20261010T101500--stary-tytuł__pks.org" "Nowy tytuł")
      (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                                 "[[denote:20261010T101500][Stary tytuł]]\n")))
        (my/lt-test--run-all t)
        (should (string-match-p (regexp-quote "[[denote:20261010T101500][Nowy tytuł]]")
                                (my/lt-test--read a)))))))

(ert-deftest my/lt-test-front-matter-title-in-other-letters ()
  "A file name without a title part: the front-matter title is still a
title the note has; a text differing from it in punctuation only is
brought to it."
  (my/lt-test--with-notes
    (let ((my/link-titles-git-history nil))
      (my/lt-test--note pks "20261010T101500__pks.org" "Kant: etyka")
      (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                                 "[[denote:20261010T101500][Kant etyka]]\n")))
        (my/lt-test--run-all t)
        (should (string-match-p (regexp-quote "[[denote:20261010T101500][Kant: etyka]]")
                                (my/lt-test--read a)))))))

(ert-deftest my/lt-test-old-name-unknown-left ()
  "Renamed file and title with no history: the old title is not known,
so the text is left as written (and the link at point sets it)."
  (my/lt-test--with-notes
    (let ((my/link-titles-git-history nil))
      (my/lt-test--note pks "20261010T101500--nowy-tytuł__pks.org" "Nowy tytuł")
      (let* ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                                  "[[denote:20261010T101500][Stary tytuł]]\n"))
             (found (my/lt-test--findings (list a))))
        (should (equal (mapcar (lambda (f) (plist-get f :status)) found) '(own)))))))

(ert-deftest my/lt-test-never-touched ()
  "Links to a heading, without a text, and inside a source block are
never findings, even with an old title."
  (my/lt-test--with-renamed
    (let* ((body (concat "[[denote:20261010T101500::#x][Stary tytuł]]\n"
                         "[[denote:20261010T101500]]\n"
                         "#+begin_src org\n[[denote:20261010T101500][Stary tytuł]]\n#+end_src\n"
                         "#+BEGIN_EXAMPLE\n[[denote:20261010T101500][Stary tytuł]]\n#+END_EXAMPLE\n"))
           (a (my/lt-test--note pks "20261011T090000--a__pks.org" "A" body)))
      (should-not (my/lt-test--findings (list a)))
      (my/lt-test--run-all t)
      (should (equal (my/lt-test--read a) (concat "#+title:      A\n\n" body))))))

(ert-deftest my/lt-test-link-after-block-found ()
  "A link after a closed block is a link again."
  (my/lt-test--with-renamed
    (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                               (concat "#+begin_src emacs-lisp\n(+ 1 2)\n#+end_src\n"
                                       "[[denote:20261010T101500][Stary tytuł]]\n"))))
      (should (equal (mapcar (lambda (f) (plist-get f :status))
                             (my/lt-test--findings (list a)))
                     '(update))))))

;; ============================================================
;; REPORTED, NOT CHANGED
;; ============================================================

(ert-deftest my/lt-test-inbox-not-read ()
  "The staging inbox is no silo: its notes are neither read nor
changed, and appear nowhere in the report; with Denote told to skip
it, a link from a silo to an inbox note is broken, as Denote cannot
open it."
  (my/lt-test--with-renamed
    (let* ((body "[[denote:20261010T101500][Stary tytuł]]\n[[denote:20251231T235959][Gone]]\n")
           (staged (my/lt-test--note inbox "20261011T080000--staged.org" "Staged" body))
           (_ (my/lt-test--note inbox "20261011T070000--inbox-target.org" "Inbox target"))
           (a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                                "[[denote:20261011T070000][Inbox target]]\n"))
           (denote-excluded-directories-regexp "inbox"))
      (my/lt-test--run-all t)
      (should (equal (my/lt-test--read staged) (concat "#+title:      Staged\n\n" body)))
      (let ((report (my/lt-test--report)))
        (should-not (string-match-p "staged" report))
        (should (string-match-p "Broken: 1 link" report))
        (should (string-match-p (regexp-quote "pks/20261011T090000--a__pks.org:3:") report)))
      (should (string-match-p "Inbox target" (my/lt-test--read a))))))

(ert-deftest my/lt-test-silos-from-registry ()
  "The silos read are those of `my/silos' at the time of the run: a
silo added there is read, a disabled one is not."
  (my/lt-test--with-renamed
    (let* ((extra (file-name-as-directory (expand-file-name "extra" root)))
           (link "[[denote:20261010T101500][Stary tytuł]]\n")
           (in-extra (progn (make-directory extra t)
                            (my/lt-test--note extra "20261011T090000--e.org" "E" link)))
           (in-pks (my/lt-test--note pks "20261011T090100--p__pks.org" "P" link)))
      (let ((my/silos (append my/silos '((extra :directory "extra/" :role notes)))))
        (my/lt-test--run-all t))
      (should (string-match-p "Nowy tytuł" (my/lt-test--read in-extra)))
      (should (string-match-p "Nowy tytuł" (my/lt-test--read in-pks)))
      (let ((in-off (my/lt-test--note extra "20261011T090200--o.org" "O" link))
            (my/silos (append my/silos '((extra :directory "extra/" :role notes :disabled t)))))
        (my/lt-test--run-all t)
        (should (string-match-p "Stary tytuł" (my/lt-test--read in-off)))))))

(ert-deftest my/lt-test-this-note-outside-silos-refused ()
  "C-c n d t and p in a note of the inbox: refused, nothing changed."
  (my/lt-test--with-renamed
    (let ((staged (my/lt-test--note inbox "20261011T080000--staged.org" "Staged"
                                    "[[denote:20261010T101500][Stary tytuł]]\n")))
      (with-current-buffer (find-file-noselect staged)
        (should-error (my/link-titles-refresh-note) :type 'user-error)
        (goto-char (point-min))
        (search-forward "Stary")
        (should-error (my/link-titles-refresh-at-point) :type 'user-error)
        (should-not (buffer-modified-p))))))

(ert-deftest my/lt-test-broken-and-shared-reported ()
  "A link to an identifier no file has is broken; one two notes carry
is ambiguous; both listed, neither written; a PDF sharing a note's
identifier does not make it ambiguous."
  (my/lt-test--with-notes
    (my/lt-test--note pks "20261012T100000--one__pks.org" "One")
    (my/lt-test--note pks "20261012T100000--two__pks.org" "Two")
    (my/lt-test--note pks "20261013T100000--three__pks.org" "Three")
    (with-temp-file (expand-file-name "20261013T100000--three__pks.pdf" pks) (insert "pdf"))
    (let* ((body (concat "[[denote:20251231T235959][Gone]]\n"
                         "[[denote:20261012T100000][One]]\n"
                         "[[denote:20261013T100000][Three]]\n"))
           (a (my/lt-test--note pks "20261011T090000--a__pks.org" "A" body)))
      (should (equal (mapcar (lambda (f) (plist-get f :status)) (my/lt-test--findings (list a)))
                     '(broken ambiguous)))
      (my/lt-test--run-all t)
      (should (equal (my/lt-test--read a) (concat "#+title:      A\n\n" body)))
      (let ((report (my/lt-test--report)))
        (should (string-match-p "Broken: 1 link" report))
        (should (string-match-p "pks/20261011T090000--a__pks.org:3: \\[\\[denote:20251231T235959\\]\\[Gone\\]\\]" report))
        (should (string-match-p "share the identifier: 1 link" report))))))

(ert-deftest my/lt-test-attachment-words-kept ()
  "A link to an attachment reading as its file-name slug is up to date:
\"Some article\" is not rewritten to \"some-article\"."
  (my/lt-test--with-notes
    (with-temp-file (expand-file-name "20261013T100000--some-article.pdf" pks) (insert "pdf"))
    (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                               "[[denote:20261013T100000][Some article]]\n")))
      (should-not (my/lt-test--findings (list a))))))

;; ============================================================
;; WRITING AND SAVING
;; ============================================================

(ert-deftest my/lt-test-open-buffer-saved ()
  "A note open without unsaved changes is changed in its buffer and
saved; one with unsaved changes of its own is left and listed."
  (my/lt-test--with-renamed
    (let* ((link "[[denote:20261010T101500][Stary tytuł]]")
           (a (my/lt-test--note pks "20261011T090000--a__pks.org" "A" (concat link "\n")))
           (b (my/lt-test--note pks "20261011T090100--b__pks.org" "B" (concat link "\n")))
           (buffer-a (find-file-noselect a))
           (buffer-b (find-file-noselect b)))
      (with-current-buffer buffer-b
        (goto-char (point-max))
        (insert "half a sentence"))
      (my/lt-test--run-all t)
      (with-current-buffer buffer-a
        (should-not (buffer-modified-p))
        (should (string-match-p "Nowy tytuł" (buffer-string))))
      (should (string-match-p "Nowy tytuł" (my/lt-test--read a)))
      (should (string-match-p "Stary tytuł" (my/lt-test--read b)))
      (with-current-buffer buffer-b (should (buffer-modified-p)))
      (should (string-match-p "unsaved changes, so not changed: 1 note" (my/lt-test--report))))))

(ert-deftest my/lt-test-edited-after-scan-left ()
  "A note whose buffer got unsaved changes between the scan and the
writing is left as it is and listed, not saved half-written."
  (my/lt-test--with-renamed
    (let* ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                                "[[denote:20261010T101500][Stary tytuł]]\n"))
           (findings (my/lt-test--findings (list a)))
           (buffer (find-file-noselect a)))
      (with-current-buffer buffer
        (goto-char (point-max))
        (insert "half a sentence"))
      (let ((done (my/link-titles--apply findings)))
        (should (equal (plist-get done :unsaved) (list a)))
        (should (= (plist-get done :links) 0)))
      (should (string-match-p "Stary tytuł" (my/lt-test--read a)))
      (with-current-buffer buffer
        (should (buffer-modified-p))
        (should (string-match-p "Stary tytuł" (buffer-string)))))))

(ert-deftest my/lt-test-second-run-finds-nothing ()
  "After a run nothing is left to update, a title ending in a bracket
included (`org-link-make-string' writes it so that it reads back)."
  (my/lt-test--with-notes
    (skip-unless (executable-find "git"))
    (my/lt-test--git "init" "-q")
    (let ((target (my/lt-test--note pks "20261010T101500--rozdział__pks.org" "Rozdział")))
      (my/lt-test--git "add" "-A")
      (my/lt-test--git "commit" "-q" "-m" "first")
      (my/lt-test--rename target "20261010T101500--rozdział-1__pks.org" "Rozdział [1]")
      (my/lt-test--git "add" "-A")
      (my/lt-test--git "commit" "-q" "-m" "renamed")
      (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                                 "[[denote:20261010T101500][Rozdział]] dalej\n")))
        (my/lt-test--run-all t)
        (should (string-match-p "Rozdział \\[1\\]" (my/lt-test--read a)))
        (should (string-match-p " dalej\n" (my/lt-test--read a)))
        (should-not (seq-filter (lambda (f) (memq (plist-get f :status) '(update own)))
                                (my/lt-test--findings (list a))))))))

;; ============================================================
;; THIS NOTE, THE LINK AT POINT
;; ============================================================

(ert-deftest my/lt-test-this-note ()
  "C-c n d t: the links of this note updated, the note saved, the
words written on purpose kept."
  (my/lt-test--with-renamed
    (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                               (concat "[[denote:20261010T101500][Stary tytuł]]\n"
                                       "[[denote:20261010T101500][own words]]\n"))))
      (with-current-buffer (find-file-noselect a)
        (should (= (my/link-titles-refresh-note) 1))
        (should-not (buffer-modified-p))
        (should (string-match-p "\\[Nowy tytuł\\]" (my/lt-test--read a)))
        (should (string-match-p "\\[own words\\]" (my/lt-test--read a)))))))

(ert-deftest my/lt-test-at-point-sets-title ()
  "C-c n d p on a link written with other words: the title, saved."
  (my/lt-test--with-notes
    (my/lt-test--note pks "20261010T101500--nowy-tytuł__pks.org" "Nowy tytuł")
    (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                               "Before [[denote:20261010T101500][own words]] after\n")))
      (with-current-buffer (find-file-noselect a)
        (goto-char (point-min))
        (search-forward "own w")
        (my/link-titles-refresh-at-point)
        (should-not (buffer-modified-p))
        (should (string-match-p (regexp-quote "Before [[denote:20261010T101500][Nowy tytuł]] after")
                                (my/lt-test--read a)))
        (goto-char (point-min))
        (should-error (my/link-titles-refresh-at-point) :type 'user-error)))))

(ert-deftest my/lt-test-at-point-heading-refused ()
  "C-c n d p on a link to a heading: refused, nothing changed."
  (my/lt-test--with-notes
    (my/lt-test--note pks "20261010T101500--nowy-tytuł__pks.org" "Nowy tytuł")
    (let ((a (my/lt-test--note pks "20261011T090000--a__pks.org" "A"
                               "[[denote:20261010T101500::#x][Heading]]\n")))
      (with-current-buffer (find-file-noselect a)
        (goto-char (point-min))
        (search-forward "Head")
        (should-error (my/link-titles-refresh-at-point) :type 'user-error)
        (should-not (buffer-modified-p))))))

;; ============================================================
;; SWITCH AND MENU
;; ============================================================

(defun my/lt-test--suffix-command (menu key)
  "Return the command KEY runs in MENU, whatever the shape of the suffix
in the transient version installed (see test-notes-search.el)."
  (cadr (memq :command (flatten-tree (append (transient-get-suffix menu key) nil)))))

(ert-deftest my/lt-test-switch-and-menu ()
  "On: t, p and T in the Document menu, after its File column.  Off:
gone.  On again: back."
  (skip-unless (fboundp 'my/notes-doc-menu))
  (unwind-protect
      (progn
        (should (eq (my/lt-test--suffix-command 'my/notes-doc-menu "t") 'my/link-titles-refresh-note))
        (should (eq (my/lt-test--suffix-command 'my/notes-doc-menu "p") 'my/link-titles-refresh-at-point))
        (should (eq (my/lt-test--suffix-command 'my/notes-doc-menu "T") 'my/link-titles-refresh-all))
        (let ((keys (my/transient--layout-keys 'my/notes-doc-menu)))
          (should (< (seq-position keys "r") (seq-position keys "t") (seq-position keys "q"))))
        (my/link-titles-mode -1)
        (should-not (ignore-errors (transient-get-suffix 'my/notes-doc-menu "t")))
        (should-not (ignore-errors (transient-get-suffix 'my/notes-doc-menu "T")))
        (should (transient-get-suffix 'my/notes-doc-menu "r"))
        (my/link-titles-mode 1)
        (should (eq (my/lt-test--suffix-command 'my/notes-doc-menu "T") 'my/link-titles-refresh-all)))
    (my/link-titles-mode 1)))

(provide 'test-link-titles)
;;; test-link-titles.el ends here
