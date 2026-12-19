;;; 207-git.el --- Git integration with auto-commit -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: no

;;; Commentary:
;; Magit, plus automatic commits and pushes for the repositories that
;; hold text rather than decisions.
;;
;; Runs after five minutes of idleness and again on exit.  Which
;; repositories are covered comes from
;; `my/auto-commit-repository-sources', to which other modules
;; contribute; this one contributes ~/notes/.
;;
;; Before every push, and once when Emacs starts, each repository is
;; brought up to date with its upstream (`git pull --rebase'), so that
;; two machines editing the same notes one after the other stay in
;; step.  The start-up pull and the idle cycle run git in the background
;; (see "IN THE BACKGROUND"); only the exit commit waits for git.  A conflict is never resolved automatically: the pull is
;; undone, nothing is pushed, and a warning says how to resolve it.
;;
;; The commits are local and always on: the notes, the settings folder
;; and every writing project are git repositories, made at start-up
;; when they are not (see "A LOCAL REPOSITORY, ALWAYS"), and committed
;; after each idle period and on exit.  A note deleted by mistake is
;; then in the history, with no server involved.  The server part --
;; the start-up pull, pulling and pushing in each cycle, the question
;; at exit about work not on the server -- is what the switch
;; `my/auto-commit-mode' (see "ON AND OFF", on by default) turns off,
;; on a machine without a server.  Magit and the C-c v commands stay
;; either way: they run only when asked.
;;
;; Docs: ~/.emacs.d/function_helper.org::#auto-commit

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(declare-function magit-status-setup-buffer "magit-status" (&optional directory))

;; ============================================================
;; MAGIT: Git interface for Emacs
;; ============================================================

(use-package magit
  :ensure t
  :bind (("C-x g"   . magit-status)
         ("C-x M-g" . magit-dispatch)
         ("C-c g s" . magit-status)
         ("C-c g l" . magit-log-current)
         ("C-c g b" . magit-blame))
  :config
  (setq magit-refresh-status-buffer t)
  (setq git-commit-summary-max-length 72)
  ;; The body of a commit message wraps at 72 columns too.  Through the
  ;; standard `fill-column', set in the message buffer: Magit removed
  ;; `git-commit-fill-column' (obsolete since Magit 2.11, removed in
  ;; Magit 4), and the setq on it only made a byte-compiler warning
  ;; after the packages were upgraded on 2026-10-24.
  (add-hook 'git-commit-setup-hook #'my/git-commit-fill-column)
  (add-hook 'after-save-hook 'magit-after-save-refresh-status t))

(defun my/git-commit-fill-column ()
  "Wrap the body of a commit message at 72 columns.
Run from `git-commit-setup-hook' in the buffer of the message."
  (setq-local fill-column 72))


;; ============================================================
;; AUTO-COMMIT AND PUSH
;; ============================================================
;; One mechanism, several repositories.  There used to be two nearly
;; identical functions, one per directory, which meant adding a third
;; directory meant copying thirty lines and remembering to change every
;; string in them.
;;
;; WHAT IS COMMITTED AUTOMATICALLY AND WHAT IS NOT.  Notes and writing
;; projects are a working log: text accumulates, "Auto-commit: <date>"
;; is an accurate description of what happened, and the value is being
;; able to get yesterday's paragraph back.  The Emacs configuration is
;; not: each change there is a decision with a reason worth writing
;; down, and an auto-commit buries the reason and silently absorbs
;; half-finished edits.  That asymmetry is why the config is opt-in.
;;
;; PUSHING is what makes any of this a backup.  A local commit protects
;; against an editing mistake; only a push protects against the disk.
;;
;; TWO MOMENTS.  On five minutes of idleness, and on exit.  Idleness is
;; the important one: it happens while the machine is still on and the
;; network still reachable, and it costs nothing because nobody is
;; typing.  Exit is the safety net.

(defgroup my/git nil
  "Automatic commits of the notes repository (207-git.el)."
  :tag "Automatic commits"
  :group 'mypks-git)

;; The switch is defined under ON AND OFF, after everything it starts;
;; the timer and the idle cycle read it before that.
(defvar my/auto-commit-mode)

(defun my/auto-commit--notes-directory ()
  "Return the notes folder, the first repository committed automatically."
  (list (expand-file-name my-notes-dir)))

(defvar my/auto-commit-repository-sources
  (list #'my/auto-commit--notes-directory)
  "Functions returning directories to auto-commit.

A list of functions rather than a list of directories so that a module
can contribute repositories this one has never heard of, and so that
the set can be computed rather than fixed: 439-project-git.el adds every
writing project, and the number of those changes during a session;
437-tasks.el adds the planner folder.

A variable for modules, not an option: it was a `defcustom' holding a
lambda, which Customize can neither show nor save meaningfully.")

(defcustom my/auto-commit-config-enabled nil
  "When non-nil, the Emacs configuration repository is auto-committed too.

Disabled 2026-08.  Notes are a working log and \"Auto-commit: <date>\"
on exit is an accurate description of what happened to them.  Config
changes are deliberate and each one has a reason worth writing down; an
auto-commit on exit buries that reason and, worse, silently absorbs
half-finished edits into the history.  `my/commit-config-now' still
commits by hand."
  :type 'boolean
  :group 'my/git)

(defcustom my/auto-commit-push t
  "When non-nil, push after committing.

A commit protects against an editing mistake.  Only a push protects
against the disk, and the local GitLab exists for exactly that.

Turned off, nothing reaches the other machines -- every cycle and
`C-c v ?' say so.  To keep one folder from pushing (a test copy of the
notes), list it in `my/auto-commit-no-push-directories' instead."
  :type 'boolean
  :group 'my/git)

(defcustom my/auto-commit-no-push-directories nil
  "Repositories committed automatically but never pushed.

For a copy of the notes with the same remote as the original, made to
test a new notes folder: its commits must not reach the server.  Added
by the question after such a copy (000-core.el).  Every other repository
keeps pushing; until 2026-10-16 that question turned pushing off for
all of them, and switching back to the original folder left it off."
  :type '(repeat directory)
  :group 'my/git)

(defvar my/auto-commit-local-only-functions nil
  "Functions of a directory: non-nil when it is committed only.
Such a repository is neither pulled nor pushed, whatever its remotes,
and commits not on its server are not reported.  For a module that
decides this per repository -- 439-project-git.el for writing projects
kept on this machine.  The whole machine is committed only with
`my/auto-commit-mode' off.")

(defun my/auto-commit--local-only-p (dir)
  "Non-nil when DIR is committed only: no pull, no push.
The server part off (`my/auto-commit-mode'), or a module says so
\(`my/auto-commit-local-only-functions')."
  (or (not (bound-and-true-p my/auto-commit-mode))
      (and dir
           (run-hook-with-args-until-success 'my/auto-commit-local-only-functions
                                             (file-name-as-directory
                                              (expand-file-name dir))))))

(defun my/auto-commit--push-p (dir)
  "Return non-nil when commits in DIR are to be pushed.
Never for a repository committed only (`my/auto-commit--local-only-p')."
  (and (not (my/auto-commit--local-only-p dir))
       my/auto-commit-push
       (not (member (file-name-as-directory (expand-file-name dir))
                    (mapcar (lambda (d) (file-name-as-directory (expand-file-name d)))
                            my/auto-commit-no-push-directories)))))

(defcustom my/auto-commit-pull t
  "When non-nil, pull from the upstream at startup and before each push.

The notes live on several machines and are synchronised
through the local GitLab only.  Without pulling, the second machine
keeps writing on top of an old state: its push is rejected and its
automatic commits silently diverge from the server.  Pulling with
--rebase puts this machine's commits on top of what the other one
pushed, which is exactly what happened in time when the machines are
used one after the other."
  :type 'boolean
  :group 'my/git)

(defun my/auto-commit--pull-p (&optional dir)
  "Return non-nil when the cycles and the start-up pull DIR from its server.
`my/auto-commit-pull', and DIR not committed only
\(`my/auto-commit--local-only-p'; without DIR, the machine's switch)."
  (and my/auto-commit-pull (not (my/auto-commit--local-only-p dir))))

(defcustom my/auto-commit-idle-seconds 300
  "Seconds of idleness before an automatic commit and push.

Five minutes: long enough that it never fires mid-sentence, short
enough that a coffee break is a backup.  Takes effect at once."
  :type 'integer
  :set (my/settings-apply-on-set #'my/auto-commit--arm-timer)
  :group 'my/git)

(defcustom my/auto-commit-confirm-exit t
  "When non-nil, quitting Emacs asks first if work is not on the server.

Before Emacs exits, every repository is committed and pushed once more.
If one still has uncommitted changes, commits its server does not have,
a stopped rebase or a lock left by an interrupted git command, the
question names it, and answering no keeps Emacs open.  Away from the
server this asks every time, which is the point: the other machine
will not see the work."
  :type 'boolean
  :group 'my/git)

(defcustom my/auto-commit-warn-unpushed t
  "When non-nil, commits that did not reach the server are reported.

On (the default): a warning after the idle cycle, and the question when
quitting (`my/auto-commit-confirm-exit'), when a repository has commits
its server does not -- the server unreachable, the push refused, or
pushing turned off.

Off: for a machine often away from its server on purpose, or one that
commits locally only.  Those commits are no longer warned or asked
about; they are pushed by a later cycle once the server answers, and
C-c v ? still lists them.  Everything that keeps work from being
committed at all -- a failed commit, a conflict, a lock, a repository
git cannot read -- is reported either way: that is work not even on
this machine's history."
  :type 'boolean
  :group 'my/git)

(defvar my/auto-commit-log-buffer "*auto-commit*"
  "Buffer collecting git output from automatic commits and pushes.")

(defun my/auto-commit--warn (text &optional key)
  "Show TEXT, a problem of the automatic commits, until it is read.
Its first line is the title.  As a FAILED report of 000-core.el
\(`my/report-problem'): the mode line keeps \"MyPKS: N!\" until the
report is marked read, or until KEY is cleared (`my/auto-commit--clear')
because the problem is gone.  Without KEY, a report of its own.
`display-warning' where 000-core.el's reports are absent.

Until 2026-12-19 every one of these was a `display-warning': a window
that, once closed, left nothing on screen to say that the notes were
not on the server."
  (let* ((lines (split-string text "\n"))
         (title (car lines))
         (rest (cdr lines)))
    (when (and rest (string-empty-p (car rest)))
      (setq rest (cdr rest)))
    (cond
     ((and key (fboundp 'my/report-problem))
      (my/report-problem key 'failed title rest))
     ((fboundp 'my/notes-report)
      (my/notes-report 'failed title rest))
     (t (display-warning 'auto-commit text :warning)))))

(defun my/auto-commit--clear (key)
  "The problem shown under KEY is gone (`my/report-problem-clear')."
  (when (fboundp 'my/report-problem-clear)
    (my/report-problem-clear key)))

(defun my/auto-commit--env ()
  "Return a process environment in which git cannot hang.

`GIT_TERMINAL_PROMPT=0' stops git asking for credentials it has no
terminal to ask on.  The SSH timeout bounds the other way this can
hang: a push on `kill-emacs-hook' runs synchronously, so an unreachable
server would otherwise hold Emacs open for the full TCP timeout, and
the symptom would be an editor that will not close.

A connection that dies AFTER it was made is bounded too (2026-10-29,
outside review 2026-10-27): over ssh, ServerAliveInterval asks the
server every 15 s and gives up after two answers missed; over https,
git gives up on a transfer slower than 1 kB/s for 30 s.  Before, a push
stalled on a dead connection kept the cycle running for the rest of the
session (see `my/auto-commit-cycle-limit')."
  (append '("GIT_TERMINAL_PROMPT=0"
            "GIT_SSH_COMMAND=ssh -o ConnectTimeout=5 -o BatchMode=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=2"
            "GIT_HTTP_LOW_SPEED_LIMIT=1000"
            "GIT_HTTP_LOW_SPEED_TIME=30")
          process-environment))

(defun my/auto-commit--log (dir args output status)
  "Record in `my/auto-commit-log-buffer' that git ARGS in DIR gave OUTPUT, STATUS."
  (with-current-buffer (get-buffer-create my/auto-commit-log-buffer)
    (goto-char (point-max))
    (insert (format "\n[%s] %s\n$ git %s\n%s(exit %s)\n"
                    (format-time-string "%Y-%m-%d %H:%M:%S")
                    dir (string-join args " ")
                    (if (string-empty-p output) "" (concat output "\n"))
                    status))))

(defun my/auto-commit--git (dir &rest args)
  "Run git ARGS in DIR, logging output.  Return the exit status."
  (let* ((default-directory (file-name-as-directory dir))
         (process-environment (my/auto-commit--env))
         output
         (status (with-temp-buffer
                   (prog1 (apply #'call-process "git" nil t nil args)
                     (setq output (string-trim (buffer-string)))))))
    (my/auto-commit--log dir args output status)
    status))

(defvar my/auto-commit--processes nil
  "The git processes started by `my/auto-commit--git-async' still running.
Read by `my/auto-commit--cycle-stalled', which ends them.")

(defun my/auto-commit--git-async (dir args callback)
  "Run git ARGS in DIR without blocking Emacs; log like `my/auto-commit--git'.
CALLBACK receives the exit status (-1 when git was killed by a signal).
The same environment as the blocking variant, so git cannot stop on a
credential prompt either.

An error in CALLBACK is shown as a warning, not lost: Emacs reports an
error inside a process sentinel only as a line in *Messages*, and the
rest of the chain never ran (2026-10-29).  The cycle's own time limit
(`my/auto-commit-cycle-limit') then ends it."
  (let* ((default-directory (file-name-as-directory dir))
         (process-environment (my/auto-commit--env))
         (buffer (generate-new-buffer " *auto-commit git*"))
         (process
          (make-process
           :name "auto-commit-git"
           :buffer buffer
           :command (cons "git" args)
           :connection-type 'pipe
           :noquery t
           :sentinel
           (lambda (proc _event)
             (when (memq (process-status proc) '(exit signal))
               (setq my/auto-commit--processes (delq proc my/auto-commit--processes))
               (let ((status (if (eq (process-status proc) 'exit)
                                 (process-exit-status proc)
                               -1))
                     (output (if (buffer-live-p buffer)
                                 (with-current-buffer buffer (string-trim (buffer-string)))
                               "")))
                 (when (buffer-live-p buffer) (kill-buffer buffer))
                 (ignore-errors (my/auto-commit--log dir args output status))
                 (condition-case err
                     (funcall callback status)
                   (error
                    (my/auto-commit--warn
                     (format "After git %s in %s: %s (C-c v l shows the log)"
                             (car args) (abbreviate-file-name dir)
                             (error-message-string err)))))))))))
    (push process my/auto-commit--processes)
    process))

(defun my/auto-commit--query-status (dir &rest args)
  "Run git ARGS in DIR; return (EXIT-STATUS . OUTPUT-LINES).
No shell, so nothing in a file name is ever interpreted; standard error
is discarded, so a failure never passes for an answer.  For questions
that read the repository only (status, rev-parse, rev-list) and take
milliseconds; anything that may reach the network goes through
`my/auto-commit--git-async'."
  (let ((default-directory (file-name-as-directory dir))
        (process-environment (my/auto-commit--env)))
    (with-temp-buffer
      (let ((status (apply #'call-process "git" nil '(t nil) nil args)))
        (cons status (split-string (buffer-string) "\n" t))))))

(defun my/auto-commit--query (dir &rest args)
  "Run git ARGS in DIR for a local answer: its output lines, or nil on failure.
Nil is also the answer of a command that succeeds with no output; where
the two must be told apart, use `my/auto-commit--query-status' (as
`my/auto-commit--dirty-p' does) or check first that git can read the
repository at all (`my/auto-commit--unreadable')."
  (let ((result (apply #'my/auto-commit--query-status dir args)))
    (when (eq 0 (car result))
      (cdr result))))

(defun my/auto-commit--unreadable (dir)
  "Return git's own message when it cannot read DIR's repository, or nil.
Git refuses a repository it does not trust or cannot parse: a folder
owned by another user (`detected dubious ownership', which a folder
synchronised from another machine can give), a damaged .git/HEAD.
Every question then fails, and until 2026-10-24 each failure read as
the harmless answer -- no changes, no upstream, nothing unpushed -- so
nothing was committed or pushed and nothing was reported (outside
audits of 2026-10-24)."
  (let ((default-directory (file-name-as-directory dir))
        (process-environment (my/auto-commit--env))
        (errors (make-temp-file "mypks-git-error")))
    (unwind-protect
        (with-temp-buffer
          (unless (eq 0 (call-process "git" nil (list t errors) nil "rev-parse" "--git-dir"))
            (erase-buffer)
            (insert-file-contents errors)
            (or (car (split-string (buffer-string) "\n" t "[ \t]+"))
                "git gave no reason")))
      (delete-file errors))))

(defun my/auto-commit--dirty-p (dir)
  "Return non-nil when DIR has uncommitted changes, or when git cannot tell.
A failed `git status' counts as changes: the commit step then runs and
its failure is reported, and nothing is pulled into a repository in an
unknown state.  Read as `no changes', as until 2026-10-24, it sent the
cycle on to a pull that failed too and was reported as `offline'."
  (let ((result (my/auto-commit--query-status dir "status" "--porcelain")))
    (or (not (eq 0 (car result)))
        (and (cdr result) t))))

(defun my/auto-commit--unpushed-p (dir)
  "Return non-nil when DIR has commits its upstream does not."
  (let ((count (car (my/auto-commit--query dir "rev-list" "--count" "@{u}..HEAD"))))
    (and count (not (equal count "0")))))

;; ============================================================
;; PULL: KEEPING SEVERAL MACHINES IN STEP
;; ============================================================
;; `git pull --rebase' replays this machine's commits on top of the
;; upstream.  It runs on a committed tree only: with changes not yet
;; committed the result is `dirty' and nothing is pulled until the next
;; cycle has committed them (`--autostash', used until 2026-10-24, could
;; leave conflict markers in a file after a pull that exited 0).  Files
;; with markers, from that or from any other git command, keep the
;; repository from being committed or pushed (`my/auto-commit--busy-p').
;; Three outcomes of a pull:
;;
;;   ok        up to date; buffers visiting changed files are reloaded
;;             by `global-auto-revert-mode' (102-editing.el)
;;   offline   the server could not be reached (away from home, GitLab
;;             down).  Nothing changes; work goes on locally and is
;;             pushed by a later cycle.
;;   conflict  the same lines were changed here and on the server.  The
;;             rebase is aborted at once, so the repository is exactly
;;             as before the pull and no file holds conflict markers.
;;             Nothing is pushed and a warning appears once.  Automatic
;;             commits continue locally; `my/auto-commit-resolve' runs
;;             the pull by hand and opens Magit on the conflict.
;;
;; While a rebase or merge is in progress (someone resolving a conflict
;; by hand), the repository is left alone completely: an automatic
;; `git add -A' at that moment would commit the conflict markers.

(defvar my/auto-commit--conflicts nil
  "Repositories whose last pull stopped on a conflict (already warned).")

(defun my/auto-commit--git-path (dir path)
  "Return the absolute path of PATH inside DIR's git directory."
  (expand-file-name (or (car (my/auto-commit--query dir "rev-parse" "--git-path" path))
                        (concat ".git/" path))
                    (file-name-as-directory dir)))

(defun my/auto-commit--message-buffers (&optional dir)
  "Return the buffers where git waits for a commit message, in DIR if given.
A buffer of with-editor (Magit's `c c', C-c v c) visiting a file in a
.git folder: git started, opened the message and waits until it is
finished (C-c C-c) or cancelled (C-c C-k)."
  (seq-filter
   (lambda (buffer)
     (let ((file (buffer-file-name buffer)))
       (and file
            (buffer-local-value 'with-editor-mode buffer)
            (string-match-p "/\\.git/" file)
            (or (null dir)
                (string-prefix-p (file-name-as-directory (expand-file-name ".git" dir))
                                 (expand-file-name file))))))
   (seq-filter (lambda (b) (local-variable-p 'with-editor-mode b)) (buffer-list))))

(defun my/auto-commit--unmerged-p (dir)
  "Return the files of DIR that hold an unresolved conflict, or nil.
Git's own list of unmerged paths.  A pull can leave them without any
rebase or merge in progress: `--autostash' re-applies the local
changes after a successful rebase, and when they touch the lines just
pulled, git writes conflict markers into the file and still exits 0
(found 2026-10-24 by the outside audits; reproduced with git 2.43).
`git add -A' would then commit the markers and push them."
  (my/auto-commit--query dir "diff" "--name-only" "--diff-filter=U"))

(defun my/auto-commit--busy-p (dir)
  "Return non-nil when DIR must be left alone for now.
A rebase or merge in progress, files with an unresolved conflict
\(`my/auto-commit--unmerged-p'), or a commit message being written there.
In the last case a commit made meanwhile moves HEAD under the waiting
git, whose own commit then fails (git: cannot lock ref HEAD); found
2026-10-22 when C-c v c began to work."
  (or (seq-some (lambda (path)
                  (file-exists-p (my/auto-commit--git-path dir path)))
                '("rebase-merge" "rebase-apply" "MERGE_HEAD"))
      (my/auto-commit--unmerged-p dir)
      (my/auto-commit--message-buffers dir)))

(defun my/auto-commit--has-upstream-p (dir)
  "Return non-nil when DIR's current branch tracks an upstream branch."
  (and (my/auto-commit--query dir "rev-parse" "--abbrev-ref"
                              "--symbolic-full-name" "@{u}")
       t))

(defun my/auto-commit--head (dir)
  "Return the commit DIR's HEAD points to, or nil before the first commit."
  (car (my/auto-commit--query dir "rev-parse" "HEAD")))

(defun my/auto-commit--forget-conflict (dir)
  "DIR pulled without a conflict, or is being resolved by hand."
  (setq my/auto-commit--conflicts (delete dir my/auto-commit--conflicts))
  (my/auto-commit--clear (list 'auto-commit-conflict dir)))

(defun my/auto-commit--warn-conflict (dir)
  "Warn once that pulling DIR stopped on a conflict."
  (unless (member dir my/auto-commit--conflicts)
    (push dir my/auto-commit--conflicts)
    (my/auto-commit--warn
     (format "%s: the server has changes to the same lines as this machine.

Nothing was overwritten and nothing was pushed; the pull was undone.
Your work keeps being committed locally.  To merge both versions:

  M-x my/auto-commit-resolve   pull again and open Magit on the conflict
                               (resolve in the file with C-c ^ ...,
                               then `r r' in Magit to continue)

Details: M-x my/auto-commit-show-log"
             (abbreviate-file-name dir))
     (list 'auto-commit-conflict dir))))

(defun my/auto-commit--pull (dir)
  "Rebase DIR's local commits onto its upstream.

Return `ok', `offline', `conflict', `busy', `dirty' or `no-upstream'.
On a conflict the rebase is aborted, leaving DIR exactly as it was.

`dirty': DIR has changes not committed yet, so it is not pulled.  The
pull used `--autostash' until 2026-10-24, which can write conflict
markers into a file and exit 0 (`my/auto-commit--unmerged-p'); without
it git itself refuses to rebase a dirty tree, which is the guard when a
file is saved between the check and the pull.  The next cycle commits
the changes first, then pulls.  `--no-autostash' is passed explicitly:
a `rebase.autoStash' of true in the user's git configuration would
otherwise turn the stash back on (outside review 2026-10-27)."
  (cond
   ((my/auto-commit--busy-p dir) 'busy)
   ((not (my/auto-commit--has-upstream-p dir)) 'no-upstream)
   ((my/auto-commit--dirty-p dir) 'dirty)
   ((eq 0 (my/auto-commit--git dir "pull" "--rebase" "--no-autostash"))
    (my/auto-commit--forget-conflict dir)
    'ok)
   (t (my/auto-commit--pull-failed dir))))

(defun my/auto-commit--pull-failed (dir)
  "Return what a failed pull of DIR means; undo a conflicting rebase."
  (cond
   ((my/auto-commit--busy-p dir)
    (my/auto-commit--git dir "rebase" "--abort")
    (my/auto-commit--warn-conflict dir)
    'conflict)
   ((my/auto-commit--dirty-p dir) 'dirty)
   (t 'offline)))

(defun my/auto-commit--rebase-onto-fetched (dir)
  "Rebase DIR's local commits onto its upstream, as fetched; return a result.
`ok', or what `my/auto-commit--pull-failed' makes of a failure.  Local
only, milliseconds, and blocking on purpose: a conflict and its
`rebase --abort' happen with no chance for Emacs to save a file in
between (see `my/auto-commit--pull-async').  Without an argument
`git rebase' takes the upstream with its fork point, as `git pull
--rebase' does."
  (if (eq 0 (my/auto-commit--git dir "rebase" "--no-autostash"))
      (progn
        (my/auto-commit--forget-conflict dir)
        'ok)
    (my/auto-commit--pull-failed dir)))

(defun my/auto-commit--pull-async (dir callback)
  "Like `my/auto-commit--pull', without blocking on the network.
CALLBACK receives the same result symbol.  Only `git fetch' runs in the
background; the rebase onto what it fetched, and the abort of a rebase
that conflicts, run at once after it, blocking
\(`my/auto-commit--rebase-onto-fetched').

Until 2026-10-29 the whole `git pull --rebase' ran in the background,
and the abort of a conflicting rebase came from the process sentinel,
a moment after the conflict.  `git rebase --abort' puts every tracked
file back as it was before the rebase: a note saved in that moment
went back to its old text on disk, and auto-revert showed the old text
without a word (outside review 2026-10-27; most likely during the
start-up pull, with the restored buffers already open).  Now nothing
of the rebase happens while Emacs takes input: a file saved during the
fetch makes the tree dirty, git refuses to rebase it, and the next
cycle commits it first."
  (cond
   ((my/auto-commit--busy-p dir) (funcall callback 'busy))
   ((not (my/auto-commit--has-upstream-p dir)) (funcall callback 'no-upstream))
   ((my/auto-commit--dirty-p dir) (funcall callback 'dirty))
   (t
    (my/auto-commit--git-async
     dir '("fetch" "--quiet")
     (lambda (status)
       (funcall callback
                ;; An error in the local steps after the fetch (the
                ;; folder gone, unmounted) gives `failed' and the chain
                ;; goes on, instead of stopping inside the sentinel
                ;; (2026-10-29).
                (condition-case err
                    (if (eq status 0)
                        (my/auto-commit--rebase-onto-fetched dir)
                      (my/auto-commit--pull-failed dir))
                  (error
                   (my/auto-commit--log dir '("pull (after the fetch)")
                                        (error-message-string err) "error")
                   'failed))))))))

(defun my/auto-commit--pull-line (dir result updated)
  "Return the message line for pulling DIR with RESULT, or nil for none.
UPDATED is non-nil when HEAD moved."
  (let ((name (file-name-nondirectory (directory-file-name dir))))
    (pcase result
      ('ok (when updated (format "%s: updated from the server" name)))
      ('offline (format "%s: server unreachable, working offline" name))
      ('conflict (format "%s: CONFLICT, see *MyPKS report* (C-c n , !)" name))
      ('busy (if (my/auto-commit--unmerged-p dir)
                 (format "%s: CONFLICT markers in files, see *MyPKS report* (C-c n , !)" name)
               (format "%s: rebase or merge in progress" name)))
      ('dirty (format "%s: changes not committed yet, not pulled" name))
      (_ nil))))

;; ============================================================
;; WHEN SOMETHING STOPS IT
;; ============================================================
;; The idle cycle is quiet by design, and that made two failures
;; invisible: a `.git/index.lock' left by a git command that was
;; interrupted (Emacs killed during the exit commit, a crash), on which
;; every `git add' fails; and a rebase or merge left in progress, during
;; which the repository is skipped on purpose.  Either stopped commits
;; and pushes for good while the editor looked normal.  After every
;; cycle each repository is now asked what, if anything, keeps its work
;; off the server, and a new answer is shown as a warning -- once, until
;; it changes or clears.

(defvar my/auto-commit--reported nil
  "Alist of (DIRECTORY . REASON) already shown as a warning.")

(defun my/auto-commit--locked-p (dir)
  "Return non-nil when DIR's index is locked by another git command."
  (file-exists-p (my/auto-commit--git-path dir "index.lock")))

(defconst my/auto-commit--push-off-reason
  "commits not pushed: pushing is turned off"
  "The reason `my/auto-commit-pending' gives when pushing was turned off.")

(defconst my/auto-commit--unreadable-reason
  "git cannot read the repository: "
  "The start of the reason `my/auto-commit-pending' gives when git refuses DIR.")

(defconst my/auto-commit--identity-reason
  "changes not committed: git has no user name and e-mail"
  "The reason `my/auto-commit-pending' gives when git cannot sign a commit.")

(defun my/auto-commit--identity-missing-p (dir)
  "Return non-nil when git in DIR has no author or committer to record.
Every commit carries a name and an e-mail address.  Without
`user.name' and `user.email', git guesses them from the login and the
host name, and refuses when the guess is not an address (\"Author
identity unknown ... unable to auto-detect email address\"); on a
machine where git was never set up, that is every commit.  `git var'
asks the same question without committing, and exits non-zero in the
same case; DIR matters because a repository may set its own identity.
Found 2026-11-18: the warning said only \"The commit failed\", and the
reason was one line in the log."
  (seq-some (lambda (variable)
              (not (eq 0 (car (my/auto-commit--query-status dir "var" variable)))))
            '("GIT_AUTHOR_IDENT" "GIT_COMMITTER_IDENT")))

(defun my/auto-commit-pending (dir)
  "Return why DIR's work is not on its server, or nil when it is.

Nil for a repository without an upstream branch, a local one by
choice.  Unpushed commits while pushing is turned off for DIR are
reported too, with their own reason: a switch turned off and forgotten
looks exactly like a push that silently stopped.  A repository git
cannot read is reported with git's own message
\(`my/auto-commit--unreadable')."
  (setq dir (expand-file-name dir))
  (when (file-directory-p (expand-file-name ".git" dir))
    (cond
     ((let ((message (my/auto-commit--unreadable dir)))
        (and message (concat my/auto-commit--unreadable-reason message))))
     ((my/auto-commit--unmerged-p dir) "files hold conflict markers")
     ((my/auto-commit--busy-p dir) "a rebase or merge is in progress")
     ((my/auto-commit--locked-p dir) "git is locked (.git/index.lock)")
     ((my/auto-commit--dirty-p dir)
      (if (my/auto-commit--identity-missing-p dir)
          my/auto-commit--identity-reason
        "changes not committed"))
     ((not (and (my/auto-commit--has-upstream-p dir)
                (my/auto-commit--unpushed-p dir)))
      nil)
     ((my/auto-commit--push-p dir) "commits not pushed")
     (t my/auto-commit--push-off-reason))))

(defun my/auto-commit--unpushed-reason-p (reason)
  "Non-nil when REASON means only that commits are not on the server yet."
  (member reason (list "commits not pushed" my/auto-commit--push-off-reason)))

(defun my/auto-commit--unpushed-quiet-p (&optional dir)
  "Non-nil when commits of DIR not on the server are not to be reported.
`my/auto-commit-warn-unpushed' off, or DIR committed only
\(`my/auto-commit--local-only-p'): then commits staying here is the plan."
  (or (not my/auto-commit-warn-unpushed)
      (my/auto-commit--local-only-p dir)))

(defun my/auto-commit--reported-reason (dir)
  "Return why DIR's work is not on its server, as far as it is reported.
`my/auto-commit-pending', less the reasons of commits not pushed when
those are not reported (`my/auto-commit--unpushed-quiet-p').  An error
asking is the reason itself."
  (let ((reason (condition-case err (my/auto-commit-pending dir)
                  (error (error-message-string err)))))
    (unless (and (my/auto-commit--unpushed-quiet-p dir)
                 (my/auto-commit--unpushed-reason-p reason))
      reason)))

(defun my/auto-commit--advice (dir reason)
  "Return what to do about REASON in DIR, as text."
  (let ((git (abbreviate-file-name (expand-file-name ".git" dir))))
    (pcase reason
      ((pred (string-prefix-p my/auto-commit--unreadable-reason))
       (format "  Nothing is committed, pulled or pushed here until git can read
  it.  `detected dubious ownership': the folder belongs to another user;
  if it is trusted:  git config --global --add safe.directory %s
  Otherwise run `git status' in the folder for git's full message."
               (directory-file-name (expand-file-name dir))))
      ("git is locked (.git/index.lock)"
       (format "  A git command was interrupted and left its lock.  If no git
  is running now, remove it:  rm %s/index.lock" git))
      ("files hold conflict markers"
       (format "  A pull left both versions in files, between <<<<<<< and >>>>>>>:
  %s
  Nothing is committed or pushed until they are resolved.  Open them
  with M-x my/auto-commit-resolve (Magit), keep the right text (C-c ^
  in the file), stage each file; the local version is also kept by git
  in its stash list."
               (string-join (my/auto-commit--unmerged-p dir) ", ")))
      ("a rebase or merge is in progress"
       "  Finish or abort it: M-x my/auto-commit-resolve, or in Magit
  `r r' (continue) / `r a' (abort).")
      ("changes not committed"
       "  The commit failed; the reason is in the log (C-c v l).")
      ((pred (equal my/auto-commit--identity-reason))
       "  Git records a name and an e-mail address with every commit, and none
  is set on this machine.  Set them once, in a terminal:
    git config --global user.name 'Name Surname'
    git config --global user.email 'name@example.com'
  Where home-manager manages git's configuration, ~/.config/git/config
  is read-only: set them there.  The next idle period commits.")
      ((pred (equal my/auto-commit--push-off-reason))
       (if my/auto-commit-push
           (format "  %s is in `my/auto-commit-no-push-directories' (C-c n , ,
  -> Tools -> Git).  Remove it there to push again."
                   (abbreviate-file-name dir))
         "  `my/auto-commit-push' is off: M-x customize-option RET
  my/auto-commit-push (or C-c n , , -> Tools -> Git).  Turn it on,
  Apply and Save; C-c v a pushes at once."))
      (_
       "  The server was unreachable or refused the push; the log
  (C-c v l) says which.  Pushed by the next cycle once it is back."))))

(defun my/auto-commit--report (dirs)
  "Report every repository in DIRS whose work is not on its server.
Each repository with a new reason is one FAILED report, kept marked in
the mode line until read (`my/auto-commit--warn').  A reason that
clears clears its mark, and is forgotten, so that the next failure is
shown again."
  (dolist (dir dirs)
    (let* ((dir (expand-file-name dir))
           (reason (my/auto-commit--reported-reason dir))
           (old (assoc dir my/auto-commit--reported)))
      (cond
       ((null reason)
        (when old
          (my/auto-commit--clear (list 'auto-commit-pending dir (cdr old))))
        (setq my/auto-commit--reported (delq old my/auto-commit--reported)))
       ((equal reason (cdr old)) nil)
       (t
        (when old
          (my/auto-commit--clear (list 'auto-commit-pending dir (cdr old))))
        (setq my/auto-commit--reported
              (cons (cons dir reason) (delq old my/auto-commit--reported)))
        (my/auto-commit--warn
         (concat (format "Work NOT on the server: %s: %s\n\n"
                         (abbreviate-file-name dir) reason)
                 (my/auto-commit--advice dir reason)
                 "\n\nCheck at any time: C-c v ?   Git output: C-c v l"
                 "\nNo server for this machine: turn `my/auto-commit-mode' off"
                 "\n(C-c n , , -> Tools -> Git), Apply and Save; commits stay local.")
         (list 'auto-commit-pending dir reason)))))))

;;;###autoload
(defun my/auto-commit-status ()
  "Say, for every auto-committed repository, whether its work is on the server."
  (interactive)
  (let ((lines (append
                ;; Said first: with the switch off nothing below changes
                ;; by itself, and a list of pending work would otherwise
                ;; read as a cycle that keeps failing.
                (unless my/auto-commit-mode
                  (list "Server part off (my/auto-commit-mode): commits stay on this machine, nothing is pulled or pushed"))
                (mapcar (lambda (dir)
                          (format "%s: %s" (abbreviate-file-name dir)
                                  (or (ignore-errors (my/auto-commit-pending dir))
                                      "on the server")))
                        (seq-filter (lambda (d) (file-directory-p
                                                 (expand-file-name ".git" d)))
                                    (my/auto-commit-directories))))))
    (message "%s" (string-join lines "\n"))
    lines))

(defun my/auto-commit--message (dir)
  "Return the commit message for what is staged in DIR."
  ;; core.quotePath=false: without it git writes a Polish title as
  ;; "za\305\274..." in quotes, and the message is unreadable.
  (let ((files (my/auto-commit--query dir "-c" "core.quotePath=false"
                                      "diff" "--cached" "--name-only")))
    (format "Auto-commit: %s\n\nChanged (%d):\n%s%s"
            (format-time-string "%Y-%m-%d %H:%M")
            (length files)
            (mapconcat #'file-name-nondirectory (seq-take files 5) "\n")
            (if (> (length files) 5)
                (format "\n... and %d more" (- (length files) 5))
              ""))))

(defun my/auto-commit-repository-async (dir callback)
  "Commit, pull and push DIR in the background; then call CALLBACK.
CALLBACK receives a short description of what happened, or nil when
nothing did.  Each step starts from the end of the one before:

  add -A -> commit -> pull --rebase -> push

Every step is skipped when there is nothing for it; a pull that did not
end `ok' (offline, conflict) keeps the push from running.  An error in
any step ends the chain with \"ERROR ...\" as the description, so
CALLBACK is always called, exactly once."
  (setq dir (expand-file-name dir))
  (if (not (and (file-directory-p dir)
                (file-directory-p (expand-file-name ".git" dir))
                (not (my/auto-commit--busy-p dir))))
      (funcall callback nil)
    (let ((name (file-name-nondirectory (directory-file-name dir)))
          (called nil)
          (committed nil)
          (pulled nil)
          (pull-result nil))
      (cl-labels
          ((done (text)
             (unless called
               (setq called t)
               (funcall callback text)))
           (safely (fn &rest args)
             (condition-case err
                 (apply fn args)
               (error (done (format "%s: ERROR %s" name (error-message-string err))))))
           (finish (pushed)
             (let ((parts (delq nil (list (and committed "committed")
                                          (and pulled "pulled")
                                          (and pushed "pushed")
                                          (and (eq pull-result 'offline)
                                               "server unreachable")
                                          (and (eq pull-result 'conflict)
                                               "CONFLICT, not pushed")
                                          (and (eq pull-result 'dirty)
                                               "not pulled: changes not committed")
                                          (and (eq pull-result 'failed)
                                               "ERROR after a failed pull, not pushed (C-c v l)")))))
               (done (and parts (format "%s: %s" name (string-join parts ", "))))))
           (push-step ()
             (if (and (my/auto-commit--push-p dir)
                      (memq pull-result '(nil ok no-upstream))
                      (my/auto-commit--unpushed-p dir))
                 (my/auto-commit--git-async
                  dir '("push")
                  (lambda (status) (safely #'finish (eq status 0))))
               (finish nil)))
           (pull-step ()
             ;; Pull before pushing: a push on top of an old state is
             ;; rejected, and a rejected push is easy to miss.
             (if (not (my/auto-commit--pull-p dir))
                 (push-step)
               (let ((before (my/auto-commit--head dir)))
                 (my/auto-commit--pull-async
                  dir
                  (lambda (result)
                    (safely
                     (lambda ()
                       (setq pull-result result
                             pulled (and (eq result 'ok)
                                         (not (equal before (my/auto-commit--head dir)))))
                       (push-step))))))))
           (commit-step ()
             (if (not (my/auto-commit--dirty-p dir))
                 (pull-step)
               ;; Arguments, not a shell: file names with apostrophes,
               ;; semicolons or spaces -- a Denote collection with Polish
               ;; titles has plenty -- are never interpreted.
               (my/auto-commit--git-async
                dir '("add" "-A")
                (lambda (status)
                  (safely
                   (lambda ()
                     ;; A failed add (a lock left by an interrupted git)
                     ;; stops the chain: no commit, pull or push on a
                     ;; half-staged tree.
                     (unless (eq status 0)
                       (error "git add failed (C-c v l shows why)"))
                     ;; Listed AFTER staging, from the index: new files
                     ;; included, and no HEAD needed.
                     (my/auto-commit--git-async
                      dir (list "commit" "-m" (my/auto-commit--message dir))
                      (lambda (status)
                        (safely
                         (lambda ()
                           (setq committed (eq status 0))
                           (pull-step))))))))))))
        (safely #'commit-step)))))

(defun my/auto-commit--await (start &optional limit)
  "Call START with a callback and wait until it is called; return its value.
Waits at most LIMIT seconds (default 120): the blocking path of the
exit commit, built on the same chain as the background cycle so that
there is one implementation of what a cycle does.  Timers and process
output are served while waiting."
  (let ((done nil)
        (value nil)
        (deadline (+ (float-time) (or limit 120))))
    (funcall start (lambda (v) (setq value v done t)))
    (while (and (not done) (< (float-time) deadline))
      (accept-process-output nil 0.05))
    value))

(defun my/auto-commit-repository (dir)
  "Commit and push DIR when there is anything to commit or push; wait for it.
Returns a short description of what happened, or nil when nothing did.
The blocking form of `my/auto-commit-repository-async'."
  (my/auto-commit--await
   (lambda (callback) (my/auto-commit-repository-async dir callback))))

(defun my/auto-commit-directories ()
  "Return every directory that should be committed automatically."
  (delete-dups
   (append (seq-mapcat (lambda (fn) (ignore-errors (funcall fn)))
                       my/auto-commit-repository-sources)
           (when my/auto-commit-config-enabled
             (list (expand-file-name user-emacs-directory))))))

(defun my/auto-commit--save-buffers ()
  "Save modified buffers visiting files inside the auto-committed repositories.

Without this, the exit-time commit records what is on disk while the
last paragraph is still only in a buffer.  Nothing is lost -- the next
session's idle timer catches it -- but a commit that reports success
and does not contain the work is worse than no commit, because it will
be believed.

Only files under those directories, and never anything inside `.git/':
saving every modified buffer would reach scratch buffers and files
opened for reference, and git's own COMMIT_EDITMSG is not text anyone
wants preserved."
  (let ((dirs (my/auto-commit-directories)))
    (dolist (buffer (buffer-list))
      (let ((file (buffer-file-name buffer)))
        (when (and file
                   (buffer-modified-p buffer)
                   (not (string-match-p "/\\.git/" file))
                   (seq-some (lambda (dir)
                               (string-prefix-p (file-name-as-directory dir)
                                                (expand-file-name file)))
                             dirs))
          (with-current-buffer buffer
            (condition-case err
                (save-buffer)
              ;; Shown, not swallowed: an unsaved buffer means the
              ;; commit that follows does not hold that work.
              (error
               (my/auto-commit--warn
                (format "%s could not be saved before the automatic commit: %s"
                        (buffer-name buffer) (error-message-string err)))))))))))

;; ============================================================
;; IN THE BACKGROUND
;; ============================================================
;; The idle cycle used to run git with `call-process': add, commit,
;; pull and push one after another, Emacs frozen for the whole network
;; round trip -- coming back to the keyboard during it meant typing
;; into a frozen editor.  Now each repository is a chain of background
;; processes (`my/auto-commit-repository-async'), the repositories one
;; after another (`my/auto-commit--cycle-next'), and Emacs stays usable.
;;
;; One cycle at a time: `my/auto-commit--cycle-running' is set while one
;; runs, the idle timer skips then, and the start-up pull counts as
;; running too.  Saving buffers happens before the first process starts,
;; so the commit holds what was typed.
;;
;; The exit commit still waits (`my/auto-commit-all'): Emacs must not
;; quit before git is done.  It waits through `my/auto-commit--await'
;; on the same chain, so there is one definition of a cycle.

(defvar my/auto-commit--cycle-running nil
  "Non-nil while a commit cycle runs in the background: when it started.")

(defcustom my/auto-commit-cycle-limit 180
  "Seconds a background commit cycle may run before it is ended.
A cycle that has not finished by then -- git waiting on a connection
that died, or the chain stopped by an error -- has its git processes
ended and is reported, so that the next idle period commits again.
Until 2026-10-29 such a cycle counted as running for the rest of the
session, and every later idle period skipped without a word (outside
review 2026-10-27)."
  :type 'integer
  :group 'my/git)

(defvar my/auto-commit--cycle-watchdog nil
  "Timer of `my/auto-commit-cycle-limit' for the running cycle.")

(defun my/auto-commit--cycle-stalled (started)
  "End the background cycle that STARTED (a time) and is still running."
  (when (equal my/auto-commit--cycle-running started)
    (let ((running (seq-filter #'process-live-p my/auto-commit--processes)))
      (setq my/auto-commit--cycle-running nil
            my/auto-commit--cycle-watchdog nil)
      ;; Said first: ending a process runs its sentinel at once, and the
      ;; chain goes on to report what is still only here -- the cause
      ;; is read before its consequence.
      (my/auto-commit--warn
       (format "The automatic commit did not finish in %d s and was ended%s.  The next idle period tries again; C-c v l shows the log."
               my/auto-commit-cycle-limit
               (if running
                   (format " (still running: %s)"
                           (mapconcat (lambda (p) (string-join (process-command p) " "))
                                      running "; "))
                 "")))
      (dolist (process running)
        (ignore-errors (delete-process process))))))

;; Defined below, under WHEN IT RUNS, with the start-up pull.
(defvar my/auto-commit--startup-pull-running)
(defvar my/auto-commit-startup-pull-wait)

(defun my/auto-commit--busy-in-background-p ()
  "Non-nil while the start-up pull or a background cycle runs."
  (or my/auto-commit--startup-pull-running my/auto-commit--cycle-running))

(defun my/auto-commit--wait-for-background ()
  "Wait, at most `my/auto-commit-startup-pull-wait' seconds, for background git.
Two git commands in one repository at once end with one of them
refused on the index lock."
  (let ((deadline (+ (float-time) my/auto-commit-startup-pull-wait)))
    (while (and (my/auto-commit--busy-in-background-p)
                (< (float-time) deadline))
      (accept-process-output nil 0.1))))

(defun my/auto-commit--cycle-next (dirs results callback)
  "Commit the first of DIRS in the background, then the rest.
RESULTS are the descriptions so far; CALLBACK receives all of them."
  (if (null dirs)
      (funcall callback (nreverse results))
    (my/auto-commit-repository-async
     (car dirs)
     (lambda (text)
       (my/auto-commit--cycle-next (cdr dirs)
                                   (if text (cons text results) results)
                                   callback)))))

(defun my/auto-commit--cycle (callback &optional quiet)
  "Save, then commit and push every repository in the background.
CALLBACK receives the list of descriptions.  The summary goes to the
echo area, or with QUIET only to *Messages*; what is still not on the
server is reported as a warning (`my/auto-commit--report')."
  (let ((started (current-time)))
    (setq my/auto-commit--cycle-running started)
    (when (timerp my/auto-commit--cycle-watchdog)
      (cancel-timer my/auto-commit--cycle-watchdog))
    (setq my/auto-commit--cycle-watchdog
          (run-at-time my/auto-commit-cycle-limit nil
                       #'my/auto-commit--cycle-stalled started)))
  (condition-case err
      (progn
        (my/auto-commit--save-buffers)
        (let ((dirs (my/auto-commit-directories)))
          (my/auto-commit--cycle-next
           dirs nil
           (lambda (results)
             (setq my/auto-commit--cycle-running nil)
             (when (timerp my/auto-commit--cycle-watchdog)
               (cancel-timer my/auto-commit--cycle-watchdog))
             (setq my/auto-commit--cycle-watchdog nil)
             (condition-case err
                 (progn
                   (when results
                     (let ((inhibit-message quiet))
                       (message "%s" (string-join results "; "))))
                   (my/auto-commit--report dirs))
               (error (my/auto-commit--warn
                       (format "Reporting the automatic commit failed: %s"
                               (error-message-string err)))))
             (funcall callback results)))))
    (error
     (setq my/auto-commit--cycle-running nil)
     (when (timerp my/auto-commit--cycle-watchdog)
       (cancel-timer my/auto-commit--cycle-watchdog))
     (setq my/auto-commit--cycle-watchdog nil)
     (my/auto-commit--warn
      (format "The automatic commit failed: %s" (error-message-string err)))
     (funcall callback nil))))

;;;###autoload
(defun my/auto-commit-now ()
  "Commit and push every repository now, in the background (C-c v a).
The echo area says what happened when git is done; Emacs stays usable
meanwhile."
  (interactive)
  (if (my/auto-commit--busy-in-background-p)
      (message "A commit or pull is already running; its result follows")
    (message "Committing and pushing in the background...")
    (my/auto-commit--cycle #'ignore)))

(defun my/auto-commit-all ()
  "Commit and push every repository that needs it, and wait until git is done.
For the way out of Emacs, which must not end before the push.  Waits
first for background git (`my/auto-commit--wait-for-background').
Returns the list of descriptions."
  (my/auto-commit--wait-for-background)
  (my/auto-commit--await #'my/auto-commit--cycle))

;;;###autoload
(defun my/auto-commit-show-log ()
  "Show the git output of automatic commits and pushes."
  (interactive)
  (pop-to-buffer (get-buffer-create my/auto-commit-log-buffer)))

;;;###autoload
(defun my/auto-commit-pull-all ()
  "Bring every auto-committed repository up to date with its upstream."
  (interactive)
  (my/auto-commit--wait-for-background)
  (let ((results
         (delq nil
               (mapcar
                (lambda (dir)
                  (when (file-directory-p (expand-file-name ".git" dir))
                    (let* ((before (my/auto-commit--head dir))
                           (result (my/auto-commit--pull dir)))
                      (my/auto-commit--pull-line
                       dir result (not (equal before (my/auto-commit--head dir)))))))
                (mapcar #'expand-file-name (my/auto-commit-directories))))))
    (when results
      (message "%s" (string-join results "; ")))
    results))

;;;###autoload
(defun my/auto-commit-resolve (&optional dir)
  "Pull DIR (default ~/notes/) with --rebase and leave a conflict open in Magit.

The automatic pull undoes a conflicting rebase so that nothing is ever
left half-done.  This command does the same pull by hand and stops on
the conflict: Magit lists the conflicted files, `C-c ^' (smerge) picks
between the versions inside a file, and `r r' in Magit continues the
rebase.  The next automatic cycle pushes the result."
  (interactive)
  (let* ((dir (file-name-as-directory
               (expand-file-name (or dir my-notes-dir))))
         (default-directory dir))
    (my/auto-commit--save-buffers)
    (when (my/auto-commit--dirty-p dir)
      (my/auto-commit-repository dir))
    (unless (my/auto-commit--busy-p dir)
      (my/auto-commit--git dir "pull" "--rebase" "--no-autostash"))
    (my/auto-commit--forget-conflict dir)
    (magit-status-setup-buffer dir)))

;; ============================================================
;; WHEN IT RUNS
;; ============================================================

;; THE START-UP PULL, IN THE BACKGROUND.  It used to run synchronously
;; from `after-init-hook', so Emacs showed nothing until every repository
;; had been pulled -- up to the SSH connect timeout (5 s) per repository
;; away from home, with the notes, the settings folder, the planner and
;; every writing project.  Now `git pull' runs as a background process,
;; one repository after another, and Emacs is usable at once.
;;
;; What changes: `desktop-save-mode' reopens the last session's files
;; before the pull has landed, so a buffer may first show the previous
;; version; `global-auto-revert-mode' (102-editing.el) reloads it when the
;; pull changes the file.  A buffer edited in the meantime is not
;; reloaded, and Emacs asks before the first change to a buffer whose
;; file changed on disk, as always.
;;
;; Nothing else runs git in these repositories meanwhile: the idle cycle
;; and C-c v a skip while the pull runs, and `my/auto-commit-all' (the
;; exit commit) waits for it, at most `my/auto-commit-startup-pull-wait'.
;;
;; Work that must see the pulled files -- the personal dictionary of
;; 303-spelling.el, which adds this machine's words to the file the other
;; machine pushed -- asks `my/auto-commit-after-startup-pull' to run it
;; when the pull is done, or at once when there is none.
;; `my/auto-commit-pull-done-hook' runs at the same moment.

(defcustom my/auto-commit-startup-pull-wait 30
  "Seconds a commit waits for the start-up pull to finish.
Also the time after which the start-up pull counts as finished even if
git has not returned (a stalled transfer), so that what waits for it
runs and the idle cycle resumes."
  :type 'integer
  :group 'my/git)

(defvar my/auto-commit-pull-done-hook nil
  "Hook run once the start-up pull of every repository has finished.
Each function receives the list of message lines (possibly empty).")

(defvar my/auto-commit--startup-pull-running nil
  "Non-nil while the start-up pull runs: the time it started.")

(defvar my/auto-commit--startup-pull-waiting nil
  "Functions to call once the start-up pull has finished.")

(defvar my/auto-commit--startup-pull-watchdog nil
  "Timer that ends a start-up pull which never returned.")

(defun my/auto-commit-after-startup-pull (function)
  "Call FUNCTION, of no arguments, once the start-up pull has finished.
At once when no start-up pull is running (none started, already done,
or pulling turned off)."
  (if my/auto-commit--startup-pull-running
      (add-to-list 'my/auto-commit--startup-pull-waiting function t)
    (funcall function)))

(defun my/auto-commit--startup-pull-finish (lines)
  "End the start-up pull: report LINES, run what waited for it.
Each waiting function and hook function runs in `condition-case', so
one failing does not keep the others from running."
  (when my/auto-commit--startup-pull-running
    (setq my/auto-commit--startup-pull-running nil)
    (when (timerp my/auto-commit--startup-pull-watchdog)
      (cancel-timer my/auto-commit--startup-pull-watchdog))
    (setq my/auto-commit--startup-pull-watchdog nil)
    (when lines
      (message "%s" (string-join lines "; ")))
    (let ((waiting my/auto-commit--startup-pull-waiting))
      (setq my/auto-commit--startup-pull-waiting nil)
      (dolist (function waiting)
        (condition-case err
            (funcall function)
          (error (message "After the start-up pull, %S failed: %s"
                          function (error-message-string err))))))
    (dolist (function my/auto-commit-pull-done-hook)
      (condition-case err
          (funcall function lines)
        (error (message "my/auto-commit-pull-done-hook: %S failed: %s"
                        function (error-message-string err)))))))

(defun my/auto-commit--startup-pull-next (dirs lines)
  "Pull the first of DIRS in the background, then the rest; LINES so far.
An error in one repository is logged and the next one pulled, so that
the chain always reaches `my/auto-commit--startup-pull-finish'."
  (if (null dirs)
      (my/auto-commit--startup-pull-finish (nreverse lines))
    (let ((dir (car dirs)))
      (condition-case err
          (if (not (and (file-directory-p (expand-file-name ".git" dir))
                        (my/auto-commit--pull-p dir)))
              (my/auto-commit--startup-pull-next (cdr dirs) lines)
            (let ((before (my/auto-commit--head dir)))
              (my/auto-commit--pull-async
               dir
               (lambda (result)
                 (let ((line (condition-case nil
                                 (my/auto-commit--pull-line
                                  dir result
                                  (not (equal before (my/auto-commit--head dir))))
                               (error nil))))
                   (my/auto-commit--startup-pull-next
                    (cdr dirs) (if line (cons line lines) lines)))))))
        (error
         (my/auto-commit--log dir '("pull (start-up)") (error-message-string err) "error")
         (my/auto-commit--startup-pull-next (cdr dirs) lines))))))

(defun my/auto-commit--startup-pull ()
  "Start pulling every auto-committed repository in the background.
From `after-init-hook', when every module has added its repositories."
  (when (and (my/auto-commit--pull-p) (not my/auto-commit--startup-pull-running))
    (setq my/auto-commit--startup-pull-running (current-time))
    (setq my/auto-commit--startup-pull-watchdog
          (run-at-time my/auto-commit-startup-pull-wait nil
                       #'my/auto-commit--startup-pull-finish
                       (list "start-up pull still running, not waited for (C-c v l)")))
    (my/auto-commit--startup-pull-next
     (mapcar #'expand-file-name (my/auto-commit-directories)) nil)))

;; On `after-init-hook', installed at load (ON AND OFF).

(defvar my/auto-commit--idle-timer nil
  "Repeating idle timer running `my/auto-commit-all'.")

(defun my/auto-commit--on-idle ()
  "Commit and push in the background, quietly, after a period of idleness.
Skipped while the start-up pull or another cycle runs; the next idle
period catches up.  Failures are shown as warnings, not swallowed."
  (unless (my/auto-commit--busy-in-background-p)
    (my/auto-commit--cycle #'ignore t)))

(defun my/auto-commit--arm-timer ()
  "Start the idle timer, replacing a running one.
Called at load and whenever `my/auto-commit-idle-seconds' changes.
Always: the local commits do not depend on `my/auto-commit-mode'."
  (when (timerp my/auto-commit--idle-timer)
    (cancel-timer my/auto-commit--idle-timer))
  (setq my/auto-commit--idle-timer
        (run-with-idle-timer my/auto-commit-idle-seconds t
                             #'my/auto-commit--on-idle)))

;; THE WAY OUT: ONE COMMIT, TWO ENTRANCES.  Until 2026-10-19 the exit
;; commit was wired three ways -- `kill-emacs-hook', the last frame in
;; `delete-frame-functions', and an advice before
;; `save-buffers-kill-emacs' -- with a flag against running twice.  Now:
;;
;;   C-x C-c and the like   `kill-emacs-query-functions': after the
;;                          buffers are saved, one cycle, then the
;;                          question when work is still only here
;;                          (`my/auto-commit--confirm-exit')
;;   anything else          `kill-emacs-hook' (shutdown, emacsclient -e
;;                          '(kill-emacs)'): the same cycle, no question
;;
;; Both go through `my/auto-commit-exit-commit', which runs once per
;; session.  The advice before `save-buffers-kill-emacs' existed so that
;; the notes were saved before "Save file ...?" could ask about them; it
;; now only saves (`my/auto-commit--save-before-quit'), no git.  The
;; frame handler could not fire outside a daemon (the sole frame cannot
;; be deleted), and in a daemon it set the once-only flag, so the real
;; exit later committed nothing.  In a daemon, closing the last client
;; frame now starts an ordinary background cycle instead.

(defvar my/auto-commit-done nil
  "Non-nil once the exit commit has run in the current attempt to quit.
So that `kill-emacs-hook' does not run the cycle a second time right
after `my/auto-commit--confirm-exit' ran it.  Cleared at the start of
every quit (`my/auto-commit--new-quit').")

(defun my/auto-commit--new-quit (&rest _)
  "Start of an attempt to quit: the exit commit has not run in it yet.
Until 2026-10-29 the flag lived for the session.  The exit commit runs
in `kill-emacs-query-functions', BEFORE `confirm-kill-emacs' asks
\"Really exit?\"; answered no, Emacs stayed open with the flag set,
and the real quit later committed nothing (outside review 2026-10-27)."
  (setq my/auto-commit-done nil))

;; Installed at load (ON AND OFF) as the first advice on quitting
;; (depth -100), so that it runs before the others.

(defun my/auto-commit--uncommitted-p ()
  "Non-nil when an auto-committed repository has changes not committed.
Local checks only, no network."
  (seq-some (lambda (dir) (ignore-errors (my/auto-commit--dirty-p dir)))
            (my/auto-commit-directories)))

(defun my/auto-commit-exit-commit ()
  "Commit and push on the way out, waiting for git.
Runs once per attempt to quit, and again in the same attempt only when
something was written after it ran (`my/auto-commit--uncommitted-p'):
a quit that goes through `kill-emacs' alone, after an earlier quit was
called off, still commits what was written since.  Errors are logged in
*Messages* and never stop Emacs from quitting.  Returns the
descriptions of `my/auto-commit-all'."
  (when (or (not my/auto-commit-done)
            (my/auto-commit--uncommitted-p))
    (setq my/auto-commit-done t)
    (condition-case err
        (my/auto-commit-all)
      (error (message "Exit commit failed: %s" (error-message-string err))
             nil))))

(define-obsolete-function-alias 'my/auto-commit-all-once
  #'my/auto-commit-exit-commit "2026-10-19")

;; On `kill-emacs-hook', installed at load (ON AND OFF).

(defun my/auto-commit--save-before-quit (&rest _)
  "Save the buffers of auto-committed repositories before quitting asks.
So \"Save file ...?\" never asks about a note: its repository commits
it anyway.  No git here; the commit follows in
`my/auto-commit--confirm-exit' or `kill-emacs-hook'."
  (condition-case err
      (my/auto-commit--save-buffers)
    (error (message "Saving before quitting: %s" (error-message-string err)))))

;; Installed at load (ON AND OFF): the exit commit that follows runs
;; whatever the switch says.

;; A commit message still open when quitting: git waits for it, so Emacs
;; asks about "active processes" and "other clients" (the message
;; buffer is one), and the commit is lost with the message.  Asked
;; first, before those questions, and the quit stops unless the answer
;; is to drop the commit.  (2026-10-22: a message buffer from C-c v c
;; left out of sight did exactly that.)
(defun my/auto-commit--message-before-quit (&rest _)
  "Stop quitting while a commit message is open, unless told to drop it."
  (let ((open (my/auto-commit--message-buffers)))
    (when (and open
               (not noninteractive)
               (not (y-or-n-p
                     (format "A commit message is still open (%s); git waits for it.  Quit anyway, without that commit? "
                             (mapconcat #'buffer-name open ", ")))))
      (pop-to-buffer (car open))
      (user-error "Not quitting: finish the commit with C-c C-c or cancel it with C-c C-k, then quit"))))

;; It protects a commit written by hand (C-c v c, Magit).  Depth -50:
;; after `my/auto-commit--new-quit' (-100) and before
;; `my/auto-commit--save-before-quit' (0).
(advice-add 'save-buffers-kill-emacs :before #'my/auto-commit--message-before-quit
            '((depth . -50)))

(defun my/auto-commit--on-last-client-frame (frame)
  "In a daemon, start a background cycle when FRAME is the last client frame.
Emacs keeps running, so this is not the exit commit: the real exit
later commits again."
  (when (and (daemonp)
             (frame-parameter frame 'client)
             (not (seq-some (lambda (other)
                              (and (not (eq other frame))
                                   (frame-parameter other 'client)))
                            (frame-list)))
             (not (my/auto-commit--busy-in-background-p)))
    (my/auto-commit--cycle #'ignore t)))

;; On `delete-frame-functions', installed at load (ON AND OFF).

;; The last word before quitting.  `kill-emacs-query-functions' run
;; after the buffers have been saved, so the cycle commits what the save
;; just wrote; a function returning nil cancels the quit.
(defun my/auto-commit--confirm-exit ()
  "Commit and push once more; ask before quitting if work is still only here.
The exit commit runs here for interactive quits, whether or not the
question is turned on (`my/auto-commit-confirm-exit')."
  (if noninteractive
      t
    (my/auto-commit-exit-commit)
    (if (not my/auto-commit-confirm-exit)
        t
      (let ((pending
             (delq nil (mapcar (lambda (dir)
                                 (let ((reason (condition-case nil
                                                   (my/auto-commit-pending dir)
                                                 (error nil))))
                                   ;; A folder kept from pushing on
                                   ;; purpose (a test copy) is not asked
                                   ;; about at every exit; nor, with
                                   ;; `my/auto-commit-warn-unpushed'
                                   ;; off, are commits not pushed yet.
                                   (and reason
                                        (or (not (my/auto-commit--unpushed-quiet-p dir))
                                            (not (my/auto-commit--unpushed-reason-p reason)))
                                        (not (and (equal reason my/auto-commit--push-off-reason)
                                                  my/auto-commit-push))
                                        (format "%s (%s)"
                                                (abbreviate-file-name dir)
                                                reason))))
                               (my/auto-commit-directories)))))
        (or (null pending)
            ;; One key, like `confirm-kill-emacs': what is not on the
            ;; server is still on this machine (2026-10-28).
            (y-or-n-p (format "Not on the server: %s.  Quit anyway? "
                                 (string-join pending "; ")))
            ;; Staying: the next quit commits again.  (Until 2026-10-19
            ;; the flag stayed set, and that later quit committed nothing.)
            (progn (setq my/auto-commit-done nil) nil))))))

;; ============================================================
;; A LOCAL REPOSITORY, ALWAYS
;; ============================================================
;; Every folder this configuration writes the user's work into is a git
;; repository: the notes, the settings folder, every writing project,
;; and this configuration's own folder.  Without a server too: the
;; history alone brings back a note deleted, or a paragraph overwritten,
;; between two idle periods and the next.  A folder that is none is
;; made one at start-up, with a first commit of what is in it, and
;; reported once (DONE).  Decided by the owner on 2026-12-19, with no
;; switch to turn it off; until then a folder that was no repository was
;; skipped.
;;
;; Which folders: `my/auto-commit-local-sources', to which modules add
;; theirs, as to `my/auto-commit-repository-sources'.  This
;; configuration's folder is made a repository only: its automatic
;; commits stay off (`my/auto-commit-config-enabled'), since a change
;; there has a reason worth writing down.
;;
;; Left alone:
;;   - a folder inside a repository already (the settings folder inside
;;     the notes), and a repository of any kind;
;;   - a folder inside a Syncthing folder whose .stignore does not leave
;;     .git out: Syncthing replicating .git between machines corrupts it.
;;     A REFUSED report names the line to add.  .stignore is not
;;     synchronised by Syncthing, so it goes into the file on every
;;     machine sharing the folder; the next start makes the repository.
;;   - everything, when git is not installed: one FAILED report.

(defun my/auto-commit--config-directory ()
  "Return this configuration's folder, made a repository but not committed."
  (list (expand-file-name user-emacs-directory)))

(defvar my/auto-commit-local-sources
  (list #'my/auto-commit--notes-directory #'my/auto-commit--config-directory)
  "Functions returning folders that must be git repositories.
`my/auto-commit-ensure-repositories' makes each one that is not.
000-core.el adds the settings folder, 439-project-git.el every writing
project.  A variable for modules, as `my/auto-commit-repository-sources'.")

(defun my/auto-commit--stignore-lines (root)
  "Return the lines of ROOT's .stignore, with those of the files it includes.
`#include FILE' names a file relative to ROOT, read once, one level."
  (let ((read (lambda (file)
                (when (file-readable-p file)
                  (with-temp-buffer
                    (insert-file-contents file)
                    (split-string (buffer-string) "\n" t "[ \t\r]+"))))))
    (seq-mapcat (lambda (line)
                  (if (string-match "\\`#include[ \t]+\\(.+\\)\\'" line)
                      (funcall read (expand-file-name (match-string 1 line) root))
                    (list line)))
                (funcall read (expand-file-name ".stignore" root)))))

(defun my/auto-commit--stignore-excludes-git-p (lines)
  "Non-nil when one of the .stignore LINES leaves every .git folder out.
Syncthing's patterns: `.git', `/.git' at the top only (then a folder
below the top is not covered, but the repositories made here sit at a
folder's own top or are reported), `**/.git', with or without a
trailing `/', after the prefixes `(?d)' and `(?i)'.  A negated line
\(`!') includes, and a comment (`//') says nothing."
  (seq-some (lambda (line)
              (let ((pattern line))
                (while (string-match "\\`(\\?[di])" pattern)
                  (setq pattern (substring pattern (match-end 0))))
                (and (not (string-prefix-p "!" pattern))
                     (not (string-prefix-p "//" pattern))
                     (member (string-trim-right
                              (replace-regexp-in-string "\\`\\(?:\\*\\*/\\|/\\)" "" pattern)
                              "/+")
                             '(".git")))))
            lines))

(defun my/auto-commit-syncthing-unsafe (dir)
  "Return the Syncthing folder holding DIR when its .stignore lets .git through.
Nil when DIR is in no Syncthing folder (none of its parents holds
.stfolder), or its .stignore leaves .git out."
  (let ((root (locate-dominating-file dir ".stfolder")))
    (when (and root
               (not (my/auto-commit--stignore-excludes-git-p
                     (my/auto-commit--stignore-lines root))))
      (file-name-as-directory (expand-file-name root)))))

(defun my/auto-commit--make-repository (dir)
  "Make DIR a git repository with one commit of everything in it.
Return nil when it was made and committed, or the lines of what failed.
A repository whose first commit failed (no git identity, say) stays:
the reports of pending work say why, and the next cycle commits."
  (let* ((name (file-name-nondirectory (directory-file-name dir)))
         (steps `(("init" "--quiet" "--initial-branch=main")
                  ("add" "-A")
                  ("commit" "--quiet" "-m"
                   ,(format "Start the local history of %s" name)))))
    (catch 'failed
      (dolist (args steps)
        (let ((result (apply #'my/auto-commit--query-status dir args)))
          (my/auto-commit--log dir args (string-join (cdr result) "\n") (car result))
          (unless (eq 0 (car result))
            (throw 'failed
                   (list (format "git %s failed in %s (C-c v l shows why)."
                                 (car args) (abbreviate-file-name dir)))))))
      nil)))

(defun my/auto-commit-ensure-repositories ()
  "Make every folder of `my/auto-commit-local-sources' a git repository.
Return an alist (FOLDER . OUTCOME): `made', `failed', `syncthing'
\(refused), or `no-git'.  Folders that are repositories, or inside one,
or do not exist, are not in it.  What was made is one DONE report;
what was refused or failed is a problem until read or gone."
  (let* ((dirs (delete-dups
                (mapcar (lambda (d) (file-name-as-directory (expand-file-name d)))
                        (seq-mapcat (lambda (fn) (ignore-errors (funcall fn)))
                                    my/auto-commit-local-sources))))
         (dirs (seq-filter (lambda (d)
                             (and (file-directory-p d)
                                  (not (locate-dominating-file d ".git"))))
                           dirs))
         outcomes made)
    (cond
     ((null dirs) nil)
     ((not (executable-find "git"))
      (my/auto-commit--warn
       (concat "git is not installed: no local history of the notes\n\n"
               "These folders are not git repositories, and none can be made:\n"
               (mapconcat (lambda (d) (concat "  " (abbreviate-file-name d))) dirs "\n")
               "\n\nInstall git (on NixOS in the system configuration) and start"
               "\nEmacs again; the repositories are made then.")
       '(auto-commit no-git))
      (dolist (dir dirs) (push (cons dir 'no-git) outcomes)))
     (t
      (my/auto-commit--clear '(auto-commit no-git))
      (dolist (dir dirs)
        (let ((root (my/auto-commit-syncthing-unsafe dir)))
          (cond
           (root
            (push (cons dir 'syncthing) outcomes)
            (if (fboundp 'my/report-problem)
                (my/report-problem
                 (list 'auto-commit-syncthing dir) 'refused
                 (format "No local history made for %s: Syncthing would copy its .git"
                         (abbreviate-file-name dir))
                 (list (format "%s is inside the Syncthing folder %s,"
                               (abbreviate-file-name dir) (abbreviate-file-name root))
                       "whose .stignore does not leave .git out.  Syncthing copying a"
                       ".git between machines corrupts it, so no repository was made."
                       ""
                       (format "Add this line to %s.stignore on every machine" (abbreviate-file-name root))
                       "sharing the folder (Syncthing does not copy .stignore itself):"
                       ""
                       "    (?d).git"
                       ""
                       "The next start of Emacs makes the repository."))
              (display-warning 'auto-commit
                               (format "%s: Syncthing folder %s does not leave .git out; no repository made"
                                       dir root)
                               :warning)))
           (t
            (my/auto-commit--clear (list 'auto-commit-syncthing dir))
            (let ((failure (my/auto-commit--make-repository dir)))
              (if failure
                  (progn
                    (push (cons dir 'failed) outcomes)
                    (my/auto-commit--warn
                     (string-join (cons (format "Local history of %s not started"
                                                (abbreviate-file-name dir))
                                        (cons "" failure))
                                  "\n")))
                (push (cons dir 'made) outcomes)
                (push dir made)))))))))
    (when made
      (let ((lines (append
                    (mapcar (lambda (d) (concat "  " (abbreviate-file-name d)))
                            (nreverse made))
                    (list ""
                          "Each is now a git repository with a first commit of what it"
                          "holds; from here on it is committed after every idle period"
                          "and on exit.  A note deleted or overwritten by mistake can be"
                          "brought back from the history (Magit: C-x g, then l l)."
                          "Nothing is sent anywhere: a server is a separate choice"
                          "(C-c n , , -> Tools -> Git)."))))
        (if (fboundp 'my/notes-report)
            (my/notes-report 'done "Local history started" lines)
          (message "Local history started: %s" (string-join lines " ")))))
    (nreverse outcomes)))

(defun my/auto-commit--announce-local ()
  "Tell a machine with the server part off, once, that it now commits locally.
Until 2026-12-19 `my/auto-commit-mode' off stopped the commits too.
Remembered in this machine's state (`my/var-file'), so it is said once."
  (when (and (not (bound-and-true-p my/auto-commit-mode))
             (fboundp 'my/var-file))
    (let ((file (my/var-file "auto-commit-local-announced")))
      (unless (file-exists-p file)
        (when (fboundp 'my/notes-report)
          (my/notes-report
           'done "The notes are now committed on this machine, with no server"
           (list "`my/auto-commit-mode' is off here.  It used to stop the automatic"
                 "commits; now it stops only pulling and pushing.  The notes, the"
                 "settings and the projects are committed locally after every idle"
                 "period and on exit, so a note deleted by mistake can be brought"
                 "back from the history (Magit: C-x g, then l l)."
                 ""
                 "Nothing is sent anywhere.  To use a server: turn the switch on"
                 "(C-c n , , -> Tools -> Git).")))
        (make-directory (file-name-directory file) t)
        (with-temp-file file
          (insert (format-time-string "%Y-%m-%d\n")))))))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; The local part runs always: the idle timer, the exit commit and the
;; saving before quitting are installed at load, and the folders are
;; made repositories at start-up (`my/auto-commit-ensure-repositories').
;; A local history costs nothing and keeps a note deleted by mistake;
;; the owner decided on 2026-12-19 that it has no switch.
;;
;; The switch, `my/auto-commit-mode', is the server part: the start-up
;; pull, pulling and pushing in each cycle (`my/auto-commit--pull-p',
;; `my/auto-commit--push-p'), the question at exit about work not on
;; the server, and the reports of commits not pushed.  Until 2026-12-19
;; it turned the commits off as well; a machine with it off is told
;; once (`my/auto-commit--announce-local').
;;
;; Not named `my/git-mode' and not declared as the module's
;; MyPKS-Switch: 207-git stays a core module, Magit included.

(add-hook 'after-init-hook #'my/auto-commit-ensure-repositories -95)
(add-hook 'after-init-hook #'my/auto-commit--startup-pull -90)
(add-hook 'after-init-hook #'my/auto-commit--announce-local)
(add-hook 'kill-emacs-hook #'my/auto-commit-exit-commit)
(add-hook 'kill-emacs-query-functions #'my/auto-commit--confirm-exit)
(add-hook 'delete-frame-functions #'my/auto-commit--on-last-client-frame)
(advice-add 'save-buffers-kill-emacs :before #'my/auto-commit--new-quit
            '((depth . -100)))
(advice-add 'save-buffers-kill-emacs :before #'my/auto-commit--save-before-quit)

(define-minor-mode my/auto-commit-mode
  "The server part of the automatic commits: pull and push.

On (the default): a pull from the server at start-up and in every
cycle, a push after each commit, the question at exit when work is not
on the server, and a report when a repository's commits stop reaching
it.

Off: commits stay on this machine.  The local part does not depend on
this switch: the folders are git repositories and are committed after
each idle period and on exit, either way.  For a machine without a
server.  C-c v ? and Magit work either way.

Customize saves the position in this machine's settings
\(C-c n , , -> Tools -> Git, or M-x customize-option RET
my/auto-commit-mode); M-x my/auto-commit-mode changes it for this
session only."
  :global t
  :init-value t
  :group 'my/git
  ;; Forgotten, so that a change of the switch reports what is pending
  ;; afresh instead of taking it for already shown.
  (setq my/auto-commit--reported nil))

(my/auto-commit--arm-timer)

;; ============================================================
;; THE REPOSITORIES AT A GLANCE
;; ============================================================
;; Every folder this configuration keeps in git, in one buffer
;; (C-c n , g, `my/repositories-show'): what it is for, whether it is
;; a repository, its server, what happens to it by itself, and whether
;; its work is on the server.  Read from git and the settings each time
;; it is shown, never stored: a list kept by hand would drift from the
;; folders.  No network: "on the server" is as of the last pull or
;; push; C-c v a brings it up to date.
;;
;; What a folder is for comes from the module that adds it
;; (`my/auto-commit-role-functions'), as the folders do.

(defvar my/auto-commit-role-functions
  (list #'my/auto-commit--own-role)
  "Functions of a directory returning what it is for, or nil.
The first answer is shown in `my/repositories-show'.  000-core.el
answers for the settings folder, 437-tasks.el for the planner,
439-project-git.el for the writing projects.")

(defun my/auto-commit--own-role (dir)
  "Say what DIR is for when it is the notes or this configuration."
  (cond
   ((and my-notes-dir
         (equal dir (file-name-as-directory (expand-file-name my-notes-dir))))
    "Notes")
   ((equal dir (file-name-as-directory (expand-file-name user-emacs-directory)))
    "This configuration (committed by hand, C-c v C)")))

(defun my/auto-commit-role (dir)
  "Return what DIR is for, as its module says; a general answer otherwise."
  (or (run-hook-with-args-until-success 'my/auto-commit-role-functions
                                        (file-name-as-directory (expand-file-name dir)))
      "Committed automatically"))

(defun my/auto-commit-kept-folders ()
  "Every folder this configuration keeps in git, and this configuration's own.
The folders of `my/repositories-show' and `user-emacs-directory', for a
module that has to know which repositories are not its own."
  (delete-dups (append (my/auto-commit--all-folders)
                       (list (file-name-as-directory
                              (expand-file-name user-emacs-directory))))))

(defun my/auto-commit--all-folders ()
  "Every folder kept in git: the committed ones and those to be made repositories."
  (delete-dups
   (mapcar (lambda (d) (file-name-as-directory (expand-file-name d)))
           (append (my/auto-commit-directories)
                   (seq-mapcat (lambda (fn) (ignore-errors (funcall fn)))
                               my/auto-commit-local-sources)))))

(defun my/auto-commit--upstream (dir)
  "Return (REMOTE URL) of DIR's upstream branch, or nil without one."
  (let ((branch (car (my/auto-commit--query dir "rev-parse" "--abbrev-ref" "@{u}"))))
    (when branch
      (let* ((remote (car (split-string branch "/")))
             (url (car (my/auto-commit--query dir "remote" "get-url" remote))))
        (list remote url)))))

(defun my/auto-commit-describe (dir)
  "Return a plist describing DIR for `my/repositories-show'.
Keys: :folder :role :git :remote :sync :state, each a string."
  (let* ((dir (file-name-as-directory (expand-file-name dir)))
         (role (my/auto-commit-role dir))
         (repo (file-directory-p (expand-file-name ".git" dir)))
         (outer (and (not repo) (locate-dominating-file dir ".git")))
         (committed (member dir (mapcar (lambda (d) (file-name-as-directory (expand-file-name d)))
                                        (my/auto-commit-directories))))
         (upstream (and repo (ignore-errors (my/auto-commit--upstream dir))))
         (remotes (and repo (my/auto-commit--query dir "remote"))))
    (list
     :folder (abbreviate-file-name dir)
     :role role
     :git (cond
           (repo "repository")
           (outer (format "inside the repository %s" (abbreviate-file-name outer)))
           ((not (file-directory-p dir)) "folder does not exist")
           ((my/auto-commit-syncthing-unsafe dir)
            "NO repository: a Syncthing folder whose .stignore lets .git through")
           ((member dir (mapcar (lambda (d) (file-name-as-directory (expand-file-name d)))
                                (seq-mapcat (lambda (fn) (ignore-errors (funcall fn)))
                                            my/auto-commit-local-sources)))
            "NO repository yet: made at the next start")
           (t "NO repository: not kept in git (no module asks for one)"))
     :remote (cond
              ((not repo) "-")
              (upstream (format "%s  (%s)" (cadr upstream) (car upstream)))
              (remotes (format "%s, no upstream branch: not pulled or pushed"
                               (string-join remotes ", ")))
              (t "none: kept on this machine"))
     :sync (cond
            ((not repo) "-")
            ((not committed) "committed by hand only")
            ((not upstream) "committed")
            ((my/auto-commit--local-only-p dir)
             (if (bound-and-true-p my/auto-commit-mode)
                 "committed only: kept on this machine (its module's setting)"
               "committed only: server part off (my/auto-commit-mode)"))
            ((not (my/auto-commit--push-p dir)) "committed, pulled; pushing off")
            ((not (my/auto-commit--pull-p dir)) "committed, pushed; pulling off")
            (t "committed, pulled, pushed"))
     :state (cond
             ((not repo) "-")
             (t (or (ignore-errors (my/auto-commit-pending dir))
                    (if upstream "on the server (as of the last pull or push)"
                      "committed here")))))))

(defconst my/repositories-buffer "*MyPKS repositories*"
  "Buffer of `my/repositories-show'.")

(defvar my/repositories-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") #'my/repositories-magit)
    (define-key map (kbd "g") #'my/repositories-show)
    map)
  "Keys of the repositories view: RET Magit on the folder, g refresh.")

(define-derived-mode my/repositories-mode special-mode "MyPKS repositories"
  "Every folder this configuration keeps in git.
\\<my/repositories-mode-map>\\[my/repositories-magit] opens Magit on the folder at point; \\[my/repositories-show] reads them again.")

(defun my/repositories-magit ()
  "Open Magit on the folder at point."
  (interactive)
  (let ((dir (get-text-property (point) 'my/repository)))
    (unless dir (user-error "No folder here"))
    (unless (file-directory-p (expand-file-name ".git" dir))
      (user-error "%s is no git repository" (abbreviate-file-name dir)))
    (magit-status-setup-buffer dir)))

;;;###autoload
(defun my/repositories-show (&optional interactive)
  "Show every folder this configuration keeps in git, and how.
For each: what it is for, whether it is a repository, its server, what
happens to it by itself, whether its work is on the server.  RET opens
Magit on a folder, g reads them again.  Returns the descriptions.
INTERACTIVE, non-nil when called as a command (M-x, a key, a menu),
shows the buffer.  An argument, not `called-interactively-p': run from
the transient menu C-c n , g, that answered nil, and the buffer was
filled but never shown."
  (interactive (list t))
  (let ((entries (mapcar #'my/auto-commit-describe (my/auto-commit--all-folders))))
    (with-current-buffer (get-buffer-create my/repositories-buffer)
      (let ((inhibit-read-only t))
        (unless (derived-mode-p 'my/repositories-mode) (my/repositories-mode))
        (erase-buffer)
        (insert (propertize "Folders kept in git" 'face 'bold)
                (format "   server part %s (my/auto-commit-mode)\n"
                        (if (bound-and-true-p my/auto-commit-mode) "on" "OFF"))
                "RET: Magit on the folder   g: read again   q: close\n")
        (dolist (entry entries)
          (let ((start (point)))
            (insert "\n" (propertize (plist-get entry :folder) 'face 'bold)
                    "   " (plist-get entry :role) "\n")
            (dolist (field '((:git . "git") (:remote . "server") (:sync . "by itself")
                             (:state . "state")))
              (insert (format "  %-10s %s\n" (cdr field) (plist-get entry (car field)))))
            (put-text-property start (point) 'my/repository
                               (expand-file-name (plist-get entry :folder)))))
        (goto-char (point-min)))
      (when interactive
        (pop-to-buffer (current-buffer)))
      entries)))

;; In the settings menu, after the reports: C-c n , g.  Added from here,
;; so 212-transient.el does not depend on this module.
(with-eval-after-load '212-transient
  (when (fboundp 'my/transient-append)
    (my/transient-append 'my/settings-menu "!"
                         '("g" "Git repositories: what, where, how" my/repositories-show))))

;; ============================================================
;; MANUAL COMMIT FUNCTIONS
;; ============================================================

(defun my/commit-notes-now ()
  "Manually commit notes changes: stage every change, new files too, and
open the commit message buffer."
  (interactive)
  (let ((default-directory (expand-file-name my-notes-dir)))
    ;; `magit-stage-modified' with ALL is `git add --all .'.  Until
    ;; 2026-10-22 this called `magit-stage-all', which Magit does not
    ;; define: C-c v c stopped with "void-function" (found by the
    ;; weekly byte compilation, tests/weekly/compile.el).
    (magit-stage-modified t)
    (magit-commit-create)))

(defun my/commit-config-now ()
  "Manually commit config changes."
  (interactive)
  (let ((default-directory (expand-file-name user-emacs-directory)))
    (call-process "git" nil nil nil "add" "init.el" "modules/" ".gitignore")
    (magit-status-setup-buffer)))

;; ============================================================
;; GIT STATUS FUNCTIONS
;; ============================================================

(defun my/notes-git-status ()
  "Open Magit status for notes."
  (interactive)
  (let ((default-directory (expand-file-name my-notes-dir)))
    (magit-status-setup-buffer)))

(defun my/config-git-status ()
  "Open Magit status for config."
  (interactive)
  (let ((default-directory (expand-file-name user-emacs-directory)))
    (magit-status-setup-buffer)))

;; ============================================================
;; KEYBINDINGS
;; ============================================================

;; Notes
(global-set-key (kbd "C-c v s") 'my/notes-git-status)
(global-set-key (kbd "C-c v c") 'my/commit-notes-now)

;; Config
(global-set-key (kbd "C-c v S") 'my/config-git-status)
(global-set-key (kbd "C-c v C") 'my/commit-config-now)

;; Current file
(global-set-key (kbd "C-c v d") 'magit-diff-buffer-file)
(global-set-key (kbd "C-c v h") 'magit-log-buffer-file)

;; Auto-commit
(global-set-key (kbd "C-c v a") 'my/auto-commit-now)
(global-set-key (kbd "C-c v l") 'my/auto-commit-show-log)
(global-set-key (kbd "C-c v ?") 'my/auto-commit-status)

(provide '207-git)
;;; 207-git.el ends here
