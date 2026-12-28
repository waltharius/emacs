;;; blog-sites-build.el --- Generate sites of notes without an interactive Emacs -*- lexical-binding: t; -*-

;;; Commentary:
;; Sites of 746-blog.el made in batch: for a server that builds them from
;; a clone of the notes, so that they do not depend on an Emacs running
;; anywhere.  The same exporter, theme and templates as the preview on a
;; laptop (C-c n x b v), so there is no second implementation to keep in
;; step.
;;
;;   emacs -Q --batch -l tools/blog-sites-build.el SETTINGS SITES
;;
;; SETTINGS  a file holding one Lisp plist, read and never evaluated:
;;             (:notes "/srv/notes/"
;;              :start ("start" :title "Notes" :text "What is here.")
;;              :links (("Other site" . "https://example.org/"))
;;              :sites
;;              (("docu" :title "Documentation" :text "What is here."
;;                :url "https://docu.example.org/"
;;                :sections (("notes" :keyword "pubdoc" :silos ("docu"))))))
;;           :notes  the notes tree, holding the silos' folders;
;;           :sites  sites as in `my/blog-sites', with :url and :sections,
;;                   plus a :title and a :text for the home page;
;;           :start  a page of links to the sites, a site of its own; may
;;                   be left out;
;;           :links  more links under the menu of every site; may be left
;;                   out.
;; SITES     folder of the Hugo sites, one folder each, created when
;;           missing.  Kept between runs, it makes the next run export
;;           only what changed.  The theme is downloaded into it on the
;;           first run and checked against its SHA-256 (`my/blog-sites').
;;
;; Hugo is not run here.  The caller builds every folder of SITES
;; afterwards: hugo --source SITES/<name> --baseURL ...
;;
;; The addresses and titles are the caller's, not this repository's,
;; which is public.
;;
;; What the sites hold is read by others, so the rules for a site with a
;; server apply (SAFETY.org 1.2): a private silo, or a silo's own keyword
;; as the keyword of a section, stops the run before anything is written.
;;
;; The modules are loaded as in repo-docs-build.el, in the sandbox of
;; tests/helper.el; its messages about packages that are not installed
;; are expected and harmless.  Needed: denote and ox-hugo.
;;
;; Exit status: 0 when the sites were generated; 3 when they were, but
;; without some notes, each named with the reason on standard error; 1
;; when they were not, the reason being the last line on standard error.
;;
;; Tests: tests/test-blog.el (my/blog-test-batch-*).

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'json)

;; Defined by the files loaded below, at run time.
(defvar my-notes-dir)
(defvar my/blog-sites)
(defvar my/blog-extra-files-file)
(defvar my/blog-template-directory)
(declare-function my/test-load-modules "../tests/helper" (&rest modules))
(declare-function my/blog--check-config "../modules/700-output/746-blog" ())
(declare-function my/blog--copy-file "../modules/700-output/746-blog" (from to))
(declare-function my/blog--directory "../modules/700-output/746-blog" (site))
(declare-function my/blog--ensure-theme "../modules/700-output/746-blog" (site then))
(declare-function my/blog--plan "../modules/700-output/746-blog" (site &optional full))
(declare-function my/blog--read-state "../modules/700-output/746-blog" (site))
(declare-function my/blog--require-ox-hugo "../modules/700-output/746-blog" ())
(declare-function my/blog--start "../modules/700-output/746-blog" (site-name options))
(declare-function my/blog--sync-templates "../modules/700-output/746-blog" (site))

(defun my/blog-sites-build--fail (format-string &rest args)
  "Print FORMAT-STRING with ARGS to standard error, then exit with status 1."
  (message "blog-sites-build: %s" (apply #'format format-string args))
  (kill-emacs 1))

(defun my/blog-sites-build--read-settings (file)
  "Return the plist read from FILE: read as data, never evaluated."
  (let ((settings (condition-case err
                      (with-temp-buffer
                        (insert-file-contents file)
                        (read (current-buffer)))
                    (error (my/blog-sites-build--fail
                            "cannot read the settings file %s: %s"
                            file (error-message-string err))))))
    (unless (and (consp settings)
                 (stringp (plist-get settings :notes))
                 (consp (plist-get settings :sites)))
      (my/blog-sites-build--fail
       "the settings file %s names no notes (:notes) or no sites (:sites)" file))
    (unless (file-directory-p (plist-get settings :notes))
      (my/blog-sites-build--fail "notes not found: %s" (plist-get settings :notes)))
    settings))

(defun my/blog-sites-build--write (site path text)
  "Write TEXT to PATH in the folder of SITE, unless it is there already."
  (let ((file (expand-file-name path (my/blog--directory site))))
    (unless (and (file-exists-p file)
                 (equal text (with-temp-buffer (insert-file-contents file)
                                               (buffer-string))))
      (make-directory (file-name-directory file) t)
      (with-temp-file file (insert text)))))

(defun my/blog-sites-build--page (title text)
  "Return a Markdown page called TITLE holding TEXT."
  ;; A JSON string is a TOML basic string too.
  (format "+++\ntitle = %s\n+++\n\n%s\n" (json-encode-string title) (or text "")))

(defun my/blog-sites-build--icon (site)
  "Give SITE the Emacs icon as its tab icon, over the theme's.
Copied from the Emacs that runs this, which ships it in SVG and PNG."
  (let ((icons (expand-file-name "images/icons/hicolor/" data-directory))
        (target (expand-file-name "static/favicon/" (my/blog--directory site))))
    (make-directory target t)
    (pcase-dolist (`(,from . ,to) '(("scalable/apps/emacs.svg" . "favicon.svg")
                                    ("32x32/apps/emacs.png" . "favicon-32x32.png")
                                    ("16x16/apps/emacs.png" . "favicon-16x16.png")))
      (let ((icon (expand-file-name from icons)))
        ;; An Emacs built without them: the theme's icon stays.
        (when (file-readable-p icon)
          (my/blog--copy-file icon (expand-file-name to target)))))))

(defun my/blog-sites-build--prepare (site text links)
  "Write the files of SITE that are not notes: theme, layouts, settings.
TEXT is its home page, LINKS the (NAME . URL) pairs under its menu."
  (let ((title (plist-get (cdr site) :title))
        (ready nil) (done nil))
    (my/blog--sync-templates site)
    (my/blog-sites-build--icon site)
    ;; The settings are those of the laptop's site on this theme; a file
    ;; in config/_default/ is merged over them by Hugo.
    (my/blog--copy-file
     (expand-file-name "sites/docs/hugo.toml" my/blog-template-directory)
     (expand-file-name "hugo.toml" (my/blog--directory site)))
    (my/blog-sites-build--write site "config/_default/hugo.toml"
                                (format "title = %s\n" (json-encode-string title)))
    (my/blog-sites-build--write site "content/_index.md"
                                (my/blog-sites-build--page title text))
    (dolist (section (plist-get (cdr site) :sections))
      (my/blog-sites-build--write site (format "content/%s/_index.md" (car section))
                                  (my/blog-sites-build--page title nil)))
    (my/blog-sites-build--write
     site "data/menu/more.json"
     (json-encode
      `((more . ,(vconcat (mapcar (lambda (link)
                                    `((name . ,(car link)) (ref . ,(cdr link))
                                      (external . t) (icon . "gdoc_link")))
                                  links))))))
    (my/blog--ensure-theme site (lambda (ok) (setq ready ok done t)))
    (with-timeout (300 nil)
      (while (not done) (accept-process-output nil 0.1)))
    (unless ready
      (my/blog-sites-build--fail "%s: the theme is not installed" (car site)))))

(defun my/blog-sites-build--prune (site)
  "Delete every page of SITE that belongs to no published note.
The module prunes the folders of its sections; the whole content/ is this
tool's, so a page anywhere else is left over and would stay readable."
  (let* ((content (expand-file-name "content/" (my/blog--directory site)))
         (keep (cons "_index.md"
                     (append
                      (mapcar (lambda (section) (concat (car section) "/_index.md"))
                              (plist-get (cdr site) :sections))
                      (mapcar (lambda (entry) (format "%s/%s.md" (cadr entry) (cddr entry)))
                              (plist-get (my/blog--read-state site) :index))))))
    (dolist (file (directory-files-recursively content "\\.md\\'"))
      (unless (member (file-relative-name file content) keep)
        (message "%s: removed %s" (car site) (file-relative-name file content))
        (delete-file file)))))

(defun my/blog-sites-build--left-out (site)
  "Return (FILE REASON) for every note of SITE that has no current page."
  (append (plist-get (my/blog--plan site) :refused)
          (mapcar (lambda (file) (list file "the export failed"))
                  (plist-get (my/blog--read-state site) :retry))))

(defun my/blog-sites-build--run (settings directory)
  "Generate the sites of SETTINGS under DIRECTORY; return the notes left out."
  (let* ((theme (plist-get (cdr (assoc "docs" my/blog-sites)) :theme))
         (entry (lambda (site)
                  (append (list (car site)
                                :directory (expand-file-name (car site) directory)
                                :theme theme
                                :broken-links 'mark)
                          (cdr site))))
         (start (and (plist-get settings :start)
                     (funcall entry (plist-get settings :start))))
         (sites (mapcar entry (plist-get settings :sites)))
         (link (lambda (site) (cons (plist-get (cdr site) :title)
                                    (plist-get (cdr site) :url))))
         (left-out '()))
    ;; The rules for a site with a server, checked by the module itself:
    ;; it applies them to a site that has a :remote.
    (let ((my/blog-sites (mapcar (lambda (site) (append site '(:remote "served:/")))
                                 sites)))
      (my/blog--check-config))
    (setq my-notes-dir (file-name-as-directory
                        (expand-file-name (plist-get settings :notes)))
          my/blog-sites sites
          ;; Files placed by hand on the laptop's sites are not here.
          my/blog-extra-files-file (expand-file-name "extra-files.eld" directory))
    (my/blog--require-ox-hugo)
    (dolist (site sites)
      (my/blog-sites-build--prepare
       site (plist-get (cdr site) :text)
       (append (and start (plist-get (cdr start) :url) (list (funcall link start)))
               (mapcar link (remq site sites))
               (plist-get settings :links))))
    ;; Twice: a link to a note of a site exported later is known only
    ;; once that site has been exported.  The second time only pages
    ;; with such links are written.
    (dotimes (_ 2)
      (dolist (site sites)
        (my/blog--start (car site) (list :write t :quiet t))))
    (mapc #'my/blog-sites-build--prune sites)
    (when start
      (my/blog-sites-build--prepare
       start
       (concat (plist-get (cdr start) :text) "\n\n"
               (mapconcat (lambda (site)
                            (format "- [%s](%s): %s"
                                    (plist-get (cdr site) :title)
                                    (plist-get (cdr site) :url)
                                    (or (plist-get (cdr site) :text) "")))
                          sites "\n"))
       (plist-get settings :links)))
    (dolist (site sites)
      (princ (format "%s: %d pages\n" (car site)
                     (length (plist-get (my/blog--read-state site) :index))))
      (dolist (note (my/blog-sites-build--left-out site))
        (push (cons (car site) note) left-out)))
    (nreverse left-out)))

(let ((args command-line-args-left))
  ;; The arguments are this file's, not files for Emacs to visit after it.
  (setq command-line-args-left nil)
  (unless (= (length args) 2)
    (my/blog-sites-build--fail
     "usage: emacs -Q --batch -l tools/blog-sites-build.el SETTINGS SITES"))
  ;; Expanded before the sandbox moves HOME: a "~" or a relative name
  ;; means the caller's folder, not the sandbox's.
  (let ((settings (my/blog-sites-build--read-settings (expand-file-name (nth 0 args))))
        (directory (file-name-as-directory (expand-file-name (nth 1 args)))))
    (load (expand-file-name "../tests/helper" (file-name-directory load-file-name))
          nil t)
    (my/test-load-modules "746-blog" "716-org-export")
    ;; The templates of the repository this file is in, not of a
    ;; configuration in the caller's home.
    (setq my/blog-template-directory
          (expand-file-name "../hugo/" (file-name-directory load-file-name)))
    (condition-case err
        (let ((left-out (my/blog-sites-build--run settings directory)))
          (dolist (note left-out)
            (message "%s: left out: %s: %s" (nth 0 note)
                     (file-name-nondirectory (nth 1 note)) (nth 2 note)))
          (kill-emacs (if left-out 3 0)))
      (error (my/blog-sites-build--fail "%s" (error-message-string err))))))

;;; blog-sites-build.el ends here
