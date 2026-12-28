;;; test-blog.el --- ERT tests for 746-blog -*- lexical-binding: t; -*-

;; Tests: 746-blog

;;; Commentary:

;; What 746-blog.el does that is not a rule of SAFETY.org (those are in
;; test-safety.el).  Starts with the restart of a running Hugo server
;; after its theme is reinstalled (2026-10-20).
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-blog.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "746-blog")

(ert-deftest my/blog-test-server-restarted-after-theme-install ()
  "A `hugo server' running for a site is restarted when its theme is
installed again, with the same following of changes; a site with another
theme is left alone."
  (let* ((dir (file-name-as-directory (make-temp-file "mypks-site-" t)))
         (my/blog-sites `(("s" :directory ,dir :theme ("T" "https://example.org/t"))
                          ("o" :directory ,dir :theme ("Other" "https://example.org/o"))))
         (restarted nil)
         ;; Stand-ins for two running servers: a process in each
         ;; preview buffer, the first started with --navigateToChanged.
         (proc (make-process :name "blog-test-s" :buffer (my/blog--preview-buffer "s")
                             :command '("sh" "-c" "sleep 30" "x" "--navigateToChanged")
                             :noquery t))
         (other (make-process :name "blog-test-o" :buffer (my/blog--preview-buffer "o")
                              :command '("sleep" "30") :noquery t)))
    (unwind-protect
        (cl-letf (((symbol-function 'my/blog--serve)
                   (lambda (name follow) (push (list name follow) restarted))))
          (my/blog--theme-install-done (expand-file-name "themes/T" dir) t)
          (should-not (process-live-p proc))
          (should (process-live-p other))
          (with-timeout (5 (error "The server was not started again"))
            (while (not restarted)
              (accept-process-output nil 0.1)))
          (should (equal restarted '(("s" t)))))
      (when (process-live-p other) (delete-process other))
      (when (process-live-p proc) (delete-process proc))
      (delete-directory dir t))))

(ert-deftest my/blog-test-failed-install-restarts-nothing ()
  "A theme that failed to install leaves the running server alone."
  (let* ((dir (file-name-as-directory (make-temp-file "mypks-site-" t)))
         (my/blog-sites `(("s" :directory ,dir :theme ("T" "https://example.org/t"))))
         (proc (make-process :name "blog-test-s" :buffer (my/blog--preview-buffer "s")
                             :command '("sleep" "30") :noquery t)))
    (unwind-protect
        (progn
          (my/blog--theme-install-done (expand-file-name "themes/T" dir) nil)
          (should (process-live-p proc)))
      (when (process-live-p proc) (delete-process proc))
      (delete-directory dir t))))

;; ============================================================
;; A SERVER THAT STOPPED: REPORTED ONLY WHEN NOT ASKED FOR
;; ============================================================
;; 2026-11-22: turning the blog off warned "Hugo server for blog stopped
;; (exit 9)" -- SIGKILL from `delete-process' -- with deprecation lines
;; of an earlier run.  A stand-in for hugo is started by the module's
;; own `my/blog--serve', so the sentinel is the real one.

(defmacro my/blog-test--with-fake-server (script &rest body)
  "Run BODY with site \"s\" served by a stand-in hugo running SCRIPT.
In BODY, `warned' holds the messages of `display-warning', newest first."
  (declare (indent 1))
  `(let* ((dir (file-name-as-directory (make-temp-file "mypks-site-" t)))
          (fake (expand-file-name "hugo" dir))
          (my/blog-hugo-program fake)
          (my/blog-sites `(("s" :directory ,dir :port 1399)))
          (warned nil))
     (unwind-protect
         (progn
           (with-temp-file fake (insert "#!/bin/sh\n" ,script))
           (set-file-modes fake #o755)
           (cl-letf (((symbol-function 'display-warning)
                      (lambda (_type message &rest _) (push message warned))))
             ,@body))
       (let ((buffer (get-buffer (my/blog--preview-buffer "s"))))
         (when buffer
           (let ((proc (get-buffer-process buffer)))
             (when proc (delete-process proc)))
           (kill-buffer buffer)))
       (delete-directory dir t))))

(defun my/blog-test--wait-for-end ()
  "Wait until the server of site \"s\" ends and its sentinel has run."
  (with-timeout (5 (error "The stand-in did not stop"))
    (while (my/blog--serving-p "s")
      (accept-process-output nil 0.05)))
  (accept-process-output nil 0.2))

(ert-deftest my/blog-test-server-stopped-on-purpose-is-not-reported ()
  "A server stopped with `s' in the menu, or by turning the blog off,
raises no warning."
  (skip-unless (executable-find "sh"))
  (dolist (stop (list #'my/blog-preview-stop #'my/blog--stop-everything))
    (my/blog-test--with-fake-server "exec sleep 30\n"
      (should (my/blog--serve "s" nil))
      (should (my/blog--serving-p "s"))
      (funcall stop)
      (my/blog-test--wait-for-end)
      (should-not warned))))

(ert-deftest my/blog-test-server-whose-buffer-is-killed-is-not-reported ()
  "Killing the preview buffer ends the server without a warning."
  (skip-unless (executable-find "sh"))
  (my/blog-test--with-fake-server "exec sleep 30\n"
    (should (my/blog--serve "s" nil))
    (let ((proc (get-buffer-process (my/blog--preview-buffer "s"))))
      (kill-buffer (my/blog--preview-buffer "s"))
      (with-timeout (5 (error "The stand-in did not stop"))
        (while (process-live-p proc)
          (accept-process-output nil 0.05)))
      (accept-process-output nil 0.2))
    (should-not warned)))

(ert-deftest my/blog-test-server-that-exits-is-reported-with-this-run ()
  "A server that exits by itself is reported with the lines of this
run only: the buffer is emptied at each start."
  (skip-unless (executable-find "sh"))
  (my/blog-test--with-fake-server "echo 'ERROR boom'\nexit 2\n"
    (with-current-buffer (get-buffer-create (my/blog--preview-buffer "s"))
      (insert "WARN  deprecated: from an earlier run\n"))
    (should (my/blog--serve "s" nil))
    (my/blog-test--wait-for-end)
    (should (= 1 (length warned)))
    (should (string-match-p "Hugo server for s stopped (exit 2)" (car warned)))
    (should (string-match-p "ERROR boom" (car warned)))
    (should-not (string-match-p "earlier run" (car warned)))))

(ert-deftest my/blog-test-server-killed-from-outside-is-reported-as-signal ()
  "A server killed by something else is reported, as killed by a
signal rather than as an exit code."
  (skip-unless (executable-find "sh"))
  (my/blog-test--with-fake-server "exec sleep 30\n"
    (should (my/blog--serve "s" nil))
    (signal-process (get-buffer-process (my/blog--preview-buffer "s")) 'SIGTERM)
    (my/blog-test--wait-for-end)
    (should (= 1 (length warned)))
    (should (string-match-p "Hugo server for s stopped (killed by signal 15)"
                            (car warned)))))

;; ============================================================
;; ANCHORS, TAGS AND DATES OF A PAGE
;; ============================================================

(defmacro my/blog-test--with-notes (notes &rest body)
  "Run BODY with NOTES, a list of (PATH . TEXT), written below `my-notes-dir'.
`site' is the folder for a Hugo site."
  (declare (indent 1))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-blog-" t)))
          (my-notes-dir (file-name-as-directory (expand-file-name "notes" root)))
          (site (file-name-as-directory (expand-file-name "site" root))))
     (unwind-protect
         (progn
           (dolist (note ,notes)
             (let ((file (expand-file-name (car note) my-notes-dir)))
               (make-directory (file-name-directory file) t)
               (with-temp-file file (insert (cdr note)))))
           ,@body)
       (delete-directory root t))))

(defun my/blog-test--file (name)
  "Return the text of the file NAME."
  (with-temp-buffer (insert-file-contents name) (buffer-string)))

(defun my/blog-test--export (site)
  "Export the notes tagged pubdoc of docu to SITE."
  (let ((my/blog-sites `(("s" :directory ,site
                          :sections (("notes" :keyword "pubdoc" :silos ("docu")))))))
    (make-directory (expand-file-name "static" site) t)
    (with-temp-file (expand-file-name "hugo.toml" site))
    (my/blog--start "s" (list :write t :quiet t))))

(ert-deftest my/blog-test-every-heading-has-its-own-anchor ()
  "Headings with one title get anchors of their own, in the order of the
page; the anchor a later heading has by its title is not taken; a link
to a heading leads to that heading."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20260110T100000--a__docu_pubdoc.org"
         . "#+title: A\n* Setup\n* Setup 1\n* Setup\n** Setup\nSee [[*Setup 1]].\n"))
    (my/blog-test--export site)
    (let ((page (my/blog-test--file (expand-file-name "content/notes/a.md" site)))
          (anchors '()) (start 0))
      (while (string-match "{#\\([^}]+\\)}" page start)
        (push (match-string 1 page) anchors)
        (setq start (match-end 0)))
      (should (equal (nreverse anchors) '("setup" "setup-1" "setup-2" "setup-3")))
      (should (string-match-p "(#setup-1)" page)))))

(ert-deftest my/blog-test-silo-keyword-is-no-tag ()
  "Neither the section's keyword nor the silo's own is a tag of the page."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20260110T100000--a__docu_linux_pubdoc.org"
         . "#+title: A\n#+filetags: :docu:linux:pubdoc:\n\nText.\n"))
    (my/blog-test--export site)
    (should (string-match-p "^tags = \\[\"linux\"\\]$"
                            (my/blog-test--file (expand-file-name "content/notes/a.md" site))))))

(ert-deftest my/blog-test-date-from-identifier ()
  "A note without #+date is dated by its identifier, not by its file."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20200110T100000--a__docu_pubdoc.org" . "#+title: A\n\nText.\n"))
    (my/blog-test--export site)
    (should (string-match-p "^date = 2020-01-10T10:00:00"
                            (my/blog-test--file (expand-file-name "content/notes/a.md" site))))))

;; ============================================================
;; BATCH: tools/blog-sites-build.el
;; ============================================================
;; In a second Emacs, as a server starts it: a temporary HOME and current
;; folder (TESTING.org, rule 8), a theme already in place so that nothing
;; is downloaded (rule 9), the exit status read (rule 14).

(defun my/blog-test--batch (root sites)
  "Build SITES from ROOT/notes into ROOT/sites in a second Emacs.
Return (STATUS . OUTPUT), standard error included."
  (let* ((settings (expand-file-name "settings.eld" root))
         (process-environment (cons (concat "HOME=" (expand-file-name "home" root))
                                    process-environment))
         (default-directory root))
    (make-directory (expand-file-name "home" root) t)
    (dolist (name (cons "start" (mapcar #'car sites)))
      (make-directory (expand-file-name (format "sites/%s/themes/hugo-geekdoc" name) root) t))
    (with-temp-file settings
      (let ((print-length nil) (print-level nil))
        (prin1 (list :notes my-notes-dir
                     :start '("start" :title "Start" :text "Here." :url "https://n.example.org/")
                     :links '(("Else" . "https://else.example.org/"))
                     :sites sites)
               (current-buffer))))
    (with-temp-buffer
      (let ((status (call-process
                     (expand-file-name invocation-name invocation-directory)
                     nil t nil "-Q" "--batch"
                     ;; ox-hugo as this Emacs found it: its packages are
                     ;; below the real HOME, or on the load path (Nix).
                     "--eval" (format "(setq load-path '%S)" load-path)
                     "-l" (expand-file-name "tools/blog-sites-build.el" my/test-repo)
                     settings (expand-file-name "sites" root))))
        (cons status (buffer-string))))))

(defconst my/blog-test--batch-sites
  '(("docu" :title "D \"q\"" :text "Docs." :url "https://d.example.org/"
     :sections (("notes" :keyword "pubdoc" :silos ("docu"))))
    ("pks" :title "P" :text "Ideas." :url "https://p.example.org/"
     :sections (("notes" :keyword "pubdoc" :silos ("pks")))))
  "Sites of the batch tests.")

(ert-deftest my/blog-test-batch-generates-sites ()
  "Two sites and the start page: links between the sites both ways, a
link to an unpublished note as its text, the notes without the keyword
nowhere."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20260110T100000--a__docu_pubdoc.org"
         . "#+title: A\n\n[[denote:20260111T100000][to b]] [[denote:20260112T100000][to c]]\n")
        ("pks/20260111T100000--b__pubdoc.org"
         . "#+title: B\n\n[[denote:20260110T100000][to a]]\n")
        ("docu/20260112T100000--c__docu.org" . "#+title: C\n\nPRIVATE\n"))
    (let* ((result (my/blog-test--batch root my/blog-test--batch-sites))
           (read-page (lambda (name)
                        (my/blog-test--file (expand-file-name (concat "sites/" name) root)))))
      (should (equal (cons 0 "") (cons (car result) (if (eq 0 (car result)) "" (cdr result)))))
      (let ((a (funcall read-page "docu/content/notes/a.md")))
        (should (string-match-p (regexp-quote "[to b](https://p.example.org/notes/b/) to c") a)))
      (should (string-match-p (regexp-quote "[to a](https://d.example.org/notes/a/)")
                              (funcall read-page "pks/content/notes/b.md")))
      (should-not (file-exists-p (expand-file-name "sites/docu/content/notes/c.md" root)))
      (should (equal (funcall read-page "docu/config/_default/hugo.toml")
                     "title = \"D \\\"q\\\"\"\n"))
      (should (equal (funcall read-page "docu/static/favicon/favicon.svg")
                     (my/blog-test--file
                      (expand-file-name "images/icons/hicolor/scalable/apps/emacs.svg"
                                        data-directory))))
      (let ((start (funcall read-page "start/content/_index.md")))
        (should (string-match-p (regexp-quote "(https://d.example.org/)") start))
        (should (string-match-p (regexp-quote "(https://p.example.org/)") start))))))

(ert-deftest my/blog-test-batch-unpublishes ()
  "A note that lost its keyword is gone from the site after the next run."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20260110T100000--a__docu_pubdoc.org" . "#+title: A\n\nText.\n"))
    (let ((page (expand-file-name "sites/docu/content/notes/a.md" root)))
      (should (eq 0 (car (my/blog-test--batch root my/blog-test--batch-sites))))
      (should (file-exists-p page))
      (rename-file (expand-file-name "docu/20260110T100000--a__docu_pubdoc.org" my-notes-dir)
                   (expand-file-name "docu/20260110T100000--a__docu.org" my-notes-dir))
      (should (eq 0 (car (my/blog-test--batch root my/blog-test--batch-sites))))
      (should-not (file-exists-p page)))))

(ert-deftest my/blog-test-copy-of-read-only-file-can-be-replaced ()
  "A file copied from a read-only repository is writable, and one left
read-only by an earlier copy is replaced.  The permissions are looked at,
not only the second copy: root could overwrite the file anyway."
  (let* ((dir (file-name-as-directory (make-temp-file "mypks-copy-" t)))
         (from (expand-file-name "from" dir))
         (to (expand-file-name "to" dir)))
    (unwind-protect
        (progn
          (with-temp-file from (insert "new"))
          (set-file-modes from #o444)
          (with-temp-file to (insert "old"))
          (set-file-modes to #o444)
          (dotimes (_ 2)
            (my/blog--copy-file from to)
            (should (equal (my/blog-test--file to) "new"))
            (should (equal (file-modes to) #o644))))
      (delete-directory dir t))))

(ert-deftest my/blog-test-note-does-not-choose-its-place ()
  "Keywords of ox-hugo in a note do not move its page: it is where the
module looks for it, so a second run has nothing to export and removing
the keyword removes the page.  The same keywords shown in a block stay."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20260110T100000--a__docu_pubdoc.org"
         . "#+title: A\n#+hugo_section: posts\n#+begin_example\n#+hugo_section: shown\n#+end_example\n")
        ("docu/20260111T100000--b__docu_pubdoc.org"
         . "#+title: B\n#+hugo_bundle: x\n\nText.\n")
        ("docu/20260112T100000--c__docu_pubdoc.org"
         . "#+title: C\n#+hugo_base_dir: /nonexistent/\n\nText.\n"))
    (let ((pages (lambda ()
                   (mapcar (lambda (f) (file-relative-name f site))
                           (directory-files-recursively site "\\.md\\'")))))
      (my/blog-test--export site)
      (should (equal (funcall pages) '("content/notes/a.md" "content/notes/b.md"
                                       "content/notes/c.md")))
      (should (string-match-p "hugo_section: shown"
                              (my/blog-test--file (expand-file-name "content/notes/a.md" site))))
      (let ((my/blog-sites `(("s" :directory ,site
                              :sections (("notes" :keyword "pubdoc" :silos ("docu")))))))
        (should-not (plist-get (my/blog--plan (car my/blog-sites)) :todo))
        (should-not (plist-get (my/blog--read-state (car my/blog-sites)) :retry)))
      (rename-file (expand-file-name "docu/20260110T100000--a__docu_pubdoc.org" my-notes-dir)
                   (expand-file-name "docu/20260110T100000--a__docu.org" my-notes-dir))
      (my/blog-test--export site)
      (should-not (member "content/notes/a.md" (funcall pages))))))

(ert-deftest my/blog-test-batch-removes-stray-pages ()
  "A page no published note has is removed wherever it is in content/."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20260110T100000--a__docu_pubdoc.org" . "#+title: A\n\nText.\n"))
    (let ((stray (expand-file-name "sites/docu/content/posts/old.md" root)))
      (make-directory (file-name-directory stray) t)
      (with-temp-file stray (insert "PRIVATE"))
      (should (eq 0 (car (my/blog-test--batch root my/blog-test--batch-sites))))
      (should-not (file-exists-p stray))
      (should (file-exists-p (expand-file-name "sites/docu/content/notes/a.md" root)))
      (should (file-exists-p (expand-file-name "sites/docu/content/_index.md" root))))))

(ert-deftest my/blog-test-batch-names-notes-left-out ()
  "A note that includes one off the site is left out and named, the others
are generated, and the exit status says so."
  (skip-unless (require 'ox-hugo nil t))
  (my/blog-test--with-notes
      '(("docu/20260110T100000--a__docu_pubdoc.org" . "#+title: A\n\nText.\n")
        ("docu/20260111T100000--b__docu_pubdoc.org"
         . "#+title: B\n#+include: \"../journal/x.org\"\n")
        ("journal/x.org" . "PRIVATE\n"))
    (let ((result (my/blog-test--batch root my/blog-test--batch-sites)))
      (should (eq 3 (car result)))
      (should (string-match-p "^docu: left out: 20260111T100000--b__docu_pubdoc.org" (cdr result)))
      (should (file-exists-p (expand-file-name "sites/docu/content/notes/a.md" root)))
      (should-not (file-exists-p (expand-file-name "sites/docu/content/notes/b.md" root))))))

(ert-deftest my/blog-test-batch-refuses-private-silo ()
  "1.2: a site taking notes from the journal, or a silo's own keyword,
stops the run before anything is written."
  (my/blog-test--with-notes
      '(("journal/20260110T100000--a__journal_pubdoc.org" . "#+title: A\n\nPRIVATE\n"))
    (dolist (section '(("notes" :keyword "pubdoc" :silos ("journal"))
                       ("notes" :keyword "docu" :silos ("docu"))))
      (let ((result (my/blog-test--batch
                     root `(("x" :title "X" :url "https://x.example.org/"
                             :sections (,section))))))
        (should (eq 1 (car result)))
        (should (string-match-p "blog-sites-build: Site x has a :remote" (cdr result)))
        (should-not (file-exists-p (expand-file-name "sites/x/content" root)))))))

(provide 'test-blog)
;;; test-blog.el ends here
