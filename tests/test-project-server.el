;;; test-project-server.el --- ERT tests for the API of the projects' git server -*- lexical-binding: t; -*-

;; Tests: 441-project-server

;;; Commentary:

;; 441-project-server.el makes a project's repository on the server
;; before its first push, sets up the organisation the projects live in
;; and moves their repositories there, through the server's API (ghub).
;; No network: `ghub-request' is stood in for by a server of a few
;; answers that records every request, so the tests see the method, the
;; path and the data each kind of server is sent.  The token comes from
;; a temporary authinfo file.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-project-server.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "207-git" "428-writing-projects" "439-project-git" "441-project-server")

(unless (get 'ghub-http-error 'error-conditions)
  (define-error 'ghub-error "Ghub/Url Error" 'error)
  (define-error 'ghub-http-error "HTTP Error" 'ghub-error))

;; ============================================================
;; FIXTURE
;; ============================================================

(defvar my/ps-test--requests nil
  "Requests the stand-in server received, oldest first: (METHOD RESOURCE PARAMS AUTH HOST).")

(defmacro my/ps-test--with-server (answers &rest body)
  "Run BODY against a stand-in server answering from ANSWERS.
ANSWERS is a list of ((METHOD . RESOURCE) STATUS BODY); a request not
in it is answered 404.  Settings: Forgejo at https://git.example.lan,
user anna, token from a temporary authinfo file.  Reports recorded in
`reports' as (KIND TITLE LINES)."
  (declare (indent 1))
  `(let* ((authinfo (make-temp-file "mypks-authinfo"))
          (auth-sources (list authinfo))
          (auth-source-do-cache nil)
          (my/project-server-mode t)
          (my/project-git-server-type 'forgejo)
          (my/project-git-sync 'server)
          (my/project-git-remote-format "ssh://git@git.example.lan:2222/anna/%s.git")
          (my/project-server-url "https://git.example.lan")
          (my/project-server-user "anna")
          (my/project-server-namespace nil)
          (my/project-server-use-token t)
          (my/ps-test--requests nil)
          (reports nil)
          (answers ,answers))
     (with-temp-file authinfo
       (insert "machine git.example.lan login anna password secret-token\n"))
     (unwind-protect
         (cl-letf (((symbol-function 'ghub-request)
                    (lambda (method resource &optional params &rest keys)
                      (setq my/ps-test--requests
                            (append my/ps-test--requests
                                    (list (list method resource params
                                                (plist-get keys :auth)
                                                (plist-get keys :host)))))
                      (let ((answer (cdr (assoc (cons method resource) answers))))
                        (if (and answer (memq (car answer) '(200 201 202)))
                            (cadr answer)
                          (signal 'ghub-http-error
                                  (list (or (car answer) 404) "Error" resource
                                        (cadr answer)))))))
                   ((symbol-function 'my/project-git-report)
                    (lambda (kind title lines) (push (list kind title lines) reports)))
                   ((symbol-function 'customize-save-variable)
                    (lambda (symbol value &rest _) (set symbol value))))
           ,@body)
       (delete-file authinfo))))

(defun my/ps-test--paths ()
  "The method and resource of every request, oldest first."
  (mapcar (lambda (r) (cons (nth 0 r) (nth 1 r))) my/ps-test--requests))

;; ============================================================
;; ADDRESSES AND THE TOKEN
;; ============================================================

(ert-deftest my/ps-test-owner-and-name-of-an-address ()
  "The owner and the name of a repository, from each form of address."
  (dolist (case '(("ssh://git@git.example.lan:2222/anna/essay.git" "anna" . "essay")
                  ("git@github.com:anna/essay.git" "anna" . "essay")
                  ("https://gitlab.com/group/essay" "group" . "essay")
                  ("ssh://git@host/emacs-projects/essay.git/" "emacs-projects" . "essay")))
    (should (equal (my/project-server--owner-name (car case)) (cdr case))))
  (should-not (my/project-server--owner-name nil)))

(ert-deftest my/ps-test-api-address-per-server ()
  "The API's address is made from the web address, per kind of server."
  (let ((my/project-server-url "https://git.example.lan:3000/"))
    (let ((my/project-git-server-type 'forgejo))
      (should (equal (my/project-server--api-host) "git.example.lan:3000/api/v1")))
    (let ((my/project-git-server-type 'gitlab))
      (should (equal (my/project-server--api-host) "git.example.lan:3000/api/v4")))
    (let ((my/project-git-server-type 'github))
      (should (equal (my/project-server--api-host) "api.github.com")))
    (let ((my/project-git-server-type 'plain))
      (should-not (my/project-server--api-host)))))

(ert-deftest my/ps-test-token-from-authinfo ()
  "The token is read from auth-source by host and user; requests carry
it; without it (or with the setting off) they say what is missing."
  (my/ps-test--with-server '((("GET" . "/user") 200 ((login . "anna"))))
    (should (equal (my/project-server--token) "secret-token"))
    (should (my/project-server--ready-p))
    (my/project-server--user-check)
    (should (equal (nth 3 (car my/ps-test--requests)) "secret-token"))
    (should (equal (nth 4 (car my/ps-test--requests)) "git.example.lan/api/v1"))
    (let ((my/project-server-user "bob"))
      (should-not (my/project-server--token))
      (should (seq-some (lambda (l) (string-search "the token" l))
                        (my/project-server--missing))))
    (let ((my/project-server-use-token nil))
      (setq my/ps-test--requests nil)
      (my/project-server--user-check)
      (should (eq (nth 3 (car my/ps-test--requests)) 'none)))))

;; ============================================================
;; A PROJECT'S REPOSITORY BEFORE ITS FIRST PUSH
;; ============================================================

(ert-deftest my/ps-test-ensure-makes-missing-repository ()
  "A repository not on the server is made, private, where the remote
says: in the user's account, or in an organisation; one that is there
is left alone."
  (my/ps-test--with-server '((("POST" . "/user/repos") 201 ((name . "essay")))
                             (("POST" . "/orgs/emacs-projects/repos") 201 ((name . "essay")))
                             (("GET" . "/repos/anna/book") 200 ((name . "book"))))
    (cl-letf (((symbol-function 'my/project-git-remote-url)
               (lambda (slug) (format my/project-git-remote-format slug))))
      (should (null (my/project-server-ensure-repository "essay")))
      (should (equal (my/ps-test--paths) '(("GET" . "/repos/anna/essay")
                                           ("POST" . "/user/repos"))))
      (should (equal (nth 2 (nth 1 my/ps-test--requests)) '((name . "essay") (private . t))))
      (setq my/ps-test--requests nil)
      (should (null (my/project-server-ensure-repository "book")))
      (should (equal (my/ps-test--paths) '(("GET" . "/repos/anna/book"))))
      (setq my/ps-test--requests nil
            my/project-git-remote-format "ssh://git@git.example.lan:2222/emacs-projects/%s.git")
      (should (null (my/project-server-ensure-repository "essay")))
      (should (equal (cadr (my/ps-test--paths)) '("POST" . "/orgs/emacs-projects/repos"))))))

(ert-deftest my/ps-test-ensure-says-why-not ()
  "A refused creation is a line for the report, and stops the push."
  (my/ps-test--with-server '((("POST" . "/user/repos") 403 ((message . "token lacks scope"))))
    (cl-letf (((symbol-function 'my/project-git-remote-url)
               (lambda (slug) (format my/project-git-remote-format slug))))
      (let ((lines (my/project-server-ensure-repository "essay")))
        (should (= (length lines) 1))
        (should (string-match-p "Making anna/essay: Not allowed (403)" (car lines)))))))

(ert-deftest my/ps-test-ensure-gitlab-and-github ()
  "GitLab: the group's id, then the project; GitHub: the organisation's
repositories."
  (my/ps-test--with-server '((("GET" . "/groups/team") 200 ((id . 42)))
                             (("POST" . "/projects") 201 ((id . 7))))
    (cl-letf (((symbol-function 'my/project-git-remote-url)
               (lambda (slug) (format my/project-git-remote-format slug))))
      (let ((my/project-git-server-type 'gitlab)
            (my/project-server-url "https://gitlab.example.lan")
            (my/project-git-remote-format "git@gitlab.example.lan:team/%s.git"))
        (with-temp-file (car auth-sources)
          (insert "machine gitlab.example.lan login anna password t2\n"))
        (should (null (my/project-server-ensure-repository "essay")))
        (should (equal (my/ps-test--paths) '(("GET" . "/projects/team%2Fessay")
                                             ("GET" . "/groups/team")
                                             ("POST" . "/projects"))))
        (should (equal (alist-get 'namespace_id (nth 2 (nth 2 my/ps-test--requests))) 42)))))
  (my/ps-test--with-server '((("POST" . "/orgs/team/repos") 201 nil))
    (cl-letf (((symbol-function 'my/project-git-remote-url)
               (lambda (slug) (format my/project-git-remote-format slug))))
      (let ((my/project-git-server-type 'github)
            (my/project-git-remote-format "git@github.com:team/%s.git"))
        (with-temp-file (car auth-sources)
          (insert "machine github.com login anna password t3\n"))
        (should (null (my/project-server-ensure-repository "essay")))
        (should (equal (my/ps-test--paths) '(("GET" . "/repos/team/essay")
                                             ("POST" . "/orgs/team/repos"))))))))

(ert-deftest my/ps-test-nothing-without-api ()
  "Plain git, the module off, or settings missing: no request, the push
goes as before."
  (my/ps-test--with-server nil
    (dolist (setup (list (lambda () (setq my/project-git-server-type 'plain))
                         (lambda () (setq my/project-server-mode nil))
                         (lambda () (setq my/project-server-user nil))))
      (let ((my/project-git-server-type 'forgejo)
            (my/project-server-mode t)
            (my/project-server-user "anna"))
        (funcall setup)
        (should (null (my/project-server-ensure-repository "essay")))))
    (should (null my/ps-test--requests))))

;; ============================================================
;; THE ORGANISATION AND MOVING THE PROJECTS
;; ============================================================

(ert-deftest my/ps-test-setup-uses-or-makes-organisation ()
  "Setup: the connection is checked, an existing organisation used, a
missing one made after a yes (Forgejo), and the remote format offered
with it."
  (my/ps-test--with-server '((("GET" . "/user") 200 ((login . "anna")))
                             (("GET" . "/orgs/emacs-projects") 200 ((username . "emacs-projects"))))
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "emacs-projects"))
              ((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
      (should (my/project-server-setup t))
      (should (equal my/project-server-namespace "emacs-projects"))
      (should (equal my/project-git-remote-format
                     "ssh://git@git.example.lan:2222/emacs-projects/%s.git"))
      (should (eq (car (car reports)) 'done))
      (should (member "Organisation emacs-projects: exists, used." (nth 2 (car reports))))))
  (my/ps-test--with-server '((("GET" . "/user") 200 ((login . "anna")))
                             (("POST" . "/orgs") 201 ((username . "emacs-projects"))))
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "emacs-projects"))
              ((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
      (should (my/project-server-setup t))
      (should (member '("POST" . "/orgs") (my/ps-test--paths)))
      (should (equal (nth 2 (assoc "POST" my/ps-test--requests))
                     '((username . "emacs-projects") (visibility . "private")))))))

(ert-deftest my/ps-test-setup-says-what-is-wrong ()
  "No token: REFUSED with the line for authinfo; a refused token:
FAILED; GitHub cannot make an organisation: REFUSED with its page."
  (my/ps-test--with-server '((("GET" . "/user") 401 nil))
    (with-temp-file (car auth-sources) (insert ""))
    (should-not (my/project-server-setup))
    (pcase-let ((`(,kind ,_ ,lines) (car reports)))
      (should (eq kind 'refused))
      (should (member "    machine git.example.lan login anna password TOKEN" lines))))
  (my/ps-test--with-server '((("GET" . "/user") 401 nil))
    (should-not (my/project-server-setup))
    (should (eq (car (car reports)) 'failed))
    (should (string-match-p "401" (car (nth 2 (car reports))))))
  (my/ps-test--with-server '((("GET" . "/user") 200 ((login . "anna"))))
    (let ((my/project-git-server-type 'github))
      (with-temp-file (car auth-sources)
        (insert "machine github.com login anna password t3\n"))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "team"))
                ((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
        (should-not (my/project-server-setup t))
        (should (seq-some (lambda (l) (string-search "github.com/account/organizations/new" l))
                          (nth 2 (car reports))))))))

(ert-deftest my/ps-test-format-for-owner ()
  "The owner before %s is replaced, in each form of address."
  (should (equal (my/project-server--format-for-owner
                  "ssh://git@git.example.lan:2222/anna/%s.git" "emacs-projects")
                 "ssh://git@git.example.lan:2222/emacs-projects/%s.git"))
  (should (equal (my/project-server--format-for-owner "git@github.com:anna/%s.git" "team")
                 "git@github.com:team/%s.git")))

(ert-deftest my/ps-test-move-projects ()
  "The projects whose remote names another owner are moved into the
organisation after a yes; then the remote format follows it, and the
remotes are re-pointed.  One already there is left alone."
  (my/ps-test--with-server '((("POST" . "/repos/anna/essay/transfer") 202 nil))
    (let ((my/project-server-namespace "emacs-projects")
          (repointed nil))
      (cl-letf (((symbol-function 'my/project-git-projects) (lambda () '("essay" "book")))
                ((symbol-function 'my/project-git-project-remote)
                 (lambda (slug)
                   (pcase slug
                     ("essay" "ssh://git@git.example.lan:2222/anna/essay.git")
                     ("book" "ssh://git@git.example.lan:2222/emacs-projects/book.git"))))
                ((symbol-function 'y-or-n-p) (lambda (&rest _) t))
                ((symbol-function 'my/project-git-set-remote-all)
                 (lambda () (setq repointed t))))
        (should (equal (my/project-server-move-projects t) '(:moved 1 :failed 0)))
        (should (equal (my/ps-test--paths) '(("POST" . "/repos/anna/essay/transfer"))))
        (should (equal (nth 2 (car my/ps-test--requests)) '((new_owner . "emacs-projects"))))
        (should (equal my/project-git-remote-format
                       "ssh://git@git.example.lan:2222/emacs-projects/%s.git"))
        (should repointed)
        (should (eq (car (car reports)) 'done))))))

(ert-deftest my/ps-test-move-refused-when-local ()
  "With the projects kept on this machine nothing is moved."
  (my/ps-test--with-server nil
    (let ((my/project-git-sync 'local)
          (my/project-server-namespace "emacs-projects"))
      (should-error (my/project-server-move-projects t) :type 'user-error)
      (should (null my/ps-test--requests)))))

;; ============================================================
;; THE TOKEN STAYS WHERE IT IS (SAFETY.org 3.6)
;; ============================================================

(ert-deftest my/ps-test-token-never-shown-or-saved ()
  "The token goes in the request's auth only: never in a report, in
*Messages*, or in a saved setting -- after a setup that succeeds and
after one the server refuses.  A server change waits for a yes: no
organisation made and nothing moved on a no."
  (dolist (status '(200 401))
    (my/ps-test--with-server `((("GET" . "/user") ,status ((login . "anna"))))
      (let ((saved nil))
        (with-current-buffer (messages-buffer)
          (let ((inhibit-read-only t)) (erase-buffer)))
        (cl-letf (((symbol-function 'customize-save-variable)
                   (lambda (symbol value &rest _) (push (cons symbol value) saved) (set symbol value)))
                  ((symbol-function 'read-string) (lambda (&rest _) "emacs-projects"))
                  ((symbol-function 'y-or-n-p) (lambda (&rest _) nil)))
          (my/project-server-setup t))
        (should reports)
        (should-not (string-search "secret-token" (format "%S" reports)))
        (should-not (string-search "secret-token" (format "%S" saved)))
        (should-not (string-search "secret-token"
                                   (with-current-buffer (messages-buffer) (buffer-string))))
        (should-not (assoc "POST" my/ps-test--requests))))))

;; ============================================================
;; THE PROJECTS MISSING HERE (real git, file:// repositories)
;; ============================================================

(defun my/ps-test--git (dir &rest args)
  "Run git ARGS in DIR; return its output, or signal on failure."
  (with-temp-buffer
    (let ((default-directory (file-name-as-directory dir)))
      (unless (eq 0 (apply #'call-process "git" nil t nil args))
        (error "git %s: %s" (string-join args " ") (buffer-string))))
    (string-trim (buffer-string))))

(defun my/ps-test--server-repo (server name files)
  "Make the bare repository SERVER/team/NAME.git holding FILES, ((PATH . TEXT) ...)."
  (let ((bare (expand-file-name (concat "team/" name ".git") server))
        (work (make-temp-file "mypks-ps-work" t)))
    (make-directory bare t)
    (my/ps-test--git bare "init" "--quiet" "--bare" "-b" "main")
    (when files
      (my/ps-test--git work "init" "--quiet" "-b" "main")
      (dolist (file files)
        (with-temp-file (expand-file-name (car file) work) (insert (cdr file))))
      (my/ps-test--git work "add" "-A")
      (my/ps-test--git work "-c" "user.name=T" "-c" "user.email=t@example.invalid"
                       "commit" "--quiet" "-m" "start")
      (my/ps-test--git work "push" "--quiet" bare "main"))
    (delete-directory work t)))

(defun my/ps-test--hub (slug)
  "Text of the hub of project SLUG."
  (format "#+title: %s\n#+category: %s\n#+project_slug: %s\n" slug slug slug))

(defmacro my/ps-test--with-clones (repos &rest body)
  "Run BODY with an organisation `team' listing REPOS through the API.
Binds `root', `projects', `server'; the remote format points at
SERVER/team over file://, Sync is `server'."
  (declare (indent 1))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-ps-" t)))
          (projects (file-name-as-directory (expand-file-name "projects" root)))
          (server (expand-file-name "server" root)))
     (make-directory projects t)
     (unwind-protect
         (my/ps-test--with-server
             (list (list (cons "GET" "/orgs/team/repos") 200
                         (mapcar (lambda (name) (list (cons 'name name))) ,repos)))
           (let ((my/writing-projects-directory projects)
                 (my/project-git-remote-format (concat "file://" server "/team/%s.git"))
                 (my/project-server-ignored-repositories nil)
                 (inhibit-message t))
             (cl-letf (((symbol-function 'my/auto-commit-kept-folders) (lambda () nil)))
               ,@body)))
       (delete-directory root t))))

(ert-deftest my/ps-test-clone-missing-projects ()
  "A missing project is cloned into the folder of its hub's slug, Polish
letters and all; one without a hub is not kept; one already here, or
forgotten here, is not cloned."
  (my/ps-test--with-clones '("zazolc-gesla-jazn" "dotfiles" "book" "old")
    (my/ps-test--server-repo server "zazolc-gesla-jazn"
                             `(("zażółć-gęślą-jaźń.org" . ,(my/ps-test--hub "zażółć-gęślą-jaźń"))
                               ("chapter.org" . "Text.\n")))
    (my/ps-test--server-repo server "dotfiles" '(("init.el" . ";; not a project\n")))
    (my/ps-test--server-repo server "old" `(("old.org" . ,(my/ps-test--hub "old"))))
    ;; book is here already.
    (make-directory (expand-file-name "book" projects))
    (with-temp-file (expand-file-name "book/book.org" projects) (insert (my/ps-test--hub "book")))
    (setq my/project-server-ignored-repositories '("old"))
    (let ((result (my/project-server-clone-missing t)))
      (should (equal (length (plist-get result :done)) 1))
      (should (file-exists-p (expand-file-name "zażółć-gęślą-jaźń/chapter.org" projects)))
      (should (equal (my/ps-test--git (expand-file-name "zażółć-gęślą-jaźń" projects)
                                      "remote" "get-url" "origin")
                     (format my/project-git-remote-format "zazolc-gesla-jazn")))
      (should (string-match-p "^dotfiles: no hub" (car (plist-get result :skipped))))
      (should-not (file-exists-p (expand-file-name "old" projects)))
      ;; Only the projects, no hidden clone left behind.
      (should (equal (sort (seq-remove (lambda (f) (member f '("." "..")))
                                       (directory-files projects))
                           #'string<)
                     (sort (list "book" "zażółć-gęślą-jaźń") #'string<)))
      (should (eq (car (car reports)) 'done)))
    ;; A second run: nothing to clone, no report.
    (setq reports nil)
    (let ((result (my/project-server-clone-missing t)))
      (should (null (plist-get result :done)))
      (should (equal (length (plist-get result :skipped)) 1)))))

(ert-deftest my/ps-test-clone-keeps-a-taken-folder ()
  "A folder of the slug that is not this project's repository stays as
it is; the clone is not kept, and the report names the folder."
  (my/ps-test--with-clones '("essay-two")
    (my/ps-test--server-repo server "essay-two" `(("essay.org" . ,(my/ps-test--hub "essay"))))
    ;; A folder named essay, without a hub: no project, but taken.
    (make-directory (expand-file-name "essay" projects))
    (with-temp-file (expand-file-name "essay/mine.txt" projects) (insert "mine"))
    (let ((result (my/project-server-clone-missing t)))
      (should (null (plist-get result :done)))
      (should (string-match-p "the folder .*essay is taken" (car (plist-get result :skipped))))
      (should (equal (directory-files (expand-file-name "essay" projects) nil "^[^.]")
                     '("mine.txt"))))))

(ert-deftest my/ps-test-clone-refused-from-the-notes-owner ()
  "Never cloned from the user's own account, nor from an owner a
repository of the notes or the configuration goes to: refused and said."
  (my/ps-test--with-clones '("notes")
    (let ((my/project-git-remote-format (concat "file://" server "/anna/%s.git")))
      (should (eq (my/project-server-clone-missing t) 'refused))
      (should (string-match-p "your own account" (car (nth 2 (car reports))))))
    (let* ((notes (expand-file-name "notes" root)))
      (make-directory notes)
      (my/ps-test--git notes "init" "--quiet")
      (my/ps-test--git notes "remote" "add" "origin" (concat "file://" server "/team/notes.git"))
      (cl-letf (((symbol-function 'my/auto-commit-kept-folders) (lambda () (list notes))))
        (should (eq (my/project-server-clone-missing t) 'refused))
        (should (member (format "  %s" (abbreviate-file-name notes)) (nth 2 (car reports))))))
    (should (null (seq-remove (lambda (f) (member f '("." ".."))) (directory-files projects))))))

(ert-deftest my/ps-test-clone-at-start-is-quiet ()
  "At start-up: an unreachable server or a machine not set up gives no
report and asks nothing; by hand the failure is reported."
  (my/ps-test--with-clones nil
    (setq answers (list (list (cons "GET" "/orgs/team/repos") 502 nil)))
    (should (eq (my/project-server-clone-missing) 'unreachable))
    (should (null reports))
    (should (eq (my/project-server-clone-missing t) 'unreachable))
    (should (eq (car (car reports)) 'failed))
    (setq reports nil)
    (let ((my/project-git-sync 'local))
      (should (eq (my/project-server-clone-missing) 'not-ready))
      (should-error (my/project-server-clone-missing t) :type 'user-error))
    (should (null reports))))

(ert-deftest my/ps-test-forget-deletes-nothing ()
  "Forgetting a project here: its name is ignored when cloning, its
folder and the server's repository stay, and the report says where."
  (my/ps-test--with-clones '("essay")
    (my/ps-test--server-repo server "essay" `(("essay.org" . ,(my/ps-test--hub "essay"))))
    (my/project-server-clone-missing t)
    (setq reports nil)
    (should (equal (my/project-server-forget-project "essay") "essay"))
    (should (equal my/project-server-ignored-repositories '("essay")))
    (should (file-exists-p (expand-file-name "essay/essay.org" projects)))
    (should (file-directory-p (expand-file-name "team/essay.git" server)))
    (pcase-let ((`(,kind ,_ ,lines) (car reports)))
      (should (eq kind 'done))
      (should (member "Nothing was deleted.  Still there:" lines))
      (should (member "  on the server:  https://git.example.lan/team/essay" lines)))))

;; ============================================================
;; AFTER SETTINGS CAME FROM ANOTHER MACHINE
;; ============================================================

(ert-deftest my/ps-test-after-import-tests-the-server ()
  "Settings of the server taken from another machine: the server is
tested at once -- without the token, the report says how to add it; with
it, ready -- nothing made on the server.  Other settings: no test.  The
list of projects forgotten here never travels."
  (my/ps-test--with-server '((("GET" . "/user") 200 ((login . "anna"))))
    (should (memq #'my/project-server--after-import my/host-settings-imported-functions))
    (my/project-server--after-import '(my/some-font) "laptop")
    (should (null reports))
    (with-temp-file (car auth-sources) (insert ""))
    (my/project-server--after-import '(my/project-server-url my/project-server-user) "laptop")
    (should (eq (car (car reports)) 'refused))
    (should (member "    machine git.example.lan login anna password TOKEN" (nth 2 (car reports))))
    (with-temp-file (car auth-sources)
      (insert "machine git.example.lan login anna password secret-token\n"))
    (setq reports nil)
    (my/project-server--after-import '(my/project-git-remote-format) "laptop")
    (should (equal (nth 1 (car reports)) "Project server: ready"))
    (should-not (seq-some (lambda (r) (not (equal (car r) "GET"))) my/ps-test--requests)))
  (should (get 'my/project-server-ignored-repositories 'mypks-per-machine)))

;; ============================================================
;; WITH 439-project-git
;; ============================================================

(ert-deftest my/ps-test-hooks-follow-the-switch ()
  "On: the repository is made before every push, the next steps say
what the API has; off: neither."
  (unwind-protect
      (progn
        (my/project-server-mode 1)
        (should (memq #'my/project-server-ensure-repository my/project-git-before-push-functions))
        (should (memq #'my/project-server--next-steps my/project-git-next-steps-functions))
        (my/project-server-mode -1)
        (should-not (memq #'my/project-server-ensure-repository my/project-git-before-push-functions))
        (should-not (memq #'my/project-server--next-steps my/project-git-next-steps-functions)))
    (my/project-server-mode 1)))

(provide 'test-project-server)
;;; test-project-server.el ends here
