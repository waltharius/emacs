;;; 441-project-server.el --- The projects' git server through its API: organisation, repositories, moves -*- lexical-binding: t; -*-

;; MyPKS-Requires: 439-project-git
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/project-server-mode
;; Docs: ~/.emacs.d/function_helper.org::#project-server

;;; Commentary:
;; 439-project-git.el gives the writing projects a remote and pushes
;; them; on a server that does not make a repository on the first push
;; (Forgejo with push-to-create off, GitHub always) that push fails.
;; This module talks to the server's API for the three things git
;; cannot do:
;;
;;   - make a project's repository before its first push
;;     (`my/project-server-ensure-repository', through 439's
;;     `my/project-git-before-push-functions');
;;   - check the connection and set up the organisation the projects
;;     live in: make it here, or use one that exists
;;     (`my/project-server-setup', C-c n p G o);
;;   - move the projects' repositories from the user's own account into
;;     that organisation, keeping their history and leaving a redirect
;;     (`my/project-server-move-projects', C-c n p G M).
;;
;;   C-c n p G o   check the server, set up the organisation
;;   C-c n p G M   move the projects into it
;;
;; WHICH SERVERS.  Forgejo (and Gitea, Codeberg: one API), GitLab and
;; GitHub, chosen in 439's `my/project-git-server-type'.  `plain' has
;; no API: this module then does nothing.  The requests go through
;; ghub (Magit's library for the APIs of git forges), not a client of
;; our own.
;;
;; WHERE A REPOSITORY IS MADE.  In the owner its remote names: the
;; part of the address before the repository's name, so that the API
;; makes it exactly where the push will go -- the remote format is the
;; one place the projects' address is set.  The organisation setting
;; (`my/project-server-namespace') is for setting up and moving.
;;
;; THE TOKEN.  The API needs a token of the user's account, which this
;; configuration never stores: Emacs reads it with auth-source, from
;; ~/.authinfo or ~/.authinfo.gpg (or wherever `auth-sources' says),
;; one line:
;;
;;   machine git.example.lan login USER password TOKEN
;;
;; How it gets there is the system's business (a password manager,
;; sops, by hand).  Without it the reports say where to make one and
;; what line to add.  `my/project-server-use-token' off: requests go
;; without one, which reads public data only.
;;
;; RELATION TO OTHER MODULES
;; - 439-project-git.el: its settings (server type, remote format), its
;;   project list and remotes, and two hooks
;;   (`my/project-git-before-push-functions',
;;   `my/project-git-next-steps-functions').  Required.
;; - 000-core.el: the reports (`my/notes-report').
;; - 212-transient.el, via `my/transient-entries'.
;;
;; Docs: ~/.emacs.d/function_helper.org::#project-server

;;; Code:

(require 'subr-x)
(require 'seq)
(require 'url-parse)
(require 'auth-source)

(declare-function ghub-request "ghub")
(defvar ghub-insecure-hosts)

;; The library of the requests, installed when missing, loaded at the
;; first request.
(use-package ghub
  :defer t)

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my/project-server nil
  "The projects' git server through its API: organisation, repositories."
  :tag "Project server (API)"
  :group 'mypks-git)

(defcustom my/project-server-url nil
  "Web address of the git server, as it opens in a browser, or nil.
For example https://git.example.lan or https://gitlab.com.  Not needed
for GitHub.  The API's address is made from it."
  :type '(choice (string :tag "Address, https://...")
                 (const :tag "Not set" nil))
  :group 'my/project-server)

(defcustom my/project-server-user nil
  "The user name of the account on the server, or nil.
The token is looked up under it, and a repository whose owner is this
name is made in the account rather than in an organisation."
  :type '(choice (string :tag "User name")
                 (const :tag "Not set" nil))
  :group 'my/project-server)

(defcustom my/project-server-namespace nil
  "The organisation (GitLab: group) the projects live in, or nil.
Its name is the user's own choice -- on a server shared with family,
each user has one -- and is made by `my/project-server-setup' when it
does not exist.  Nil: the projects live in the user's own account."
  :type '(choice (string :tag "Organisation")
                 (const :tag "The user's own account" nil))
  :group 'my/project-server)

(defcustom my/project-server-use-token t
  "Non-nil: requests carry the account's token, from auth-source.
Needed to make repositories and organisations, and to see private
ones.  Off: requests go without it and read public data only."
  :type 'boolean
  :group 'my/project-server)

;; ============================================================
;; THE SERVER AND THE TOKEN
;; ============================================================

(defun my/project-server--forge ()
  "Return the ghub forge of `my/project-git-server-type', or nil (no API)."
  (pcase my/project-git-server-type
    ('forgejo 'forgejo)
    ('gitlab 'gitlab)
    ('github 'github)
    (_ nil)))

(defun my/project-server--host ()
  "Return the host (with its port) of `my/project-server-url', or nil."
  (if (eq (my/project-server--forge) 'github)
      "github.com"
    (when my/project-server-url
      (let ((url (url-generic-parse-url my/project-server-url)))
        (when (url-host url)
          (if (and (url-portspec url)
                   (not (memq (url-portspec url) '(80 443))))
              (format "%s:%d" (url-host url) (url-portspec url))
            (url-host url)))))))

(defun my/project-server--api-host ()
  "Return the API's address for ghub: host and path, or nil."
  (let ((host (my/project-server--host)))
    (pcase (my/project-server--forge)
      ('github "api.github.com")
      ('forgejo (and host (concat host "/api/v1")))
      ('gitlab (and host (concat host "/api/v4")))
      (_ nil))))

(defun my/project-server--token ()
  "Return the account's token from auth-source, or nil.
Looked up by the server's host and `my/project-server-user'."
  (let* ((host (my/project-server--host))
         (found (and host my/project-server-user
                     (car (auth-source-search :host (car (split-string host ":"))
                                              :user my/project-server-user
                                              :max 1))))
         (secret (plist-get found :secret)))
    (if (functionp secret) (funcall secret) secret)))

(defun my/project-server--token-help ()
  "Return lines saying how to make a token and where to put it."
  (let ((host (or (car (split-string (or (my/project-server--host) "HOST") ":")) "HOST"))
        (user (or my/project-server-user "USER")))
    (append
     (pcase (my/project-server--forge)
       ('forgejo
        (list (format "Make one at %s/user/settings/applications (Generate new token),"
                      (or my/project-server-url "the server"))
              "with access All (public, private, and limited) and these permissions:"
              "organization, repository and user: Read and write; the rest No access."))
       ('gitlab
        (list (format "Make one at %s/-/user_settings/personal_access_tokens,"
                      (or my/project-server-url "https://gitlab.com"))
              "with the scope api."))
       ('github
        (list "Make one at https://github.com/settings/tokens (classic),"
              "with the scope repo.")))
     (list "Then add this line to ~/.authinfo (or ~/.authinfo.gpg), with the token"
           "in place of TOKEN:"
           ""
           (format "    machine %s login %s password TOKEN" host user)
           ""
           "This configuration never stores the token itself."))))

(defun my/project-server--missing ()
  "Return lines naming what the API still needs, or nil."
  (when (my/project-server--forge)
    (delq nil
          (list (unless (my/project-server--api-host)
                  "- the server's web address: C-c n , , -> Tools -> Git -> Project server (API) -> Url")
                (unless my/project-server-user
                  "- the user name on the server: C-c n , , -> Tools -> Git -> Project server (API) -> User")
                (and my/project-server-use-token my/project-server-user
                     (my/project-server--api-host)
                     (not (my/project-server--token))
                     (format "- the token, in ~/.authinfo for %s and %s (C-c n p G o says how)"
                             (car (split-string (my/project-server--host) ":"))
                             my/project-server-user))))))

(defun my/project-server--ready-p ()
  "Non-nil when requests can be made: an API, its address, a user, a token."
  (and (bound-and-true-p my/project-server-mode)
       (my/project-server--forge)
       (null (my/project-server--missing))))

;; ============================================================
;; REQUESTS
;; ============================================================

(defun my/project-server--request (method resource &optional params)
  "Send METHOD RESOURCE with PARAMS to the API; return (STATUS . BODY).
STATUS is 200 on success, the HTTP code of a refusal, or nil when the
server could not be reached (BODY is then the error's text).  Errors
are answers here, never signals: the caller reports them."
  (unless (fboundp 'ghub-request)
    (require 'ghub))
  (let* ((host (my/project-server--api-host))
         (ghub-insecure-hosts
          (if (and my/project-server-url
                   (string-prefix-p "http://" my/project-server-url))
              (cons host (bound-and-true-p ghub-insecure-hosts))
            (bound-and-true-p ghub-insecure-hosts)))
         (token (and my/project-server-use-token (my/project-server--token))))
    (condition-case err
        (cons 200 (ghub-request method resource params
                                :forge (my/project-server--forge)
                                :host host
                                :auth (or token 'none)
                                :username my/project-server-user
                                :silent t))
      (ghub-http-error (cons (nth 1 err) (nth 4 err)))
      (error (cons nil (error-message-string err))))))

(defun my/project-server--describe (answer)
  "Return a line about a refused or failed ANSWER, (STATUS . BODY)."
  (let ((status (car answer))
        (body (cdr answer)))
    (pcase status
      ('nil (format "The server could not be reached: %s" body))
      (401 "The token was refused (401): wrong, expired, or not for this user.")
      (403 "Not allowed (403): the token lacks a permission, or the account may not do this.")
      (404 "Not found (404).")
      (_ (format "The server answered %s%s" status
                 (let ((message (and (listp body) (alist-get 'message body))))
                   (if message (format ": %s" message) "")))))))

(defun my/project-server--path-part (name)
  "Return NAME encoded for a path of the GitLab API (a slash as %2F)."
  (url-hexify-string name))

(defun my/project-server--owner-name (url)
  "Return (OWNER . NAME) of a repository address URL, or nil.
The two last parts of its path, without .git:
ssh://git@host:2222/owner/name.git and git@host:owner/name.git give
\(\"owner\" . \"name\")."
  (when (and url (string-match "\\([^/:]+\\)/\\([^/]+?\\)\\(?:\\.git\\)?/?\\'" url))
    (cons (match-string 1 url) (match-string 2 url))))

;; ============================================================
;; WHAT THE SERVERS CALL THINGS
;; ============================================================

(defun my/project-server--user-check ()
  "Ask the server who the token belongs to; return (STATUS . BODY)."
  (my/project-server--request "GET" "/user"))

(defun my/project-server--namespace-exists (namespace)
  "Return the answer about NAMESPACE (organisation or group), (STATUS . BODY)."
  (pcase (my/project-server--forge)
    ('gitlab (my/project-server--request
              "GET" (concat "/groups/" (my/project-server--path-part namespace))))
    (_ (my/project-server--request "GET" (concat "/orgs/" namespace)))))

(defun my/project-server--namespace-create (namespace)
  "Make the organisation (GitLab: group) NAMESPACE, private; return the answer."
  (pcase (my/project-server--forge)
    ('forgejo (my/project-server--request
               "POST" "/orgs" `((username . ,namespace) (visibility . "private"))))
    ('gitlab (my/project-server--request
              "POST" "/groups" `((name . ,namespace) (path . ,namespace)
                                  (visibility . "private"))))
    (_ (cons 'impossible nil))))

(defun my/project-server--repository-exists (owner name)
  "Return the answer about the repository OWNER/NAME, (STATUS . BODY)."
  (pcase (my/project-server--forge)
    ('gitlab (my/project-server--request
              "GET" (concat "/projects/"
                            (my/project-server--path-part (concat owner "/" name)))))
    (_ (my/project-server--request "GET" (format "/repos/%s/%s" owner name)))))

(defun my/project-server--repository-create (owner name)
  "Make the private, empty repository OWNER/NAME; return the answer.
In the user's account when OWNER is `my/project-server-user', in the
organisation (GitLab: group) OWNER otherwise."
  (let ((own (equal owner my/project-server-user)))
    (pcase (my/project-server--forge)
      ('gitlab
       (if own
           (my/project-server--request
            "POST" "/projects" `((name . ,name) (path . ,name) (visibility . "private")))
         (let ((group (my/project-server--namespace-exists owner)))
           (if (not (eq (car group) 200))
               group
             (my/project-server--request
              "POST" "/projects" `((name . ,name) (path . ,name) (visibility . "private")
                                   (namespace_id . ,(alist-get 'id (cdr group)))))))))
      (_ (my/project-server--request
          "POST" (if own "/user/repos" (format "/orgs/%s/repos" owner))
          `((name . ,name) (private . t)))))))

(defun my/project-server--repository-transfer (owner name new-owner)
  "Move the repository OWNER/NAME to NEW-OWNER; return the answer."
  (pcase (my/project-server--forge)
    ('gitlab (my/project-server--request
              "PUT" (concat "/projects/"
                            (my/project-server--path-part (concat owner "/" name))
                            "/transfer")
              `((namespace . ,new-owner))))
    (_ (my/project-server--request
        "POST" (format "/repos/%s/%s/transfer" owner name)
        `((new_owner . ,new-owner))))))

;; ============================================================
;; A PROJECT'S REPOSITORY, BEFORE ITS FIRST PUSH
;; ============================================================

(defun my/project-server-ensure-repository (slug)
  "Make project SLUG's repository on the server when it is not there.
For `my/project-git-before-push-functions': returns nil when the push
may go ahead, or lines saying why not.  Does nothing (nil) without an
API ready (`my/project-server--ready-p') or a remote format: the push
then goes as before, made by push-to-create or failing on its own."
  (when (and (my/project-server--ready-p) my/project-git-remote-format)
    (let* ((url (ignore-errors (my/project-git-remote-url slug)))
           (owner-name (my/project-server--owner-name url)))
      (when owner-name
        (let* ((owner (car owner-name))
               (name (cdr owner-name))
               (exists (my/project-server--repository-exists owner name)))
          (cond
           ((eq (car exists) 200) nil)
           ((not (eql (car exists) 404))
            (list (format "Asking whether %s/%s exists: %s"
                          owner name (my/project-server--describe exists))))
           (t
            (let ((made (my/project-server--repository-create owner name)))
              (unless (memq (car made) '(200 201))
                (list (format "Making %s/%s: %s" owner name
                              (my/project-server--describe made))))))))))))

;; ============================================================
;; THE CONNECTION AND THE ORGANISATION
;; ============================================================

(defun my/project-server--report (kind title lines)
  "Report of KIND with TITLE and LINES, through 439's reports."
  (my/project-git-report kind title lines))

;;;###autoload
(defun my/project-server-setup (&optional interactive)
  "Check the server and set up the organisation the projects live in.

In order, each said in the report: what the settings still lack; the
connection and the token (whose account it is); the organisation
`my/project-server-namespace', asked for when INTERACTIVE -- used when
it exists, made (after a yes) when it does not, where the server
allows that.  Then, when the remote format names another owner, the
new format is offered, and moving the projects there is
\\[my/project-server-move-projects].

INTERACTIVE is non-nil when called as a command (M-x, a key, a menu):
an argument rather than `called-interactively-p', which answers nil
for a command run from a transient menu."
  (interactive (list t))
  (catch 'done
    (unless (my/project-server--forge)
      (my/project-server--report
       'refused "Project server: no API for this kind of server"
       (list (format "Server type: %s.  Forgejo, GitLab and GitHub have an API;"
                     (or my/project-git-server-type "not chosen"))
             "a plain git server has none: make its repositories by hand"
             "(C-c n p G n says how)."))
      (throw 'done nil))
    (let ((missing (delq nil (list (unless (my/project-server--api-host)
                                     "- the server's web address: Url")
                                   (unless my/project-server-user
                                     "- the user name on the server: User")))))
      (when missing
        (my/project-server--report
         'refused "Project server: settings missing"
         (append (list "C-c n , , -> Tools -> Git -> Project server (API):")
                 missing))
        (throw 'done nil)))
    (when (and my/project-server-use-token (not (my/project-server--token)))
      (my/project-server--report
       'refused "Project server: no token for the API"
       (my/project-server--token-help))
      (throw 'done nil))
    (let ((who (my/project-server--user-check)))
      (unless (eq (car who) 200)
        (my/project-server--report
         'failed "Project server: the connection failed"
         (append (list (my/project-server--describe who) "")
                 (when (memql (car who) '(401 403))
                   (my/project-server--token-help))))
        (throw 'done nil))
      (let* ((login (or (alist-get 'login (cdr who)) (alist-get 'username (cdr who))))
             (namespace (if interactive
                            (let ((answer (read-string
                                           (format "Organisation for the projects (empty: your own account %s): "
                                                   login)
                                           my/project-server-namespace)))
                              (if (string-empty-p answer) nil answer))
                          my/project-server-namespace))
             (lines (list (format "Connected to %s as %s." (my/project-server--host) login))))
        (unless (equal login my/project-server-user)
          (setq lines (append lines (list (format "The token is %s's, the setting User says %s."
                                                  login my/project-server-user)))))
        (when namespace
          (let ((exists (my/project-server--namespace-exists namespace)))
            (cond
             ((eq (car exists) 200)
              (setq lines (append lines (list (format "Organisation %s: exists, used." namespace)))))
             ((not (eql (car exists) 404))
              (my/project-server--report
               'failed "Project server: the organisation could not be checked"
               (append lines (list (my/project-server--describe exists))))
              (throw 'done nil))
             ((not (and interactive
                        (y-or-n-p (format "Organisation %s does not exist on %s.  Make it here? "
                                          namespace (my/project-server--host)))))
              (my/project-server--report
               'refused (format "Project server: organisation %s not made" namespace)
               (append lines (list (format "%s does not exist.  Make it here (C-c n p G o, yes)," namespace)
                                   "or on the server's web page, then C-c n p G o again.")))
              (throw 'done nil))
             (t
              (let ((made (my/project-server--namespace-create namespace)))
                (cond
                 ((eq (car made) 'impossible)
                  (my/project-server--report
                   'refused (format "Project server: make %s on the web" namespace)
                   (append lines
                           (list "GitHub makes organisations only on its web page:"
                                 "https://github.com/account/organizations/new"
                                 "Then C-c n p G o again.")))
                  (throw 'done nil))
                 ((not (memq (car made) '(200 201)))
                  (my/project-server--report
                   'failed (format "Project server: organisation %s not made" namespace)
                   (append lines (list (my/project-server--describe made)
                                       "Make it on the server's web page, then C-c n p G o again.")))
                  (throw 'done nil))
                 (t
                  (setq lines (append lines (list (format "Organisation %s: made, private." namespace)))))))))))
        (when interactive
          (customize-save-variable 'my/project-server-namespace namespace))
        (let* ((owner (or namespace login))
               (format-now my/project-git-remote-format)
               (format-new (and format-now
                                (my/project-server--format-for-owner format-now owner))))
          (when (and format-new (not (equal format-new format-now))
                     interactive
                     (y-or-n-p (format "Remote format becomes %s.  Save? " format-new)))
            (customize-save-variable 'my/project-git-remote-format format-new)
            (setq lines (append lines (list (format "Remote format: %s" format-new)))))
          (setq lines (append lines
                              (list ""
                                    (format "New projects go to %s." owner)
                                    "Projects whose repositories are elsewhere on this server:"
                                    "C-c n p G M moves them here, history and all."))))
        (my/project-server--report 'done "Project server: ready" lines)
        t))))

(defun my/project-server--format-for-owner (format owner)
  "Return the remote FORMAT with the owner before %s set to OWNER."
  (if (string-match "\\([/:]\\)\\([^/:]+\\)\\(/%s\\(?:\\.git\\)?/?\\)\\'" format)
      (replace-match (concat "\\1" owner "\\3") t nil format)
    format))

;; ============================================================
;; MOVING THE PROJECTS INTO THE ORGANISATION
;; ============================================================

(defun my/project-server--move-plan ()
  "Return the projects whose repository is not in the organisation.
A list of (SLUG OWNER NAME): their remote's owner differs from
`my/project-server-namespace'."
  (delq nil
        (mapcar
         (lambda (slug)
           (let* ((url (my/project-git-project-remote slug))
                  (owner-name (my/project-server--owner-name url)))
             (when (and owner-name
                        (not (equal (car owner-name) my/project-server-namespace)))
               (list slug (car owner-name) (cdr owner-name)))))
         (my/project-git-projects))))

;;;###autoload
(defun my/project-server-move-projects (&optional interactive)
  "Move the projects' repositories into the organisation, on the server.

Each project whose remote names another owner than
`my/project-server-namespace' is moved there by the server (a transfer:
history kept, the old address redirected).  The list is shown and
asked about first.  Afterwards the remote format is set to the
organisation, and \\[my/project-git-set-remote-all] points the projects'
remotes at the new addresses (it lists them and asks again).  One
report of what moved and what did not.

INTERACTIVE is non-nil when called as a command: then it asks; from
Lisp nothing is moved without it."
  (interactive (list t))
  (unless (my/project-server--ready-p)
    (user-error "The project server is not set up: C-c n p G o"))
  (unless my/project-server-namespace
    (user-error "No organisation set: C-c n p G o"))
  (when (my/project-git-local-p)
    (user-error "Projects are kept on this machine: nothing goes to a server"))
  (let ((plan (my/project-server--move-plan)))
    (cond
     ((null plan)
      (my/project-server--report
       'done (format "Projects: all in %s already" my/project-server-namespace) nil))
     ((not (and interactive
                (y-or-n-p (format "Move %d repositories to %s (%s)? "
                                  (length plan) my/project-server-namespace
                                  (mapconcat (lambda (p) (format "%s/%s" (nth 1 p) (nth 2 p)))
                                             plan ", ")))))
      (message "Nothing moved"))
     (t
      (let (moved failed)
        (dolist (item plan)
          (pcase-let ((`(,slug ,owner ,name) item))
            (let ((answer (my/project-server--repository-transfer
                           owner name my/project-server-namespace)))
              (if (memq (car answer) '(200 201 202))
                  (push (format "  %s: %s/%s -> %s/%s" slug owner name
                                my/project-server-namespace name)
                        moved)
                (push (format "  %s: %s/%s not moved: %s" slug owner name
                              (my/project-server--describe answer))
                      failed)))))
        (when moved
          (let ((format-new (and my/project-git-remote-format
                                 (my/project-server--format-for-owner
                                  my/project-git-remote-format my/project-server-namespace))))
            (when (and format-new (not (equal format-new my/project-git-remote-format)))
              (customize-save-variable 'my/project-git-remote-format format-new))))
        (my/project-server--report
         (if failed 'failed 'done)
         (format "Projects moved to %s" my/project-server-namespace)
         (append (when moved (cons "Moved (the old addresses redirect):" (nreverse moved)))
                 (when failed (cons "Not moved:" (nreverse failed)))
                 (list ""
                       (format "Remote format: %s" my/project-git-remote-format)
                       "Next: the projects' remotes are pointed at the new addresses"
                       "(C-c n p G R, which lists them and asks)."
                       "On every other machine: C-c n p G R there too.")))
        (when (and moved interactive)
          (my/project-git-set-remote-all))
        (list :moved (length moved) :failed (length failed)))))))

;; ============================================================
;; WHAT THE NEXT STEPS SAY
;; ============================================================

(defun my/project-server--next-steps ()
  "Lines for 439's next steps: what the API needs and has."
  (when (and (bound-and-true-p my/project-server-mode) (my/project-server--forge))
    (let ((missing (my/project-server--missing)))
      (append
       (list "" "Through the server's API (C-c n p G o checks and sets it up):")
       (if missing
           (cons "Still to set:" missing)
         (list (format "  %s as %s, organisation %s; repositories made before"
                       (my/project-server--host) my/project-server-user
                       (or my/project-server-namespace "none (own account)"))
               "  the first push, so push-to-create is not needed."))))))

;; ============================================================
;; MENU
;; ============================================================

(defconst my/project-server--menu-entries
  '((append my/project-git-menu "n" ("o" "Server: check, organisation" my/project-server-setup))
    (append my/project-git-menu "o" ("M" "Move projects into it" my/project-server-move-projects)))
  "Menu entries of this module, for `my/transient-entries'.")

;; ============================================================
;; ON AND OFF
;; ============================================================

(define-minor-mode my/project-server-mode
  "The projects' git server through its API.
On: a project's repository is made on the server before its first
push, and C-c n p G has o (check, organisation) and M (move).  Off:
the pushes go as before, made by push-to-create or failing; the
commands remain for M-x.  Customize saves the position in this
machine's settings."
  :global t
  :init-value t
  :group 'my/project-server
  (if my/project-server-mode
      (progn
        (add-hook 'my/project-git-before-push-functions #'my/project-server-ensure-repository)
        (add-hook 'my/project-git-next-steps-functions #'my/project-server--next-steps t))
    (remove-hook 'my/project-git-before-push-functions #'my/project-server-ensure-repository)
    (remove-hook 'my/project-git-next-steps-functions #'my/project-server--next-steps))
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/project-server-mode my/project-server--menu-entries))))

(my/project-server-mode (if my/project-server-mode 1 -1))

(provide '441-project-server)
;;; 441-project-server.el ends here
