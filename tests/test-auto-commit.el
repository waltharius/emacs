;;; test-auto-commit.el --- ERT tests for the background git of 207-git -*- lexical-binding: t; -*-

;; Tests: 207-git

;;; Commentary:
;; The automatic commits of 207-git.el against real repositories: a bare
;; "server" and two clones in a temporary folder, one standing for this
;; machine, the other for the second machine.  No network, no Magit, no
;; rest of the configuration:
;;
;;   emacs -Q --batch -l tests/test-auto-commit.el \
;;     -f ert-run-tests-batch-and-exit
;;
;; Covered: the start-up pull in the background and what waits for it;
;; the commit cycle in the background (add, commit, pull, push), its
;; results when the server is away or the same lines changed on both
;; machines; the blocking form used on the way out; one cycle at a time;
;; an error inside the chain.  Needs git on PATH.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;; ============================================================
;; STAND-INS FOR 000-core.el
;; ============================================================

(defvar my-notes-dir nil)

(unless (featurep '000-core)
  (defun my/settings-apply-on-set (function)
    "Stand-in: store the value; call FUNCTION outside of loading."
    (lambda (symbol value)
      (set-default-toplevel-value symbol value)
      (when (and after-init-time (not load-file-name) (fboundp function))
        (funcall function)))))

(require 'use-package)
(setq use-package-always-ensure nil
      use-package-ensure-function #'ignore)

(load (expand-file-name "../modules/200-foundation/207-git.el"
                        (file-name-directory (or load-file-name buffer-file-name)))
      nil t)

;; The idle timer is not wanted while the tests run.
(when (timerp my/auto-commit--idle-timer)
  (cancel-timer my/auto-commit--idle-timer))

;; ============================================================
;; FIXTURE
;; ============================================================

(defun my/ac-test--git (dir &rest args)
  "Run git ARGS in DIR quietly; return its exit status."
  (let ((default-directory (file-name-as-directory dir)))
    (apply #'call-process "git" nil nil nil args)))

(defun my/ac-test--git-lines (dir &rest args)
  "Run git ARGS in DIR; return its output lines."
  (let ((default-directory (file-name-as-directory dir)))
    (apply #'process-lines "git" args)))

(defun my/ac-test--write (file text)
  "Write TEXT to FILE."
  (let ((coding-system-for-write 'utf-8-unix))
    (with-temp-file file (insert text))))

(defun my/ac-test--clone (root name)
  "Clone ROOT/server.git as ROOT/NAME with a test identity; return its folder."
  (let ((dir (expand-file-name (concat name "/") root)))
    (my/ac-test--git root "clone" "-q" "server.git" name)
    (my/ac-test--git dir "config" "user.email" "test@example.invalid")
    (my/ac-test--git dir "config" "user.name" "Test")
    dir))

(defmacro my/ac-test--with-repos (&rest body)
  "Run BODY with a server and two clones; `here', `there', `server' bound.
`here' is this machine's notes folder, `there' the other machine's."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-git-" t)))
          (server (expand-file-name "server.git/" root))
          (here nil) (there nil)
          (my/auto-commit-repository-sources
           (list (lambda () (list here))))
          (my/auto-commit-pull t)
          (my/auto-commit-push t)
          (my/auto-commit-no-push-directories nil)
          (my/auto-commit-config-enabled nil)
          (my/auto-commit--startup-pull-running nil)
          (my/auto-commit--startup-pull-waiting nil)
          (my/auto-commit--cycle-running nil)
          (my/auto-commit--conflicts nil)
          (my/auto-commit--reported nil)
          (warning-minimum-log-level :emergency)
          (inhibit-message t))
     (unwind-protect
         (progn
           (my/ac-test--git root "init" "-q" "--bare" "-b" "main" "server.git")
           (setq here (my/ac-test--clone root "here"))
           (my/ac-test--write (expand-file-name "a.org" here) "line one\n")
           (my/ac-test--git here "add" "-A")
           (my/ac-test--git here "commit" "-qm" "init")
           (my/ac-test--git here "push" "-q" "-u" "origin" "HEAD")
           (setq there (my/ac-test--clone root "there"))
           (setq my-notes-dir here)
           ,@body)
       (delete-directory root t))))

(defun my/ac-test--wait (&optional seconds)
  "Serve processes until no background git runs, at most SECONDS (10)."
  (let ((deadline (+ (float-time) (or seconds 10))))
    (while (and (my/auto-commit--busy-in-background-p)
                (< (float-time) deadline))
      (accept-process-output nil 0.05))))

(defun my/ac-test--other-machine-commits (there file text)
  "On THERE, pull, write TEXT to FILE, commit and push."
  (my/ac-test--git there "pull" "-q")
  (my/ac-test--write (expand-file-name file there) text)
  (my/ac-test--git there "add" "-A")
  (my/ac-test--git there "commit" "-qm" "other machine")
  (my/ac-test--git there "push" "-q"))

(defun my/ac-test--server-subject (server)
  "Return the subject of the newest commit on SERVER."
  (let ((default-directory server))
    (car (process-lines "git" "log" "-1" "--format=%s"))))

(defun my/ac-test--cycle ()
  "Run one background cycle, wait for it; return its descriptions."
  (let ((result 'none))
    (my/auto-commit--cycle (lambda (r) (setq result r)) t)
    (my/ac-test--wait)
    result))

;; ============================================================
;; COMMIT MESSAGES WRITTEN BY HAND
;; ============================================================

(ert-deftest my/ac-test-commit-message-wraps-at-72 ()
  "Once Magit is loaded, a commit message buffer wraps at 72 columns:
the function is on `git-commit-setup-hook' and sets `fill-column' there,
for that buffer only.  (Until 2026-10-24 through Magit's
`git-commit-fill-column', which Magit 4 removed.)"
  ;; Skipped only when Magit is not installed.  Installed but failing to
  ;; load is a failure with the load error, not a skip: until 2026-10-25
  ;; `(require 'magit nil t)' made the two look alike, and on the
  ;; owner's machine the test was skipped with Magit installed.
  (unless (locate-library "magit")
    (ert-skip "Magit is not installed"))
  ;; An error while Magit loads or sets a buffer up is reported with
  ;; the versions package.el activated: on the owner's machine (2026-10-25)
  ;; it was (void-function transient--set-layout), Magit running with a
  ;; transient older than the one it was built for, and the plain error
  ;; did not say which transient that was.
  (condition-case err
      (progn
        (require 'magit)
        (should (memq #'my/git-commit-fill-column git-commit-setup-hook))
        (let ((default fill-column))
          (with-temp-buffer
            (run-hooks 'git-commit-setup-hook)
            (should (= fill-column 72))
            (should (local-variable-p 'fill-column)))
          (should (= fill-column default))))
    ((error void-function)
     (ert-fail (list err (my/ac-test--magit-packages))))))

(defun my/ac-test--magit-packages ()
  "Describe the packages Magit runs on: what is installed, what is loaded.
For each, the versions installed (package.el's newest first, the one it
activates) and the folder of the first; for transient also the file
loaded and its version.  A MELPA build is numbered by date, so an old
one (transient-20250301.1200) counts as newer than any GNU ELPA release
(transient-0.13.8): package.el keeps activating it and does not upgrade
it for a Magit that asks for transient 0.13."
  (append
   (mapcar (lambda (name)
             (let ((descs (alist-get name package-alist)))
               (list name
                     (mapcar (lambda (d) (package-version-join (package-desc-version d)))
                             descs)
                     (and descs (package-desc-dir (car descs))))))
           '(transient magit magit-section with-editor compat cond-let llama))
   (list (list 'transient-loaded-from (locate-library "transient")
               'transient-version (bound-and-true-p transient-version)
               'transient-built-in (alist-get 'transient package--builtin-versions)))))

;; ============================================================
;; START-UP PULL
;; ============================================================

(ert-deftest my/ac-test-startup-pull-in-background ()
  "The pull returns at once, brings the other machine's work, then runs waiters."
  (my/ac-test--with-repos
    (my/ac-test--other-machine-commits there "b.org" "from there\n")
    (let ((called nil) (hook-lines 'none)
          (my/auto-commit-pull-done-hook nil))
      (add-hook 'my/auto-commit-pull-done-hook (lambda (lines) (setq hook-lines lines)))
      (let ((t0 (float-time)))
        (my/auto-commit--startup-pull)
        (should (< (- (float-time) t0) 1.0)))
      (should my/auto-commit--startup-pull-running)
      (my/auto-commit-after-startup-pull (lambda () (setq called t)))
      (should-not called)
      (my/ac-test--wait)
      (should (file-exists-p (expand-file-name "b.org" here)))
      (should called)
      (should (equal hook-lines '("here: updated from the server"))))))

(ert-deftest my/ac-test-after-startup-pull-without-pull ()
  "With no pull running, the function runs at once."
  (let ((my/auto-commit--startup-pull-running nil) (called nil))
    (my/auto-commit-after-startup-pull (lambda () (setq called t)))
    (should called)))

(ert-deftest my/ac-test-startup-pull-conflict ()
  "The same line changed on both machines: reported, rebase undone, file kept."
  (my/ac-test--with-repos
    (my/ac-test--other-machine-commits there "a.org" "there's version\n")
    (my/ac-test--write (expand-file-name "a.org" here) "here's version\n")
    (my/ac-test--git here "commit" "-qam" "here")
    (let ((lines 'none) (my/auto-commit-pull-done-hook nil))
      (add-hook 'my/auto-commit-pull-done-hook (lambda (l) (setq lines l)))
      (my/auto-commit--startup-pull)
      (my/ac-test--wait)
      (should (equal lines '("here: CONFLICT, see *MyPKS report* (C-c n , !)")))
      (should-not (my/auto-commit--busy-p here))
      (should (equal (with-temp-buffer
                       (insert-file-contents (expand-file-name "a.org" here))
                       (buffer-string))
                     "here's version\n")))))

;; Fixed 2026-10-24 (outside audits): the pull used --autostash, which
;; can write conflict markers into a file and exit 0.
(ert-deftest my/ac-test-startup-pull-with-uncommitted-change ()
  "A change saved but not committed, on a line the other machine changed
too: the start-up pull does not run, the file keeps exactly what was
written here -- no conflict markers -- and the line says why."
  (my/ac-test--with-repos
    (my/ac-test--other-machine-commits there "a.org" "there's version\n")
    (my/ac-test--write (expand-file-name "a.org" here) "here, not committed\n")
    (let ((lines 'none) (my/auto-commit-pull-done-hook nil))
      (add-hook 'my/auto-commit-pull-done-hook (lambda (l) (setq lines l)))
      (my/auto-commit--startup-pull)
      (my/ac-test--wait)
      (should (equal lines '("here: changes not committed yet, not pulled"))))
    (should (equal (with-temp-buffer
                     (insert-file-contents (expand-file-name "a.org" here))
                     (buffer-string))
                   "here, not committed\n"))
    (should-not (my/auto-commit--unmerged-p here))
    (should-not (my/ac-test--git-lines here "stash" "list"))))

(ert-deftest my/ac-test-pull-ignores-rebase-autostash-config ()
  "A `rebase.autoStash' of true in the git configuration does not bring
the stash back: a file written after the dirty check (the race the
check leaves open) makes git refuse the pull, the file keeps what was
written, no stash is made.  Without `--no-autostash' the pull would
exit 0 with conflict markers in the file (outside review 2026-10-27)."
  (my/ac-test--with-repos
    (my/ac-test--other-machine-commits there "a.org" "there's version\n")
    (my/ac-test--git here "config" "rebase.autoStash" "true")
    ;; The write lands after the dirty check: stand in for the check.
    (cl-letf (((symbol-function 'my/auto-commit--dirty-p) #'ignore))
      (my/ac-test--write (expand-file-name "a.org" here) "here, not committed\n")
      ;; Not `dirty': the stand-in hides the dirty tree from the failure
      ;; report too; the result only has to be a refusal.
      (should-not (eq (my/auto-commit--pull here) 'ok)))
    (should (equal (with-temp-buffer
                     (insert-file-contents (expand-file-name "a.org" here))
                     (buffer-string))
                   "here, not committed\n"))
    (should-not (my/auto-commit--unmerged-p here))
    (should-not (my/ac-test--git-lines here "stash" "list"))))

(ert-deftest my/ac-test-conflict-markers-stop-the-cycle ()
  "Files left with an unresolved conflict -- as `git pull --autostash'
leaves them, exiting 0 -- are neither committed nor pushed; the
repository is reported, with the files named."
  (my/ac-test--with-repos
    (my/ac-test--other-machine-commits there "a.org" "there's version\n")
    (my/ac-test--write (expand-file-name "a.org" here) "here, not committed\n")
    (should (= 0 (my/ac-test--git here "pull" "-q" "--rebase" "--autostash")))
    (should (equal (my/auto-commit--unmerged-p here) '("a.org")))
    (let ((head (my/ac-test--git-lines here "rev-parse" "HEAD"))
          (on-server (my/ac-test--server-subject server)))
      (should-not (my/ac-test--cycle))
      (should (equal (my/ac-test--git-lines here "rev-parse" "HEAD") head))
      (should (equal (my/ac-test--server-subject server) on-server)))
    (should (my/auto-commit--busy-p here))
    (should (equal (my/auto-commit-pending here) "files hold conflict markers"))
    (should (string-search "a.org" (my/auto-commit--advice here "files hold conflict markers")))))

(ert-deftest my/ac-test-failed-add-stops-the-cycle ()
  "When `git add' fails -- a lock left by an interrupted git -- the cycle
stops there with an error: nothing is committed, pulled or pushed."
  (my/ac-test--with-repos
    (my/ac-test--other-machine-commits there "b.org" "from there\n")
    (my/ac-test--write (expand-file-name "c.org" here) "new here\n")
    (my/ac-test--write (expand-file-name ".git/index.lock" here) "")
    (let ((result (my/ac-test--cycle)))
      (should (equal (length result) 1))
      (should (string-match-p "\\`here: ERROR git add failed" (car result))))
    (should-not (file-exists-p (expand-file-name "b.org" here)))
    (should (equal (my/ac-test--server-subject server) "other machine"))))

;; A repository git refuses: every question fails.  A damaged .git/HEAD
;; stands in for `detected dubious ownership', which needs another user.
(defun my/ac-test--break-repository (dir)
  "Make git refuse DIR as a repository."
  (my/ac-test--write (expand-file-name ".git/HEAD" dir) "not a reference\n"))

(ert-deftest my/ac-test-unreadable-repository-reported ()
  "A repository git cannot read is reported with git's message, not
taken for one with nothing to do."
  (my/ac-test--with-repos
    (my/ac-test--write (expand-file-name "c.org" here) "new here\n")
    (my/ac-test--break-repository here)
    (let ((reason (my/auto-commit-pending here)))
      (should (stringp reason))
      (should (string-prefix-p "git cannot read the repository: " reason))
      (should (string-match-p "not a git repository" reason))
      (should (string-search "safe.directory" (my/auto-commit--advice here reason))))))

(ert-deftest my/ac-test-unreadable-repository-cycle-fails-loudly ()
  "The cycle on a repository git cannot read ends in an error line, not
in silence; `git status' failing counts as changes, never as none."
  (my/ac-test--with-repos
    (my/ac-test--break-repository here)
    (should (my/auto-commit--dirty-p here))
    (let ((result (my/ac-test--cycle)))
      (should (equal (length result) 1))
      (should (string-match-p "\\`here: ERROR" (car result))))))

(ert-deftest my/ac-test-readable-repository-no-reason ()
  "A healthy repository with everything pushed gives no reason at all."
  (my/ac-test--with-repos
    (should-not (my/auto-commit--unreadable here))
    (should-not (my/auto-commit--dirty-p here))
    (should-not (my/auto-commit-pending here))))

;; ============================================================
;; THE COMMIT CYCLE
;; ============================================================

(ert-deftest my/ac-test-cycle-commits-and-pushes ()
  "A new note -- a Polish title with an apostrophe and a semicolon -- reaches the server."
  (my/ac-test--with-repos
    (my/ac-test--write (expand-file-name "20261019T120000--zażółć it's; a test__pks.org" here)
                       "x\n")
    (should (equal (my/ac-test--cycle) '("here: committed, pushed")))
    (should (string-prefix-p "Auto-commit:" (my/ac-test--server-subject server)))
    (should (null (my/auto-commit-pending here)))
    (let ((default-directory server))
      (should (string-match-p "zażółć it's; a test"
                              (string-join (process-lines "git" "log" "-1" "--format=%B")
                                           "\n"))))))

(ert-deftest my/ac-test-cycle-pulls-before-pushing ()
  "Work pushed by the other machine meanwhile is pulled, then ours pushed."
  (my/ac-test--with-repos
    (my/ac-test--other-machine-commits there "b.org" "from there\n")
    (my/ac-test--write (expand-file-name "c.org" here) "c\n")
    (should (equal (my/ac-test--cycle) '("here: committed, pulled, pushed")))
    (should (file-exists-p (expand-file-name "b.org" here)))))

(ert-deftest my/ac-test-cycle-offline ()
  "Without the server: committed here, not pushed, reported as pending."
  (my/ac-test--with-repos
    (my/ac-test--git here "remote" "set-url" "origin"
                     (expand-file-name "missing.git" (file-name-directory
                                                      (directory-file-name here))))
    (my/ac-test--write (expand-file-name "e.org" here) "e\n")
    (should (equal (my/ac-test--cycle) '("here: committed, server unreachable")))
    (should (equal (my/auto-commit-pending here) "commits not pushed"))))

(ert-deftest my/ac-test-cycle-nothing-to-do ()
  "A clean repository level with its server gives no description."
  (my/ac-test--with-repos
    (should (null (my/ac-test--cycle)))))

(ert-deftest my/ac-test-blocking-form ()
  "`my/auto-commit-all' waits for git and returns the descriptions."
  (my/ac-test--with-repos
    (my/ac-test--write (expand-file-name "d.org" here) "d\n")
    (should (equal (my/auto-commit-all) '("here: committed, pushed")))
    (should-not my/auto-commit--cycle-running)))

(ert-deftest my/ac-test-commit-waits-for-startup-pull ()
  "A blocking commit started during the start-up pull runs after it.
The note is written once the pull runs: a tree with changes not
committed is not pulled at all (since 2026-10-24)."
  (my/ac-test--with-repos
    (my/auto-commit--startup-pull)
    (should my/auto-commit--startup-pull-running)
    (my/ac-test--write (expand-file-name "d.org" here) "d\n")
    (should (equal (my/auto-commit-all) '("here: committed, pushed")))
    (should-not my/auto-commit--startup-pull-running)))

(ert-deftest my/ac-test-one-cycle-at-a-time ()
  "The idle timer does not start a cycle while one runs."
  (my/ac-test--with-repos
    (my/ac-test--write (expand-file-name "f.org" here) "f\n")
    (my/auto-commit--cycle #'ignore t)
    (let ((started 0))
      (cl-letf (((symbol-function 'my/auto-commit--cycle)
                 (lambda (&rest _) (setq started (1+ started)))))
        (my/auto-commit--on-idle))
      (should (= started 0)))
    (my/ac-test--wait)))

(ert-deftest my/ac-test-error-ends-chain-once ()
  "An error inside the chain is reported as ERROR, and the callback runs once."
  (my/ac-test--with-repos
    (my/ac-test--write (expand-file-name "g.org" here) "g\n")
    (let ((results nil))
      (cl-letf (((symbol-function 'my/auto-commit--message)
                 (lambda (_dir) (error "boom"))))
        (my/auto-commit-repository-async here (lambda (r) (push r results)))
        (let ((deadline (+ (float-time) 10)))
          (while (and (null results) (< (float-time) deadline))
            (accept-process-output nil 0.05)))
        (accept-process-output nil 0.3))
      (should (= (length results) 1))
      (should (string-match-p "ERROR boom" (car results))))))

;; ============================================================
;; A CYCLE THAT DOES NOT FINISH
;; ============================================================

(ert-deftest my/ac-test-note-saved-while-pulling-is-kept ()
  "A note saved while the background part of a pull runs is never put
back by the abort of a conflicting rebase.  The same line of a.org
changed on both machines (a conflict); while git talks to the server
-- held a second by a stand-in git -- another tracked note is saved.
Afterwards that note holds what was saved, and a.org what was
committed here.  Until 2026-10-29 the whole pull ran in the background
and `rebase --abort' came from its sentinel, after the conflict: the
saved note went back to its committed text."
  (skip-unless (and (executable-find "sh") (executable-find "sleep")))
  (my/ac-test--with-repos
    (let* ((bin (file-name-as-directory (make-temp-file "mypks-bin-" t)))
           (fake (expand-file-name "git" bin))
           (real (executable-find "git"))
           (exec-path (cons bin exec-path))
           (u (expand-file-name "u.org" here))
           (result 'none))
      (unwind-protect
          (progn
            ;; u.org committed and pushed; then the conflict on a.org.
            (my/ac-test--write u "u as committed\n")
            (my/ac-test--git here "add" "-A")
            (my/ac-test--git here "commit" "-qm" "u")
            (my/ac-test--git here "push" "-q")
            (my/ac-test--other-machine-commits there "a.org" "there's version\n")
            (my/ac-test--write (expand-file-name "a.org" here) "here's version\n")
            (my/ac-test--git here "commit" "-qam" "here")
            ;; git over the network takes a second; everything else is
            ;; the real git.
            (with-temp-file fake
              (insert (format "#!/bin/sh\ncase \"$1\" in pull|fetch) %s \"$@\"; s=$?; sleep 1; exit $s;; esac\nexec %s \"$@\"\n"
                              (shell-quote-argument real) (shell-quote-argument real))))
            (set-file-modes fake #o755)
            (my/auto-commit--pull-async here (lambda (r) (setq result r)))
            ;; Half a second in: the note is saved.
            (let ((until (+ (float-time) 0.5)))
              (while (< (float-time) until) (accept-process-output nil 0.05)))
            (my/ac-test--write u "u as saved during the pull\n")
            (with-timeout (10 (error "The pull did not end"))
              (while (eq result 'none) (accept-process-output nil 0.05)))
            (should (equal (with-temp-buffer (insert-file-contents u) (buffer-string))
                           "u as saved during the pull\n"))
            (should (equal (with-temp-buffer
                             (insert-file-contents (expand-file-name "a.org" here))
                             (buffer-string))
                           "here's version\n"))
            (should-not (my/auto-commit--unmerged-p here))
            (should (memq result '(dirty conflict))))
        (delete-directory bin t)))))

(ert-deftest my/ac-test-error-after-failed-pull-ends-the-cycle ()
  "When finding out what a failed pull means fails too, the cycle still
ends: its result says so, nothing is pushed, and the next cycle can
run.  Until 2026-10-29 the error stopped the chain inside the process
sentinel, and the cycle counted as running for the rest of the session."
  (my/ac-test--with-repos
    (my/ac-test--git here "remote" "set-url" "origin"
                     (expand-file-name "missing.git" (file-name-directory
                                                      (directory-file-name here))))
    (my/ac-test--write (expand-file-name "n.org" here) "n\n")
    (let ((result 'none))
      (cl-letf (((symbol-function 'my/auto-commit--pull-failed)
                 (lambda (_dir) (error "Folder gone"))))
        (my/auto-commit--cycle (lambda (r) (setq result r)) t)
        (with-timeout (10 (error "The cycle did not end"))
          (while (eq result 'none) (accept-process-output nil 0.05))))
      (should (equal result '("here: committed, ERROR after a failed pull, not pushed (C-c v l)")))
      (should-not my/auto-commit--cycle-running))))

(ert-deftest my/ac-test-stalled-push-ended-after-the-limit ()
  "A push that never returns (a connection that died) is ended after
`my/auto-commit-cycle-limit', with a warning naming it; the cycle no
longer counts as running, and what is left unpushed is reported as
after any cycle.  A stand-in for git on PATH runs the real git
for everything but push, and for push sleeps."
  (skip-unless (and (executable-find "sh") (executable-find "sleep")))
  (my/ac-test--with-repos
    (let* ((bin (file-name-as-directory (make-temp-file "mypks-bin-" t)))
           (fake (expand-file-name "git" bin))
           (real (executable-find "git"))
           (exec-path (cons bin exec-path))
           (my/auto-commit-cycle-limit 2)
           (warned nil))
      (unwind-protect
          (progn
            (with-temp-file fake
              (insert (format "#!/bin/sh\nif [ \"$1\" = push ]; then exec sleep 60; fi\nexec %s \"$@\"\n"
                              (shell-quote-argument real))))
            (set-file-modes fake #o755)
            (my/ac-test--write (expand-file-name "o.org" here) "o\n")
            (cl-letf (((symbol-function 'display-warning)
                       (lambda (_type message &rest _) (push message warned))))
              (my/auto-commit--cycle #'ignore t)
              (with-timeout (15 (error "The cycle was not ended"))
                (while my/auto-commit--cycle-running
                  (accept-process-output nil 0.1))))
            ;; The stall, then -- the chain going on once push was
            ;; ended -- the usual report of what is only here.
            (setq warned (reverse warned))
            (should (= 2 (length warned)))
            (should (string-match-p "did not finish in 2 s" (nth 0 warned)))
            (should (string-match-p "still running: git push" (nth 0 warned)))
            (should (string-match-p "commits not pushed" (nth 1 warned)))
            (should-not (seq-some #'process-live-p my/auto-commit--processes)))
        (dolist (p my/auto-commit--processes) (ignore-errors (delete-process p)))
        (delete-directory bin t)))))

;; ============================================================
;; THE WAY OUT
;; ============================================================

(ert-deftest my/ac-test-exit-commit-once-per-quit ()
  "The exit commit pushes, waiting for git; run again in the same quit
with nothing new it does nothing (no second trip to the server), and
with something written since it commits that."
  (my/ac-test--with-repos
    (let ((my/auto-commit-done nil)
          (pushes 0))
      (my/ac-test--write (expand-file-name "h.org" here) "h\n")
      (should (equal (my/auto-commit-exit-commit) '("here: committed, pushed")))
      (cl-letf (((symbol-function 'my/auto-commit-all)
                 (lambda () (cl-incf pushes) nil)))
        (should (null (my/auto-commit-exit-commit)))
        (should (= pushes 0)))
      (my/ac-test--write (expand-file-name "i.org" here) "i\n")
      (should (equal (my/auto-commit-exit-commit) '("here: committed, pushed")))
      (should-not (my/auto-commit--dirty-p here)))))

(ert-deftest my/ac-test-quit-called-off-at-really-exit-commits-later ()
  "The exit commit runs, then \"Really exit?\" (`confirm-kill-emacs') is
answered no; a note written afterwards is committed when Emacs does
quit -- through a new `save-buffers-kill-emacs', and also through
`kill-emacs' alone.  Until 2026-10-29 the flag lived for the session
and both later quits committed nothing."
  (my/ac-test--with-repos
    (let ((my/auto-commit-done nil)
          (my/auto-commit-confirm-exit t)
          (noninteractive nil))
      ;; The first quit: the query function commits; then the user says
      ;; no to \"Really exit?\", which is asked after it.
      (my/ac-test--write (expand-file-name "l.org" here) "l\n")
      (should (my/auto-commit--confirm-exit))
      ;; Staying, the user writes another note; Emacs is then killed
      ;; without the quit command (logout, emacsclient -e (kill-emacs)).
      (my/ac-test--write (expand-file-name "m.org" here) "m\n")
      (should (equal (my/auto-commit-exit-commit) '("here: committed, pushed")))
      ;; And a new quit command starts from scratch.
      (my/auto-commit--new-quit)
      (should-not my/auto-commit-done)
      (should (equal (my/ac-test--git-lines here "status" "--porcelain") nil)))))

(ert-deftest my/ac-test-staying-commits-again ()
  "Answering no to the question keeps Emacs open, and the next quit commits again."
  (my/ac-test--with-repos
    (my/ac-test--git here "remote" "set-url" "origin"
                     (expand-file-name "missing.git" (file-name-directory
                                                      (directory-file-name here))))
    (let ((my/auto-commit-done nil)
          (my/auto-commit-confirm-exit t)
          (noninteractive nil))
      (my/ac-test--write (expand-file-name "j.org" here) "j\n")
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) nil)))
        (should-not (my/auto-commit--confirm-exit)))
      (should-not my/auto-commit-done)
      (my/ac-test--write (expand-file-name "k.org" here) "k\n")
      (should (equal (my/auto-commit-exit-commit)
                     '("here: committed, server unreachable"))))))

(ert-deftest my/ac-test-last-client-frame-only-in-daemon ()
  "Outside a daemon, deleting a frame starts no cycle."
  (let ((started nil))
    (cl-letf (((symbol-function 'my/auto-commit--cycle)
               (lambda (&rest _) (setq started t)))
              ((symbol-function 'daemonp) (lambda () nil)))
      (my/auto-commit--on-last-client-frame (selected-frame)))
    (should-not started)))

;; ============================================================
;; WHAT IS COMMITTED AND WHERE IT GOES (SAFETY.org 3.1)
;; ============================================================

(defun my/ac-test--refs (repo)
  "Return the branches REPO (a bare repository) holds."
  (let ((default-directory (file-name-as-directory repo)))
    (process-lines "git" "for-each-ref" "--format=%(refname)" "refs/heads")))

(ert-deftest my/ac-test-config-repository-off-by-default ()
  "This repository is not committed automatically unless asked for."
  (should-not (eval (car (get 'my/auto-commit-config-enabled 'standard-value)) t)))

(ert-deftest my/ac-test-directories-are-the-sources ()
  "Only the folders the sources name are committed; the configuration
repository only when turned on."
  (my/ac-test--with-repos
    (should (equal (my/auto-commit-directories) (list here)))
    (let ((my/auto-commit-config-enabled t))
      (should (equal (my/auto-commit-directories)
                     (list here (expand-file-name user-emacs-directory)))))))

(ert-deftest my/ac-test-push-only-to-upstream-remotes-unchanged ()
  "With a second remote, the push goes to the upstream only, and the
remotes are the same afterwards."
  (my/ac-test--with-repos
    (let ((backup (expand-file-name "backup.git" (file-name-directory (directory-file-name here)))))
      (my/ac-test--git (file-name-directory (directory-file-name here))
                       "init" "-q" "--bare" "-b" "main" "backup.git")
      (my/ac-test--git here "remote" "add" "backup" backup)
      (let ((remotes (let ((default-directory here)) (process-lines "git" "remote" "-v"))))
        (my/ac-test--write (expand-file-name "f.org" here) "f\n")
        (should (equal (my/ac-test--cycle) '("here: committed, pushed")))
        (should (null (my/ac-test--refs backup)))
        (should (equal (let ((default-directory here)) (process-lines "git" "remote" "-v"))
                       remotes))))))

(ert-deftest my/ac-test-no-push-directory-committed-not-pushed ()
  "A folder kept from pushing is committed here; the server is untouched."
  (my/ac-test--with-repos
    (let ((my/auto-commit-no-push-directories (list here))
          (before (my/ac-test--server-subject server)))
      (my/ac-test--write (expand-file-name "g.org" here) "g\n")
      (should (equal (my/ac-test--cycle) '("here: committed")))
      (should (equal (my/ac-test--server-subject server) before)))))

(ert-deftest my/ac-test-push-off-committed-not-pushed ()
  "Pushing turned off: committed here, nothing on the server."
  (my/ac-test--with-repos
    (let ((my/auto-commit-push nil)
          (before (my/ac-test--server-subject server)))
      (my/ac-test--write (expand-file-name "h.org" here) "h\n")
      (should (equal (my/ac-test--cycle) '("here: committed")))
      (should (equal (my/ac-test--server-subject server) before)))))

(ert-deftest my/ac-test-folder-without-repository-left-alone ()
  "A source folder that is no git repository is skipped: no repository
is created, nothing is run."
  (my/ac-test--with-repos
    (let* ((plain (file-name-as-directory
                   (expand-file-name "plain" (file-name-directory (directory-file-name here)))))
           (my/auto-commit-repository-sources (list (lambda () (list plain)))))
      (make-directory plain t)
      (my/ac-test--write (expand-file-name "i.org" plain) "i\n")
      (should (null (my/ac-test--cycle)))
      (should-not (file-exists-p (expand-file-name ".git" plain))))))

(ert-deftest my/ac-test-rebase-in-progress-left-alone ()
  "A repository in the middle of a rebase is not committed."
  (my/ac-test--with-repos
    (make-directory (expand-file-name ".git/rebase-merge" here) t)
    (my/ac-test--write (expand-file-name "j.org" here) "j\n")
    (should (null (my/ac-test--cycle)))
    (should (my/auto-commit--dirty-p here))))

;; ============================================================
;; A COMMIT MESSAGE BEING WRITTEN
;; ============================================================
;; 2026-10-22: with C-c v c working, git waits for the message in a
;; buffer of with-editor.  A commit made meanwhile moves HEAD, and the
;; waiting commit then fails; quitting with the buffer out of sight
;; asked about active processes and other clients.

(defvar with-editor-mode nil
  "Stand-in for with-editor's buffer-local mode variable (no Magit here).")
(make-variable-buffer-local 'with-editor-mode)

(defmacro my/ac-test--with-message-buffer (dir &rest body)
  "Run BODY with a commit message buffer of with-editor open for DIR."
  (declare (indent 1))
  `(let ((buffer (generate-new-buffer "COMMIT_EDITMSG")))
     (unwind-protect
         (progn
           (with-current-buffer buffer
             (setq buffer-file-name (expand-file-name ".git/COMMIT_EDITMSG" ,dir))
             (setq with-editor-mode t))
           ,@body)
       (with-current-buffer buffer (set-buffer-modified-p nil))
       (kill-buffer buffer))))

(ert-deftest my/ac-test-open-message-skips-repository ()
  "While a commit message is written for a repository, no automatic
commit is made there; once it is closed, the next cycle commits."
  (my/ac-test--with-repos
    (my/ac-test--write (expand-file-name "m.org" here) "m\n")
    (my/ac-test--with-message-buffer here
      (should (my/auto-commit--busy-p here))
      (should (null (my/ac-test--cycle)))
      (should (my/auto-commit--dirty-p here)))
    (should-not (my/auto-commit--busy-p here))
    (should (equal (my/ac-test--cycle) '("here: committed, pushed")))))

(ert-deftest my/ac-test-open-message-elsewhere-ignored ()
  "A message buffer of another repository does not hold this one back."
  (my/ac-test--with-repos
    (my/ac-test--with-message-buffer there
      (should-not (my/auto-commit--busy-p here)))))

(ert-deftest my/ac-test-quit-asks-about-open-message ()
  "Quitting with a message open asks first; no stops the quit."
  (my/ac-test--with-repos
    (my/ac-test--with-message-buffer here
      (let ((asked 0) (noninteractive nil))
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) nil))
                  ((symbol-function 'pop-to-buffer) #'ignore))
          (should-error (my/auto-commit--message-before-quit) :type 'user-error))
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) t)))
          (should-not (my/auto-commit--message-before-quit)))
        (should (= asked 2))))
    (let ((noninteractive nil))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
        (should-not (my/auto-commit--message-before-quit))))))

;; ============================================================
;; THE SWITCH (my/auto-commit-mode)
;; ============================================================

(defun my/ac-test--switch-items ()
  "Return how often each piece the switch adds is in place, as an alist."
  (list (cons 'after-init (seq-count (lambda (f) (eq f #'my/auto-commit--startup-pull))
                                     after-init-hook))
        (cons 'kill-emacs (seq-count (lambda (f) (eq f #'my/auto-commit-exit-commit))
                                     kill-emacs-hook))
        (cons 'query (seq-count (lambda (f) (eq f #'my/auto-commit--confirm-exit))
                                kill-emacs-query-functions))
        (cons 'frame (seq-count (lambda (f) (eq f #'my/auto-commit--on-last-client-frame))
                                delete-frame-functions))
        (cons 'new-quit (if (advice-member-p #'my/auto-commit--new-quit
                                             'save-buffers-kill-emacs)
                            1 0))
        (cons 'save (if (advice-member-p #'my/auto-commit--save-before-quit
                                         'save-buffers-kill-emacs)
                        1 0))
        (cons 'timer (seq-count (lambda (timer)
                                  (eq (timer--function timer) #'my/auto-commit--on-idle))
                                timer-idle-list))))

(defmacro my/ac-test--with-switch (&rest body)
  "Run BODY, then leave the switch on and the idle timer stopped, as the
test file keeps it."
  (declare (indent 0))
  `(unwind-protect
       (progn ,@body)
     (my/auto-commit-mode 1)
     (when (timerp my/auto-commit--idle-timer)
       (cancel-timer my/auto-commit--idle-timer))))

(ert-deftest my/ac-test-switch-off-keeps-the-local-part ()
  "Off is the server part only: the idle timer, the start-up hooks, the
exit commit and its question, the advice on quitting all stay; switched
back and forth, each is there once."
  (my/ac-test--with-switch
    (my/auto-commit--arm-timer)
    (should (seq-every-p (lambda (item) (= (cdr item) 1)) (my/ac-test--switch-items)))
    (my/auto-commit-mode -1)
    (my/auto-commit--arm-timer)
    (should (seq-every-p (lambda (item) (= (cdr item) 1)) (my/ac-test--switch-items)))
    (should (timerp my/auto-commit--idle-timer))
    (my/auto-commit-mode 1)
    (my/auto-commit-mode 1)
    (should (seq-every-p (lambda (item) (= (cdr item) 1)) (my/ac-test--switch-items)))))

(ert-deftest my/ac-test-switch-off-idle-period-still-commits ()
  "With the switch off an idle period still starts a cycle."
  (my/ac-test--with-switch
    (my/auto-commit-mode -1)
    (let ((started nil))
      (cl-letf (((symbol-function 'my/auto-commit--cycle)
                 (lambda (&rest _) (setq started t))))
        (my/auto-commit--on-idle))
      (should started))))

(ert-deftest my/ac-test-switch-off-forgets-what-was-reported ()
  "Switched, what was already reported is forgotten, so that the pending
work is reported afresh."
  (my/ac-test--with-switch
    (let ((my/auto-commit--reported (list (cons "/tmp/x/" "commits not pushed"))))
      (my/auto-commit-mode -1)
      (should-not my/auto-commit--reported))))

(ert-deftest my/ac-test-switch-off-status-says-so ()
  "C-c v ? says first that the server part is off; the repositories
follow, still answered."
  (my/ac-test--with-repos
    (my/ac-test--with-switch
      (my/auto-commit-mode -1)
      (let ((lines (my/auto-commit-status)))
        (should (string-prefix-p "Server part off" (car lines)))
        (should (string-suffix-p ": on the server" (cadr lines))))
      (my/auto-commit-mode 1)
      (should-not (string-prefix-p "Server part off"
                                   (car (my/auto-commit-status)))))))

(ert-deftest my/ac-test-switch-off-commits-without-pull-or-push ()
  "Off: a cycle commits, and neither pulls what the other machine pushed
nor pushes; nothing is reported about commits not on the server.  On
again: the next cycle pulls and pushes."
  (my/ac-test--with-repos
    (my/ac-test--with-switch
      (my/auto-commit-mode -1)
      (my/ac-test--other-machine-commits there "b.org" "from there\n")
      (my/ac-test--write (expand-file-name "n.org" here) "n\n")
      (should (equal (my/ac-test--cycle) '("here: committed")))
      (should-not (file-exists-p (expand-file-name "b.org" here)))
      (should (my/auto-commit--unpushed-p here))
      (should (null (my/ac-test--warnings
                     (lambda () (my/auto-commit--report (list here))))))
      (my/auto-commit-mode 1)
      (should (equal (my/ac-test--cycle) '("here: pulled, pushed")))
      (should (file-exists-p (expand-file-name "b.org" here))))))

(ert-deftest my/ac-test-switch-off-no-push ()
  "Off, with nothing new on the server: committed, not pushed."
  (my/ac-test--with-repos
    (my/ac-test--with-switch
      (my/auto-commit-mode -1)
      (my/ac-test--write (expand-file-name "p.org" here) "p\n")
      (should (equal (my/ac-test--cycle) '("here: committed")))
      (should (my/auto-commit--unpushed-p here)))))

(ert-deftest my/ac-test-switch-off-no-startup-pull ()
  "Off: the start-up pull does not start."
  (my/ac-test--with-repos
    (my/ac-test--with-switch
      (my/auto-commit-mode -1)
      (my/auto-commit--startup-pull)
      (should-not my/auto-commit--startup-pull-running))))

(ert-deftest my/ac-test-report-names-the-switch ()
  "The warning about work not on the server says how to turn the
automatic commits off, for a machine that does not use git."
  (my/ac-test--with-repos
    (let (text)
      (cl-letf (((symbol-function 'display-warning)
                 (lambda (_type message &rest _) (setq text message))))
        (my/ac-test--write (expand-file-name "o.org" here) "o\n")
        (my/auto-commit--report (list here)))
      (should (string-search "changes not committed" text))
      (should (string-search "my/auto-commit-mode" text)))))

;; ============================================================
;; PROBLEMS IN THE REPORT OF 000-core.el
;; ============================================================

(defmacro my/ac-test--problems (&rest body)
  "Run BODY with stand-ins for 000-core.el's problem reports.
`raised' holds (KEY TITLE LINES) of every problem raised, newest first;
`cleared' the keys cleared."
  (declare (indent 0))
  `(let ((raised nil) (cleared nil))
     (cl-letf (((symbol-function 'my/report-problem)
                (lambda (key _kind title lines) (push (list key title lines) raised)))
               ((symbol-function 'my/report-problem-clear)
                (lambda (key) (push key cleared))))
       ,@body)))

(ert-deftest my/ac-test-pending-work-is-a-problem-until-it-clears ()
  "Work not on the server is a problem under a key of its repository and
reason; when the reason clears, so does the problem, and a new failure
raises it again."
  (my/ac-test--with-repos
    (my/ac-test--problems
      (my/ac-test--write (expand-file-name "o.org" here) "o\n")
      (my/auto-commit--report (list here))
      (should (= (length raised) 1))
      (pcase-let ((`(,key ,title ,lines) (car raised)))
        (should (equal key (list 'auto-commit-pending (expand-file-name here)
                                 "changes not committed")))
        (should (string-match-p "\\`Work NOT on the server: .*changes not committed" title))
        (should (seq-some (lambda (l) (string-search "my/auto-commit-mode" l)) lines)))
      ;; Same reason again: nothing new.
      (my/auto-commit--report (list here))
      (should (= (length raised) 1))
      ;; Committed and pushed: the problem is cleared.
      (my/ac-test--git here "add" "-A")
      (my/ac-test--git here "commit" "-qm" "o")
      (my/ac-test--git here "push" "-q")
      (my/auto-commit--report (list here))
      (should (equal cleared (list (caar raised)))))))

(ert-deftest my/ac-test-conflict-is-a-problem-until-pulled ()
  "A pull stopped on a conflict is a problem; a later clean pull (or the
resolve command) clears it."
  (my/ac-test--with-repos
    (my/ac-test--problems
      (my/auto-commit--warn-conflict here)
      (my/auto-commit--warn-conflict here)
      (should (= (length raised) 1))
      (should (equal (car (car raised)) (list 'auto-commit-conflict here)))
      (my/auto-commit--forget-conflict here)
      (should (equal cleared (list (list 'auto-commit-conflict here))))
      (should-not (member here my/auto-commit--conflicts)))))

(ert-deftest my/ac-test-warn-without-reports-falls-back ()
  "Where 000-core.el's reports are absent, a problem is a warning."
  (let ((texts (my/ac-test--warnings
                (lambda () (my/auto-commit--warn "Title\n\nline")))))
    (should (equal texts '("Title\n\nline")))))

;; ============================================================
;; NO GIT IDENTITY
;; ============================================================

(defmacro my/ac-test--without-identity (dir &rest body)
  "Run BODY with git knowing no user name or e-mail address in DIR.
The clone's own identity is removed; the user's and the system's
configuration are hidden; and git is told not to guess one from the
login and host name, which succeeds on some machines and not on others."
  (declare (indent 1))
  `(progn
     (my/ac-test--git ,dir "config" "--unset" "user.email")
     (my/ac-test--git ,dir "config" "--unset" "user.name")
     (let ((process-environment
            (append '("GIT_CONFIG_GLOBAL=/dev/null"
                      "GIT_CONFIG_NOSYSTEM=1"
                      "GIT_CONFIG_COUNT=1"
                      "GIT_CONFIG_KEY_0=user.useConfigOnly"
                      "GIT_CONFIG_VALUE_0=true")
                    (seq-remove (lambda (entry)
                                  (string-match-p
                                   "\\`\\(EMAIL\\|GIT_\\(AUTHOR\\|COMMITTER\\)_\\(NAME\\|EMAIL\\)\\)="
                                   entry))
                                process-environment))))
       ,@body)))

(ert-deftest my/ac-test-no-identity-named-as-the-reason ()
  "Without user.name and user.email the commit fails, and the reason
says so, with the commands that set them -- not only \"the commit
failed\" with the cause one line in the log."
  (my/ac-test--with-repos
    (my/ac-test--without-identity here
      (should (my/auto-commit--identity-missing-p here))
      (my/ac-test--write (expand-file-name "p.org" here) "p\n")
      (my/ac-test--cycle)
      (should (my/auto-commit--dirty-p here))
      (let ((reason (my/auto-commit-pending here)))
        (should (equal reason my/auto-commit--identity-reason))
        (should (string-search "git config --global user.email"
                               (my/auto-commit--advice here reason)))))))

(ert-deftest my/ac-test-identity-present-no-identity-reason ()
  "With an identity (the clone's own), a change not committed yet keeps
the plain reason."
  (my/ac-test--with-repos
    (should-not (my/auto-commit--identity-missing-p here))
    (my/ac-test--write (expand-file-name "q.org" here) "q\n")
    (should (equal (my/auto-commit-pending here) "changes not committed"))))

;; ============================================================
;; AWAY FROM THE SERVER ON PURPOSE (my/auto-commit-warn-unpushed)
;; ============================================================

(defun my/ac-test--server-away (here)
  "Point HERE's remote at a server that does not exist."
  (my/ac-test--git here "remote" "set-url" "origin"
                   (expand-file-name "missing.git" (file-name-directory
                                                    (directory-file-name here)))))

(defun my/ac-test--warnings (thunk)
  "Call THUNK; return the texts of the warnings it showed."
  (let (texts)
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message texts))))
      (funcall thunk))
    (nreverse texts)))

(ert-deftest my/ac-test-unpushed-not-warned-when-turned-off ()
  "Off: commits the server does not have are neither warned about after
the cycle nor asked about at exit; C-c v ? still lists them."
  (my/ac-test--with-repos
    (my/ac-test--server-away here)
    (my/ac-test--write (expand-file-name "r.org" here) "r\n")
    (should (equal (my/ac-test--cycle) '("here: committed, server unreachable")))
    (let ((my/auto-commit-warn-unpushed nil)
          (my/auto-commit-done nil)
          (my/auto-commit-confirm-exit t)
          (noninteractive nil))
      (should (null (my/ac-test--warnings
                     (lambda () (my/auto-commit--report (list here))))))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
        (should (my/auto-commit--confirm-exit)))
      (should (string-search "commits not pushed"
                             (string-join (my/auto-commit-status) "\n"))))))

(ert-deftest my/ac-test-unpushed-warned-by-default ()
  "On (the default): the same commits are warned about once."
  (my/ac-test--with-repos
    (my/ac-test--server-away here)
    (my/ac-test--write (expand-file-name "s.org" here) "s\n")
    (my/ac-test--cycle)
    (setq my/auto-commit--reported nil)
    (let ((texts (my/ac-test--warnings
                  (lambda () (my/auto-commit--report (list here))))))
      (should (= (length texts) 1))
      (should (string-search "commits not pushed" (car texts))))))

(ert-deftest my/ac-test-unpushed-off-failed-commit-still-warned ()
  "Off concerns the server only: what keeps commits from being made --
here a lock left by an interrupted git -- is still reported, and still
asked about at exit."
  (my/ac-test--with-repos
    (my/ac-test--server-away here)
    (let ((my/auto-commit-warn-unpushed nil)
          (my/auto-commit-confirm-exit t)
          (noninteractive nil)
          (asked nil))
      (my/ac-test--write (expand-file-name "t.org" here) "t\n")
      (my/ac-test--write (expand-file-name ".git/index.lock" here) "")
      (should (equal (length (my/ac-test--warnings
                              (lambda () (my/auto-commit--report (list here)))))
                     1))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (setq asked t) t))
                ((symbol-function 'my/auto-commit-exit-commit) #'ignore))
        (my/auto-commit--confirm-exit))
      (should asked))))

(ert-deftest my/ac-test-unpushed-on-again-reported-again ()
  "Turned on again, commits still not pushed are reported: nothing was
recorded as shown while they were not reported."
  (my/ac-test--with-repos
    (my/ac-test--server-away here)
    (my/ac-test--write (expand-file-name "u.org" here) "u\n")
    (my/ac-test--cycle)
    (setq my/auto-commit--reported nil)
    (let ((my/auto-commit-warn-unpushed nil))
      (my/ac-test--warnings (lambda () (my/auto-commit--report (list here)))))
    (should (= (length (my/ac-test--warnings
                        (lambda () (my/auto-commit--report (list here)))))
               1))))

;; ============================================================
;; A LOCAL REPOSITORY, ALWAYS
;; ============================================================

(defmacro my/ac-test--local (&rest body)
  "Run BODY with a temporary `base' folder and its folders as the only
local sources (`folders', a list to set).  Reports recorded:
`raised' (problems), `cleared', `done' (TITLE LINES of DONE reports)."
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "mypks-local-" t)))
          (folders nil)
          (done nil)
          (my/auto-commit-local-sources (list (lambda () folders)))
          (process-environment (append '("GIT_AUTHOR_NAME=Test" "GIT_COMMITTER_NAME=Test"
                                         "GIT_AUTHOR_EMAIL=test@example.invalid"
                                         "GIT_COMMITTER_EMAIL=test@example.invalid")
                                       process-environment))
          (inhibit-message t))
     (unwind-protect
         (my/ac-test--problems
           (cl-letf (((symbol-function 'my/notes-report)
                      (lambda (_kind title lines &rest _) (push (list title lines) done))))
             ,@body))
       (delete-directory base t))))

(defun my/ac-test--folder (base name &optional text)
  "Make folder NAME in BASE with a file in it; return the folder."
  (let ((dir (file-name-as-directory (expand-file-name name base))))
    (make-directory dir t)
    (my/ac-test--write (expand-file-name "note.org" dir) (or text "text\n"))
    dir))

(ert-deftest my/ac-test-ensure-makes-repository-once ()
  "A folder that is no repository becomes one, with a first commit of
what it holds and one DONE report; the next start changes nothing."
  (my/ac-test--local
    (let ((notes (my/ac-test--folder base "notes")))
      (setq folders (list notes))
      (should (equal (my/auto-commit-ensure-repositories) (list (cons notes 'made))))
      (should (file-directory-p (expand-file-name ".git" notes)))
      (should (equal (car (my/auto-commit--query notes "ls-files")) "note.org"))
      (should (string-prefix-p "Start the local history of notes"
                               (car (my/auto-commit--query notes "log" "--format=%s"))))
      (should (= (length done) 1))
      (should (equal (car (car done)) "Local history started"))
      (should (null (my/auto-commit-ensure-repositories)))
      (should (= (length done) 1)))))

(ert-deftest my/ac-test-ensure-leaves-repositories-and-their-folders ()
  "A repository, a folder inside one, and a folder that does not exist
are left alone."
  (my/ac-test--local
    (let* ((outer (my/ac-test--folder base "outer"))
           (inner (my/ac-test--folder outer "settings")))
      (my/ac-test--git outer "init" "-q")
      (setq folders (list outer inner (expand-file-name "missing/" base)))
      (should (null (my/auto-commit-ensure-repositories)))
      (should-not (file-exists-p (expand-file-name ".git" inner))))))

(ert-deftest my/ac-test-ensure-refuses-in-syncthing-without-stignore ()
  "Inside a Syncthing folder whose .stignore does not leave .git out:
no repository, a REFUSED problem naming the line; once the line is in
.stignore (or in a file it includes), the repository is made and the
problem cleared."
  (my/ac-test--local
    (let* ((sync (my/ac-test--folder base "Sync"))
           (notes (my/ac-test--folder sync "notes")))
      (make-directory (expand-file-name ".stfolder" sync))
      (setq folders (list notes))
      (should (equal (my/auto-commit-ensure-repositories) (list (cons notes 'syncthing))))
      (should-not (file-exists-p (expand-file-name ".git" notes)))
      (pcase-let ((`(,key ,title ,lines) (car raised)))
        (should (equal key (list 'auto-commit-syncthing notes)))
        (should (string-match-p "Syncthing" title))
        (should (member "    (?d).git" lines)))
      ;; A pattern that does not cover .git is not enough.
      (my/ac-test--write (expand-file-name ".stignore" sync) "*.tmp\n!.git\n// .git\n")
      (should (equal (cdar (my/auto-commit-ensure-repositories)) 'syncthing))
      ;; Through an included file.
      (my/ac-test--write (expand-file-name ".stignore" sync) "*.tmp\n#include .stglobal\n")
      (my/ac-test--write (expand-file-name ".stglobal" sync) "(?d)/.git/\n")
      (should (equal (my/auto-commit-ensure-repositories) (list (cons notes 'made))))
      (should (member (list 'auto-commit-syncthing notes) cleared)))))

(ert-deftest my/ac-test-stignore-patterns ()
  "The patterns that leave .git out, and some that do not."
  (dolist (line '(".git" "/.git" "**/.git" ".git/" "(?d).git" "(?i)(?d)/.git/"))
    (should (my/auto-commit--stignore-excludes-git-p (list line))))
  (dolist (line '("!.git" "// .git" ".gitignore" "*.git" "notes/.git"))
    (should-not (my/auto-commit--stignore-excludes-git-p (list line)))))

(ert-deftest my/ac-test-ensure-without-git ()
  "No git on the path: nothing made, one FAILED problem naming the
folders."
  (my/ac-test--local
    (let ((notes (my/ac-test--folder base "notes")))
      (setq folders (list notes))
      (cl-letf (((symbol-function 'executable-find) (lambda (&rest _) nil)))
        (should (equal (my/auto-commit-ensure-repositories) (list (cons notes 'no-git)))))
      (should-not (file-exists-p (expand-file-name ".git" notes)))
      (should (equal (car (car raised)) '(auto-commit no-git))))))

(ert-deftest my/ac-test-ensure-runs-before-the-start-up-pull ()
  "At start-up the repositories are made before the pull starts."
  (let ((ensure (seq-position after-init-hook #'my/auto-commit-ensure-repositories))
        (pull (seq-position after-init-hook #'my/auto-commit--startup-pull)))
    (should (and ensure pull (< ensure pull)))))

;; ============================================================
;; ONE REPOSITORY COMMITTED ONLY
;; ============================================================

(ert-deftest my/ac-test-local-only-repository ()
  "A repository a module keeps on this machine is committed, neither
pulled nor pushed, also at start-up, and its commits not on the server
are not reported; the others go on as before."
  (my/ac-test--with-repos
    (let ((my/auto-commit-local-only-functions
           (list (lambda (dir) (equal dir (file-name-as-directory here))))))
      (my/ac-test--other-machine-commits there "b.org" "from there\n")
      (my/ac-test--write (expand-file-name "n.org" here) "n\n")
      (should (equal (my/ac-test--cycle) '("here: committed")))
      (should-not (file-exists-p (expand-file-name "b.org" here)))
      (should (my/auto-commit--unpushed-p here))
      (should (null (my/ac-test--warnings
                     (lambda () (my/auto-commit--report (list here))))))
      (my/auto-commit--startup-pull)
      (my/ac-test--wait)
      (should-not (file-exists-p (expand-file-name "b.org" here))))
    ;; Without the module's word: pulled and pushed.
    (should (equal (my/ac-test--cycle) '("here: pulled, pushed")))))

;; ============================================================
;; THE REPOSITORIES AT A GLANCE
;; ============================================================

(ert-deftest my/ac-test-describe-repository ()
  "A repository with its server: the role its module gives, the upstream
URL, pulled and pushed, on the server; a change makes the state say so.
Kept on this machine by a module, or with the switch off, it says that."
  (my/ac-test--with-repos
    (let* ((dir (file-name-as-directory (expand-file-name here)))
           (my/auto-commit-role-functions
            (list (lambda (d) (and (equal d dir) "Notes of the test")))))
      (let ((entry (my/auto-commit-describe here)))
        (should (equal (plist-get entry :role) "Notes of the test"))
        (should (equal (plist-get entry :git) "repository"))
        (should (string-match-p "server\\.git.*(origin)" (plist-get entry :remote)))
        (should (equal (plist-get entry :sync) "committed, pulled, pushed"))
        (should (string-prefix-p "on the server" (plist-get entry :state))))
      (my/ac-test--write (expand-file-name "c.org" here) "c\n")
      (should (equal (plist-get (my/auto-commit-describe here) :state) "changes not committed"))
      (let ((my/auto-commit-local-only-functions (list (lambda (_) t))))
        (should (string-match-p "kept on this machine"
                                (plist-get (my/auto-commit-describe here) :sync))))
      (my/ac-test--with-switch
        (my/auto-commit-mode -1)
        (should (string-match-p "server part off"
                                (plist-get (my/auto-commit-describe here) :sync)))))))

(ert-deftest my/ac-test-describe-folders-without-repository ()
  "A folder no module asks to keep in git, one still to be made a
repository, one inside a repository, and a repository without a server
are each said as such."
  (my/ac-test--local
    (let* ((plain (my/ac-test--folder base "plain"))
           (outer (my/ac-test--folder base "outer"))
           (inner (my/ac-test--folder outer "inner")))
      (my/ac-test--git outer "init" "-q")
      (should (string-prefix-p "NO repository: not kept" (plist-get (my/auto-commit-describe plain) :git)))
      (setq folders (list plain))
      (should (string-prefix-p "NO repository yet" (plist-get (my/auto-commit-describe plain) :git)))
      (should (string-prefix-p "inside the repository" (plist-get (my/auto-commit-describe inner) :git)))
      (should (equal (plist-get (my/auto-commit-describe outer) :remote) "none: kept on this machine")))))

(ert-deftest my/ac-test-repositories-show ()
  "The view lists every folder kept in git with its role; RET opens
Magit on the folder at point."
  (my/ac-test--with-repos
    (let ((my/auto-commit-local-sources nil)
          (opened nil))
      (my/repositories-show)
      (with-current-buffer my/repositories-buffer
        (should (string-search (abbreviate-file-name (file-name-as-directory here)) (buffer-string)))
        (should (string-search "server part on" (buffer-string)))
        (goto-char (point-min))
        (search-forward "by itself")
        (cl-letf (((symbol-function 'magit-status-setup-buffer)
                   (lambda (d) (setq opened d))))
          (my/repositories-magit))
        (should (equal opened (file-name-as-directory (expand-file-name here))))))))

(ert-deftest my/ac-test-repositories-show-as-a-command-shows ()
  "Called as a command -- M-x, a key, the menu -- the view is shown;
called from Lisp it is only filled.  An argument from the interactive
spec, so that a transient menu, where `called-interactively-p' says nil,
shows it too."
  (my/ac-test--with-repos
    (let ((my/auto-commit-local-sources nil)
          (shown nil))
      (cl-letf (((symbol-function 'pop-to-buffer)
                 (lambda (buffer &rest _) (setq shown (buffer-name (get-buffer buffer))))))
        (my/repositories-show)
        (should-not shown)
        (call-interactively #'my/repositories-show)
        (should (equal shown my/repositories-buffer))
        (setq shown nil)
        (funcall (lambda () (apply #'my/repositories-show (advice-eval-interactive-spec
                                                            (cadr (interactive-form 'my/repositories-show))))))
        (should (equal shown my/repositories-buffer))))))

(provide 'test-auto-commit)
;;; test-auto-commit.el ends here
