;;; test-notes-root.el --- ERT tests for moving the notes root and deleting the old one -*- lexical-binding: t; -*-

;; Tests: 000-core

;;; Commentary:

;; 000-core.el decides at every start which folder the notes are in: when
;; `my-notes-dir' was changed, `my/notes-check-root-move' copies, switches,
;; asks or refuses (SAFETY.org 2.9).  `my/notes-delete-old-root' moves the
;; previous root to the trash, off by default, after two questions
;; (SAFETY.org 2.3).  Neither had a test until 2026-10-24 (outside
;; audits): the sandbox of the other tests always starts with no state,
;; so only the branch "nothing changed" ever ran.
;;
;; On real folders in a temporary directory; the state file is a
;; temporary one, the report (`my/notes-report', a dialog at a real
;; start) and the questions are stood in for and recorded.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-notes-root.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules)

;; ============================================================
;; FIXTURE
;; ============================================================

(defvar my/root-test--reports nil
  "Reports made during a test, newest first: (KIND . TITLE).")

(defmacro my/root-test--with-roots (&rest body)
  "Run BODY with folders `old' and `new', a trash and a state file.
`old' holds a note in the default notes silo; `new' does not exist.
`my-notes-dir' is `new', as after the setting was changed; the state
file says `old' was used last.  Reports are recorded, not shown."
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "mypks-root-" t)))
          (old (file-name-as-directory (expand-file-name "notes" base)))
          (new (file-name-as-directory (expand-file-name "notes2" base)))
          (trash (file-name-as-directory (expand-file-name "trash" base)))
          (trash-directory trash)
          (my/notes-root-state-file (expand-file-name "notes-root.eld" base))
          (my-notes-dir new)
          (my/root-test--reports nil)
          (inhibit-message t))
     (my/root-test--note old "20261024T100000" "Body of the old note.\n")
     (my/notes--write-root-state old nil)
     (unwind-protect
         (cl-letf (((symbol-function 'my/notes-report)
                    (lambda (kind title &rest _) (push (cons kind title) my/root-test--reports) nil)))
           ,@body)
       (delete-directory base t))))

(defun my/root-test--silo ()
  "Return the folder of the default notes silo, relative to the root."
  (my/silo-get (car (my/silo-keys nil t)) :directory))

(defun my/root-test--note (root id text)
  "Write a Denote note ID in ROOT's default silo with TEXT; return it."
  (let ((file (expand-file-name (format "%s--note__test.org" id)
                                (expand-file-name (my/root-test--silo) root))))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))
    file))

(defun my/root-test--files (dir)
  "Return DIR's files as (RELATIVE-NAME . CONTENT), sorted, or nil."
  (when (file-directory-p dir)
    (sort (mapcar (lambda (f)
                    (cons (file-relative-name f dir)
                          (with-temp-buffer (insert-file-contents-literally f) (buffer-string))))
                  (directory-files-recursively dir "" nil))
          (lambda (a b) (string< (car a) (car b))))))

(defun my/root-test--state ()
  "Return the state file's (ROOT PREVIOUS)."
  (let ((s (my/notes--read-root-state)))
    (list (plist-get s :root) (plist-get s :previous))))

;; ============================================================
;; MOVING THE ROOT AT START (SAFETY.org 2.9)
;; ============================================================

(ert-deftest my/root-test-nothing-changed ()
  "The root used last is the setting: nothing is asked, copied or reported."
  (my/root-test--with-roots
    (let ((my-notes-dir old))
      (my/notes-check-root-move)
      (should (equal my-notes-dir old))
      (should-not (file-exists-p new))
      (should-not my/root-test--reports))))

(ert-deftest my/root-test-old-root-gone ()
  "The old root no longer exists: the new one is used, the state says
so, and a report says nothing was copied."
  (my/root-test--with-roots
    (delete-directory old t)
    (my/notes-check-root-move)
    (should (equal my-notes-dir new))
    (should (equal (my/root-test--state) (list new old)))
    (should (eq (caar my/root-test--reports) 'done))))

(ert-deftest my/root-test-new-already-holds-notes ()
  "The new root holds the notes and the old one does not any more (a
second machine, files moved by hand): switched, nothing copied, the old
folder left as it is."
  (my/root-test--with-roots
    (let ((old-note (car (directory-files-recursively old "\\.org\\'"))))
      (my/root-test--note new "20261024T110000" "Moved by hand.\n")
      (delete-file old-note)
      (let ((before (my/root-test--files old)))
        (my/notes-check-root-move)
        (should (equal my-notes-dir new))
        (should (equal (my/root-test--files old) before))
        (should (= 1 (length (my/root-test--files new))))))))

(ert-deftest my/root-test-both-hold-notes-kept-unless-asked ()
  "Both roots hold notes: without anyone to ask (batch) the old root is
kept for the session and nothing is written; asked and answered \"ask
me next time\", the same."
  (my/root-test--with-roots
    (my/root-test--note new "20261024T110000" "Another collection.\n")
    (let ((before (list (my/root-test--files old) (my/root-test--files new))))
      (my/notes-check-root-move)
      (should (equal my-notes-dir old))
      (setq my-notes-dir new)
      (let ((noninteractive nil))
        (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?l "ask me next time"))))
          (my/notes-check-root-move)))
      (should (equal my-notes-dir old))
      (should (equal (my/root-test--state) (list old nil)))
      (should (equal (list (my/root-test--files old) (my/root-test--files new)) before)))))

(ert-deftest my/root-test-nested-roots-refused ()
  "A new root inside the old one: refused, the old root kept, the new
folder not created, the old untouched."
  (my/root-test--with-roots
    (let ((my-notes-dir (file-name-as-directory (expand-file-name "inner" old)))
          (before (my/root-test--files old)))
      (my/notes-check-root-move)
      (should (equal my-notes-dir old))
      (should (eq (caar my/root-test--reports) 'refused))
      (should (equal (my/root-test--files old) before))
      (should (equal (my/root-test--state) (list old nil))))))

(ert-deftest my/root-test-foreign-folder-refused ()
  "A new root that holds other files and no silos: refused, its files
untouched, the old root kept."
  (my/root-test--with-roots
    (make-directory new t)
    (with-temp-file (expand-file-name "thesis.docx" new) (insert "not a note"))
    (my/notes-check-root-move)
    (should (equal my-notes-dir old))
    (should (eq (caar my/root-test--reports) 'refused))
    (should (equal (my/root-test--files new) '(("thesis.docx" . "not a note"))))))

(ert-deftest my/root-test-batch-postpones ()
  "With nobody to ask (batch, a daemon), the old root is kept and the
question waits for the next start: nothing copied, the state unchanged."
  (my/root-test--with-roots
    (my/notes-check-root-move)
    (should (equal my-notes-dir old))
    (should-not (file-exists-p new))
    (should (equal (my/root-test--state) (list old nil)))))

(ert-deftest my/root-test-copy-keeps-the-old-root ()
  "Copy: the new root holds exactly the old one's files, the old root is
untouched, and the state records the new root and the old one."
  (my/root-test--with-roots
    (let ((before (my/root-test--files old))
          (noninteractive nil))
      (cl-letf (((symbol-function 'my/notes--ask-move) (lambda (&rest _) ?c)))
        (my/notes-check-root-move))
      (should (equal my-notes-dir new))
      (should (equal (my/root-test--files old) before))
      (should (equal (my/root-test--files new) before))
      (should (equal (my/root-test--state) (list new old))))))

(ert-deftest my/root-test-incomplete-copy-keeps-old-root ()
  "A copy that ends with fewer files than the old root has -- a full
disk, an interrupted copy -- is not taken for the notes: the old root
stays in use, the state unchanged, and the report says it failed."
  (my/root-test--with-roots
    (my/root-test--note old "20261024T130000" "A second note.\n")
    (let ((noninteractive nil))
      (cl-letf (((symbol-function 'my/notes--ask-move) (lambda (&rest _) ?c))
                ((symbol-function 'my/notes--copy-tree)
                 ;; Copies one note of two, and reports no error.
                 (lambda (from to)
                   (let ((one (car (directory-files-recursively from "\\.org\\'"))))
                     (make-directory (file-name-directory
                                      (expand-file-name (file-relative-name one from) to)) t)
                     (copy-file one (expand-file-name (file-relative-name one from) to))
                     nil))))
        (my/notes-check-root-move)))
    (should (equal my-notes-dir old))
    (should (equal (my/root-test--state) (list old nil)))
    (should (eq (caar my/root-test--reports) 'failed))))

(ert-deftest my/root-test-skip-copies-nothing ()
  "\"Skip, I will move my files myself\": switched, nothing copied, the
new folder left empty (no silo folders created), the old untouched."
  (my/root-test--with-roots
    (let ((before (my/root-test--files old))
          (noninteractive nil))
      (cl-letf (((symbol-function 'my/notes--ask-move) (lambda (&rest _) ?s)))
        (my/notes-check-root-move))
      (should (equal my-notes-dir new))
      (should-not (my/root-test--files new))
      (should (equal (my/root-test--files old) before))
      (should (equal (my/root-test--state) (list new old))))))

;; ============================================================
;; THE FIRST START (SAFETY.org 2.9)
;; ============================================================

(defvar my/root-test--questions nil
  "Titles of the questions asked on a first start, newest first.")

(defmacro my/root-test--first-start (answers &rest body)
  "Run BODY on a machine where no notes folder was ever used.
ANSWERS are given in order to whatever asks: a character to the
question where the notes go, a folder to `read-directory-name', t or
nil to a yes-or-no question, `quit' for C-g.  One too many or too few
fails the test.  `base' is a temporary folder, `default' the default
notes folder; the setting, the saved value and the settings file are
put back afterwards."
  (declare (indent 1))
  `(let* ((base (file-name-as-directory (make-temp-file "mypks-first-" t)))
          (default (file-name-as-directory (expand-file-name "~/notes/")))
          (my/notes-root-state-file (expand-file-name "notes-root.eld" base))
          (custom-file (expand-file-name "custom.el" base))
          ;; Customize saves nothing in a session started with -Q.
          (user-init-file (expand-file-name "init.el" base))
          (value my-notes-dir)
          (saved (get 'my-notes-dir 'saved-value))
          (answers ,answers)
          (my/root-test--reports nil)
          (my/root-test--questions nil)
          (inhibit-message t)
          (next (lambda (&rest _)
                  (unless answers (error "A question too many"))
                  (let ((answer (pop answers)))
                    (if (eq answer 'quit) (signal 'quit nil) answer)))))
     (when (file-directory-p default) (delete-directory default t))
     (put 'my-notes-dir 'saved-value nil)
     (setq my-notes-dir default)
     (unwind-protect
         (cl-letf (((symbol-function 'my/report--frame-p) #'always)
                   ((symbol-function 'read-directory-name) next)
                   ((symbol-function 'y-or-n-p) next)
                   ((symbol-function 'my/notes-report)
                    (lambda (kind title &rest _)
                      (if (eq kind 'question)
                          (progn (push title my/root-test--questions)
                                 (funcall next))
                        (push (cons kind title) my/root-test--reports)
                        ?o))))
           ,@body
           (should-not answers))
       (put 'my-notes-dir 'saved-value saved)
       (put 'my-notes-dir 'customized-value nil)
       (setq my-notes-dir value)
       (when (file-directory-p default) (delete-directory default t))
       (my/notes-ensure-directories)
       (delete-directory base t))))

(defun my/root-test--saved ()
  "Return the notes folder saved in the settings file, or nil."
  (when (file-exists-p custom-file)
    (with-temp-buffer
      (insert-file-contents custom-file)
      (when (re-search-forward "'(my-notes-dir \"\\([^\"]+\\)\"" nil t)
        (match-string 1)))))

(ert-deftest my/root-test-first-start-default ()
  "The usual place: used and recorded, nothing saved, not asked again."
  (my/root-test--first-start (list ?d)
    (my/notes-check-root-move)
    (should (equal my-notes-dir default))
    (should (equal (my/root-test--state) (list default nil)))
    (should-not (my/root-test--saved))
    (should (eq (caar my/root-test--reports) 'done))
    (my/notes-check-root-move)
    (should (= (length my/root-test--questions) 1))))

(ert-deftest my/root-test-first-start-new-folder ()
  "A new folder elsewhere, its parent missing too: used at once, saved in
the settings, recorded; the default folder is not made."
  (my/root-test--first-start (list ?n (concat base "a/zapiski"))
    (my/notes-check-root-move)
    (let ((dir (concat base "a/zapiski/")))
      (should (equal my-notes-dir dir))
      (should (equal (my/root-test--saved) dir))
      (should (equal (my/root-test--state) (list dir nil))))
    (should-not (file-exists-p default))))

(ert-deftest my/root-test-first-start-existing-folder ()
  "A folder with files is taken only after a yes; after a no the question
comes back.  Its files are untouched, and a folder in a git repository
needs no yes."
  (my/root-test--first-start (list ?e (concat base "mine/") nil ?e (concat base "mine/") t)
    (make-directory (concat base "mine/"))
    (with-temp-file (concat base "mine/notatka.org") (insert "Moja."))
    (my/notes-check-root-move)
    (should (equal my-notes-dir (concat base "mine/")))
    (should (= (length my/root-test--questions) 2))
    (should (equal (my/root-test--files my-notes-dir) '(("notatka.org" . "Moja.")))))
  (my/root-test--first-start (list ?e (concat base "repo/"))
    (make-directory (concat base "repo/.git") t)
    (with-temp-file (concat base "repo/notatka.org") (insert "Moja."))
    (my/notes-check-root-move)
    (should (equal my-notes-dir (concat base "repo/")))))

(ert-deftest my/root-test-first-start-default-with-files ()
  "The default folder with files of another kind also needs a yes."
  (my/root-test--first-start (list ?d t)
    (make-directory default t)
    (with-temp-file (concat default "praca.docx") (insert "x"))
    (my/notes-check-root-move)
    (should (equal (my/root-test--state) (list default nil)))))

(ert-deftest my/root-test-first-start-refusals ()
  "Refused, with the reason in the next question: the home folder, a
folder above it, this configuration's folder and one inside it, the
settings folder, a file, a folder that cannot be written to."
  (let ((home (file-name-as-directory (expand-file-name "~"))))
    (my/root-test--first-start
        (list ?e home ?e "/" ?e user-emacs-directory
              ?n (concat user-emacs-directory "notes/")
              ?n (concat my/settings-directory "notes/")
              ?n (concat base "plik") ?n (concat base "closed/notes/")
              ?n (concat base "dobre/"))
      (with-temp-file (concat base "plik") (insert "x"))
      (cl-letf* ((writable (symbol-function 'file-writable-p))
                 (closed (concat base "closed/"))
                 ;; The tests may run as root, who can write anywhere.
                 ((symbol-function 'file-writable-p)
                  (lambda (f) (and (not (equal (expand-file-name f) closed))
                                   (funcall writable f)))))
        (make-directory closed)
        (my/notes-check-root-move))
      (should (equal my-notes-dir (concat base "dobre/")))
      (should (equal (mapcar (lambda (title)
                               (cl-find-if (lambda (word) (string-search word title))
                                           '("home folder" "this configuration"
                                             "is a file" "written")))
                             (cdr (reverse my/root-test--questions)))
                     '("home folder" "home folder" "this configuration"
                       "this configuration" "this configuration"
                       "is a file" "written"))))))

(ert-deftest my/root-test-first-start-quit ()
  "C-g, at the question or at the name of the folder: Emacs goes on with
the default, nothing is recorded or saved, and the next start asks."
  (dolist (answers (list (list 'quit ?d) (list ?n 'quit ?d)))
    (my/root-test--first-start answers
      (my/notes-check-root-move)
      (should (equal my-notes-dir default))
      (should-not (file-exists-p my/notes-root-state-file))
      (should-not (my/root-test--saved))
      (my/notes-check-root-move)
      (should (equal (my/root-test--state) (list default nil))))))

(ert-deftest my/root-test-first-start-nobody-to-ask ()
  "Batch or a daemon: the default, nothing recorded, so that a start with
a frame still asks."
  (my/root-test--first-start (list ?d)
    (cl-letf (((symbol-function 'my/report--frame-p) #'ignore))
      (my/notes-check-root-move))
    (should-not (file-exists-p my/notes-root-state-file))
    (should-not my/root-test--questions)
    (my/notes-check-root-move)
    (should (= (length my/root-test--questions) 1))))

(ert-deftest my/root-test-first-start-not-asked ()
  "Not asked: with the folder saved in the settings, and with notes in
the default folder already (a second machine); both are recorded."
  (my/root-test--first-start nil
    (put 'my-notes-dir 'saved-value (list default))
    (my/notes-check-root-move)
    (should (equal (my/root-test--state) (list default nil))))
  (my/root-test--first-start nil
    (my/root-test--note default "20261024T100000" "Cloned.\n")
    (my/notes-check-root-move)
    (should (equal (my/root-test--state) (list default nil)))))

(ert-deftest my/root-test-first-start-folder-above-the-configuration ()
  "A folder that holds this configuration's folder is refused too."
  (my/root-test--first-start (list ?e (concat base "cfg/") ?d)
    (let ((user-emacs-directory (concat base "cfg/emacs.d/")))
      (make-directory user-emacs-directory t)
      (my/notes-check-root-move)
      (should (string-search "this configuration" (car my/root-test--questions)))
      (should (equal my-notes-dir default)))))

;; ============================================================
;; DELETING THE OLD ROOT (SAFETY.org 2.3)
;; ============================================================

(defmacro my/root-test--after-move (answers &rest body)
  "Run BODY after a move from `old' to `new', with ANSWERS to yes-or-no-p.
ANSWERS is a list, one per question; a question too many or an answer
left unused fails the test.  `asked' counts the questions."
  (declare (indent 1))
  `(my/root-test--with-roots
     (make-directory new t)
     (my/notes--write-root-state new old)
     (my/root-test--note new "20261024T120000" "Current note.\n")
     (let ((answers ,answers) (asked 0)
           (current (my/root-test--files new)))
       (cl-letf (((symbol-function 'yes-or-no-p)
                  (lambda (prompt)
                    (setq asked (1+ asked))
                    (if answers (pop answers) (error "Unexpected question: %s" prompt)))))
         ,@body)
       (should-not answers)
       (should (equal (my/root-test--files new) current)))))

(ert-deftest my/root-test-delete-old-root-off-by-default ()
  "Off by default: nothing is asked, nothing goes to the trash."
  (my/root-test--after-move nil
    (let ((my/notes-allow-delete-old-root nil))
      (my/notes-delete-old-root))
    (should (= asked 0))
    (should (file-directory-p old))
    (should-not (file-exists-p trash))))

(ert-deftest my/root-test-delete-old-root-two-yes ()
  "Turned on, yes to both questions: the whole old root is in the trash,
its note with it; the current root untouched; the state forgets it."
  (my/root-test--after-move '(t t)
    (let ((my/notes-allow-delete-old-root t))
      (my/notes-delete-old-root))
    (should-not (file-exists-p old))
    (should (equal (mapcar #'cdr (my/root-test--files trash))
                   (list "Body of the old note.\n")))
    (should (equal (my/root-test--state) (list new nil)))))

(ert-deftest my/root-test-delete-old-root-second-no ()
  "Yes, then no: nothing goes to the trash."
  (my/root-test--after-move '(t nil)
    (let ((my/notes-allow-delete-old-root t))
      (my/notes-delete-old-root))
    (should (file-directory-p old))
    (should-not (file-exists-p trash))))

(ert-deftest my/root-test-delete-old-root-refuses-nested ()
  "A previous root that contains the current one, or lies inside it --
a state file edited or restored by hand: refused before any question,
nothing in the trash."
  (my/root-test--after-move nil
    (let ((my/notes-allow-delete-old-root t))
      (dolist (previous (list base (expand-file-name "pks/" new) new))
        (my/notes--write-root-state new previous)
        (my/notes-delete-old-root)))
    (should (= asked 0))
    (should-not (file-exists-p trash))
    (should (file-directory-p old))))

(provide 'test-notes-root)
;;; test-notes-root.el ends here
