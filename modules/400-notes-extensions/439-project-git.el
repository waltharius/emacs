;;; 439-project-git.el --- Project repositories: remote, fetch, staleness -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/project-git-mode

;;; Commentary:
;; Every writing project is its own git repository.  428-writing-projects
;; creates it; this module gives it a remote, keeps an eye on whether it
;; has fallen behind that remote, and says so before any editing starts.
;;
;;   C-c n p G     the menu
;;   C-c n p G c   check this project against its remote now
;;   C-c n p G p   push
;;   C-c n p G r   attach a remote to a project that has none
;;   C-c n p G R   point every project at the configured server, push
;;
;; WHY THIS EXISTS.  The projects tree is deliberately outside
;; ~/notes/, so Syncthing does not carry it, so a second machine only
;; has what git gave it.  That is the right trade -- Syncthing
;; replicating .git/ across devices corrupts it -- but it moves the
;; failure from "corrupt repository" to "silently working on a stale
;; copy", and the second failure is quieter.
;;
;; Quieter, not smaller.  Syncthing writing a conflict file is
;; recoverable; three hours of writing on top of a three-week-old copy
;; is a merge nobody wants to do.  The whole point of this module is
;; that git can answer "am I behind" and Syncthing cannot, so the answer
;; gets asked for automatically rather than remembered.
;;
;; WHAT IT DOES NOT DO.  It does not commit, and it does not merge
;; anything that is not a fast-forward.  Committing is a judgement about
;; what a change was for; merging is a judgement about which of two
;; versions is right.  Magit is already bound to C-x g for both.
;;
;; PUSH TO CREATE.  `my/project-git-init' needs no API token and no
;; secret in this configuration: it pushes, and a server that allows
;; push-to-create makes the repository on the first push.  Which servers
;; do:
;;   GitLab           yes, in a namespace where the user may create
;;                    projects; not on a path used before and renamed
;;                    (https://docs.gitlab.com/topics/git/project)
;;   Forgejo, Gitea   only when the instance allows it: in app.ini,
;;                    [repository] ENABLE_PUSH_CREATE_USER for the
;;                    user's own account, ENABLE_PUSH_CREATE_ORG for an
;;                    organisation; both off by default
;;                    (https://forgejo.org/docs/latest/user/push-to-create/)
;;   GitHub           no; the repository is made first, on the web
;; Where it is not allowed the push fails, and says so in a report.
;;
;; THE NAME ON THE SERVER.  A project folder keeps the Polish letters of
;; its title (`my/writing--slugify'); a repository name on Forgejo,
;; Gitea, GitLab and GitHub may hold only ASCII letters, digits, `-', `_'
;; and `.'.  So the remote is named after the slug reduced to those
;; (`my/project-git-repository-name'): the folder on disk keeps its
;; name, `zażółć-gęślą-jaźń' is `zazolc-gesla-jazn' on the server.  A slug that is
;; already a valid name keeps it unchanged, so remotes made before the
;; reduction stay what they were.
;;
;; SYNCHRONISATION, A DELIBERATE CHOICE (`my/project-git-sync').  The
;; projects are git repositories on this machine whatever is chosen
;; (207-git.el, A LOCAL REPOSITORY, ALWAYS); the choice is whether they
;; go to a server:
;;
;;   not chosen   as before 2026-12-19: a project with a remote is
;;                pulled and pushed, a new one is published when
;;                `my/project-git-remote-format' names a server.  Said
;;                once at start-up, so that the choice is made.
;;   local only   committed only: no pull, no push, no fetch, also for a
;;                project that has a remote.  The remotes are left as
;;                they are; the documentation says how to remove one.
;;   server       pulled and pushed; new projects published.  Needs the
;;                server's kind (`my/project-git-server-type') and
;;                address (`my/project-git-remote-format'); what is
;;                missing, and what to do on that kind of server, is
;;                said when the choice is made (C-c n p G n too).
;;
;; The repositories at a glance: C-c n , g (207-git.el).
;;
;; FAILURES ARE SHOWN, NOT LOGGED.  A push that fails when a project is
;; created, or when \[my/project-git-set-remote-all] runs, opens a
;; report that stays until answered (`my/notes-report', 000-core.el),
;; naming the server and what git said.  A line in the echo area
;; scrolled away among other messages, and new projects went unpushed
;; for weeks behind a remote format that still named a server no longer
;; in use.
;;
;; RELATION TO OTHER MODULES
;; - 428-writing-projects.el supplies the project list and runs
;;   `my/writing-project-created-hook', which is how a new project gets
;;   a remote.  Without that module every command here reports that
;;   there are no projects and does nothing.
;; - 207-git.el owns Magit and the auto-commit of ~/notes and
;;   ~/.emacs.d.  Nothing here touches either.
;; - 212-transient.el, via `my/transient-append'.
;;
;; Docs: ~/.emacs.d/function_helper.org::#project-git

;;; Code:

(require 'subr-x)
(require 'seq)
;; NFD decomposition, for the ASCII name of a repository on the server.
(require 'ucs-normalize)
;; Its menu is a transient prefix: the macro must be defined before
;; this file is read, whatever loaded first (2026-10-22, weekly test
;; `alone': 'void-function transient-define-prefix' with transient 0.13).
(require 'transient)

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my/project-git nil
  "Remotes and staleness checks for writing project repositories."
  :tag "Project repositories"
  :group 'mypks-git)

(defcustom my/project-git-remote-format nil
  "Remote URL of a project, with %s replaced by its name on the server, or nil.

The name on the server is the project's slug in ASCII
(`my/project-git-repository-name'): the folder `zażółć' is the
repository `zazolc'.

The form the server's existing repositories already use, for example
ssh://git@git.example.lan:2222/<namespace>/%s.git -- any project's
clone dropdown shows it.  Change it and every project created
afterwards follows; projects that already exist keep the remote they
were given, which is what `my/project-git-set-remote' is for.

Nil, the default: no server is configured.  A new project still gets
a local repository with its first commit; nothing is pushed.

SSH rather than HTTP where a key exists: every HTTP push wants
credentials, and on NixOS the usual answer -- `git config --global
credential.helper store' -- cannot be given, because
`~/.config/git/config' is a read-only symlink into the Nix store,
managed by home-manager.  A key that exists is simpler than a secret
that does not.  A port goes into the URL when the server does not
listen on 22."
  :type '(choice (string :tag "URL with %s for the name on the server")
                 (const :tag "No server" nil))
  :group 'my/project-git)

(defcustom my/project-git-sync nil
  "Whether the writing projects go to a server.

nil      not chosen yet: as before 2026-12-19 -- a project with a
         remote is pulled and pushed, a new one is published when
         `my/project-git-remote-format' is set.
`local'  kept on this machine: committed only, never pulled, pushed or
         fetched, whatever remotes the projects have.  The remotes stay;
         function_helper.org, /Removing a remote by hand/, says how to
         take one off.
`server' pulled and pushed, new projects published: needs
         `my/project-git-server-type' and `my/project-git-remote-format'.

The projects are git repositories on this machine in every case
\(207-git.el).  A change is answered with a report of what follows
from it."
  :type '(choice (const :tag "Not chosen yet (as before)" nil)
                 (const :tag "Local only: committed on this machine" local)
                 (const :tag "Server: pulled and pushed" server))
  :set (my/settings-apply-on-set #'my/project-git--sync-changed)
  :group 'my/project-git)

(defcustom my/project-git-server-type nil
  "The kind of git server the projects go to, with `my/project-git-sync' `server'.

`forgejo'  Forgejo, Gitea, Codeberg (one API)
`gitlab'   GitLab, gitlab.com or a GitLab of one's own
`github'   GitHub
`plain'    any other server reached by git alone (SSH, a folder of bare
           repositories): no API, the repositories are made by hand

Chosen, it is answered with what to do on that kind of server
\(`my/project-git-next-steps', C-c n p G n)."
  :type '(choice (const :tag "Not chosen" nil)
                 (const :tag "Forgejo / Gitea / Codeberg" forgejo)
                 (const :tag "GitLab" gitlab)
                 (const :tag "GitHub" github)
                 (const :tag "Plain git (no API)" plain))
  :set (my/settings-apply-on-set #'my/project-git--sync-changed)
  :group 'my/project-git)

(defcustom my/project-git-remote-name "origin"
  "Name of the remote each project repository is given."
  :type 'string
  :group 'my/project-git)

(defcustom my/project-git-branch "main"
  "Branch pushed and tracked.

Set before the first project is created.  Changing it afterwards
renames nothing."
  :type 'string
  :group 'my/project-git)

(defcustom my/project-git-gitignore
  '("# Editor and OS leftovers"
    "*~"
    "\\#*\\#"
    ".\\#*"
    ".DS_Store"
    ""
    "# LaTeX and export by-products"
    "auto/"
    "*.tex.bak")
  "Lines written into a new project's .gitignore.

Exports are NOT ignored.  A .docx sent to a supervisor is a thing that
happened on a date, and a repository that holds it can answer which
version they read."
  :type '(repeat string)
  :group 'my/project-git)

(defcustom my/project-git-auto-pull nil
  "What to do when a project is found to be behind its remote.

nil     say so and stop.
t       pull, but only when the working tree is clean and the pull is
        a fast-forward; otherwise say so and stop.

Off by default, and the two conditions are not negotiable when it is
on.  A pull that merges is a decision about which of two versions is
right, and a program that makes that decision while attention is
elsewhere is worse than one that asks."
  :type '(choice (const :tag "Only warn" nil)
                 (const :tag "Fast-forward a clean tree" t))
  :group 'my/project-git)

(defcustom my/project-git-check-interval 900
  "Seconds before the same repository is checked against its remote again.

Opening six files from one project should cost one fetch, not six."
  :type 'integer
  :group 'my/project-git)

(defcustom my/project-git-check-on-visit t
  "When non-nil, check a project the first time a file in it is opened.

This is the whole mechanism, in the sense that it is the part that
does not rely on remembering.  Turning it off leaves the commands and
removes the reminders."
  :type 'boolean
  :group 'my/project-git)

;; ============================================================
;; RUNNING GIT
;; ============================================================

(defvar my/project-git-log-buffer "*project-git*"
  "Buffer collecting the output of every git command run by this module.

`call-process' with a nil destination discards output, which turns any
failure into a return code with no explanation.  Everything is kept
here instead, so that a push that failed can say why.")

(defun my/project-git--log (dir command output status)
  "Record COMMAND run in DIR, its OUTPUT and exit STATUS."
  (with-current-buffer (get-buffer-create my/project-git-log-buffer)
    (goto-char (point-max))
    (insert (format "\n[%s] %s\n$ git %s\n%s(exit %s)\n"
                    (format-time-string "%Y-%m-%d %H:%M:%S")
                    dir (string-join command " ")
                    (if (string-empty-p output) "" (concat output "\n"))
                    status))))

(defun my/project-git--env ()
  "Return a process environment in which git cannot block on a prompt.

An asynchronous git asked for a password has no terminal to ask on and
would wait forever, holding a process Emacs never reports.  Failing
immediately with a message in the log is the better outcome: it is
visible, and it names the thing that needs configuring."
  (append '("GIT_TERMINAL_PROMPT=0"
            ;; The SSH options of `my/auto-commit--env' (207-git.el), for
            ;; the same reason: a push here is synchronous (a new project,
            ;; C-c n p G R), and an unreachable server must answer in
            ;; five seconds, not after the full TCP timeout.  BatchMode:
            ;; no passphrase or host-key question with no terminal to
            ;; ask on.
            "GIT_SSH_COMMAND=ssh -o ConnectTimeout=5 -o BatchMode=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=2")
          process-environment))

(defun my/project-git--run (dir &rest args)
  "Run git ARGS in DIR.  Return (STATUS . OUTPUT)."
  (let* ((default-directory (file-name-as-directory dir))
         (process-environment (my/project-git--env))
         (output nil)
         (status
          (with-temp-buffer
            (prog1 (apply #'call-process "git" nil t nil args)
              (setq output (string-trim (buffer-string)))))))
    (my/project-git--log dir args output status)
    (cons status output)))

(defun my/project-git--ok (result)
  "Return the output of RESULT when it succeeded, nil otherwise."
  (and (eq (car result) 0) (cdr result)))

(defun my/project-git--repo-p (dir)
  "Return non-nil when DIR is the root of a git repository."
  (file-directory-p (expand-file-name ".git" dir)))

;; ============================================================
;; PROJECTS
;; ============================================================

(defun my/project-git--slugs ()
  "Return the project slugs, or nil when 428-writing-projects is absent."
  (when (fboundp 'my/writing-project-slugs)
    (ignore-errors (my/writing-project-slugs))))

(defun my/project-git--directory (slug)
  "Return the directory of project SLUG, or nil."
  (when (fboundp 'my/writing-project-directory)
    (ignore-errors (my/writing-project-directory slug))))

(defun my/project-git--no-projects-lines ()
  "Lines saying there is no project on this machine, where it looked, what to do.
A machine gets the projects only through git: the projects folder is
outside the notes and not synchronised."
  (let ((dir (abbreviate-file-name
              (if (boundp 'my/writing-projects-directory)
                  my/writing-projects-directory
                "the projects folder"))))
    (append
     (list (format "No writing projects in %s on this machine" dir)
           "(a project is a folder there holding its hub, <folder name>.org)."
           ""
           "Projects get to a machine only through git, not Syncthing.")
     (if (fboundp 'my/project-server-clone-missing)
         (list "Those on the server: C-c n p G m clones them (also by itself at start-up).")
       (list "Those on the server: clone each into a folder named as the project,"
             (format "e.g. cd %s && git clone ADDRESS zażółć-gęślą-jaźń" dir)
             "(the address of its repository, the folder named as its hub file).")))))

(defun my/project-git--read-slug (prompt)
  "Prompt for a project slug."
  (let ((slugs (my/project-git--slugs)))
    (unless slugs
      (user-error "%s" (string-join (seq-take (my/project-git--no-projects-lines) 2) " ")))
    (completing-read prompt slugs nil t nil nil
                     (when (fboundp 'my/writing-current-project)
                       (my/writing-current-project)))))

(defun my/project-git--current-directory ()
  "Return the project directory the current buffer is in, or nil."
  (let ((file (buffer-file-name)))
    (when file
      (seq-find
       (lambda (dir)
         (and dir (string-prefix-p dir (expand-file-name file))))
       (mapcar #'my/project-git--directory (my/project-git--slugs))))))

;; ============================================================
;; FOR A MODULE THAT TALKS TO THE SERVER
;; ============================================================
;; 441-project-server.el makes a project's repository through the
;; server's API before the first push, where push-to-create is off or
;; does not exist (GitHub), and adds what it knows to the next steps.
;; Through these two hooks, so that this module does not depend on it.

(defvar my/project-git-before-push-functions nil
  "Functions of a project slug run before pushing it with upstream.
Each returns nil when the push may go ahead, or a list of lines saying
why not (the repository could not be made on the server): the push is
then not tried, and the lines are reported.")

(defvar my/project-git-next-steps-functions nil
  "Functions returning lines added to `my/project-git-next-steps'.
Each returns a list of lines, or nil to add nothing.")

(defun my/project-git-projects ()
  "Return the slugs of the writing projects, for other modules."
  (my/project-git--slugs))

(defun my/project-git-project-remote (slug)
  "Return the URL of project SLUG's remote (`my/project-git-remote-name'), or nil."
  (let ((dir (my/project-git--directory slug)))
    (and dir (my/project-git--repo-p dir)
         (my/project-git--ok
          (my/project-git--run dir "remote" "get-url" my/project-git-remote-name)))))

(defun my/project-git-remote-url (slug)
  "Return the URL project SLUG gets from `my/project-git-remote-format'."
  (my/project-git--remote-url slug))

(defun my/project-git-run (dir &rest args)
  "Run git ARGS in DIR as this module does; return (STATUS . OUTPUT).
For other modules: no prompt, SSH answering in seconds, everything in
the git output log."
  (apply #'my/project-git--run dir args))

(defun my/project-git-report (kind title lines)
  "Report of KIND with TITLE and LINES, as this module reports; for other modules."
  (my/project-git--show-report kind title lines))

(defun my/project-git-local-p ()
  "Non-nil when the projects are kept on this machine (`my/project-git-sync')."
  (my/project-git--local-p))

(defun my/project-git--before-push (slug)
  "Run `my/project-git-before-push-functions' for SLUG; return the first failure."
  (run-hook-with-args-until-success 'my/project-git-before-push-functions slug))

;; ============================================================
;; SYNCHRONISATION: NOT CHOSEN, LOCAL ONLY, SERVER
;; ============================================================

(defun my/project-git--local-p ()
  "Non-nil when the projects are kept on this machine (`my/project-git-sync')."
  (eq my/project-git-sync 'local))

(defconst my/project-git--sync-setting
  "C-c n , , -> Tools -> Git -> Project repositories -> Sync"
  "Where `my/project-git-sync' is set, for messages.")

(defun my/project-git--refuse-if-local ()
  "Signal a `user-error' when the projects are kept on this machine."
  (when (my/project-git--local-p)
    (user-error "Projects are kept on this machine: nothing goes to a server (%s)"
                my/project-git--sync-setting)))

(defun my/project-git--local-only-dir-p (dir)
  "Non-nil when DIR is a project kept on this machine.
For 207-git.el (`my/auto-commit-local-only-functions'): such a project
is committed, never pulled or pushed."
  (and (my/project-git--local-p)
       (member dir (mapcar #'file-name-as-directory
                           (my/project-git--project-directories)))))

(defun my/project-git--with-remote ()
  "Return the slugs of the projects that have the configured remote."
  (seq-filter (lambda (slug)
                (let ((dir (my/project-git--directory slug)))
                  (and dir (my/project-git--repo-p dir)
                       (my/project-git--has-remote-p dir))))
              (my/project-git--slugs)))

(defun my/project-git--server-steps (type)
  "Return the lines saying what to do on a server of TYPE."
  (pcase type
    ('forgejo
     '("1. This machine's SSH key in your account: Settings -> SSH / GPG keys."
       "   Check in a terminal: ssh -T -p PORT git@HOST"
       "2. Remote format: the SSH address of any repository of yours (its"
       "   Clone button), with the repository's name replaced by %s:"
       "   ssh://git@git.example.lan:2222/<user>/%s.git"
       "3. New repositories: Forgejo makes one on the first push only when its"
       "   app.ini allows it -- [repository] ENABLE_PUSH_CREATE_USER for your"
       "   own account, ENABLE_PUSH_CREATE_ORG for an organisation, both off"
       "   by default.  Otherwise make each on the web first (New repository,"
       "   empty, private, the name on the server listed below)."
       "4. C-c n p G R: every project pointed at the server and pushed."))
    ('gitlab
     '("1. This machine's SSH key in your account: Preferences -> SSH Keys."
       "   Check in a terminal: ssh -T git@HOST"
       "2. Remote format, for example git@gitlab.com:<group>/%s.git or"
       "   ssh://git@gitlab.example.lan/<group>/%s.git"
       "3. New repositories: the first push makes the project in a namespace"
       "   where you may create projects (your own, or a group where you are"
       "   Developer or more).  A path used before and renamed must be made"
       "   on the web."
       "4. C-c n p G R: every project pointed at the server and pushed."))
    ('github
     '("1. This machine's SSH key in your account: Settings -> SSH and GPG keys."
       "   Check in a terminal: ssh -T git@github.com"
       "2. Remote format: git@github.com:<user or organisation>/%s.git"
       "3. New repositories: GitHub makes none on a push.  Make each on the"
       "   web first (New repository, private, empty, the name on the server"
       "   listed below), or in a terminal: gh repo create <owner>/<name> --private"
       "4. C-c n p G R: every project pointed at the server and pushed."))
    ('plain
     '("1. SSH access to the server with a key, without a password question."
       "   Check in a terminal: ssh USER@HOST"
       "2. Remote format: ssh://USER@HOST/path/to/repositories/%s.git"
       "3. New repositories: on the server, for each project"
       "   git init --bare /path/to/repositories/<name>.git"
       "   or give a project its remote by hand in Magit (C-x g, M a)."
       "4. C-c n p G R: every project pointed at the server and pushed."))
    (_ '("Choose the kind of server first:"
         "C-c n , , -> Tools -> Git -> Project repositories -> Server type."))))

(defun my/project-git--names-on-server ()
  "Return lines naming each project and its repository name on the server."
  (let ((slugs (my/project-git--slugs)))
    (if (null slugs)
        (list "  (no projects yet)")
      (mapcar (lambda (slug)
                (let ((name (ignore-errors (my/project-git-repository-name slug))))
                  (cond ((null name) (format "  %s -> no ASCII name: set its remote by hand" slug))
                        ((equal name slug) (format "  %s" slug))
                        (t (format "  %s -> %s" slug name)))))
              slugs))))

(defun my/project-git--missing ()
  "Return lines naming what `server' still needs, or nil when nothing."
  (delq nil
        (list (unless my/project-git-server-type
                "- the kind of server: Server type")
              (unless my/project-git-remote-format
                "- the address: Remote format"))))

(defun my/project-git-next-steps (&optional interactive)
  "Show what to do so that the projects go to the server, in a report.
Kind of server, what is still missing in the settings, the steps on
that kind of server, the names the projects have there.
INTERACTIVE is non-nil when called as a command (M-x, a key, a menu):
an argument rather than `called-interactively-p', which answers nil
for a command run from a transient menu."
  (interactive (list t))
  (ignore interactive)
  (let ((missing (my/project-git--missing)))
    (my/project-git--show-report
     (if missing 'refused 'done)
     (format "Writing projects on a server%s"
             (if my/project-git-server-type
                 (format " (%s)" my/project-git-server-type) ""))
     (append
      (when missing
        (append (list "Still to set (C-c n , , -> Tools -> Git -> Project repositories):")
                missing (list "")))
      (my/project-git--server-steps my/project-git-server-type)
      (when my/project-git-remote-format
        (list "" (format "Remote format set now: %s" my/project-git-remote-format)))
      (seq-mapcat (lambda (fn) (ignore-errors (funcall fn)))
                  my/project-git-next-steps-functions)
      (list "" "The projects and their names on the server:")
      (my/project-git--names-on-server)))))

(defun my/project-git--sync-changed ()
  "Answer a change of `my/project-git-sync' or of the server type."
  (pcase my/project-git-sync
    ('local
     (let ((remotes (my/project-git--with-remote)))
       (my/project-git--show-report
        'done "Writing projects kept on this machine"
        (append
         (list "Committed after every idle period and on exit; never pulled,"
               "pushed or fetched.  Nothing in the projects was changed.")
         (when remotes
           (append
            (list ""
                  (format "%d project(s) still have a server address, which stays:"
                          (length remotes)))
            (mapcar (lambda (slug) (concat "  " slug)) remotes)
            (list "Nothing goes there while this is chosen.  To take an address off,"
                  "see /Removing a remote by hand/ in the help (C-c n h, search"
                  "\"Removing a remote\").")))))))
    ('server (my/project-git-next-steps))
    (_ nil)))

(defun my/project-git--announce-choice ()
  "Say once, at start-up, that the projects' synchronisation is not chosen.
Only with projects and `my/project-git-sync' nil; remembered in this
machine's state (`my/var-file')."
  (when (and (null my/project-git-sync)
             (fboundp 'my/var-file)
             (my/project-git--slugs))
    (let ((file (my/var-file "project-git-sync-announced")))
      (unless (file-exists-p file)
        (my/project-git--show-report
         'done "Writing projects: choose whether they go to a server"
         (list "They work as before: a project with a server address is pulled"
               "and pushed, and stays a git repository on this machine either way."
               ""
               "To decide: C-c n , , -> Tools -> Git -> Project repositories -> Sync,"
               "  Local only -- kept on this machine, nothing sent anywhere;"
               "  Server     -- pulled and pushed; the server type and address"
               "               are asked next, with what to do on that server."))
        (make-directory (file-name-directory file) t)
        (with-temp-file file (insert (format-time-string "%Y-%m-%d\n")))))))

;; Added to `after-init-hook' by the switch (`my/project-git-mode'),
;; not at load: with the module off there is nothing to announce, and
;; the weekly switch test finds a hook left behind otherwise.

(defun my/project-git-settings ()
  "Open the settings of the project repositories."
  (interactive)
  (customize-group 'my/project-git))

;; ============================================================
;; GIVING A PROJECT A REMOTE
;; ============================================================

(defun my/project-git--write-gitignore (dir)
  "Write .gitignore into DIR unless one is already there."
  (let ((file (expand-file-name ".gitignore" dir)))
    (unless (file-exists-p file)
      (with-temp-file file
        (insert (string-join my/project-git-gitignore "\n") "\n")))))

(defun my/project-git--has-remote-p (dir)
  "Return non-nil when DIR already has the configured remote."
  (my/project-git--ok
   (my/project-git--run dir "remote" "get-url" my/project-git-remote-name)))

;; THE NAME ON THE SERVER -- see the commentary.  Letters with a mark
;; (ą, é, ö) lose it by Unicode decomposition (NFD), which covers every
;; script that writes accents as marks; the few letters that do not
;; decompose are listed.  Written here rather than taken from a package:
;; the one candidate (unidecode, MELPA) is a large table for a dozen
;; letters, and a dependency for every installation.
(defconst my/project-git--ascii-letters
  '((?ł . "l") (?đ . "d") (?ø . "o") (?ß . "ss") (?æ . "ae") (?œ . "oe")
    (?þ . "th") (?ð . "d") (?ı . "i") (?ħ . "h"))
  "Lower-case letters without a decomposition into a base letter and a mark.")

(defun my/project-git-repository-name (slug)
  "Return the name of project SLUG's repository on the server.

SLUG lower-cased, its letters reduced to ASCII (ą to a, ł to l), every
run of other characters (with the `-', `_', `.' next to it) made one
`-', and `-', `_' and `.' trimmed
from both ends.  A slug that is already a valid name -- ASCII letters,
digits, `-', `_', `.', none of the last three at an end -- comes back
unchanged.  Signals `user-error' when nothing is left, as with a title
in a script that has no ASCII form."
  (let* ((decomposed (ucs-normalize-NFD-string (downcase slug)))
         (ascii (mapconcat
                 (lambda (char)
                   (cond
                    ;; A combining mark (the accent of an NFD pair).
                    ((memq (get-char-code-property char 'general-category)
                           '(Mn Mc Me))
                     "")
                    ((alist-get char my/project-git--ascii-letters))
                    (t (string char))))
                 decomposed ""))
         (name (string-trim
                ;; A run of other characters, with the separators
                ;; around it, becomes one dash: `søren-(notatki)' is
                ;; `soren-notatki', not `soren--notatki'.  Separators
                ;; away from such a run are kept, so a valid name stays.
                (replace-regexp-in-string "[-._]*[^a-z0-9._-]+[-._]*" "-" ascii)
                "[-._]+" "[-._]+")))
    (when (string-empty-p name)
      (user-error "Project `%s' has no ASCII form for a repository name; set its remote by hand (Magit: M a)"
                  slug))
    name))

(defun my/project-git--remote-url (slug)
  "Return the remote URL of project SLUG from `my/project-git-remote-format'."
  (format my/project-git-remote-format (my/project-git-repository-name slug)))

(defun my/project-git--output-head (output &optional lines)
  "Return the first LINES (default 4) non-empty lines of OUTPUT, indented.
Carriage returns, which ssh ends its own messages with, are line ends
here: kept, they showed as ^M in the report."
  (mapcar (lambda (line) (concat "    " line))
          (seq-take (split-string (or output "") "[\r\n]+" t "[ \t]+")
                    (or lines 4))))

(defun my/project-git--show-report (kind title lines)
  "Report of KIND (`done' or `failed') with TITLE and LINES, until answered.
`my/notes-report' (000-core.el) when it is there; otherwise the echo
area, the only place left."
  (if (fboundp 'my/notes-report)
      (my/notes-report kind title lines)
    (message "%s: %s" title (string-join lines " "))))

;;;###autoload
(defun my/project-git-set-remote (slug)
  "Give project SLUG its remote, replacing any existing one.
The URL is `my/project-git-remote-format' with the project's name on
the server (`my/project-git-repository-name') in place of %s."
  (interactive (progn (my/project-git--refuse-if-local)
                      (list (my/project-git--read-slug "Set remote of: "))))
  (my/project-git--refuse-if-local)
  (unless my/project-git-remote-format
    (user-error "No server configured: set `my/project-git-remote-format' (C-c n , , -> Tools -> Git -> Project repositories)"))
  (let ((dir (my/project-git--directory slug))
        (url (my/project-git--remote-url slug)))
    (unless (and dir (my/project-git--repo-p dir))
      (user-error "`%s' is not a git repository" slug))
    (my/project-git--run
     dir "remote" (if (my/project-git--has-remote-p dir) "set-url" "add")
     my/project-git-remote-name url)
    (message "%s: %s -> %s" slug my/project-git-remote-name url)))

(defun my/project-git--remote-plan ()
  "Return what `my/project-git-set-remote-all' would do: (STEPS . SKIPPED).
STEPS holds (SLUG DIR OLD URL) for each project to point at URL and
push, OLD being its remote now (nil: none).  SKIPPED holds a line for
each project left alone, saying why."
  (let* ((names (mapcar (lambda (slug)
                          (cons slug (ignore-errors
                                       (my/project-git-repository-name slug))))
                        (my/project-git--slugs)))
         steps skipped)
    (dolist (pair names)
      (let* ((slug (car pair))
             (name (cdr pair))
             (dir (my/project-git--directory slug)))
        (cond
         ((not (and dir (my/project-git--repo-p dir)))
          (push (format "%s: not a git repository yet (C-c n p G i)" slug) skipped))
         ((null name)
          (push (format "%s: no ASCII name possible; set its remote by hand" slug) skipped))
         ((cdr (seq-filter (lambda (p) (equal (cdr p) name)) names))
          (push (format "%s: its server name `%s' is another project's too; rename one"
                        slug name)
                skipped))
         (t
          (push (list slug dir
                      (my/project-git--ok
                       (my/project-git--run dir "remote" "get-url"
                                            my/project-git-remote-name))
                      (my/project-git--remote-url slug))
                steps)))))
    (cons (nreverse steps) (nreverse skipped))))

(defun my/project-git--step-lines (step &optional status)
  "Lines describing STEP of a plan, (SLUG DIR OLD URL), and its STATUS.
One address per line: two in one line wrapped in the middle of a URL."
  (pcase-let ((`(,slug ,_dir ,old ,url) step))
    (if (equal old url)
        (list (format "  %s%s" slug (if status (concat ", " status) ""))
              (format "      at    %s" url))
      (list (format "  %s%s" slug (if status (concat ", " status) ""))
            (format "      from  %s" (or old "no remote"))
            (format "      to    %s" url)))))

(defvar my/project-git--plan-buffer "*project-git plan*"
  "Buffer listing the remotes `my/project-git-set-remote-all' would change.")

(defun my/project-git--confirm-plan (steps)
  "Show the remotes STEPS would change and ask; return non-nil to go on.
Without a change of any remote there is nothing to decide: t at once,
and the projects are only pushed."
  (let ((changes (seq-remove (lambda (step) (equal (nth 2 step) (nth 3 step))) steps)))
    (or (null changes)
        (let ((buffer (get-buffer-create my/project-git--plan-buffer))
              (window nil))
          (with-current-buffer buffer
            (let ((inhibit-read-only t))
              (erase-buffer)
              (insert (format "The remote of %d project(s) changes, then each is pushed:\n\n"
                              (length changes))
                      (string-join (mapcan #'my/project-git--step-lines changes) "\n")
                      "\n\nA project whose push fails gets its old address back.\n"))
            (special-mode))
          (unless noninteractive
            (setq window (display-buffer buffer '((display-buffer-pop-up-window
                                                   display-buffer-use-some-window)))))
          (unwind-protect
              (y-or-n-p (format "Point %d project(s) at %s? "
                                (length changes) my/project-git-remote-format))
            (when (window-live-p window)
              (quit-restore-window window 'bury)))))))

;;;###autoload
(defun my/project-git-set-remote-all ()
  "Point every project at the server in `my/project-git-remote-format', and push.

First the remotes that would change are listed -- from, to -- and
nothing happens without a yes: the format is a setting, and a stale one
(a server no longer in use) would otherwise re-point every working
project at it.  Then, for each project that is a git repository, its
remote becomes the URL of `my/project-git-set-remote' and its branch is
pushed with upstream tracking, which also makes the repository on a
server that allows push-to-create.  A push that fails gives the project
its old remote back.  One report at the end, until answered.

Left alone and named: a project that is not a git repository
(C-c n p G i), one without an ASCII name, and two whose names on the
server would be the same.

Returns a plist: :done and :failed (lists of project slugs), or
:cancelled t when the answer was no."
  (interactive)
  (my/project-git--refuse-if-local)
  (unless my/project-git-remote-format
    (user-error "No server configured: set `my/project-git-remote-format' (C-c n , , -> Tools -> Git -> Project repositories)"))
  (let* ((plan (my/project-git--remote-plan))
         (steps (car plan))
         (skipped (cdr plan))
         done failed)
    (cond
     ((not (or steps skipped))
      (my/project-git--show-report 'refused "No projects to point at the server"
                                   (my/project-git--no-projects-lines))
      (list :done nil :failed nil))
     ((not (my/project-git--confirm-plan steps))
      (message "Nothing changed")
      (list :cancelled t))
     (t
      (dolist (step steps)
        (pcase-let* ((`(,slug ,dir ,old ,url) step)
                     (changed (not (equal old url))))
          (when changed
            (my/project-git--run dir "remote" (if old "set-url" "add")
                                 my/project-git-remote-name url))
          (let* ((refusal (my/project-git--before-push slug))
                 (result (if refusal
                             (cons 'refused (string-join refusal "\n"))
                           (my/project-git--run dir "push" "--set-upstream"
                                                my/project-git-remote-name
                                                my/project-git-branch))))
            (if (eq (car result) 0)
                (push step done)
              ;; The old address back: a remote that does not take a push
              ;; is worse than the one the project had.
              (when changed
                (if old
                    (my/project-git--run dir "remote" "set-url"
                                         my/project-git-remote-name old)
                  (my/project-git--run dir "remote" "remove"
                                       my/project-git-remote-name)))
              (push (cons step (cdr result)) failed)))))
      (setq done (nreverse done)
            failed (nreverse failed))
      (my/project-git--show-report
       (if (or failed skipped) 'failed 'done)
       (format "Projects pointed at %s" my/project-git-remote-format)
       (append
        (when done
          (cons "Pushed:" (mapcan (lambda (step) (my/project-git--step-lines step "pushed"))
                                  done)))
        (when failed
          (append
           (list "" "Push failed, old address kept:")
           (mapcan (lambda (entry)
                     (append (my/project-git--step-lines (car entry))
                             (mapcar (lambda (l) (concat "      " l))
                                     (my/project-git--output-head (cdr entry) 3))))
                   failed)))
        (when skipped
          (append (list "" "Left alone:")
                  (mapcar (lambda (l) (concat "  " l)) skipped)))
        (when (or failed skipped)
          (list "" (format "All git printed: C-c n p G l (%s)." my/project-git-log-buffer)))))
      (list :done (mapcar #'car done)
            :failed (append (mapcar #'caar failed) skipped))))))

;;;###autoload
(defun my/project-git-init (slug &optional quiet)
  "Prepare project SLUG for its remote and push it, creating it on the server.

Initialises the repository if it has none, writes a .gitignore, makes
the first commit if there is nothing committed yet, attaches the
remote and pushes with upstream tracking.

The push is what creates the repository on a server that allows
push-to-create (see the commentary); elsewhere it has to exist first.
With `my/project-git-remote-format' nil there is no server: the
repository and its first commit are made, nothing is attached or
pushed.  QUIET suppresses the report of success, for the creation
hook; a failed push is reported in a window either way, because the
project then exists only on this computer."
  (interactive (list (my/project-git--read-slug "Publish project: ")))
  (let ((dir (my/project-git--directory slug)))
    (unless (and dir (file-directory-p dir))
      (user-error "No directory for project `%s'" slug))
    (unless (executable-find "git")
      (user-error "git not found"))
    (unless (my/project-git--repo-p dir)
      (my/project-git--run dir "init" "--quiet"
                           "--initial-branch" my/project-git-branch))
    (my/project-git--write-gitignore dir)
    ;; An empty repository has no HEAD, and pushing one pushes nothing.
    (unless (my/project-git--ok (my/project-git--run dir "rev-parse" "HEAD"))
      (my/project-git--run dir "add" "-A")
      (my/project-git--run dir "commit" "-m"
                           (format "Start project '%s'" slug)))
    (if (or (null my/project-git-remote-format) (my/project-git--local-p))
        (unless quiet
          (message (if (my/project-git--local-p)
                       "%s: local repository; projects are kept on this machine"
                     "%s: local repository only; no server configured (my/project-git-remote-format)")
                   slug))
      (my/project-git-set-remote slug)
      (let* ((refusal (my/project-git--before-push slug))
             (result (if refusal
                         (cons 'refused (string-join refusal "\n"))
                       (my/project-git--run
                        dir "push" "--set-upstream"
                        my/project-git-remote-name my/project-git-branch))))
        (cond
         ((eq (car result) 0)
          (unless quiet (message "%s pushed to %s" slug
                                 (my/project-git--remote-url slug))))
         (t
          (my/project-git--show-report
           'failed (format "Project %s not pushed to the server" slug)
           (append
            (list (format "Server: %s" (my/project-git--remote-url slug))
                  (if (eq (car result) 'refused)
                      "Not pushed: the repository could not be made on the server:"
                    "Git said:"))
            (my/project-git--output-head (cdr result))
            (list ""
                  "The project and its commits are on this computer; nothing is lost."
                  "When the address is wrong, correct it in the settings"
                  "(C-c n , , -> Tools -> Git -> Project repositories -> Remote format)"
                  "and point every project at it: C-c n p G R."
                  (format "All git printed: C-c n p G l (%s)." my/project-git-log-buffer))))))))))

;; The creation hook, so that nothing has to be remembered after
;; `my/writing-project-new'.  Adding to a hook rather than advising the
;; command keeps the dependency one-directional: 428-writing-projects
;; does not know this module exists.
(defun my/project-git--on-project-created (slug _dir)
  "Publish a newly created project.  For `my/writing-project-created-hook'."
  (my/project-git-init slug))

;; ============================================================
;; PUSHING
;; ============================================================

;;;###autoload
(defun my/project-git-push (&optional slug)
  "Push the current project, or SLUG."
  (interactive)
  (my/project-git--refuse-if-local)
  (let* ((dir (or (and slug (my/project-git--directory slug))
                  (my/project-git--current-directory)
                  (my/project-git--directory
                   (my/project-git--read-slug "Push project: ")))))
    (unless (my/project-git--repo-p dir)
      (user-error "Not a git repository: %s" dir))
    (let ((result (my/project-git--run dir "push")))
      (message (if (eq (car result) 0)
                   "Pushed %s"
                 "Push of %s failed, see %s")
               (file-name-nondirectory (directory-file-name dir))
               my/project-git-log-buffer))))

;; ============================================================
;; STALENESS
;; ============================================================
;; The order matters: fetch first, then ask how far behind.  Without the
;; fetch the answer is about whatever the last fetch saw, which on a
;; laptop opened once a month is nothing at all -- and an answer of
;; "up to date" that is three weeks old is worse than no answer, because
;; it will be believed.

(defvar my/project-git--checked (make-hash-table :test #'equal)
  "Directory -> time of last remote check.")

(defun my/project-git--due-p (dir)
  "Return non-nil when DIR has not been checked recently."
  (let ((last (gethash dir my/project-git--checked)))
    (or (null last)
        (> (float-time (time-subtract nil last))
           my/project-git-check-interval))))

(defun my/project-git--divergence (dir)
  "Return (AHEAD . BEHIND) for DIR against its upstream, or nil.
nil means the branch has no upstream, which is not an error: a project
that was never published simply has nothing to be behind."
  (let ((out (my/project-git--ok
              (my/project-git--run dir "rev-list" "--count" "--left-right"
                                   (concat my/project-git-branch "...@{u}")))))
    (when out
      (let ((parts (split-string out "[ \t]+" t)))
        (when (= (length parts) 2)
          (cons (string-to-number (nth 0 parts))
                (string-to-number (nth 1 parts))))))))

(defun my/project-git--clean-p (dir)
  "Return non-nil when DIR has no uncommitted changes."
  (let ((out (my/project-git--ok
              (my/project-git--run dir "status" "--porcelain"))))
    (and out (string-empty-p out))))

(defun my/project-git--revert-buffers (dir)
  "Re-read unmodified buffers visiting files under DIR.

A pull that changes a file already on screen leaves the buffer showing
the old text, and the next save writes it back over the pull.  Buffers
with unsaved edits are left alone: reverting those would discard the
edits, which is the thing this is supposed to prevent."
  (dolist (buffer (buffer-list))
    (let ((file (buffer-file-name buffer)))
      (when (and file
                 (string-prefix-p dir (expand-file-name file))
                 (not (buffer-modified-p buffer))
                 (file-exists-p file))
        (with-current-buffer buffer
          (revert-buffer :ignore-auto :noconfirm))))))

(defun my/project-git--report (dir &optional verbose pull)
  "Report, and possibly act on, how DIR stands against its remote.

With VERBOSE, says so even when there is nothing to report.  Silence is
right for the automatic check on opening a file -- a message every time
a project file is visited is noise -- and wrong for a command the user
just ran, where it is indistinguishable from the command failing.

With PULL, a fast-forward is taken when the tree is clean; without it,
only when `my/project-git-auto-pull' is on.  An argument, not a
binding of the option: the report runs from a process sentinel, after
any `let' around the command has ended (outside review 2026-10-27)."
  (let* ((name (file-name-nondirectory (directory-file-name dir)))
         (divergence (my/project-git--divergence dir)))
    (cond
     ((null divergence)
      (when verbose
        (message "%s: no upstream branch.  C-c n p G i to publish" name)))
     (t
      (let ((ahead (car divergence))
            (behind (cdr divergence)))
        (cond
         ((and (= behind 0) (= ahead 0))
          (when verbose (message "%s: up to date" name)))
         ((= behind 0)
          (message "%s: %d commit(s) not pushed" name ahead))
         ((> ahead 0)
          ;; Both directions: not a fast-forward whatever the setting.
          (message "%s: diverged -- %d ahead, %d behind.  C-x g to merge"
                   name ahead behind))
         ((not (or pull my/project-git-auto-pull))
          (message "%s: %d commit(s) behind.  C-c n p G u to pull"
                   name behind))
         ((not (my/project-git--clean-p dir))
          (message "%s: %d behind, but the working tree is dirty.  C-x g"
                   name behind))
         (t
          (if (eq 0 (car (my/project-git--run dir "merge" "--ff-only" "@{u}")))
              (progn
                (my/project-git--revert-buffers dir)
                (message "%s: pulled %d commit(s)" name behind))
            (message "%s: fast-forward refused, see %s"
                     name my/project-git-log-buffer)))))))))

(defun my/project-git--fetch-and-report (dir &optional verbose pull)
  "Fetch DIR in the background, then report where it stands.

Asynchronous because a fetch talks to the network, and a synchronous
one freezes Emacs for as long as the server takes -- which on a laptop
that is not on the same network is a timeout, not a moment.

VERBOSE and PULL are passed on to `my/project-git--report'; VERBOSE
also turns an unreachable server into a message: for an automatic check
that is the normal case and not worth mentioning, but for a command the
user ran it is the answer."
  (let ((default-directory (file-name-as-directory dir))
        (process-environment (my/project-git--env))
        (buffer (generate-new-buffer " *project-git-fetch*")))
    (puthash dir (current-time) my/project-git--checked)
    (make-process
     :name "project-git-fetch"
     :buffer buffer
     :command (list "git" "fetch" "--quiet" my/project-git-remote-name)
     :noquery t
     :sentinel
     (lambda (process _event)
       (when (memq (process-status process) '(exit signal))
         (let ((status (process-exit-status process))
               (output (with-current-buffer buffer
                         (string-trim (buffer-string)))))
           (kill-buffer buffer)
           (my/project-git--log dir '("fetch") output status)
           (if (eq status 0)
               (my/project-git--report dir verbose pull)
             (when verbose
               (message "%s: remote unreachable, staleness unknown"
                        (file-name-nondirectory
                         (directory-file-name dir)))))))))))

;;;###autoload
(defun my/project-git-check (&optional slug)
  "Fetch the current project, or SLUG, and report where it stands."
  (interactive)
  (my/project-git--refuse-if-local)
  (let ((dir (or (and slug (my/project-git--directory slug))
                 (my/project-git--current-directory)
                 (my/project-git--directory
                  (my/project-git--read-slug "Check project: ")))))
    (unless (my/project-git--repo-p dir)
      (user-error "Not a git repository: %s" dir))
    (message "Checking %s..." (file-name-nondirectory
                               (directory-file-name dir)))
    (my/project-git--fetch-and-report dir :verbose)))

;;;###autoload
(defun my/project-git-check-all ()
  "Fetch every project and report the ones that are not up to date."
  (interactive)
  (my/project-git--refuse-if-local)
  (let ((dirs (seq-filter #'my/project-git--repo-p
                          (delq nil (mapcar #'my/project-git--directory
                                            (my/project-git--slugs))))))
    (message "Checking %d project(s)..." (length dirs))
    (dolist (dir dirs) (my/project-git--fetch-and-report dir :verbose))))

;;;###autoload
(defun my/project-git-pull (&optional slug)
  "Fast-forward the current project, or SLUG, when that is possible."
  (interactive)
  (my/project-git--refuse-if-local)
  (let* ((dir (or (and slug (my/project-git--directory slug))
                  (my/project-git--current-directory)
                  (my/project-git--directory
                   (my/project-git--read-slug "Pull project: ")))))
    (unless (my/project-git--repo-p dir)
      (user-error "Not a git repository: %s" dir))
    ;; PULL as an argument: until 2026-10-28 the option was let-bound
    ;; here, and the sentinel ran after the binding had ended, so the
    ;; command only said "behind, C-c n p G u to pull".
    (my/project-git--fetch-and-report dir :verbose :pull)))

;; ============================================================
;; THE PART THAT DOES NOT RELY ON REMEMBERING
;; ============================================================

(defun my/project-git--maybe-check ()
  "Check the project of the file just opened, at most occasionally.
For `find-file-hook'."
  (when (and my/project-git-check-on-visit (not (my/project-git--local-p)))
    (let ((dir (my/project-git--current-directory)))
      (when (and dir
                 (my/project-git--repo-p dir)
                 (my/project-git--due-p dir))
        (my/project-git--fetch-and-report dir)))))

;; ============================================================
;; AUTO-COMMIT
;; ============================================================
;; 207-git.el owns the mechanism; this module only says which
;; directories it applies to.  The list is computed rather than stored,
;; because the number of projects changes during a session.

(defun my/project-git-repositories ()
  "Return every project directory that is a git repository."
  (seq-filter #'my/project-git--repo-p
              (delq nil (mapcar #'my/project-git--directory
                                (my/project-git--slugs)))))

;; Registered at load, outside the switch below, on purpose: the switch
;; turns off what this module does, not the backup of what is already
;; written.  A writing project committed only while a feature is on
;; would stop being backed up without anyone deciding so.
(with-eval-after-load '207-git
  (add-hook 'my/auto-commit-repository-sources #'my/project-git-repositories t)
  ;; Every project folder is a repository: one that is not (made where
  ;; git was missing, or before) is made one at start-up by 207-git.el
  ;; (A LOCAL REPOSITORY, ALWAYS).
  (add-hook 'my/auto-commit-local-sources #'my/project-git--project-directories t)
  (add-hook 'my/auto-commit-role-functions #'my/project-git--role t)
  ;; With the projects kept on this machine (`my/project-git-sync'
  ;; `local') they are committed, never pulled or pushed.
  (add-hook 'my/auto-commit-local-only-functions #'my/project-git--local-only-dir-p t))

(defun my/project-git--role (dir)
  "Say what DIR is for when it is a writing project."
  (seq-some (lambda (slug)
              (when (equal dir (my/project-git--directory slug))
                (format "Writing project %s" slug)))
            (my/project-git--slugs)))

(defun my/project-git--project-directories ()
  "Return every project directory, a repository or not."
  (delq nil (mapcar #'my/project-git--directory (my/project-git--slugs))))

;; ============================================================
;; MENU
;; ============================================================

;;;###autoload
(defun my/project-git-show-log ()
  "Show the buffer collecting git output from this module."
  (interactive)
  (pop-to-buffer (get-buffer-create my/project-git-log-buffer)))

(transient-define-prefix my/project-git-menu ()
  "Project repositories."
  [["Remote state"
    ("c" "Check this project"  my/project-git-check)
    ("C" "Check all projects"  my/project-git-check-all)
    ("u" "Pull (fast-forward)" my/project-git-pull)
    ("p" "Push"                my/project-git-push)]
   ["Setup"
    ("s" "Sync: local or server…" my/project-git-settings)
    ("n" "Next steps for the server" my/project-git-next-steps)
    ("i" "Publish to server"   my/project-git-init)
    ("r" "Set remote"          my/project-git-set-remote)
    ("R" "Point all at server" my/project-git-set-remote-all)]
   ["Elsewhere"
    ("g" "Magit status"        magit-status)
    ("l" "Log buffer"          my/project-git-show-log)]
   [("q" "Quit" transient-quit-one)]])

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/project-git-mode' is this module's switch (module contract,
;; rule 12).  On:
;;   - a new writing project is published (`my/writing-project-created-hook')
;;   - opening a project file checks the project against its remote,
;;     at most every `my/project-git-check-interval' (`find-file-hook')
;;   - the writing-projects menu has "G" (C-c n p G)
;; Off, none of that.  The projects stay in the automatic commits of
;; 207-git.el either way (registered above): a backup does not depend on
;; a feature switch.  The commands stay for M-x.  Customize saves
;; the position in this machine's settings
;; (M-x customize-option RET my/project-git-mode).

;; Inside the writing-projects menu, which is where a project is already
;; being thought about.  Skipped when that module is absent, which is
;; correct: without projects there is nothing to publish.
(defconst my/project-git--menu-entries
  '((append my/writing-projects-menu "U" ("G" "Git →" my/project-git-menu)))
  "Menu entries of this module, for `my/transient-entries'.")

(define-minor-mode my/project-git-mode
  "Project repositories as a module: publishing and staleness checks.
Turned off, new projects are not published, opening a project file
checks nothing and C-c n p G is gone; the commands remain for M-x.
The projects are still committed automatically.  Customize saves the
position in this machine's settings."
  :global t
  :init-value t
  :group 'my/project-git
  (if my/project-git-mode
      (progn
        (add-hook 'find-file-hook #'my/project-git--maybe-check)
        ;; Runs once, at the end of start-up; turned on later, the
        ;; entry stays unused (after-init-hook does not run again).
        (add-hook 'after-init-hook #'my/project-git--announce-choice 90))
    (remove-hook 'find-file-hook #'my/project-git--maybe-check)
    (remove-hook 'after-init-hook #'my/project-git--announce-choice))
  ;; Hooks of other modules, which may load later: `add-hook' on a
  ;; quoted name works on any list of functions and needs nothing of
  ;; theirs declared here.
  (with-eval-after-load '428-writing-projects
    (if my/project-git-mode
        (add-hook 'my/writing-project-created-hook #'my/project-git--on-project-created)
      (remove-hook 'my/writing-project-created-hook #'my/project-git--on-project-created)))
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/project-git-mode my/project-git--menu-entries))))

(my/project-git-mode (if my/project-git-mode 1 -1))

(provide '439-project-git)
;;; 439-project-git.el ends here
