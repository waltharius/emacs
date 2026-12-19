;;; repo-docs-build.el --- Generate the repository docs site without an interactive Emacs -*- lexical-binding: t; -*-

;;; Commentary:
;; The content of the repository docs site of 747-repo-docs.el, made in
;; batch: for a server that builds the site from clones of the
;; repositories (the docs-site service of the NixOS configuration, which
;; serves it on the home network).  The same generator as the preview on a
;; laptop (C-c n x r v), so the server shows the same pages; there is no
;; second implementation to keep in step.
;;
;;   emacs -Q --batch -l tools/repo-docs-build.el SETTINGS SITE
;;
;; SETTINGS  a file holding one Lisp plist, read and never evaluated:
;;             (:title "Repositories"
;;              :repositories (("nixos" :directory "/srv/nixos/")
;;                             ("emacs" :directory "/srv/emacs/"
;;                              :exclude ("hugo/" "tests/"))))
;;           :repositories takes the form of `my/repo-docs-repositories';
;;           :title (`my/repo-docs-title') may be left out.
;; SITE      the Hugo site folder (`my/repo-docs-site-directory'),
;;           created when missing.  Its content/, hugo.toml and layouts/
;;           are written by the generator; the Geekdoc theme is installed
;;           into it on the first run (a download, checked against
;;           `my/repo-docs-theme-sha256').
;;
;; Hugo is not run here.  The caller builds SITE afterwards, as
;; `my/repo-docs--build-and-upload' does: hugo --source SITE ...
;;
;; The modules are loaded the way the tests load them (tests/helper.el):
;; 000-core.el first, in a sandbox with a temporary HOME, so that the
;; files 000-core.el moves and writes at load are the sandbox's and never
;; the caller's settings or notes, and no package is installed.  Reused
;; rather than written again: the sandbox is the part every test run
;; exercises.  716-org-export is loaded with 747 for the same reason as
;; in tests/test-repo-docs.el: Org pages are exported as at a real start.
;; Messages of 000-core.el about packages that are not installed
;; (no-littering, for one) are expected here and harmless.
;;
;; Exit status: 0 when the site was generated (links to documents the
;; site has no page for are listed, and do not fail the run); 1 when it
;; was not: wrong arguments, a settings file that cannot be read, a
;; repository missing, two files that would make one page, the theme not
;; installed.  The reason is the last line on standard error.
;;
;; Tests: tests/test-repo-docs.el (my/rd-test-batch-*).

;;; Code:

;; Defined by the files loaded below, at run time.
(defvar my/repo-docs-repositories)
(defvar my/repo-docs-site-directory)
(defvar my/repo-docs-title)
(declare-function my/test-load-modules "../tests/helper" (&rest modules))
(declare-function my/repo-docs-generate "../modules/700-output/747-repo-docs" ())
(declare-function my/repo-docs--ensure-theme "../modules/700-output/747-repo-docs" ())
(declare-function my/repo-docs--summary "../modules/700-output/747-repo-docs" (report))

(defun my/repo-docs-build--fail (format-string &rest args)
  "Print FORMAT-STRING with ARGS to standard error, then exit with status 1."
  (message "repo-docs-build: %s" (apply #'format format-string args))
  (kill-emacs 1))

(defun my/repo-docs-build--read-settings (file)
  "Return the plist read from FILE: read as data, never evaluated."
  (let ((settings (condition-case err
                      (with-temp-buffer
                        (insert-file-contents file)
                        (read (current-buffer)))
                    (error (my/repo-docs-build--fail
                            "cannot read the settings file %s: %s"
                            file (error-message-string err))))))
    (unless (and (consp settings) (consp (plist-get settings :repositories)))
      (my/repo-docs-build--fail
       "the settings file %s holds no list of repositories (:repositories)" file))
    settings))

(let ((args command-line-args-left))
  ;; The arguments are this file's, not files for Emacs to visit after it.
  (setq command-line-args-left nil)
  (unless (= (length args) 2)
    (my/repo-docs-build--fail
     "usage: emacs -Q --batch -l tools/repo-docs-build.el SETTINGS SITE"))
  ;; Expanded before the sandbox moves HOME: a "~" or a relative name
  ;; means the caller's folder, not the sandbox's.
  (let ((settings (my/repo-docs-build--read-settings (expand-file-name (nth 0 args))))
        (site (file-name-as-directory (expand-file-name (nth 1 args)))))
    (load (expand-file-name "../tests/helper" (file-name-directory load-file-name))
          nil t)
    (my/test-load-modules "747-repo-docs" "716-org-export")
    (setq my/repo-docs-repositories (plist-get settings :repositories)
          my/repo-docs-site-directory site)
    (when (plist-get settings :title)
      (setq my/repo-docs-title (plist-get settings :title)))
    (condition-case err
        (let ((report (my/repo-docs-generate)))
          (when (plist-get report :missing)
            (my/repo-docs-build--fail "repositories not found: %s"
                                      (string-join (plist-get report :missing) ", ")))
          (my/repo-docs--ensure-theme)
          (princ (concat (my/repo-docs--summary report) "\n"))
          (dolist (u (plist-get report :unresolved))
            (princ (format "  unresolved: %s  ->  %s\n" (car u) (cdr u))))
          (kill-emacs 0))
      (error (my/repo-docs-build--fail "%s" (error-message-string err))))))

;;; repo-docs-build.el ends here
