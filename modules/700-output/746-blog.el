;;; 746-blog.el --- Publish selected notes as Hugo sites -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; MyPKS-Default: off
;; MyPKS-Switch: my/blog-mode

;;; Commentary:
;; Selected Denote notes become pages of one or more static Hugo sites,
;; built locally and, for sites that have a server, copied there with
;; rsync.  The Org side is ox-hugo (kaushalmodi/ox-hugo), an established
;; Org -> Hugo Markdown exporter; this module adds only what is specific
;; to a Denote notes tree: which notes belong where, how `denote:' links
;; between them are resolved, what must never leave the machine, and
;; exporting only what changed.
;;
;; SITES AND SECTIONS
;; ------------------
;; `my/blog-sites' lists the sites.  Each site is a Hugo directory with
;; an optional rsync destination and a list of SECTIONS, a section being
;; a directory under content/ (posts, docs, journal).  A note lands in a
;; section when BOTH hold:
;;   - its file name carries the section's Denote keyword;
;;   - it lives in one of the section's silos.
;; One keyword per section, so a note chooses its section by its tag.
;; A note carrying the keywords of two sections of the same site is
;; refused rather than placed in either: which one was meant is not
;; something to guess.  One note may appear on several sites.
;;
;; FILES OUTSIDE THE SILOS
;; -----------------------
;; Any Org file -- function_helper.org, a README -- can be placed on
;; sites by hand, section by section, without a keyword: `f' in the menu
;; picks the file, the sites and the section, and records the choice in
;; `my/blog-extra-files-file' (hugo/extra-files.eld in this repository,
;; readable and editable by hand); `F' takes a file off again.  Such a
;; file is exported like a note.  Its URL comes from its file name, as
;; it has no Denote title, and a file without `#+date:' is dated by its
;; modification time.  A file in a private silo is refused on a site
;; with a server, whatever the list says.
;;
;; WHAT THE CONFIGURATION MAY NOT SAY
;; ----------------------------------
;; Checked before every command, so a mistake stops the command instead
;; of publishing something:
;;   - a site with an rsync destination may not take notes from a silo in
;;     `my/blog-private-silos' (journal, inbox), and may not use a silo
;;     name as a section keyword: the key, folder or `:keyword' of any
;;     silo of `my/silos', or a silo the sites name.  Every note of a
;;     silo carries the silo's keyword (`docu', `journal'), so such a
;;     keyword selects the whole silo -- intended for the laptop-only
;;     journal site, fatal for a published one;
;;   - two sections of one site may not share a keyword.
;;
;; WHY THE EXPORT RUNS ON A COPY
;; -----------------------------
;; Each note is exported from a temporary buffer holding a copy of the
;; file, with an `#+export_file_name:' line added on top.  That line is
;; what gives the page a readable URL instead of the Denote file name,
;; and adding it to the note itself would store a derived value in the
;; note -- the thing the hub module refuses to do for the same reason.
;; The copy also keeps the export away from the live buffer: no mode
;; hooks, no live transclusions, no fonts.
;;
;; DENOTE LINKS
;; ------------
;; During an export started from this module, and only then:
;;   - a link to a note published on the SAME site, in any of its
;;     sections, becomes a link to that page (see `my/blog-link-style'
;;     for its form);
;;   - a link to a note on ANOTHER site becomes an absolute link below
;;     that site's `:url', when this site may link there (see
;;     `my/blog--link-sites': a site with a server links only to sites
;;     with a server);
;;   - a link to any other note becomes its description, as plain text.
;; Both are done by a replacement `:export' function for the `denote'
;; link type, let-bound around the export, so exports started any
;; other way (PDF, ODT, `C-c C-e') are untouched.  A `file:' link to a
;; note (an Org, Markdown or text file) is exported the same way, by
;; the identifier in its name: left to ox-hugo it would write the
;; note's file name into the page.  Other `file:' links -- images,
;; PDFs -- are ox-hugo's, which copies the file into the site.
;;
;; `my/org-export-denote-links-to-text' from 716-org-export.el is
;; removed from `org-export-filter-parse-tree-functions' for the
;; duration of the export: it reduces every denote: link to its text
;; before any backend runs, and the site makes links to pages of them.
;; (Until 2026-10-24 the filter was `my/latex-filter-denote-link', a
;; link filter with a wrong signature, removed here for that reason.)
;; Removing it by name only needs the symbol, so this module works
;; whether 716-org-export.el is loaded or not.
;;
;; WHY PLAIN LINKS AND NOT RELREF BY DEFAULT
;; -----------------------------------------
;; `hugo server' (reproduced with Hugo 0.166.0, with and without
;; --disableFastRender) renders a page wrongly when, in one rebuild, a
;; new page appears and the page linking to it gains a relref to it:
;; the shortcodes come out as raw text and the text between them is
;; cut at wrong offsets.  That is exactly what publishing a note that
;; others already mention produces.  A full `hugo' build of the same
;; files is correct.  Plain links avoid the shortcode altogether, and a
;; missing target becomes a 404 instead of a failed build (relref
;; stops the build on an unknown page, which a note that failed to
;; export would cause).  They rely on Hugo's default permalinks,
;; /<section>/<slug>/, and on the site living at the root of its
;; host.  `relref' remains available through `my/blog-link-style'.
;;
;; WHAT IS REFUSED
;; ---------------
;; A note that `#+INCLUDE:'s a note not published on the same site is
;; not exported: the included text would be published with it.  Also
;; through other notes: Org expands an include inside an included file
;; too, so every file reachable through includes counts
;; (`my/blog--include-closure'; until 2026-10-29 only the note's own
;; includes did, and A including B including the journal was ready).
;; 420-transclusion.el pairs every `#+transclude:' with such an
;; `#+INCLUDE:', so transcluding a private note is caught here.  Two
;; notes that would get the same URL in one section are also refused,
;; the newer one losing.
;;
;; INCREMENTAL EXPORT
;; ------------------
;; Each site keeps a state file, .blog-state.eld in its root, holding
;; the identifier -> page table of the last run; per note, the includes
;; and linked identifiers read from it with the modification time they
;; were read at; and per exported note, the modification times of the
;; note and its includes at the moment of export.  A run re-reads only
;; notes whose time changed, and exports a note only when
;;   - its page is missing;
;;   - the note or one of its includes changed since its last export;
;;   - a note it links to was published, unpublished or moved since the
;;     last run (the link turns from text into a link or back);
;;   - it failed last time;
;;   - the site's settings changed since the last run (full rebuild).
;; Recorded times are compared for equality, not against the page's
;; own time: a note synced from a device whose clock runs ahead would
;; otherwise look newer than its page on every run.
;; A lost or deleted state file only costs one full export.  `A' in the
;; menu forces a full export by hand.
;;
;; Exports run in the background: one note at a time from an idle
;; timer, so typing is never held up for more than a single note, and a
;; first export of thousands of journal notes proceeds while Emacs
;; stays usable.  In batch mode there is no one to yield to, and the
;; queue runs in a plain loop.
;;
;; SECTION DIRECTORIES ARE OWNED BY THIS MODULE
;; --------------------------------------------
;; content/<section>/ holds generated files only, except files whose
;; name starts with `_' (_index.md sets a section's title).  A run
;; removes every other .md file in each section that no note produced,
;; which is how removing the keyword unpublishes a note.  A run started
;; by hand asks first when the site has a server; a background run never
;; asks: on a laptop-only site it removes the files, on a site with a
;; server it leaves them and says so.  A section removed from
;; `my/blog-sites' is no longer pruned; its directory has to be deleted
;; by hand.
;;
;; AUTOSTART
;; ---------
;; A site with `:autostart t' is kept up to date without being asked:
;; a few seconds after Emacs starts, an incremental export runs and then
;; `hugo server' starts (no browser); after that, saving a note in one
;; of the site's silos schedules another incremental export.  A missing
;; site directory or Hugo only leaves a line in *Messages*.
;;
;; WHICH SITES, ON WHICH MACHINE.  `my/blog-autostart' decides per
;; machine, since Customize saves it in this machine's custom.el
;; (<settings folder>/hosts/<host>/): `default' follows each site's
;; `:autostart', a list of site names starts exactly those.  So one
;; laptop can serve the journal and the docs while another serves
;; nothing, with the same `my/blog-sites'.  `S' in the menu turns one
;; site on or off here, saves, and starts or stops it at once.
;;
;; SITE FILES FROM THE EMACS REPOSITORY
;; ------------------------------------
;; Hugo configuration, layouts, section title pages and favicons are
;; declared in this repository, under `my/blog-template-directory'
;; (hugo/), in three layers, each overriding the one before:
;;   hugo/common/          copied into every site
;;   hugo/theme/<theme>/   copied into every site using that `:theme'
;;   hugo/sites/<name>/    copied into site <name>
;; The theme layer exists because a hook such as the backlinks partial
;; has a different name and place in every theme.
;; A sync copies every file whose content differs from the site's copy.
;; The site's copy is generated: edits belong in the repository.  A
;; file changed on disk since the last sync (or never synced) is saved
;; to <site>/.template-backups/ before being replaced, and the sync
;; says so.  Files removed from the templates are not removed from the
;; site.  A sync also creates a missing site directory and installs the
;; site's `:theme' when themes/<name> is missing -- a git clone, or for
;; a URL ending in .tar.gz a release archive unpacked with tar, since
;; some themes (Geekdoc) publish built assets only in a release bundle
;; and their repository needs an npm build.  An archive with a SHA-256
;; as the third element of `:theme' is checked before it is unpacked
;; (`my/check-sha256', 000-core.el); the default Geekdoc entry names one
;; release and its digest, so the theme changes only when that entry
;; does.  So a new machine gets
;; a working site from the repository alone.
;; Sync runs before an autostart site is exported and served, before a
;; preview starts and before publishing; `t' in the menu runs it by hand.
;;
;; BACKLINKS
;; ---------
;; After each run the module writes data/blog_backlinks.json in the
;; site: for every page, the pages of the same site that link to it.
;; It already knows every note's links from the incremental state, so
;; this costs no extra reading.  hugo/common/ carries a partial that
;; shows the list under each page.  Links from notes that are not on
;; the site are not counted, so a private note never appears.
;; Rejected: the usual Hugo recipe, a template that searches the raw
;; content of every page for links to the current one.  It needs no
;; Emacs support, but costs pages x pages string searches: for a
;; journal of over 3000 pages, about ten million searches through
;; 11 MB of text on every build.
;;
;; REPORTS
;; -------
;; A run ends with one line in the echo area.  The full report --
;; exported, refused, failed, removed -- stays in the *Blog export*
;; buffer, opened with `l' from the menu and closed with `q'.
;;
;; MENU (C-c n x b)
;; ----------------
;;   e  export this note          v  preview with `hugo server'
;;   d  dry run of a site         s  stop a preview
;;   a  export a site (changes)   p  export, build, upload
;;   A  export a site (all)       t  sync site files from hugo/
;;   f  place a file on sites     o  site folder in Dired
;;   F  take a placed file off
;;                                l  last report
;; With more than one site, commands ask which; the last one used is
;; the default.  `e' picks the site from the note's keywords.
;;
;; Requires `hugo' and, for publishing, `rsync' with SSH access to the
;; server; both are checked before any process starts.
;;
;; Docs: ~/.emacs.d/function_helper.org::#blog

;;; Code:

(require 'subr-x)
(require 'seq)
(require 'ox)
(require 'ol)
(require 'ucs-normalize)
(require 'json)
(require 'denote)
(require 'transient nil t)

(use-package ox-hugo
  :ensure t
  :defer t)

;; ox-hugo options let-bound below.  The package is loaded lazily, so
;; without these declarations `lexical-binding' would make the bindings
;; lexical and ox-hugo would never see them.
(defvar org-hugo-base-dir)
(defvar org-hugo-section)
(defvar org-hugo-tag-processing-functions)
(defvar org-hugo-anchor-functions)
(declare-function org-hugo-export-to-md "ext:ox-hugo"
                  (&optional async subtreep visible-only))

;; ============================================================
;; SETTINGS
;; ============================================================

(defgroup my/blog nil
  "Publish selected notes as Hugo sites."
  :tag "Blog sites"
  :group 'mypks-publishing)

(defcustom my/blog-sites
  '(("journal"
     :directory "~/projects/journal-site/"
     :remote nil
     :url "http://localhost:1314/"
     :port 1314
     :theme ("PaperMod" "https://github.com/adityatelange/hugo-PaperMod"
             "969bebdc5600a1639158b5ef4eff9cf6cbb511ac")
     :autostart t
     :broken-links mark
     :sections (("journal" :keyword "journal" :silos ("journal"))
                ("posts"   :keyword "blog"    :silos ("pks" "docu"))))
    ("docs"
     :directory "~/projects/docs-site/"
     :remote nil
     :url "http://localhost:1315/"
     :port 1315
     :theme ("hugo-geekdoc"
             "https://github.com/thegeeklab/hugo-geekdoc/releases/download/v4.1.4/hugo-geekdoc.tar.gz"
             "384675981b41bf70fbc2943d05fadb20ac6090f52c08550fd139842bdb8cb260")
     :autostart t
     :sections (("docs" :keyword "pubdoc" :silos ("pks" "docu"))))
    ("blog"
     :directory "~/projects/blog/"
     :remote nil
     :url "http://localhost:1313/"
     :port 1313
     :theme ("PaperMod" "https://github.com/adityatelange/hugo-PaperMod"
             "969bebdc5600a1639158b5ef4eff9cf6cbb511ac")
     :sections (("posts" :keyword "blog" :silos ("pks" "docu")))))
  "Hugo sites notes are published to.
Each entry is (NAME . PLIST):
  :directory     root of the Hugo site, the directory holding hugo.toml;
                 keep it outside the notes tree: a site under git must
                 stay out of Syncthing's reach, and a copy of the
                 journal must not be synced as a second journal
  :remote        rsync destination such as \"user@server:/var/www/blog/\"
                 (trailing slash matters), or nil for a laptop-only site
  :url           address the site is read at; needed for other sites
                 to link to its pages (see `my/blog--link-sites')
  :port          port of `hugo server', default 1313
  :theme         (NAME URL [PIN]): installed in themes/NAME when
                 missing; URL is a git repository (cloned) or a .tar.gz
                 release archive (downloaded and unpacked).  PIN, for an
                 archive: its SHA-256, another digest stops the install;
                 for a git repository: the commit (40 hex digits)
                 checked out after the clone, so the theme changes only
                 when this entry does
  :autostart     non-nil: export and serve after start-up, re-export
                 when a note of the site is saved
  :broken-links  value of `org-export-with-broken-links' for this site:
                 nil stops the export of a note with a link Org cannot
                 resolve, `mark' writes [BROKEN LINK: ...] in its place
  :eval-macros   non-nil: a `#+macro:' defined as (eval ...) runs when
                 a note is exported; by default it is kept as text and
                 nothing runs (`my/org-export-block-eval-macros')
  :sections      list of (SECTION :keyword KEYWORD :silos (SILO ...)),
                 SECTION being the directory under content/; a SILO
                 is a key of `my/silos' (a string), or a folder name
                 for a folder that is not a silo.
See the Commentary for the rules this is checked against."
  :type 'sexp
  :group 'my/blog)

(defcustom my/blog-default-site "blog"
  "Site offered first when a command asks which site to use."
  :type 'string
  :group 'my/blog)

(defcustom my/blog-private-silos '("journal" "inbox")
  "Silos that may feed only sites without a `:remote'.
Silo keys, or folder names for folders that are not silos (inbox).
Silos marked :private in `my/silos' count as listed here too."
  :type '(repeat string)
  :group 'my/blog)

(defcustom my/blog-url-source 'title
  "What the URL of a page is made from.
`title': the title part of the Denote file name, transliterated to
ASCII.  Readable, but renaming the note changes the URL.
`identifier': the Denote identifier.  Stable across renames, opaque."
  :type '(choice (const :tag "Title (readable)" title)
                 (const :tag "Identifier (stable)" identifier))
  :group 'my/blog)

(defcustom my/blog-link-style 'path
  "Form of links between pages of a site.
`path': a plain Markdown link to /<section>/<slug>/.  Rendered the same
by `hugo server' and `hugo'; assumes Hugo's default permalinks and a
site at the root of its host.
`relref': a Hugo relref shortcode.  Resolved and checked by Hugo, but
`hugo server' garbles a page when the page it links to is created in
the same rebuild (see the Commentary)."
  :type '(choice (const :tag "Plain path (default)" path)
                 (const :tag "Hugo relref shortcode" relref))
  :group 'my/blog)

(defcustom my/blog-template-directory
  (expand-file-name "hugo/" user-emacs-directory)
  "Directory holding the site files declared in this repository.
common/ is copied into every site, sites/<name>/ into site <name>."
  :type 'directory
  :group 'my/blog)

(defcustom my/blog-extra-files-file
  (expand-file-name "extra-files.eld" my/blog-template-directory)
  "File listing Org files placed on sites by hand, outside the silos.
Each entry is (FILE (SITE . SECTION) ...).  Written by `f' and `F' in
the menu; may be edited by hand."
  :type 'file
  :group 'my/blog)

(defcustom my/blog-autostart 'default
  "Sites kept up to date and served on THIS machine.
`default': each site whose `:autostart' in `my/blog-sites' is non-nil.
A list of site names: exactly those, whatever their `:autostart' says.
Saved in this machine's settings file, so every machine chooses for
itself.  `S' in the blog menu (C-c n x b) turns one site on or off.
A change starts the sites turned on at once; a site turned off is no
longer exported on save, and its running server is left to `s'."
  :type '(choice (const :tag "As each site's :autostart says" default)
                 (repeat :tag "Only these sites on this machine" string))
  :tag "Autostart on this machine"
  :set (my/settings-apply-on-set #'my/blog--autostart-apply)
  :group 'my/blog)

(defcustom my/blog-autostart-delay 5
  "Seconds of idle time after start-up before autostart sites are updated."
  :type 'number
  :group 'my/blog)

(defcustom my/blog-hugo-program "hugo"
  "Hugo executable."
  :type 'string
  :group 'my/blog)

(defcustom my/blog-rsync-program "rsync"
  "Rsync executable."
  :type 'string
  :group 'my/blog)

(defconst my/blog-report-buffer "*Blog export*"
  "Buffer holding the report of the last export.")

(defconst my/blog-publish-buffer "*Blog publish*"
  "Buffer of the build-and-upload process.")

(defconst my/blog--hugo-config-files
  '("hugo.toml" "hugo.yaml" "hugo.json"
    "config.toml" "config.yaml" "config.json" "config")
  "Names whose presence marks a directory as a Hugo site.")

(defconst my/blog--state-file ".blog-state.eld"
  "Name of the state file kept in the root of each site.")

(defconst my/blog--state-format 4
  "Version of the state file and of the export rules.
Part of the fingerprint: raising it makes every site export in full
once, which is what a change in how pages are produced requires.")

(defvar my/blog--last-site nil
  "Name of the site the last command worked on, offered next time.")

(defvar my/blog--jobs nil
  "Alist of site name -> plist of the export running for that site.")

(defvar my/blog--save-timers nil
  "Alist of site name -> idle timer of the export scheduled by a save.")

;; ============================================================
;; SITES: ACCESS AND CHECKS
;; ============================================================

(defun my/blog--site (name)
  "Return the entry of `my/blog-sites' called NAME."
  (or (assoc name my/blog-sites)
      (user-error "No site called %s in `my/blog-sites'" name)))

(defun my/blog--prop (site prop)
  "Return PROP of SITE, an entry of `my/blog-sites'."
  (plist-get (cdr site) prop))

(defun my/blog--directory (site)
  "Return the Hugo root of SITE, as an absolute directory name."
  (file-name-as-directory (expand-file-name (my/blog--prop site :directory))))

(defun my/blog--sections (site)
  "Return the sections of SITE as a list of (NAME . PLIST)."
  (my/blog--prop site :sections))

(defun my/blog--site-keywords (site)
  "Return the section keywords of SITE."
  (mapcar (lambda (sec) (plist-get (cdr sec) :keyword)) (my/blog--sections site)))

(defun my/blog--silo-keywords ()
  "Return the keywords every note of some silo carries (`my/silos')."
  (when (fboundp 'my/silo-keys)
    (delq nil (mapcar (lambda (key) (my/silo-get key :keyword))
                      (my/silo-keys nil t)))))

(defun my/blog--site-silos (site)
  "Return every silo the sections of SITE take notes from."
  (delete-dups
   (apply #'append (mapcar (lambda (sec) (copy-sequence (plist-get (cdr sec) :silos)))
                           (my/blog--sections site)))))

(defun my/blog--all-silos ()
  "Return every silo named anywhere in `my/blog-sites'."
  (delete-dups (apply #'append (mapcar #'my/blog--site-silos my/blog-sites))))

(defun my/blog--silo-names ()
  "Return every word that, as a section keyword, would select a whole silo.
The silos the sites name and the private ones, and with the registry
of 000-core.el every silo in it, disabled ones too: its key, its folder
and the `:keyword' each of its notes carries -- a silo no site names
yet still has notes that a keyword could select, and its keyword need
not be its name."
  (delete-dups
   (delq nil
         (append (my/blog--all-silos)
                 (my/blog--private-silos)
                 (when (fboundp 'my/silo-keys)
                   (mapcan (lambda (key)
                             (list (symbol-name key)
                                   (my/silo-folder-name key)
                                   (my/silo-get key :keyword)))
                           (my/silo-keys nil t)))))))

(defun my/blog--check-config ()
  "Stop with a readable message when `my/blog-sites' breaks a rule."
  (unless my/blog-sites
    (user-error "No sites in `my/blog-sites'"))
  (let ((silo-names (my/blog--silo-names)))
    (dolist (site my/blog-sites)
      (let ((name (car site))
            (remote (my/blog--prop site :remote))
            (seen '()))
        (unless (stringp (my/blog--prop site :directory))
          (user-error "Site %s has no :directory" name))
        (unless (my/blog--sections site)
          (user-error "Site %s has no :sections" name))
        (dolist (sec (my/blog--sections site))
          (let ((keyword (plist-get (cdr sec) :keyword))
                (silos (plist-get (cdr sec) :silos)))
            (unless (and (stringp keyword) (not (string-empty-p keyword)))
              (user-error "Section %s/%s has no :keyword" name (car sec)))
            (when (member keyword seen)
              (user-error "Site %s: keyword `%s' used by two sections" name keyword))
            (push keyword seen)
            (unless silos
              (user-error "Section %s/%s has no :silos" name (car sec)))
            (when remote
              (when (member keyword silo-names)
                (user-error "Site %s has a :remote, so section %s may not use `%s', the name or keyword of a silo, as keyword: it would publish the whole silo"
                            name (car sec) keyword))
              (let ((private (seq-intersection silos (my/blog--private-silos))))
                (when private
                  (user-error "Site %s has a :remote, so section %s may not take notes from %s"
                              name (car sec) (string-join private ", ")))))))))))

(defun my/blog--read-site ()
  "Return the name of the site to work on, asking when there is a choice."
  (my/blog--check-config)
  (let ((names (mapcar #'car my/blog-sites)))
    (setq my/blog--last-site
          (if (null (cdr names))
              (car names)
            (completing-read "Site: " names nil t nil nil
                             (or my/blog--last-site my/blog-default-site))))))

(defun my/blog--check-site (site)
  "Stop unless the directory of SITE is a Hugo site."
  (let ((dir (my/blog--directory site)))
    (cond
     ((not (file-directory-p dir))
      (user-error "Site %s not found: %s (C-c n x b t creates it)"
                  (car site) dir))
     ((not (seq-some (lambda (name) (file-exists-p (expand-file-name name dir)))
                     my/blog--hugo-config-files))
      (user-error "No Hugo configuration in %s (C-c n x b t writes it)" dir))
     ;; ox-hugo copies images into static/ and refuses to export a note
     ;; with an image when the directory is missing.  `hugo new site'
     ;; creates it, but git does not keep empty directories, so a fresh
     ;; clone of the site repository lacks it.
     (t (make-directory (expand-file-name "static" dir) t)))))

(defun my/blog--check-program (program)
  "Stop unless PROGRAM is on PATH."
  (unless (executable-find program)
    (user-error "%s not found on PATH" program)))

(defun my/blog--require-ox-hugo ()
  "Load ox-hugo or stop with a readable error."
  (unless (require 'ox-hugo nil t)
    (user-error "ox-hugo is not installed (M-x package-install RET ox-hugo)")))

;; ============================================================
;; WHICH NOTES GO WHERE
;; ============================================================

(defun my/blog--notes-root ()
  "Return the notes tree, falling back when 000-core.el is absent."
  (file-name-as-directory
   (expand-file-name my-notes-dir)))

(defun my/blog--silo-of (file)
  "Return the silo FILE is in, as a string, or nil.

With the registry of 000-core.el, the KEY of the silo (`my/silos'), so
that `:silos' in `my/blog-sites' keeps working when a silo's folder is
renamed.  A file in a DISABLED silo is in no silo: it is published
nowhere until the silo is enabled again.  A file in a folder that is no
silo at all -- inbox -- is named by its folder, which is what
`my/blog-private-silos' lists.  Without the registry, the first folder
under the root, as before."
  (let* ((root (my/blog--notes-root))
         (path (expand-file-name file))
         (key (and (fboundp 'my/silo-of) (my/silo-of path t))))
    (cond
     (key (when (my/silo-enabled-p key) (symbol-name key)))
     ((string-prefix-p root path)
      (let ((parts (split-string (substring path (length root)) "/" t)))
        ;; A file directly in the root has no silo.
        (when (cdr parts) (car parts)))))))

(defun my/blog--private-silos ()
  "Return the silos that may feed only sites without a `:remote'.
`my/blog-private-silos' plus every silo marked :private in `my/silos'."
  (delete-dups
   (append (copy-sequence my/blog-private-silos)
           (when (fboundp 'my/silo-keys)
             (mapcar #'symbol-name
                     (my/silo-keys (lambda (key) (my/silo-get key :private))
                                   t))))))

(defun my/blog--excluded-p (file)
  "Non-nil when FILE is under a directory scans must skip.
The rule of `my/notes-files' (000-core.el) for one file: a dot folder
or a dot file below the notes folder."
  (my/notes-hidden-p file (my/blog--notes-root)))

(defun my/blog--sections-of (site file)
  "Return the names of the sections of SITE that FILE belongs to.
By keyword and silo, plus any placement in `my/blog-extra-files-file'.
Nil when FILE is not on that site."
  (when (and (stringp file)
             (string-suffix-p ".org" file)
             (file-exists-p file))
    (let ((found '()))
      (when (and (string-prefix-p (my/blog--notes-root) (expand-file-name file))
                 (not (my/blog--excluded-p file)))
        (let ((silo (my/blog--silo-of file))
              (keywords (denote-extract-keywords-from-path file)))
          (dolist (sec (my/blog--sections site))
            (when (and (member silo (plist-get (cdr sec) :silos))
                       (member (plist-get (cdr sec) :keyword) keywords))
              (push (car sec) found)))))
      (dolist (section (my/blog--extra-sections site file))
        (unless (member section found) (push section found)))
      (nreverse found))))

(defun my/blog--sites-of (file)
  "Return the names of the sites FILE would be published on."
  (seq-filter (lambda (name) (my/blog--sections-of (my/blog--site name) file))
              (mapcar #'car my/blog-sites)))

(defun my/blog--candidates (site)
  "Return every note that belongs to at least one section of SITE.
Sorted by file name, which for Denote notes is creation order."
  (let ((root (my/blog--notes-root))
        (files '()))
    (dolist (silo (my/blog--site-silos site))
      (let ((dir (expand-file-name silo root)))
        (dolist (file (my/notes-files dir "\\.org\\'" t))
          (when (my/blog--sections-of site file)
            (push file files)))))
    (dolist (entry (my/blog--extra-files))
      (when (and (file-exists-p (car entry))
                 (my/blog--extra-sections site (car entry)))
        (push (car entry) files)))
    ;; The order decides which of two colliding URLs is kept: the
    ;; older note's.
    (sort (delete-dups files)
          (lambda (a b) (string< (file-name-nondirectory a)
                                 (file-name-nondirectory b))))))

;; ============================================================
;; FILES PLACED BY HAND
;; ============================================================

(defvar my/blog--extra-cache nil
  "(FILE MTIME . ENTRIES) of the last read of `my/blog-extra-files-file'.
A plan asks for every note whether it was placed by hand; reading the
list once per note would mean thousands of reads per journal export.")

(defun my/blog--extra-files ()
  "Return the entries of `my/blog-extra-files-file', paths expanded.
Each entry is (FILE (SITE . SECTION) ...).  A missing or unreadable
list is an empty one.  Re-read only when the file changes."
  (let ((mtime (my/blog--mtime my/blog-extra-files-file)))
    (if (and my/blog--extra-cache
             (equal (car my/blog--extra-cache) my/blog-extra-files-file)
             (equal (cadr my/blog--extra-cache) mtime))
        (cddr my/blog--extra-cache)
      (let* ((data (and mtime
                        (condition-case nil
                            (with-temp-buffer
                              (insert-file-contents my/blog-extra-files-file)
                              (read (current-buffer)))
                          (error
                           (message "Blog: %s is not a readable list"
                                    my/blog-extra-files-file)
                           nil))))
             (entries (mapcar (lambda (entry)
                                (cons (expand-file-name (car entry)) (cdr entry)))
                              (seq-filter (lambda (entry)
                                            (and (consp entry) (stringp (car entry))))
                                          (and (listp data) data)))))
        (setq my/blog--extra-cache (cons my/blog-extra-files-file (cons mtime entries)))
        entries))))

(defun my/blog--extra-sections (site file)
  "Return the sections of SITE that FILE was placed in by hand.
A placement in a section the site does not have (any more) is ignored;
otherwise its pages would land in a directory nobody prunes."
  (let ((entry (assoc (expand-file-name file) (my/blog--extra-files))))
    (delq nil (mapcar (lambda (placement)
                        (when (and (equal (car placement) (car site))
                                   (assoc (cdr placement) (my/blog--sections site)))
                          (cdr placement)))
                      (cdr entry)))))

(defun my/blog--write-extra-files (entries)
  "Write ENTRIES, a list of (FILE (SITE . SECTION) ...), as the list."
  (let ((entries (sort (seq-filter #'cdr entries)
                       (lambda (a b) (string< (car a) (car b))))))
    (make-directory (file-name-directory my/blog-extra-files-file) t)
    (with-temp-file my/blog-extra-files-file
      (insert ";; -*- mode: lisp-data -*-\n"
              ";; Org files outside the silos, placed on Hugo sites by hand.\n"
              ";; Read by modules/700-output/746-blog.el; written by C-c n x b f / F.\n"
              ";; Entry: (FILE (SITE . SECTION) ...)\n(")
      (let ((first t))
        (dolist (entry entries)
          (insert (if first "" "\n "))
          (setq first nil)
          (prin1 (cons (abbreviate-file-name (car entry)) (cdr entry)) (current-buffer))))
      (insert ")\n"))
    ;; Two writes within the file system's time resolution would keep
    ;; the same modification time; forget the cached copy outright.
    (setq my/blog--extra-cache nil)))

;;;###autoload
(defun my/blog-place-file (file site-names section)
  "Place Org FILE on the sites SITE-NAMES, in SECTION of each.
For files outside the silos, which no keyword can reach.  The choice
is recorded in `my/blog-extra-files-file' and replaces any earlier
placement of FILE on those sites.  The page appears at the site's next
export; an autostart site exports at once."
  (interactive
   (let* ((file (expand-file-name
                 (read-file-name "Org file to publish: " nil
                                 (and buffer-file-name
                                      (string-suffix-p ".org" buffer-file-name)
                                      buffer-file-name)
                                 t nil
                                 (lambda (f) (or (file-directory-p f)
                                                 (string-suffix-p ".org" f))))))
          (names (progn (my/blog--check-config) (mapcar #'car my/blog-sites)))
          (sites (completing-read-multiple
                  (format "Sites (comma-separated, default all: %s): "
                          (string-join names ","))
                  names nil t nil nil (string-join names ",")))
          ;; Only sections every chosen site has: one answer for all.
          (common (seq-reduce
                   (lambda (acc name)
                     (seq-intersection
                      acc (mapcar #'car (my/blog--sections (my/blog--site name)))))
                   (cdr sites)
                   (mapcar #'car (my/blog--sections (my/blog--site (car sites)))))))
     (unless common
       (user-error "The chosen sites share no section"))
     (list file sites (completing-read "Section: " common nil t))))
  (unless (string-suffix-p ".org" file)
    (user-error "Only Org files can be exported: %s" file))
  (let* ((path (expand-file-name file))
         (entries (my/blog--extra-files))
         (old (cdr (assoc path entries)))
         (kept (seq-remove (lambda (p) (member (car p) site-names)) old))
         (placements (append kept (mapcar (lambda (name) (cons name section))
                                          site-names))))
    (my/blog--write-extra-files
     (cons (cons path placements) (assoc-delete-all path entries)))
    (message "%s -> %s"
             (file-name-nondirectory path)
             (mapconcat (lambda (p) (format "%s/%s" (car p) (cdr p))) placements ", "))
    (my/blog--export-autostart-sites site-names)))

;;;###autoload
(defun my/blog-unplace-file (file)
  "Take FILE, placed by hand, off every site.
Its pages disappear at each site's next export; an autostart site
exports at once."
  (interactive
   (let ((entries (my/blog--extra-files)))
     (unless entries (user-error "No files placed by hand"))
     (list (completing-read "Take off the sites: "
                            (mapcar (lambda (e) (abbreviate-file-name (car e))) entries)
                            nil t))))
  (let* ((path (expand-file-name file))
         (entries (my/blog--extra-files))
         (sites (mapcar #'car (cdr (assoc path entries)))))
    (my/blog--write-extra-files (assoc-delete-all path entries))
    (message "%s taken off %s" (file-name-nondirectory path) (string-join sites ", "))
    (my/blog--export-autostart-sites sites)))

(defun my/blog--export-autostart-sites (site-names)
  "Start a background export of each autostart site among SITE-NAMES."
  (dolist (name site-names)
    (let ((site (assoc name my/blog-sites)))
      (when (and site
                 (my/blog--autostart-p site)
                 (file-directory-p (my/blog--directory site)))
        (condition-case err
            (my/blog--start name (list :write t :quiet t))
          (error (message "Blog, %s: %s" name (error-message-string err))))))))

;; ============================================================
;; URLS
;; ============================================================

(defun my/blog--ascii (string)
  "Return STRING transliterated to lower-case ASCII, hyphen-separated.
Diacritics are decomposed and dropped; `ł', which Unicode does not
decompose, is mapped by hand.  Whatever is still not ASCII goes."
  (let* ((s (replace-regexp-in-string "ł" "l" (downcase string)))
         ;; Decomposition splits "ó" into "o" plus a combining accent;
         ;; the accent is non-ASCII and is dropped before anything else
         ;; is turned into a hyphen, or "żółw" would become "z-o-lw".
         (s (ucs-normalize-NFD-string s))
         (s (replace-regexp-in-string "[[:nonascii:]]+" "" s))
         (s (replace-regexp-in-string "[^a-z0-9-]+" "-" s))
         (s (replace-regexp-in-string "-+" "-" s)))
    (string-trim s "-" "-")))

(defun my/blog--slug (file)
  "Return the URL slug of FILE according to `my/blog-url-source'.
A file that is not a Denote note has neither identifier nor title in
its name; its whole base name, transliterated, is the slug."
  (let ((id (denote-retrieve-filename-identifier file)))
    (if (null id)
        (my/blog--ascii (file-name-base file))
      (let* ((title (denote-retrieve-filename-title file))
             (from-title (and title (my/blog--ascii title))))
        (if (and (eq my/blog-url-source 'title)
                 from-title
                 (not (string-empty-p from-title)))
            from-title
          (downcase id))))))

;; ============================================================
;; STATE: WHAT THE LAST RUN SAW
;; ============================================================

(defun my/blog--mtime (file)
  "Return the modification time of FILE as a float, or nil."
  (when-let* ((attrs (file-attributes file)))
    (float-time (file-attribute-modification-time attrs))))

(defun my/blog--state-path (site)
  "Return the path of the state file of SITE."
  (expand-file-name my/blog--state-file (my/blog--directory site)))

(defun my/blog--fingerprint (site)
  "Return what, when changed, requires SITE to be exported in full."
  (list my/blog--state-format
        my/blog-url-source
        my/blog-link-style
        (my/blog--prop site :broken-links)
        (my/blog--sections site)))

(defun my/blog--read-state (site)
  "Return the state plist of SITE, or nil when there is none."
  (let ((path (my/blog--state-path site)))
    (when (file-readable-p path)
      (condition-case nil
          (with-temp-buffer
            (insert-file-contents path)
            (let ((state (read (current-buffer))))
              (and (equal (plist-get state :format) my/blog--state-format)
                   state)))
        ;; A damaged state file is treated as a missing one: the next
        ;; run exports everything and writes a new file.
        (error nil)))))

(defun my/blog--write-state (site state)
  "Write STATE, a plist, as the state file of SITE."
  (with-temp-file (my/blog--state-path site)
    (let ((print-length nil) (print-level nil))
      (insert ";; Written by 746-blog.el; safe to delete (costs one full export).\n")
      (prin1 state (current-buffer))
      (insert "\n"))))

(defun my/blog--hash-to-alist (table)
  "Return the entries of hash TABLE as an alist."
  (let ((alist '()))
    (maphash (lambda (k v) (push (cons k v) alist)) table)
    alist))

(defun my/blog--alist-to-hash (alist)
  "Return ALIST as an `equal' hash table."
  (let ((table (make-hash-table :test #'equal :size (max 16 (length alist)))))
    (dolist (cell alist) (puthash (car cell) (cdr cell) table))
    table))

;; ============================================================
;; READING NOTES: INCLUDES AND LINKS
;; ============================================================

(defun my/blog--read-refs (file)
  "Return (INCLUDES LINKS) of FILE.
INCLUDES are the absolute paths FILE pulls in with #+INCLUDE; LINKS
the identifiers of its `denote:' links and of the notes its `file:'
links point at."
  (let ((dir (file-name-directory (expand-file-name file)))
        (includes '())
        (links '())
        (case-fold-search t))
    (with-temp-buffer
      (insert-file-contents file)
      (goto-char (point-min))
      (while (re-search-forward
              "^[ \t]*#\\+include:[ \t]*\\(?:\"\\([^\"\n]+\\)\"\\|\\([^ \t\n]+\\)\\)"
              nil t)
        (let ((target (or (match-string 1) (match-string 2))))
          ;; Drop the search part: "file.org::#heading".
          (push (expand-file-name (car (split-string target "::")) dir) includes)))
      (goto-char (point-min))
      (while (re-search-forward "\\[\\[denote:\\([^]:]+\\)" nil t)
        (push (match-string-no-properties 1) links))
      ;; A file: link to a note is exported like a denote: link to its
      ;; identifier (`my/blog--file-link-export-function').
      (goto-char (point-min))
      (while (re-search-forward "\\[\\[file:\\([^]:\n]+\\)" nil t)
        (let ((name (file-name-nondirectory (match-string-no-properties 1))))
          (when-let* (((my/blog--note-file-p name))
                      (id (denote-retrieve-filename-identifier name)))
            (push id links)))))
    (list (nreverse includes) (delete-dups (nreverse links)))))

(defun my/blog--refs (file cache)
  "Return (INCLUDES LINKS) of FILE, re-reading it only when changed.
CACHE maps files to (MTIME INCLUDES LINKS) and is updated in place."
  (let ((mtime (my/blog--mtime file))
        (hit (gethash file cache)))
    (if (and hit (equal (car hit) mtime))
        (cdr hit)
      (let ((refs (my/blog--read-refs file)))
        (puthash file (cons mtime refs) cache)
        refs))))

(defun my/blog--include-closure (file cache)
  "Return every file FILE pulls in through #+INCLUDE, directly or not.
Org expands an include inside an included file too, so the text of all
of them is on FILE's page.  Each file once, FILE itself never (a cycle
of includes ends); a file that cannot be read is listed and not followed
-- the export of FILE fails on it anyway.  CACHE as for `my/blog--refs'."
  (let ((seen (list (expand-file-name file)))
        (todo (car (my/blog--refs file cache)))
        (found '()))
    (while todo
      (let ((next (pop todo)))
        (unless (member next seen)
          (push next seen)
          (push next found)
          (when (file-readable-p next)
            (setq todo (append todo (car (my/blog--refs next cache))))))))
    (nreverse found)))

;; ============================================================
;; PLAN
;; ============================================================

(defun my/blog--section-dir (site section)
  "Return content/SECTION/ of SITE."
  (file-name-as-directory
   (expand-file-name (concat "content/" section) (my/blog--directory site))))

(defun my/blog--page-file (site section slug)
  "Return the Markdown file of SLUG in SECTION of SITE."
  (expand-file-name (concat slug ".md") (my/blog--section-dir site section)))

(defun my/blog--stamp (file cache)
  "Return the modification times of FILE and of what it includes, a list.
Every file of `my/blog--include-closure': a change in an include of an
include changes the page too (until 2026-10-29 only the note's own
includes counted).  CACHE as for `my/blog--refs'."
  (mapcar #'my/blog--mtime (cons file (my/blog--include-closure file cache))))

(defvar my/blog--foreign-index-cache nil
  "Alist of site name -> (MTIME . INDEX) read from other sites' state.")

(defun my/blog--site-url (site)
  "Return the `:url' of SITE without its trailing slash, or nil."
  (when-let* ((url (my/blog--prop site :url)))
    (string-remove-suffix "/" url)))

(defun my/blog--link-sites (site)
  "Return the other sites SITE may link to, in `my/blog-sites' order.
A site needs a `:url' to be linked to.  A site with a `:remote' links
only to sites that also have one: a page on a server must not point
at a laptop-only site, which its readers cannot reach and which may
hold private notes."
  (seq-filter (lambda (other)
                (and (not (equal (car other) (car site)))
                     (my/blog--site-url other)
                     (or (not (my/blog--prop site :remote))
                         (my/blog--prop other :remote))))
              my/blog-sites))

(defun my/blog--published-index (site)
  "Return identifier -> (SECTION . SLUG) of SITE as of its last run.
Read from the site's state file, cached by modification time: what
another site has actually exported, not what it would export now."
  (let* ((path (my/blog--state-path site))
         (mtime (my/blog--mtime path))
         (hit (cdr (assoc (car site) my/blog--foreign-index-cache))))
    (if (and hit (equal (car hit) mtime))
        (cdr hit)
      (let ((index (my/blog--alist-to-hash
                    (plist-get (my/blog--read-state site) :index))))
        (setf (alist-get (car site) my/blog--foreign-index-cache nil nil #'equal)
              (cons mtime index))
        index))))

(defun my/blog--targets (site index)
  "Return identifier -> (SECTION SLUG BASE) for links from SITE.
INDEX is the site's own; BASE is nil for its pages.  A note on no own
page but on a site from `my/blog--link-sites' gets the first such
site's page, BASE being that site's `:url'."
  (let ((targets (make-hash-table :test #'equal :size (hash-table-count index))))
    (maphash (lambda (id page) (puthash id (list (car page) (cdr page) nil) targets))
             index)
    (dolist (other (my/blog--link-sites site))
      (let ((base (my/blog--site-url other)))
        (maphash (lambda (id page)
                   (unless (gethash id targets)
                     (puthash id (list (car page) (cdr page) base) targets)))
                 (my/blog--published-index other))))
    targets))

(defun my/blog--changed-ids (old new)
  "Return identifiers whose page differs between hash tables OLD and NEW."
  (let ((changed '()))
    (maphash (lambda (id page) (unless (equal page (gethash id old)) (push id changed)))
             new)
    (maphash (lambda (id _) (unless (gethash id new) (push id changed))) old)
    changed))

(defun my/blog--plan (site &optional full)
  "Work out what an export of SITE would do, writing nothing.
With FULL, every page counts as needing an export.  Returns a plist:
  :ready    list of (FILE SECTION SLUG) on the site
  :todo     the part of :ready that needs exporting
  :refused  list of (FILE REASON) that will not be exported
  :stale    .md files in the section directories no note produces
  :index    identifier -> (SECTION . SLUG) of the notes in :ready
  :targets  identifier -> (SECTION SLUG BASE) of every note a link may
            reach: the site's own (BASE nil) and those of other sites
            this site may link to (BASE their `:url')
  :index-changed  non-nil when :index differs from the last run's
  :cache    file -> (MTIME INCLUDES LINKS), for the state file
  :stamps   file -> times of the note and its includes at last export
  :full     non-nil when every page is exported"
  (let* ((state (my/blog--read-state site))
         (full (or full
                   (null state)
                   (not (equal (plist-get state :fingerprint)
                               (my/blog--fingerprint site)))))
         (cache (my/blog--alist-to-hash (plist-get state :cache)))
         (stamps (my/blog--alist-to-hash (plist-get state :stamps)))
         (old-index (my/blog--alist-to-hash (plist-get state :index)))
         (old-targets (my/blog--alist-to-hash (plist-get state :targets)))
         (retry (plist-get state :retry))
         (taken (make-hash-table :test #'equal))
         (index (make-hash-table :test #'equal))
         (candidates (my/blog--candidates site))
         (on-site (make-hash-table :test #'equal))
         (ready '())
         (refused '()))
    (dolist (file candidates) (puthash file t on-site))
    (dolist (file candidates)
      (let* ((sections (my/blog--sections-of site file))
             (section (car sections))
             (slug (my/blog--slug file))
             (key (concat section "/" slug))
             (foreign (seq-remove (lambda (f) (gethash f on-site))
                                  (my/blog--include-closure file cache))))
        (cond
         ((cdr sections)
          (push (list file (format "keywords of several sections: %s"
                                   (string-join sections ", ")))
                refused))
         ((and (my/blog--prop site :remote)
               (member (my/blog--silo-of file) (my/blog--private-silos)))
          (push (list file "in a private silo, and this site has a server")
                refused))
         (foreign
          (push (list file (format "includes a note not on this site: %s"
                                   (mapconcat #'abbreviate-file-name foreign ", ")))
                refused))
         ((gethash key taken)
          (push (list file (format "URL /%s/ already taken by %s" key
                                   (file-name-nondirectory (gethash key taken))))
                refused))
         (t
          (puthash key file taken)
          (push (list file section slug) ready)))))
    (setq ready (nreverse ready))
    (dolist (entry ready)
      (let ((id (denote-retrieve-filename-identifier (nth 0 entry))))
        (when id (puthash id (cons (nth 1 entry) (nth 2 entry)) index))))
    (let* ((targets (my/blog--targets site index))
           (changed (my/blog--changed-ids old-targets targets))
           (todo '())
           (stale '()))
      (dolist (entry ready)
        (let* ((file (nth 0 entry))
               (refs (my/blog--refs file cache)))
          (when (or full
                    (not (file-exists-p
                          (my/blog--page-file site (nth 1 entry) (nth 2 entry))))
                    (member file retry)
                    (not (equal (gethash file stamps)
                                (my/blog--stamp file cache)))
                    (seq-intersection (nth 1 refs) changed))
            (push entry todo))))
      (dolist (sec (my/blog--sections site))
        (let* ((dir (my/blog--section-dir site (car sec)))
               (wanted (delq nil (mapcar (lambda (e)
                                           (when (equal (nth 1 e) (car sec))
                                             (concat (nth 2 e) ".md")))
                                         ready))))
          (when (file-directory-p dir)
            (dolist (f (directory-files dir t "\\.md\\'"))
              (let ((name (file-name-nondirectory f)))
                ;; _index.md and friends are hand-written section pages.
                (unless (or (string-prefix-p "_" name) (member name wanted))
                  (push f stale)))))))
      ;; Forget notes that are no longer candidates, so the cache does
      ;; not grow with every note that was ever published.
      (maphash (lambda (f _) (unless (gethash f on-site) (remhash f cache))) cache)
      (maphash (lambda (f _) (unless (gethash f on-site) (remhash f stamps))) stamps)
      (list :ready ready
            :todo (nreverse todo)
            :refused (nreverse refused)
            :stale (nreverse stale)
            :index index
            :targets targets
            :index-changed (and (my/blog--changed-ids old-index index) t)
            :cache cache
            :stamps stamps
            :full full))))

;; ============================================================
;; EXPORT OF ONE NOTE
;; ============================================================

(defun my/blog--link-export-function (targets)
  "Return an `:export' function for `denote:' links resolved by TARGETS.
TARGETS maps identifiers to (SECTION SLUG BASE), see `my/blog--targets'.
A link to a page of the same site (BASE nil) is written in
`my/blog-link-style'; a link to another site's page is an absolute
link below that site's BASE; `::#custom-id' anchors are kept.  Any
other link becomes its description alone, so nothing about a note that
is not published leaves the machine except the words the page itself
uses for it.  A format other than `md' gets the description too: the
function is only installed for Hugo exports."
  (lambda (link description format)
    (let* ((parts (split-string link "::"))
           (search (cadr parts))
           (target (gethash (car parts) targets))
           (text (or description "")))
      (if (and target (eq format 'md))
          (let* ((section (nth 0 target))
                 (slug (nth 1 target))
                 (base (nth 2 target))
                 (label (if (string-empty-p text) slug text))
                 (anchor (if (and search (string-prefix-p "#" search)) search "")))
            (cond
             (base (format "[%s](%s/%s/%s/%s)" label base section slug anchor))
             ((eq my/blog-link-style 'relref)
              (format "[%s]({{< relref \"/%s/%s%s\" >}})" label section slug anchor))
             (t (format "[%s](/%s/%s/%s)" label section slug anchor))))
        text))))

(defconst my/blog--note-file-regexp
  "\\.\\(?:org\\|md\\|txt\\)\\(?:\\.gpg\\|\\.age\\)?\\'"
  "Extensions of the files Denote keeps notes in, encrypted or not.")

(defun my/blog--note-file-p (path)
  "Non-nil when PATH names a file of a type Denote keeps notes in.
Org, Markdown and plain text, encrypted or not, and whatever other
type `denote-file-type' knows."
  (or (string-match-p my/blog--note-file-regexp path)
      (and (fboundp 'denote-file-has-supported-extension-p)
           (denote-file-has-supported-extension-p path))))

(defun my/blog--file-link-export-function (targets)
  "Return an `:export' function for `file:' links to notes, by TARGETS.
A link to a file of a note type (`my/blog--note-file-p') is exported as
a `denote:' link to the identifier in its name would be: a link to the
note's page when a site has one, its description otherwise -- empty
without one.  Left to ox-hugo, such a link would put the note's file
name into the page (a relref, or a plain link for Markdown and text),
and a link with a heading search would make Org offer to create the
heading in the other note when it is missing.  A search in the file is
dropped: the export function receives the path alone.  Any other file
-- an image, a PDF -- gives nil, and ox-hugo copies it into the site as
before."
  (let ((denote-export (my/blog--link-export-function targets)))
    (lambda (path description format &optional _info)
      (when (my/blog--note-file-p path)
        (funcall denote-export
                 (or (denote-retrieve-filename-identifier (file-name-nondirectory path)) "")
                 description format)))))

(defun my/blog--link-parameters (targets)
  "Return `org-link-parameters' with the site's export for `denote' and `file'."
  (let* ((params (copy-alist org-link-parameters))
         (denote-params (copy-sequence (cdr (assoc "denote" params))))
         (file-params (copy-sequence (cdr (assoc "file" params)))))
    (append (list (cons "denote" (plist-put denote-params :export
                                            (my/blog--link-export-function targets)))
                  (cons "file" (plist-put file-params :export
                                          (my/blog--file-link-export-function targets))))
            (assoc-delete-all "file" (assoc-delete-all "denote" params)))))

(defun my/blog--escape-shortcodes-filter (text _backend _info)
  "Export filter: TEXT of a piece of code or verbatim, its shortcodes escaped.
In a note, a Hugo shortcode meant to run is written as an export snippet
\(@@hugo:...@@) or block (#+begin_export hugo); one inside =verbatim=,
~code~ or a source or example block is an example, to be shown.
ox-hugo escapes those only in source blocks of a few languages, and not
in verbatim or code at all: function_helper.org's example of a relref,
on the docs site, made `hugo server' exit (2026-10-28)."
  (my/hugo-escape-shortcodes text))

(defun my/blog--with-escape (filters)
  "Return FILTERS, an export filter list, with the shortcode escape first."
  (cons #'my/blog--escape-shortcodes-filter filters))

(defvar org-export-filter-verbatim-functions)
(defvar org-export-filter-code-functions)
(defvar org-export-filter-src-block-functions)
(defvar org-export-filter-inline-src-block-functions)
(defvar org-export-filter-example-block-functions)
(defvar org-export-filter-fixed-width-functions)

(defun my/blog--drop-place-keywords ()
  "Delete ox-hugo's keywords for the place of a page from this buffer.
A note may carry them, and its page would land where this module neither
looks for it nor removes it.  Lines shown in a block are text and stay."
  (let ((case-fold-search t))
    (goto-char (point-min))
    (while (re-search-forward
            "^[ \t]*#\\+hugo_\\(?:base_dir\\|section\\|bundle\\):.*\n?" nil t)
      (let ((start (match-beginning 0))
            (end (match-end 0)))
        (when (save-excursion (goto-char start)
                              (eq (org-element-type (org-element-at-point)) 'keyword))
          (delete-region start end)
          (goto-char start))))))

(defun my/blog--export-file (site file section slug targets)
  "Export FILE to SECTION of SITE as SLUG, resolving links through TARGETS.
Returns the path of the Markdown file written."
  ;; Before the `let': its bindings read ox-hugo's own defaults.
  (my/blog--require-ox-hugo)
  (let* ((keywords (append (my/blog--site-keywords site) (my/blog--silo-keywords)))
         (org-hugo-anchor-functions (my/hugo-unique-anchor-functions))
         (org-hugo-base-dir (my/blog--directory site))
         (org-hugo-section section)
         ;; The section keywords mark where a note goes, and a silo's
         ;; keyword where it is kept; neither says what it is about, so
         ;; they are not shown as tags.
         (org-hugo-tag-processing-functions
          (append org-hugo-tag-processing-functions
                  (list (lambda (tags _info) (seq-difference tags keywords)))))
         (org-export-with-broken-links (my/blog--prop site :broken-links))
         (org-export-filter-parse-tree-functions
          (remq 'my/org-export-denote-links-to-text org-export-filter-parse-tree-functions))
         (org-link-parameters (my/blog--link-parameters targets))
         ;; No code of a note runs while it is exported: exports start on
         ;; their own, after a save or from a timer, and notes arrive from
         ;; outside too (Syncthing, the Obsidian import, Readwise).  A
         ;; source block keeps its code on the page, its results are not
         ;; computed (outside review 2026-10-27).
         (org-export-use-babel nil)
         ;; Nor a macro defined as (eval ...), unless the site allows it
         ;; (`my/org-export-block-eval-macros', 000-core.el).
         (my/org-export-block-eval-macros (not (my/blog--prop site :eval-macros)))
         ;; Shortcodes in code and verbatim are examples, shown as
         ;; written (`my/blog--escape-shortcodes-filter').
         (org-export-filter-verbatim-functions
          (my/blog--with-escape org-export-filter-verbatim-functions))
         (org-export-filter-code-functions
          (my/blog--with-escape org-export-filter-code-functions))
         (org-export-filter-src-block-functions
          (my/blog--with-escape org-export-filter-src-block-functions))
         (org-export-filter-inline-src-block-functions
          (my/blog--with-escape org-export-filter-inline-src-block-functions))
         (org-export-filter-example-block-functions
          (my/blog--with-escape org-export-filter-example-block-functions))
         (org-export-filter-fixed-width-functions
          (my/blog--with-escape org-export-filter-fixed-width-functions)))
    (with-temp-buffer
      (insert (format "#+export_file_name: %s\n" slug))
      (insert-file-contents file)
      (let ((case-fold-search t))
        ;; A file without a date would sort after every dated page.  A
        ;; note has one in its identifier; for another file
        ;; (function_helper.org) the modification time is the closest
        ;; fact -- for a note it would be, in a fresh clone, the moment
        ;; of the checkout.
        (unless (save-excursion (goto-char (point-min))
                                (re-search-forward "^#\\+date:" nil t))
          (insert (format-time-string
                   "#+date: [%Y-%m-%d %a %H:%M]\n"
                   (let ((id (denote-retrieve-filename-identifier file)))
                     (or (and id (ignore-errors (date-to-time id)))
                         (file-attribute-modification-time
                          (file-attributes file))))))))
      (save-excursion
        (goto-char (point-max))
        ;; The theme draws the table of contents; one written by ox-hugo
        ;; from a file's own `toc:' option would appear a second time.
        ;; At the end, because a later #+options line overrides an
        ;; earlier one.
        (insert "\n#+options: toc:nil\n"))
      ;; Relative links, images and #+INCLUDE paths resolve against the
      ;; note's own directory, as they would in the note's buffer.
      (setq default-directory (file-name-directory (expand-file-name file)))
      ;; Mode hooks set up fonts, visual fill, transclusion and more,
      ;; none of which an export needs.
      (delay-mode-hooks (org-mode))
      (my/blog--drop-place-keywords)
      (goto-char (point-min))
      ;; ox-hugo reports each file it writes; thousands of such lines
      ;; would bury everything else in *Messages*.
      (let* ((inhibit-message t)
             (message-log-max nil)
             (page (my/blog--page-file site section slug))
             (written (org-hugo-export-to-md)))
        ;; A page anywhere else would stay when the note is unpublished.
        (unless (and written (file-equal-p written page))
          (when (and written (file-exists-p written))
            (delete-file written))
          (error "The page was not written to %s" page))
        written))))

(defun my/blog--save-notes ()
  "Save every modified buffer visiting a file in the notes tree.
The export reads files from disk; an unsaved paragraph would otherwise
be missing from the page.  Returns the number of buffers saved."
  (let ((root (my/blog--notes-root))
        (saved 0))
    (dolist (buf (buffer-list))
      (with-current-buffer buf
        (when (and buffer-file-name
                   (buffer-modified-p)
                   (string-prefix-p root (expand-file-name buffer-file-name)))
          (save-buffer)
          (setq saved (1+ saved)))))
    saved))

;; ============================================================
;; REPORT
;; ============================================================

(defun my/blog--table (rows)
  "Return ROWS, a list of (A B) string pairs, as Org table lines."
  (mapconcat (lambda (row)
               (format "| %s | %s |"
                       (replace-regexp-in-string "|" "\\\\vert{}" (nth 0 row))
                       (replace-regexp-in-string "|" "\\\\vert{}" (nth 1 row))))
             rows "\n"))

(define-minor-mode my/blog-report-mode
  "Read-only report of a blog export; `q' closes its window.
A minor mode, because binding `q' with `local-set-key' would change
`org-mode-map' and so every Org buffer."
  :lighter nil
  :keymap (let ((map (make-sparse-keymap)))
            (define-key map (kbd "q") #'quit-window)
            map))

(defun my/blog--write-report (site job)
  "Fill the report buffer from JOB, an export of SITE.  Do not show it."
  (let* ((plan (plist-get job :plan))
         (write (plist-get job :write))
         (removed (plist-get job :removed))
         (kept (plist-get job :kept))
         (pages (if write (reverse (plist-get job :done)) (plist-get plan :todo)))
         (failed (reverse (plist-get job :failed)))
         (refused (plist-get plan :refused))
         (name (lambda (f) (file-name-nondirectory f)))
         (short (lambda (f) (format "%s/%s"
                                    (file-name-nondirectory
                                     (directory-file-name (file-name-directory f)))
                                    (file-name-nondirectory f)))))
    (with-current-buffer (get-buffer-create my/blog-report-buffer)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "#+title: Blog export — %s, %s, %s\n\n"
                        (car site)
                        (cond ((not write) "dry run")
                              ((plist-get plan :full) "full")
                              (t "changes only"))
                        (format-time-string "%Y-%m-%d %H:%M"))
                (format "Site: %s%s\n" (abbreviate-file-name (my/blog--directory site))
                        (if (my/blog--prop site :remote)
                            (format " -> %s" (my/blog--prop site :remote))
                          " (laptop only)"))
                (format "Pages on the site: %d\n\n" (length (plist-get plan :ready))))
        (insert (format "* %s (%d)\n" (if write "Exported" "Would export") (length pages)))
        (when pages
          (insert (my/blog--table
                   (mapcar (lambda (e) (list (funcall name (nth 0 e))
                                             (format "/%s/%s/" (nth 1 e) (nth 2 e))))
                           pages))
                  "\n"))
        (insert (format "\n* Refused (%d)\n" (length refused)))
        (when refused
          (insert (my/blog--table
                   (mapcar (lambda (r) (list (funcall name (car r)) (cadr r))) refused))
                  "\n"))
        (when failed
          (insert (format "\n* Failed (%d)\n" (length failed))
                  (my/blog--table
                   (mapcar (lambda (r) (list (funcall name (car r)) (cadr r))) failed))
                  "\n"))
        (cond
         ((not write)
          (insert (format "\n* Would remove from the site (%d)\n"
                          (length (plist-get plan :stale))))
          (dolist (f (plist-get plan :stale)) (insert "- " (funcall short f) "\n")))
         (t
          (insert (format "\n* Removed from the site (%d)\n" (length removed)))
          (dolist (f removed) (insert "- " (funcall short f) "\n"))
          (when kept
            (insert (format "\n* Not published any more, still on the site (%d)\n"
                            (length kept)))
            (dolist (f kept) (insert "- " (funcall short f) "\n")))))
        (goto-char (point-min))
        (delay-mode-hooks (org-mode))
        (setq buffer-read-only t)
        (my/blog-report-mode 1)))))

(defun my/blog--summary (site job)
  "Return the one-line summary of JOB, an export of SITE."
  (let* ((plan (plist-get job :plan))
         (write (plist-get job :write))
         (refused (length (plist-get plan :refused)))
         (failed (length (plist-get job :failed)))
         (removed (length (plist-get job :removed)))
         (kept (length (plist-get job :kept)))
         (parts (delq nil
                      (list (format "%d %s" (if write
                                                (length (plist-get job :done))
                                              (length (plist-get plan :todo)))
                                    (if write "exported" "to export"))
                            (unless write
                              (format "%d to remove" (length (plist-get plan :stale))))
                            (when (> removed 0) (format "%d removed" removed))
                            (when (> kept 0) (format "%d no longer published, kept" kept))
                            (when (> refused 0) (format "%d refused" refused))
                            (when (> failed 0) (format "%d FAILED" failed))))))
    (format "%s%s: %s%s"
            (car site)
            (if write "" " (dry run)")
            (string-join parts ", ")
            (if (or (> refused 0) (> failed 0) (not write))
                (concat "  — details: "
                        ;; The command has no global key; its menu path
                        ;; is the way to reach it when the menu exists.
                        (if (fboundp 'my/transient-append)
                            "C-c n x b l"
                          "M-x my/blog-show-report"))
              ""))))

;; ============================================================
;; RUNNING AN EXPORT
;; ============================================================

(defun my/blog--schedule (function)
  "Call FUNCTION when Emacs is next idle, shortly.
The time is taken relative to the current idle period, the way the
Elisp manual recommends for chained idle timers; a plain short delay
set from inside an idle timer would wait for the next idle period."
  (run-with-idle-timer (if (current-idle-time)
                           (time-add (current-idle-time) 0.05)
                         0.2)
                       nil function))

(defun my/blog--finish (site job)
  "Complete JOB, an export of SITE: prune, save state, report, call back.
The job is taken off `my/blog--jobs' even when this fails; otherwise
every later request for the site would wait for a run that is over."
  (let* ((plan (plist-get job :plan))
         (stale (plist-get plan :stale))
         (name (car site))
         (ok (null (plist-get job :failed))))
    (unwind-protect
        (my/blog--finish-1 site job plan stale name)
      (setq my/blog--jobs (assoc-delete-all name my/blog--jobs)))
    (when-let* ((callback (plist-get job :on-done)))
      (funcall callback ok))
    (when (plist-get job :again)
      (my/blog--start name (list :write t :quiet t)))
    ;; Pages appeared, went or moved: autostart sites that link here
    ;; may have links to turn into text or back.
    (when (and (plist-get job :write) (plist-get plan :index-changed))
      (my/blog--export-autostart-sites
       (mapcar #'car
               (seq-filter (lambda (other)
                             (member (car site)
                                     (mapcar #'car (my/blog--link-sites other))))
                           my/blog-sites))))))

(defun my/blog--images-dir (site)
  "Return static/ox-hugo/ of SITE, where ox-hugo copies the images of notes."
  (file-name-as-directory
   (expand-file-name "static/ox-hugo" (my/blog--directory site))))

(defun my/blog--orphan-images (site &optional ignoring)
  "Return the images in static/ox-hugo/ of SITE no page refers to.
Pages in IGNORING, a list of files about to be removed, do not count.
ox-hugo copies an image there when it exports a note, and removes
nothing: an image of a note taken off the site stays, and would be
uploaded with the site (outside review 2026-10-27)."
  (let ((images (my/blog--images-dir site)))
    (when (file-directory-p images)
      (let ((used (make-hash-table :test #'equal)))
        (dolist (page (directory-files-recursively
                       (expand-file-name "content" (my/blog--directory site)) "\\.md\\'"))
          (unless (member page ignoring)
            (with-temp-buffer
              (insert-file-contents page)
              (goto-char (point-min))
              (while (re-search-forward "/ox-hugo/\\([^\"')> \t\n]+\\)" nil t)
                (puthash (match-string 1) t used)))))
        (seq-remove (lambda (file)
                      (gethash (file-relative-name file images) used))
                    (directory-files-recursively images ""))))))

(defun my/blog--upload-leftovers (site)
  "Return what SITE's folder holds that the rules do not publish now.
A list of (KIND . FILES): `pages', pages no note produces any more --
kept when the question before removing them was answered no;
`folders', folders of content/ that are no section of the site -- a
section taken out of `my/blog-sites' is never pruned; `images',
images of static/ox-hugo/ no page refers to.  Hugo builds whatever
content/ and static/ hold, and the upload sends it: each of these
would reach the server although no rule puts it there.  Nil when
there is nothing."
  (let* ((stale (plist-get (my/blog--plan site) :stale))
         (content (expand-file-name "content" (my/blog--directory site)))
         (sections (mapcar #'car (my/blog--sections site)))
         (folders (and (file-directory-p content)
                       (seq-filter
                        (lambda (entry)
                          (and (file-directory-p entry)
                               (not (member (file-name-nondirectory entry) sections))))
                        (directory-files content t directory-files-no-dot-files-regexp))))
         (images (my/blog--orphan-images site)))
    (delq nil (list (and stale (cons 'pages stale))
                    (and folders (cons 'folders folders))
                    (and images (cons 'images images))))))

(defun my/blog--finish-1 (site job plan stale name)
  "Body of `my/blog--finish': prune STALE, save state, report.
SITE, JOB, PLAN and NAME as in the caller.  The images no page will
refer to once STALE is gone are pruned with it (since 2026-10-29)."
  (when (plist-get job :write)
    (let* ((images (my/blog--orphan-images site stale))
           (all (append stale images)))
      (cond
       ((null all))
       ((not (my/blog--prop site :remote))
        ;; Laptop-only: nothing leaves the machine, so no reason to ask.
        (dolist (f all) (delete-file f))
        (setq job (plist-put job :removed all)))
       ((and (plist-get job :interactive)
             (yes-or-no-p (format "Remove %d page(s)%s no longer published from %s? "
                                  (length stale)
                                  (if images (format " and %d image(s)" (length images)) "")
                                  name)))
        (dolist (f all) (delete-file f))
        (setq job (plist-put job :removed all)))
       (t (setq job (plist-put job :kept all)))))
    (my/blog--write-state
     site
     (list :format my/blog--state-format
           :fingerprint (my/blog--fingerprint site)
           :index (my/blog--hash-to-alist (plist-get plan :index))
           :targets (my/blog--hash-to-alist (plist-get plan :targets))
           :cache (my/blog--hash-to-alist (plist-get plan :cache))
           :stamps (my/blog--hash-to-alist (plist-get plan :stamps))
           :retry (mapcar #'car (plist-get job :failed))))
    (my/blog--write-backlinks site plan))
  (my/blog--write-report site job)
  (let ((summary (my/blog--summary site job))
        (quiet (plist-get job :quiet))
        (changed (or (plist-get job :done) (plist-get job :removed)
                     (plist-get job :failed) (plist-get job :kept))))
    ;; A background run that found nothing to do says nothing.
    (unless (and quiet (not changed))
      (message "%s" summary))))

(defun my/blog--step (site job)
  "Export notes of JOB for about 0.1 s.  Return non-nil when done."
  (let* ((deadline (+ (float-time) 0.1))
         (plan (plist-get job :plan))
         (targets (plist-get plan :targets)))
    (while (and (plist-get job :queue)
                (< (float-time) deadline))
      (let ((entry (car (plist-get job :queue))))
        (plist-put job :queue (cdr (plist-get job :queue)))
        (condition-case err
            (let* ((file (nth 0 entry))
                   ;; Taken before the export: a note edited while it is
                   ;; being exported must count as changed next time.
                   (stamp (my/blog--stamp file (plist-get plan :cache))))
              (my/blog--export-file site file (nth 1 entry) (nth 2 entry) targets)
              (puthash file stamp (plist-get plan :stamps))
              (plist-put job :done (cons entry (plist-get job :done))))
          (error
           (plist-put job :failed (cons (list (nth 0 entry) (error-message-string err))
                                        (plist-get job :failed)))))))
    (null (plist-get job :queue))))

(defun my/blog--drive (site job)
  "Run JOB for SITE to the end, yielding to the user between steps."
  (if noninteractive
      (progn
        (while (not (my/blog--step site job)))
        (my/blog--finish site job))
    (let ((tick nil))
      (setq tick
            (lambda ()
              (if (condition-case err
                      (my/blog--step site job)
                    (error (message "Blog export stopped: %s" (error-message-string err))
                           t))
                  (my/blog--finish site job)
                (my/blog--schedule tick))))
      (my/blog--schedule tick))))

(defun my/blog--start (site-name options)
  "Start an export of SITE-NAME.  OPTIONS is a plist:
  :write        nil for a dry run
  :full         export every page, not only the changed ones
  :interactive  started by a command: save notes first, may ask
  :quiet        background run: say nothing when nothing changed
  :on-done      function called with non-nil when nothing failed
While an export of the site runs, a new request is remembered and
served by one more incremental run afterwards."
  (let ((running (assoc site-name my/blog--jobs)))
    (if running
        (progn
          (plist-put (cdr running) :again t)
          (unless (plist-get options :quiet)
            (message "%s: export already running, another will follow" site-name)))
      (my/blog--check-config)
      (my/blog--require-ox-hugo)
      (let ((site (my/blog--site site-name)))
        (my/blog--check-site site)
        (when (plist-get options :interactive) (my/blog--save-notes))
        (let* ((plan (my/blog--plan site (plist-get options :full)))
               (job (append (list :plan plan
                                  :queue (and (plist-get options :write)
                                              (plist-get plan :todo))
                                  :done nil :failed nil)
                            options)))
          (if (not (plist-get options :write))
              (my/blog--finish site job)
            (push (cons site-name job) my/blog--jobs)
            (when (> (length (plist-get job :queue)) 20)
              (message "%s: exporting %d page(s) in the background"
                       site-name (length (plist-get job :queue))))
            (my/blog--drive site job)))))))

;; ============================================================
;; COMMANDS: EXPORT
;; ============================================================

;;;###autoload
(defun my/blog-export-all-dry-run (site-name)
  "Report what an export of SITE-NAME would write and remove."
  (interactive (list (my/blog--read-site)))
  (my/blog--start site-name (list :write nil :interactive t)))

;;;###autoload
(defun my/blog-export-all (site-name)
  "Export the notes of SITE-NAME that changed, remove unpublished pages."
  (interactive (list (my/blog--read-site)))
  (my/blog--start site-name (list :write t :interactive t)))

;;;###autoload
(defun my/blog-export-all-full (site-name)
  "Export every note of SITE-NAME, changed or not."
  (interactive (list (my/blog--read-site)))
  (my/blog--start site-name (list :write t :full t :interactive t)))

;;;###autoload
(defun my/blog-export-current ()
  "Export the note in the current buffer to the site it belongs to.
When the note belongs to several sites, ask which."
  (interactive)
  (my/blog--check-config)
  (let* ((file (buffer-file-name))
         (sites (and file (my/blog--sites-of file))))
    (unless sites
      (user-error "Not on any site: no section keyword (%s) in a matching silo"
                  (string-join (delete-dups
                                (apply #'append
                                       (mapcar #'my/blog--site-keywords my/blog-sites)))
                               ", ")))
    (my/blog--require-ox-hugo)
    (let* ((site-name (if (cdr sites) (completing-read "Site: " sites nil t) (car sites)))
           (site (my/blog--site site-name)))
      (setq my/blog--last-site site-name)
      (my/blog--check-site site)
      (when (buffer-modified-p) (save-buffer))
      (let* ((plan (my/blog--plan site))
             (entry (assoc file (plist-get plan :ready)))
             (refusal (assoc file (plist-get plan :refused))))
        (cond
         (refusal (user-error "Not exported: %s" (cadr refusal)))
         ((null entry) (user-error "Not exported: note missing from the plan"))
         (t
          (my/blog--export-file site (nth 0 entry) (nth 1 entry) (nth 2 entry)
                                (plist-get plan :targets))
          (message "Exported to %s: /%s/%s/" site-name (nth 1 entry) (nth 2 entry))))))))

;;;###autoload
(defun my/blog-show-report ()
  "Show the report of the last export; `q' closes it."
  (interactive)
  (if (get-buffer my/blog-report-buffer)
      (pop-to-buffer my/blog-report-buffer)
    (message "No blog export has been run in this session")))

;;;###autoload
(defun my/blog-open-site (site-name)
  "Open the directory of SITE-NAME in Dired."
  (interactive (list (my/blog--read-site)))
  (let ((dir (my/blog--directory (my/blog--site site-name))))
    (if (file-directory-p dir)
        (dired dir)
      (message "Site not found: %s" dir))))

;; ============================================================
;; SITE FILES FROM THE REPOSITORY
;; ============================================================

(defconst my/blog--template-record ".blog-templates.eld"
  "File in each site root recording what the last sync wrote.")

(defconst my/blog--template-backups ".template-backups"
  "Directory in each site root keeping files replaced by a sync.
At the root and starting with a dot, so Hugo reads nothing from it.")

(defun my/blog--sha1 (file)
  "Return the SHA-1 of the bytes of FILE."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (secure-hash 'sha1 (current-buffer))))

(defun my/blog--read-data (file)
  "Return the Lisp object stored in FILE, or nil when it is unreadable."
  (when (file-readable-p file)
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents file)
          (read (current-buffer)))
      (error nil))))

(defun my/blog--template-files (site)
  "Return (RELATIVE . SOURCE) for every template file of SITE.
Three layers, each overriding the one before file by file: common/,
theme/<name of the site's :theme>/, sites/<site name>/."
  (let ((table (make-hash-table :test #'equal))
        (result '())
        (theme (car (my/blog--prop site :theme))))
    (dolist (dir (list (expand-file-name "common" my/blog-template-directory)
                       (and theme
                            (expand-file-name (concat "theme/" theme)
                                              my/blog-template-directory))
                       (expand-file-name (concat "sites/" (car site))
                                         my/blog-template-directory)))
      (when (and dir (file-directory-p dir))
        (dolist (file (directory-files-recursively dir ""))
          (puthash (file-relative-name file dir) file table))))
    (maphash (lambda (rel src) (push (cons rel src) result)) table)
    (sort result (lambda (a b) (string< (car a) (car b))))))

(defun my/blog--copy-file (from to)
  "Copy FROM over TO, leaving TO writable by its owner.
`copy-file' gives a copy the permissions of its source.  When this
repository is read-only, as in the Nix store of a server, the copy could
then not be replaced by the next one; a read-only TO is removed first."
  (when (and (file-exists-p to) (not (file-writable-p to)))
    (delete-file to))
  (copy-file from to t)
  (set-file-modes to (logior #o200 (file-modes to))))

(defun my/blog--sync-templates (site)
  "Copy the template files of SITE into its directory, creating it.
Only files whose content differs are written.  A site file changed
since the last sync, or present before the first one, is copied to
`my/blog--template-backups' first.  Returns (WRITTEN . BACKED-UP),
two lists of relative paths."
  (let* ((dir (my/blog--directory site))
         (record-file (expand-file-name my/blog--template-record dir))
         (record (my/blog--read-data record-file))
         (stamp (format-time-string "%Y%m%d-%H%M%S"))
         (new-record '())
         (written '())
         (backed-up '()))
    (make-directory dir t)
    (dolist (entry (my/blog--template-files site))
      (let* ((rel (car entry))
             (dst (expand-file-name rel dir))
             (src-sum (my/blog--sha1 (cdr entry)))
             (dst-sum (and (file-exists-p dst) (my/blog--sha1 dst))))
        (unless (equal src-sum dst-sum)
          (when (and dst-sum (not (equal dst-sum (cdr (assoc rel record)))))
            (let ((backup (expand-file-name (concat rel "." stamp)
                                            (expand-file-name my/blog--template-backups dir))))
              (make-directory (file-name-directory backup) t)
              (copy-file dst backup t)
              (push rel backed-up)))
          (make-directory (file-name-directory dst) t)
          (my/blog--copy-file (cdr entry) dst)
          (push rel written))
        (push (cons rel src-sum) new-record)))
    (with-temp-file record-file
      (let ((print-length nil) (print-level nil))
        (insert ";; Written by 746-blog.el: what the last template sync wrote.\n")
        (prin1 (nreverse new-record) (current-buffer))
        (insert "\n")))
    ;; ox-hugo needs static/ for images; see `my/blog--check-site'.
    (make-directory (expand-file-name "static" dir) t)
    (cons (nreverse written) (nreverse backed-up))))

(defvar my/blog--theme-installs (make-hash-table :test #'equal)
  "Theme directories being installed -> callbacks waiting for the result.
An install takes seconds, and `url-copy-file' lets timers run while it
waits for the download, so the autostart of a site and a sync started
by hand can both find the theme missing.  The second caller joins the
first install instead of starting another one into the same directory.")

(defun my/blog--theme-install-done (target ok)
  "Finish the install of TARGET: call every waiting callback with OK.
After a successful install, a `hugo server' already running for a site
using TARGET is restarted (`my/blog--restart-servers-of-theme')."
  (let ((callbacks (gethash target my/blog--theme-installs)))
    (remhash target my/blog--theme-installs)
    (when ok
      (my/blog--restart-servers-of-theme target))
    (dolist (callback (nreverse callbacks))
      (funcall callback ok))))

;; A SERVER RUNNING THROUGH A REINSTALL.  `hugo server' notices when the
;; theme folder disappears, fails to reload its configuration, and shows
;; "module ... not found" from then on -- also after the theme is back,
;; since it does not try again by itself.  Reported 2026-10-20: the
;; journal site's server, started at start-up, kept that page after
;; themes/PaperMod was deleted and cloned again at its pinned commit;
;; the preview command only opened the browser on the running server.

(defun my/blog--restart-servers-of-theme (target)
  "Restart the running `hugo server' of every site whose theme is TARGET."
  (dolist (site my/blog-sites)
    (let ((theme (my/blog--prop site :theme))
          (name (car site)))
      (when (and theme
                 (my/blog--serving-p name)
                 (equal (file-name-as-directory (expand-file-name target))
                        (file-name-as-directory
                         (expand-file-name (concat "themes/" (car theme))
                                           (my/blog--directory site)))))
        (let* ((proc (get-buffer-process (my/blog--preview-buffer name)))
               (follow (member "--navigateToChanged" (process-command proc))))
          (my/hugo-server-stop proc)
          ;; A moment for the port to be free again.
          (run-at-time 1 nil #'my/blog--serve name (and follow t))
          (message "%s: theme reinstalled, Hugo server restarted" name))))))

(defun my/blog--process-tail (proc)
  "Return the last non-empty line PROC wrote, or an empty string."
  (let ((buffer (process-buffer proc)))
    (if (buffer-live-p buffer)
        (with-current-buffer buffer
          (car (last (split-string (buffer-string) "\n" t "[ \t\r]+"))))
      "")))

(defun my/blog--install-theme-archive (site theme target)
  "Download the .tar.gz release archive of THEME and unpack it as TARGET.
SITE names the site in messages.  Ends with `my/blog--theme-install-done'.

The archive is unpacked into a fresh directory beside TARGET, under
themes/, and renamed to TARGET only after tar succeeds.  TARGET
therefore never exists half-filled, so a failure leaves nothing that
would make the next sync think the theme is installed, and nothing is
deleted that another process might be writing.  Beside rather than in
/tmp, so that the rename stays on one file system.  The download
blocks (a theme is a few MB, once per machine)."
  (let ((name (car site))
        (archive (make-temp-file "blog-theme" nil ".tar.gz"))
        (staging nil))
    (message "%s: downloading theme %s..." name (car theme))
    (condition-case err
        (progn
          (url-copy-file (cadr theme) archive t)
          (unless (my/check-sha256 archive (nth 2 theme)
                                   (format "%s: theme %s" name (car theme)))
            (message "%s: theme %s has no SHA-256 in `:theme'; not checked"
                     name (car theme)))
          (make-directory (file-name-directory (directory-file-name target)) t)
          (setq staging (make-temp-file
                         (expand-file-name ".installing-"
                                           (file-name-directory
                                            (directory-file-name target)))
                         t))
          (make-process
           :name (format "blog-theme-%s" name)
           :buffer (generate-new-buffer (format "*Blog theme: %s*" name))
           :command (list "tar" "-xzf" archive "-C" staging)
           :connection-type 'pipe
           :noquery t
           :sentinel
           (lambda (proc _event)
             (when (memq (process-status proc) '(exit signal))
               (let ((ok (and (eq (process-status proc) 'exit)
                              (zerop (process-exit-status proc))))
                     (tail (my/blog--process-tail proc)))
                 (delete-file archive)
                 (cond
                  ((and ok (not (file-exists-p target)))
                   (rename-file staging target)
                   (message "%s: theme %s installed" name (car theme)))
                  (ok
                   ;; Installed meanwhile by something else: keep that.
                   (delete-directory staging t)
                   (message "%s: theme %s already present" name (car theme)))
                  (t
                   (delete-directory staging t)
                   (message "%s: theme %s unpack FAILED (tar: %s); see %s"
                            name (car theme) tail
                            (buffer-name (process-buffer proc)))))
                 (when (and ok (buffer-live-p (process-buffer proc)))
                   (kill-buffer (process-buffer proc)))
                 (my/blog--theme-install-done target ok))))))
      (error
       (when (file-exists-p archive) (delete-file archive))
       (when (and staging (file-directory-p staging))
         (delete-directory staging t))
       (message "%s: theme %s download FAILED: %s"
                name (car theme) (error-message-string err))
       (my/blog--theme-install-done target nil)))))

(defun my/blog--install-theme-git (site theme target)
  "Clone the git repository of THEME into TARGET, at its pinned commit.
SITE names the site in messages.  Ends with `my/blog--theme-install-done'.
The third element of THEME, a commit, is checked out after the clone
(SAFETY.org, finding F3): the theme is then what that commit holds,
whatever its repository holds today.  A whole clone, not --depth 1,
since a shallow one may not contain the commit.  When the commit
cannot be checked out, TARGET is removed, so that the next sync tries
again instead of using an unpinned theme.  Without a commit the clone
takes the repository as it is, and says so."
  (let ((name (car site))
        (pin (nth 2 theme))
        (buffer (get-buffer-create (format "*Blog theme: %s*" (car site)))))
    (message "%s: cloning theme %s..." name (car theme))
    (make-process
     :name (format "blog-theme-%s" name)
     :buffer buffer
     :command (list "git" "clone" "--quiet" (cadr theme) target)
     :noquery t
     :sentinel
     (lambda (proc _event)
       (when (memq (process-status proc) '(exit signal))
         (cond
          ((not (zerop (process-exit-status proc)))
           (message "%s: theme %s clone FAILED" name (car theme))
           (my/blog--theme-install-done target nil))
          ((null pin)
           (message "%s: theme %s installed, NOT pinned to a commit (see `my/blog-sites')"
                    name (car theme))
           (my/blog--theme-install-done target t))
          (t
           (make-process
            :name (format "blog-theme-%s" name)
            :buffer buffer
            :command (list "git" "-C" target "checkout" "--quiet" "--detach" pin)
            :noquery t
            :sentinel
            (lambda (proc _event)
              (when (memq (process-status proc) '(exit signal))
                (let ((ok (zerop (process-exit-status proc))))
                  (if ok
                      (message "%s: theme %s installed at commit %s"
                               name (car theme) (substring pin 0 (min 12 (length pin))))
                    (delete-directory target t)
                    (message "%s: theme %s: commit %s not found in %s; not installed"
                             name (car theme) pin (cadr theme)))
                  (my/blog--theme-install-done target ok))))))))))))

(defun my/blog--theme-pin-mismatch (theme target)
  "Return the commit TARGET is at when it differs from THEME's pin, else nil.
Only for a git theme with a pin whose TARGET is a git repository."
  (let ((pin (nth 2 theme)))
    (when (and pin
               (not (string-match-p "\\.\\(tar\\.gz\\|tgz\\)\\'" (cadr theme)))
               (file-directory-p (expand-file-name ".git" target)))
      (with-temp-buffer
        (when (eq 0 (call-process "git" nil t nil "-C" target "rev-parse" "HEAD"))
          (let ((head (string-trim (buffer-string))))
            (unless (string-prefix-p pin head)
              head)))))))

(defun my/blog--ensure-theme (site then)
  "Install the `:theme' of SITE when it is missing, then call THEN.
A URL ending in .tar.gz or .tgz is a release archive, unpacked by
`my/blog--install-theme-archive'; any other URL is cloned with git.
THEN receives non-nil when the theme is present afterwards.  While an
install of the same directory runs, THEN waits for it instead of
starting a second one (see `my/blog--theme-installs')."
  (let* ((theme (my/blog--prop site :theme))
         (target (and theme (expand-file-name (concat "themes/" (car theme))
                                              (my/blog--directory site))))
         (archive-p (and theme (string-match-p "\\.\\(tar\\.gz\\|tgz\\)\\'"
                                               (cadr theme))))
         (program (if archive-p "tar" "git")))
    (cond
     ((or (null theme)
          (and (file-directory-p target)
               (not (gethash target my/blog--theme-installs))))
      ;; Installed before the pin, or moved by hand since: said, not
      ;; changed -- the folder may hold work of the owner's.
      (when-let* ((head (and theme (executable-find "git")
                             (my/blog--theme-pin-mismatch theme target))))
        (message "%s: theme %s is at commit %s, not the pinned %s; delete %s to reinstall it"
                 (car site) (car theme) (substring head 0 12)
                 (substring (nth 2 theme) 0 (min 12 (length (nth 2 theme))))
                 (abbreviate-file-name target)))
      (funcall then t))
     ((gethash target my/blog--theme-installs)
      (push then (gethash target my/blog--theme-installs)))
     ((not (executable-find program))
      (message "%s: theme %s missing and %s not found"
               (car site) (car theme) program)
      (funcall then nil))
     (t
      (puthash target (list then) my/blog--theme-installs)
      (if archive-p
          (my/blog--install-theme-archive site theme target)
        (my/blog--install-theme-git site theme target))))))

(defun my/blog--sync-message (site result quiet)
  "Report RESULT of `my/blog--sync-templates' for SITE.
With QUIET, say nothing when nothing was written."
  (let ((written (car result))
        (backed-up (cdr result)))
    (when (or written backed-up (not quiet))
      (message "%s: %s%s"
               (car site)
               (if written
                   (format "site files updated: %s" (string-join written ", "))
                 "site files up to date")
               (if backed-up
                   (format "; local edits of %s kept in %s/"
                           (string-join backed-up ", ") my/blog--template-backups)
                 "")))))

(defun my/blog--prepare-site (site then &optional quiet)
  "Sync the site files of SITE and install its theme, then call THEN.
THEN receives non-nil when the site is ready.  With QUIET, report only
changes."
  (my/blog--sync-message site (my/blog--sync-templates site) quiet)
  (my/blog--ensure-theme site then))

;;;###autoload
(defun my/blog-sync-site (site-name)
  "Copy the site files of SITE-NAME from the repository, install its theme.
Creates the site directory when it is missing.  A running `hugo server'
notices the new files by itself."
  (interactive (list (my/blog--read-site)))
  (my/blog--prepare-site (my/blog--site site-name) #'ignore))

;; ============================================================
;; BACKLINKS
;; ============================================================

(defun my/blog--write-backlinks (site plan)
  "Write data/blog_backlinks.json of SITE from PLAN.
Maps each page path /<section>/<slug> to the sorted paths of the pages
of the same site that link to it.  The file is written only when its
content changes: every write makes `hugo server' rebuild."
  (let ((index (plist-get plan :index))
        (cache (plist-get plan :cache))
        (table (make-hash-table :test #'equal))
        (path (expand-file-name "data/blog_backlinks.json" (my/blog--directory site))))
    (dolist (entry (plist-get plan :ready))
      (let ((source (format "/%s/%s" (nth 1 entry) (nth 2 entry))))
        (dolist (id (nth 2 (gethash (nth 0 entry) cache)))
          (when-let* ((target (gethash id index)))
            (let ((key (format "/%s/%s" (car target) (cdr target))))
              (unless (equal key source)
                (puthash key (cons source (gethash key table)) table)))))))
    (let* ((keys (sort (hash-table-keys table) #'string<))
           (alist (mapcar (lambda (key)
                            (cons key (vconcat (sort (delete-dups (gethash key table))
                                                     #'string<))))
                          keys))
           (json (if alist (json-encode alist) "{}"))
           (old (and (file-readable-p path)
                     (with-temp-buffer (insert-file-contents path) (buffer-string)))))
      (unless (equal json old)
        (make-directory (file-name-directory path) t)
        (with-temp-file path (insert json))))))

;; ============================================================
;; COMMANDS: PREVIEW AND PUBLISH
;; ============================================================

(defun my/blog--preview-buffer (site-name)
  "Return the name of the preview buffer of SITE-NAME."
  (format "*Blog preview: %s*" site-name))

(defun my/blog--preview-url (site)
  "Return the address `hugo server' serves SITE on."
  (format "http://localhost:%d/" (or (my/blog--prop site :port) 1313)))

(defun my/blog--serving-p (site-name)
  "Non-nil when the preview server of SITE-NAME is running."
  (let ((proc (get-buffer-process (my/blog--preview-buffer site-name))))
    (and proc (process-live-p proc))))

(defun my/blog--serve (site-name follow)
  "Start `hugo server' for SITE-NAME unless it runs.  Return non-nil if started.
With FOLLOW, the browser is sent to each page that changes, which suits
a preview opened by hand and would be a nuisance for a server that runs
all day."
  (let ((site (my/blog--site site-name)))
    (unless (my/blog--serving-p site-name)
      (make-process
       :name (format "blog-preview-%s" site-name)
       :buffer (my/hugo-server-buffer (my/blog--preview-buffer site-name))
       :command (append (list my/blog-hugo-program "server"
                              "--source" (my/blog--directory site)
                              "--port" (number-to-string
                                        (or (my/blog--prop site :port) 1313))
                              "--buildDrafts")
                        (when follow (list "--navigateToChanged")))
       :noquery t
       ;; A server whose first build fails exits at once; said, not
       ;; left to the browser's connection error (2026-10-28).
       :sentinel (lambda (process _event)
                   (when (memq (process-status process) '(exit signal))
                     (my/hugo-server-report-exit
                      process (format "Hugo server for %s" site-name)
                      (my/blog--preview-buffer site-name)))))
      t)))

(defun my/blog--running-previews ()
  "Return the names of the sites whose preview server is running."
  (seq-filter #'my/blog--serving-p (mapcar #'car my/blog-sites)))

;;;###autoload
(defun my/blog-preview (site-name)
  "Serve SITE-NAME with `hugo server' and open it in the browser.
The server rebuilds on every change, so exporting a note while it runs
is enough to see the result.  Drafts are shown.  Each site uses its own
`:port', so several previews can run at once; `hugo server' listens on
127.0.0.1 only, so a preview is reachable from this machine alone."
  (interactive (list (my/blog--read-site)))
  (let* ((site (my/blog--site site-name))
         (url (my/blog--preview-url site)))
    (my/blog--check-program my/blog-hugo-program)
    (my/blog--prepare-site
     site
     (lambda (ok)
       (when ok
         (my/blog--check-site site)
         (if (my/blog--serve site-name t)
             (progn
               ;; The first build takes a moment; opening the page at
               ;; once shows a connection error instead.
               (run-at-time 2 nil #'browse-url url)
               (message "Hugo server for %s starting on %s" site-name url))
           (browse-url url)))))))

;;;###autoload
(defun my/blog-preview-stop ()
  "Stop a `hugo server' started by `my/blog-preview'.
With several running, ask which."
  (interactive)
  (let ((running (my/blog--running-previews)))
    (if (null running)
        (message "No Hugo server running")
      (let ((name (if (cdr running)
                      (completing-read "Stop preview of: " running nil t)
                    (car running))))
        (my/hugo-server-stop (get-buffer-process (my/blog--preview-buffer name)))
        (message "Hugo server for %s stopped" name)))))

(defun my/blog--publish-sentinel (proc _event)
  "Report the end of the build-and-upload PROC."
  (when (memq (process-status proc) '(exit signal))
    (if (zerop (process-exit-status proc))
        (message "Published to %s" (process-get proc 'remote))
      (display-buffer my/blog-publish-buffer)
      (message "Publish FAILED (exit %d) - see %s"
               (process-exit-status proc) my/blog-publish-buffer))))

(defun my/blog--remote-problem (remote)
  "Return why REMOTE must not receive an upload, or nil when it may.
The rule is shared with 747-repo-docs.el: `my/upload-destination-problem'
\(000-core.el)."
  (my/upload-destination-problem remote))

(defun my/blog--show-leftovers (site leftovers)
  "Show LEFTOVERS of SITE, from `my/blog--upload-leftovers', and what to do."
  (with-current-buffer (get-buffer-create "*Blog leftovers*")
    (let ((inhibit-read-only t)
          (dir (my/blog--directory site)))
      (erase-buffer)
      (insert (format "Site %s was not uploaded: its folder holds what no rule publishes now.\n\n"
                      (car site)))
      (pcase-dolist (`(,kind . ,files) leftovers)
        (insert (pcase kind
                  ('pages "Pages no note produces any more (kept when removing them was answered no):\n")
                  ('folders "Folders of content/ that are no section of the site:\n")
                  ('images "Images no page refers to:\n")))
        (dolist (file files)
          (insert "  " (file-relative-name file dir) "\n"))
        (insert "\n"))
      (insert "Pages and images: export the site by hand (C-c n x b, export) and answer\n"
              "yes to removing them.  Folders: delete them by hand, or put the section\n"
              "back into the site's settings.  Then publish again.\n")
      (goto-char (point-min))
      (special-mode))
    (display-buffer (current-buffer))))

(defun my/blog--build-and-upload (site-name)
  "Build SITE-NAME with Hugo and mirror it to its `:remote'."
  (let* ((site (my/blog--site site-name))
         (remote (my/blog--prop site :remote))
         (problem (my/blog--remote-problem remote))
         (dir (my/blog--directory site))
         (public (file-name-as-directory (expand-file-name "public" dir)))
         (command (format "%s --source %s --gc --minify --cleanDestinationDir && %s -az --delete -- %s %s"
                          (shell-quote-argument my/blog-hugo-program)
                          (shell-quote-argument dir)
                          (shell-quote-argument my/blog-rsync-program)
                          (shell-quote-argument public)
                          (shell-quote-argument remote))))
    ;; Asked by `my/blog-publish' already; again here, at the last
    ;; moment, whoever calls this.
    (when problem
      (user-error "Site %s: refusing to upload to %s -- %s" site-name remote problem))
    ;; What the folder holds beyond what the rules publish now is not
    ;; uploaded with the rest (SAFETY.org 1.2, 1.6; since 2026-10-29).
    (when-let* ((leftovers (my/blog--upload-leftovers site)))
      (my/blog--show-leftovers site leftovers)
      (user-error "Site %s: not uploaded -- its folder holds what is no longer published; see *Blog leftovers*"
                  site-name))
    (with-current-buffer (get-buffer-create my/blog-publish-buffer)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert command "\n\n")))
    (let ((proc (make-process
                 :name "blog-publish"
                 :buffer my/blog-publish-buffer
                 :command (list shell-file-name shell-command-switch command)
                 :noquery t
                 :sentinel #'my/blog--publish-sentinel)))
      (process-put proc 'remote remote))
    (message "Building and uploading %s..." site-name)))

;;;###autoload
(defun my/blog-publish (site-name)
  "Export what changed in SITE-NAME, build the site and upload it.
The upload mirrors public/ to the site's `:remote' with rsync --delete,
so the server ends up holding exactly what was built.  A site without
a `:remote' is laptop-only and cannot be published."
  (interactive (list (my/blog--read-site)))
  (let* ((site (my/blog--site site-name))
         (remote (my/blog--prop site :remote)))
    (unless (and (stringp remote) (not (string-empty-p remote)))
      (user-error "Site %s has no :remote - it is laptop-only" site-name))
    (when-let* ((problem (my/blog--remote-problem remote)))
      (user-error "Site %s: refusing to upload to %s -- %s" site-name remote problem))
    (my/blog--check-program my/blog-hugo-program)
    (my/blog--check-program my/blog-rsync-program)
    ;; The published configuration is the repository's, not whatever
    ;; the site directory happens to hold.
    (my/blog--sync-templates site)
    (my/blog--start
     site-name
     (list :write t :interactive t
           :on-done (lambda (ok)
                      (when (and (or ok (yes-or-no-p "Some notes failed to export.  Publish anyway? "))
                                 (yes-or-no-p (format "Build %s and upload to %s?  That folder becomes an exact copy of the build: anything else in it is deleted. "
                                                      site-name remote)))
                        (my/blog--build-and-upload site-name)))))))

;; ============================================================
;; AUTOSTART
;; ============================================================

(defun my/blog--autostart-p (site)
  "Non-nil when SITE is kept up to date and served on this machine.
See `my/blog-autostart'."
  (if (listp my/blog-autostart)
      (member (car site) my/blog-autostart)
    (my/blog--prop site :autostart)))

(defun my/blog--autostart-names ()
  "Return the names of the sites autostarted on this machine."
  (mapcar #'car (seq-filter #'my/blog--autostart-p my/blog-sites)))

(defvar my/blog--autostart-quiet nil
  "Non-nil while `my/blog-toggle-autostart' saves the option.
The toggle starts or stops its one site itself; the setter's start of
every site turned on would also restart servers stopped with `s'.")

(defun my/blog--autostart-apply ()
  "Bring up the sites `my/blog-autostart' turns on, after a change in Customize.
Exports and serves each such site whose server is not running.  Sites
turned off are left running until stopped with `s': stopping a server
is not this option's call."
  (when (and (not my/blog--autostart-quiet)
             (bound-and-true-p my/blog-mode))
    (dolist (site my/blog-sites)
      (when (and (my/blog--autostart-p site)
                 (not (my/blog--serving-p (car site))))
        (my/blog--autostart-site site)))))

;;;###autoload
(defun my/blog-toggle-autostart (site-name)
  "Turn the autostart of SITE-NAME on or off on this machine, and save it.
Saved in `my/blog-autostart' of this machine's settings file; the
first change turns the `:autostart' values of `my/blog-sites' into an
explicit list for this machine.  Turned on, the site is exported and
served now; turned off, its server is stopped after a question."
  (interactive
   (list (progn
           (my/blog--check-config)
           (let* ((on (my/blog--autostart-names))
                  (table (mapcar (lambda (site)
                                   (cons (format "%-12s %s" (car site)
                                                 (if (member (car site) on)
                                                     "on here -> turn off"
                                                   "off here -> turn on"))
                                         (car site)))
                                 my/blog-sites)))
             (cdr (assoc (completing-read "Autostart on this machine: " table nil t)
                         table))))))
  (let* ((site (my/blog--site site-name))
         (on (my/blog--autostart-names))
         (turn-on (not (member site-name on)))
         (new (if turn-on
                  (append on (list site-name))
                (delete site-name (copy-sequence on)))))
    ;; Saved without the setter's start-up of every site: only this one
    ;; changes, and it is handled below.
    (let ((my/blog--autostart-quiet t))
      (customize-save-variable 'my/blog-autostart new))
    (if turn-on
        (if (not (bound-and-true-p my/blog-mode))
            (message "%s: autostart on for this machine; the blog module is off, so it starts when the module is turned on"
                     site-name)
          (message "%s: autostart on for this machine; exporting and serving" site-name)
          (my/blog--autostart-site site))
      (message "%s: autostart off for this machine" site-name)
      (when (and (my/blog--serving-p site-name)
                 (y-or-n-p (format "Stop the server of %s now? " site-name)))
        (my/hugo-server-stop (get-buffer-process (my/blog--preview-buffer site-name)))
        (message "Hugo server for %s stopped" site-name)))))

(defun my/blog--autostart-site (site)
  "Export what changed in SITE, then serve it.  Never signal.
Problems -- no site directory, no Hugo -- go to *Messages* only: a
machine without the site should start as quietly as one with it."
  (let ((name (car site)))
    (condition-case err
        (progn
          ;; Hugo first: without it, nothing is created on disk.
          (my/blog--check-program my/blog-hugo-program)
          (my/blog--prepare-site
           site
           (lambda (ok)
             (if (not ok)
                 (let ((inhibit-message t))
                   (message "Blog autostart, %s: theme could not be installed" name))
               (condition-case err
                   (my/blog--start name
                                   (list :write t :quiet t
                                         :on-done (lambda (_ok) (my/blog--serve name nil))))
                 (error
                  (let ((inhibit-message t))
                    (message "Blog autostart, %s: %s" name (error-message-string err)))))))
           t))
      (error
       (let ((inhibit-message t))
         (message "Blog autostart, %s: %s" name (error-message-string err)))))))

(defun my/blog--autostart ()
  "Bring every site with `:autostart' up to date and serve it."
  (condition-case err
      (progn
        (my/blog--check-config)
        (dolist (site my/blog-sites)
          (when (my/blog--autostart-p site)
            (my/blog--autostart-site site))))
    (error (message "Blog autostart: %s" (error-message-string err)))))

(defun my/blog--after-save ()
  "Schedule an export of each autostart site the saved note may concern.
A note concerns a site when it lives in one of the site's silos, with
or without the keyword: a note whose keyword was just removed has to
be taken off the site, too."
  (when-let* ((file buffer-file-name))
    (when (string-suffix-p ".org" file)
      (dolist (site my/blog-sites)
        ;; A machine without the site directory stays silent: the
        ;; autostart left one line in *Messages*, that is enough.
        (when (and (my/blog--autostart-p site)
                   (or (member (my/blog--silo-of file) (my/blog--site-silos site))
                       (my/blog--extra-sections site file))
                   (file-directory-p (my/blog--directory site)))
          (let* ((name (car site))
                 (old (cdr (assoc name my/blog--save-timers))))
            (when (timerp old) (cancel-timer old))
            (setf (alist-get name my/blog--save-timers nil nil #'equal)
                  (run-with-idle-timer
                   3 nil
                   (lambda ()
                     (setq my/blog--save-timers
                           (assoc-delete-all name my/blog--save-timers))
                     (condition-case err
                         (my/blog--start name (list :write t :quiet t))
                       (error (message "Blog, %s: %s" name
                                       (error-message-string err)))))))))))))

(defvar my/blog--autostart-timer nil
  "Idle timer that runs `my/blog--autostart' once, after start-up.")

(defun my/blog--schedule-autostart ()
  "Run `my/blog--autostart' after `my/blog-autostart-delay' idle seconds.
Named, unlike the lambda it replaces (2026-10-19i), so that turning
the module off can take it off `emacs-startup-hook'."
  (when (timerp my/blog--autostart-timer)
    (cancel-timer my/blog--autostart-timer))
  (setq my/blog--autostart-timer
        (run-with-idle-timer my/blog-autostart-delay nil #'my/blog--autostart)))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/blog-mode' is this module's switch (module contract, rule 12):
;;
;;   on   saving a note exports it to the autostart sites; after start-up
;;        (or at once, when turned on later) the autostart sites are
;;        exported and served; the Export menu has "b", the settings menu
;;        "b" (autostart on this machine)
;;   off  none of that: pending exports are cancelled, and the Hugo
;;        servers this module runs are stopped -- an off module runs
;;        nothing
;;
;; The commands stay defined and work from M-x (an export by hand, a
;; preview).  Customize saves the position in this machine's settings
;; (M-x customize-option RET my/blog-mode); turned off there, nothing
;; of the blog starts with Emacs on that machine.

(defconst my/blog--menu-entries
  '((insert my/notes-export-menu "q" ("b" "Blog (Hugo) →" my/blog-menu))
    ;; Also in the settings menu (C-c n , b), Machines column: which
    ;; sites start is a setting of this machine.  Anchored on "u",
    ;; 212-transient's own last key there.
    (append my/settings-menu "u" ("b" "Blog autostart on this machine" my/blog-toggle-autostart)))
  "Menu entries of this module, for `my/transient-entries'.")

(defun my/blog--stop-everything ()
  "Cancel pending exports and the start-up timer; stop the Hugo servers.
Returns the names of the sites whose server was stopped."
  (when (timerp my/blog--autostart-timer)
    (cancel-timer my/blog--autostart-timer))
  (setq my/blog--autostart-timer nil)
  (dolist (entry my/blog--save-timers)
    (when (timerp (cdr entry))
      (cancel-timer (cdr entry))))
  (setq my/blog--save-timers nil)
  (let ((stopped (my/blog--running-previews)))
    (dolist (name stopped)
      (let ((proc (get-buffer-process (my/blog--preview-buffer name))))
        (when proc (my/hugo-server-stop proc))))
    stopped))

(define-minor-mode my/blog-mode
  "The blog as a module: exports on save, autostart sites, menu entries.
Turned off, nothing of it runs: pending exports are cancelled and its
Hugo servers stopped; the commands remain for M-x.  Customize saves the
position in this machine's settings."
  :global t
  :init-value t
  :group 'my/blog
  (if my/blog-mode
      (progn
        (add-hook 'after-save-hook #'my/blog--after-save)
        (if after-init-time
            ;; Turned on in a running Emacs: start the sites now.
            (my/blog--schedule-autostart)
          (add-hook 'emacs-startup-hook #'my/blog--schedule-autostart)))
    (remove-hook 'after-save-hook #'my/blog--after-save)
    (remove-hook 'emacs-startup-hook #'my/blog--schedule-autostart)
    (let ((stopped (my/blog--stop-everything)))
      (when stopped
        (message "Blog off: Hugo servers stopped for %s" (string-join stopped ", ")))))
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/blog-mode my/blog--menu-entries))))

;; ============================================================
;; MENU  (C-c n x b)
;; Docs: ~/.emacs.d/function_helper.org::#menu-blog
;; ============================================================

(transient-define-prefix my/blog-menu ()
  "Publish notes as Hugo sites."
  [["Export"
    ("e" "This note"               my/blog-export-current)
    ("f" "Place a file on sites"   my/blog-place-file)
    ("F" "Take a placed file off"  my/blog-unplace-file)
    ("d" "Site - dry run"          my/blog-export-all-dry-run)
    ("a" "Site - changes"          my/blog-export-all)
    ("A" "Site - everything"       my/blog-export-all-full)]
   ["Site"
    ("v" "Preview (hugo server)"   my/blog-preview)
    ("s" "Stop preview"            my/blog-preview-stop)
    ("p" "Publish to server"       my/blog-publish)
    ("t" "Sync site files"         my/blog-sync-site)
    ("S" "Autostart here on/off"   my/blog-toggle-autostart)]
   ["Look"
    ("o" "Site folder"             my/blog-open-site)
    ("l" "Last report"             my/blog-show-report)]
   [("q" "Quit" transient-quit-one)]])

;; The switch, applied with the position Customize read from this
;; machine's custom.el: its menu entries (`my/blog--menu-entries', before
;; Quit of the Export menu, which 212-transient.el owns) and hooks.
(my/blog-mode (if my/blog-mode 1 -1))

(provide '746-blog)
;;; 746-blog.el ends here
