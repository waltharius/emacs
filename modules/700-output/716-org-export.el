;;; 716-org-export.el --- Org export and PDF settings -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; Docs: ~/.emacs.d/function_helper.org::#menu-notes-export

;;; Commentary:
;; Global settings for org-mode export, primarily LaTeX/PDF output.
;;
;; Features:
;; - 2.5cm margins via geometry package
;; - No author, no date, no section numbers, no inline ToC in document body
;; - Outline of the headings in the PDF reader (Org 9.8, Emacs 31)
;; - Links and footnote numbers print as plain black text, no boxes
;; - Output structure mirrors notes: ~/notes/pdf/pks/, ~/notes/pdf/journal/ etc.
;; - PDF filename taken from #+title: as-is (spaces preserved, safe chars only)
;; - Denote links stripped to their description text
;; - Overwrite prompt when PDF already exists (overwrite / rename with index)
;; - ALL build files isolated in /tmp and deleted after export
;; - Language auto-detected from #+filetags:: :en: -> English, default -> Polish
;; - Journal files (#+filetags: :journal:) use Playpen Sans Hebrew font in PDF
;; - polyglossia: correct hyphenation for detected language
;; - csquotes: quotation marks matching detected language
;; - setspace 1.2: line spacing matching Emacs visual appearance
;; - verbatim/code blocks wrap correctly (no overflow past margins)
;; - Batch ANY-mode: files matching any of the given keywords
;; - Batch ALL-mode: files matching ALL of the given keywords simultaneously
;;
;; Usage (also C-c n x: p, P, Q, inserted into the Export menu below):
;;   C-c p                             - export current buffer to PDF
;;   M-x my/org-export-pdf-by-keyword  - batch, ANY keyword matches
;;   M-x my/org-export-pdf-by-all-keywords - batch, ALL keywords must match

;;; Code:

(require 'ox-latex)
(require 'ox)
(require 'cl-lib)

;; ============================================================
;; LATEX / ORG EXPORT SETTINGS
;; ============================================================

(setq org-latex-packages-alist
      '(("margin=2.5cm" "geometry" t)))

(setq org-export-with-author          nil)
(setq org-export-with-date            nil)
(setq org-export-with-toc             nil)
(setq org-export-with-section-numbers nil)

;; Headings without numbers are left out of the table of contents by
;; LaTeX, and the outline a PDF reader shows beside the text is made
;; from that table.  Here no heading has a number, so the outline would
;; be empty.  The option is new in Org 9.8 (Emacs 31); an older Org
;; ignores it and makes a PDF without an outline.
(defvar org-latex-toc-include-unnumbered)
(setq org-latex-toc-include-unnumbered t)

;; hyperref via Org's own template - avoids double-\usepackage clash.
;;
;; LINK APPEARANCE.  `colorlinks=false' does NOT mean "links look like
;; ordinary text": it means hyperref marks them with a coloured BORDER
;; instead of coloured text.  So every URL and every footnote number
;; came out of the PDF inside a red or cyan rectangle -- visible on
;; paper, and wrong in a submitted thesis.
;;
;; `colorlinks=true' with every colour set to black gives what was
;; actually wanted: links indistinguishable from the surrounding text,
;; still clickable, no rectangles.  The four colours are named
;; separately because hyperref has no single "all of them" key, and a
;; missed one reappears as a coloured word somewhere in a long document.
;;
;; The package option `hidelinks' does the same thing in one word, but
;; it is documented as a package option; setting it inside
;; `\hypersetup' works in current hyperref and has not always. The
;; explicit form has no such history.
;;
;; PER-DOCUMENT OVERRIDE.  This block is emitted AFTER the preamble
;; that `#+LATEX_HEADER:' lines land in, so a `\hypersetup' there is
;; overwritten by this one.  To change link colours for a single
;; document, defer it to the body:
;;
;;   #+LATEX_HEADER: \AtBeginDocument{\hypersetup{urlcolor=blue}}
(setq org-latex-hyperref-template
      "\\hypersetup{\n  bookmarks=true,\n  bookmarksnumbered=true,\n  colorlinks=true,\n  linkcolor=black,\n  urlcolor=black,\n  citecolor=black,\n  filecolor=black,\n  pdfauthor={%a},\n  pdftitle={%t},\n  pdfkeywords={%k},\n  pdfsubject={%d},\n  pdfcreator={%c},\n  pdflang={%L}}\n")

(setq org-latex-default-class "article")
(setq org-latex-compiler      "lualatex")

;; ============================================================
;; LATEX DOCUMENT CLASSES
;; ============================================================
;; Language is detected per-file from #+filetags::
;;   :en: tag present -> English (hyphenation, csquotes style)
;;   no :en: tag      -> Polish (default)
;;
;; Class selection:
;;   :journal: tag  -> journal-article  (Playpen Sans Hebrew)
;;   otherwise      -> article          (default system font)
;;
;; Shared preamble for both classes:
;;   polyglossia  - hyphenation patterns for detected language
;;   csquotes     - quotation marks matching detected language
;;   setspace     - line spacing 1.2 (matches Emacs line-spacing 0.2)
;;   microtype    - better paragraph justification (lualatex-native)
;;   emergencystretch - last-resort stretch to avoid verbatim overflow
;;
;; journal-article additionally:
;;   fontspec     - must come BEFORE polyglossia with lualatex
;;   Playpen Sans Hebrew - handwriting-style font

(defgroup my/org-export nil
  "PDF export of notes through LaTeX (716-org-export.el)."
  :tag "Export: PDF and documents"
  :group 'mypks-writing)

(defcustom my/latex-journal-font
  "\\setmainfont{PlaypenSansHebrew}[Extension=.ttf, UprightFont=*-Regular, BoldFont=*-Bold, ItalicFont=*-Regular, BoldItalicFont=*-Bold]"
  "LaTeX command setting the body font of journal notes in PDF.
Inserted after \\usepackage{fontspec}.

Names FILES rather than the family.  `\\setmainfont{Playpen Sans
Hebrew}' lets luaotfload choose among every installation of the family,
and the family is installed several times over -- static files and two
variable [wght] builds -- so the font that ends up embedded depends on
its database.  On TeX Live 2025 that ended in \"cannot find file ''\"
while writing the PDF.  Named files are found in the usual font
directories (~/.local/share/fonts and the system ones), so no path is
written here.  Playpen has no italic, so the upright files serve both.

For files in a directory luaotfload does not scan, add Path=/dir/ to
the options."
  :type 'string
  :set (lambda (symbol value)
         (set-default-toplevel-value symbol value)
         (when (and (featurep 'ox-latex)
                    (fboundp 'my/--register-latex-classes))
           (my/--register-latex-classes)))
  :group 'my/org-export)

(defun my/latex-preamble (language journal-p)
  "Build the LaTeX document preamble string.
LANGUAGE is a polyglossia language name string (\"polish\" or \"english\").
JOURNAL-P non-nil adds fontspec and `my/latex-journal-font' before the
rest."
  (concat
   (when journal-p
     (concat "\\usepackage{fontspec}\n" my/latex-journal-font "\n"))
   "\\usepackage{polyglossia}\n"
   (format "\\setmainlanguage{%s}\n" language)
   ;; csquotes autostyle picks quote style from polyglossia language
   "\\usepackage[autostyle]{csquotes}\n"
   "\\usepackage{setspace}\n"
   "\\setstretch{1.2}\n"
   "\\usepackage{microtype}\n"
   "\\setlength{\\emergencystretch}{3em}"))

(defconst my/--latex-section-levels
  '(("\\section{%s}"       . "\\section*{%s}")
    ("\\subsection{%s}"    . "\\subsection*{%s}")
    ("\\subsubsection{%s}" . "\\subsubsection*{%s}")
    ("\\paragraph{%s}"     . "\\paragraph*{%s}")
    ("\\subparagraph{%s}"  . "\\subparagraph*{%s}"))
  "Standard LaTeX section hierarchy used by all export classes.")

;; Register the four classes when ox-latex loads, and again whenever
;; `my/latex-journal-font' changes, so that a new font applies to the
;; next export without a restart.  Language variants are chosen per file
;; by my/--org-latex-class, which temporarily overrides
;; org-latex-default-class during export.
(defconst my/--latex-class-specs
  '(("article"            "polish"  nil)
    ("journal-article"    "polish"  t)
    ("article-en"         "english" nil)
    ("journal-article-en" "english" t))
  "Export classes as (NAME POLYGLOSSIA-LANGUAGE JOURNAL-P).")

(defun my/--register-latex-classes ()
  "Register the export classes in `org-latex-classes', replacing old ones.
Entries of the same name are removed first, so running this again
leaves one entry per class instead of a growing list."
  (dolist (spec my/--latex-class-specs)
    (setq org-latex-classes (assoc-delete-all (car spec) org-latex-classes))
    (push `(,(car spec)
            ,(concat "\\documentclass[11pt,a4paper]{article}\n"
                     (my/latex-preamble (nth 1 spec) (nth 2 spec)))
            ,@my/--latex-section-levels)
          org-latex-classes)))

(with-eval-after-load 'ox-latex
  (my/--register-latex-classes))

;; ============================================================
;; DENOTE LINK FILTER
;; ============================================================
;; A denote: link means something inside the notes tree and nothing at
;; all in an exported document, so it is reduced to its description --
;; or, without one, to its target -- before the document is transcoded.
;; 746-blog.el and 747-repo-docs.el export denote: links as links to their
;; pages and take this filter out for the duration of their exports.

(defun my/org-export-denote-links-to-text (tree _backend _info)
  "Replace every denote: link in TREE by its description, or its target.
A filter of `org-export-filter-parse-tree-functions': it runs on the
parsed document before any backend transcodes it, so the result is the
same in every format, and the words of the link stay.

Until 2026-10-24 this was `my/latex-filter-denote-link', a filter of
`org-export-filter-link-functions' that took its second argument for
the link element; Org passes the backend's name there, so on Org 9.6
it stopped every export with a link and on Org 9.7 it did nothing:
denote: links reached LaTeX and ODT as links to nothing (outside audits
of 2026-10-24)."
  (let (links)
    (org-element-map tree 'link
      (lambda (link)
        (when (equal (org-element-property :type link) "denote")
          (push link links))))
    ;; Changed after the walk, not during it.
    (dolist (link links)
      (let ((post (or (org-element-property :post-blank link) 0)))
        (dolist (object (or (org-element-contents link)
                            (list (org-element-property :path link))))
          (org-element-insert-before object link))
        (when (> post 0)
          (org-element-insert-before (make-string post ?\s) link))
        (funcall (if (fboundp 'org-element-extract) 'org-element-extract
                   'org-element-extract-element)
                 link))))
  tree)

(add-to-list 'org-export-filter-parse-tree-functions
             #'my/org-export-denote-links-to-text)

;; ============================================================
;; OUTPUT DIRECTORY
;; ============================================================

(defvar my-pdf-output-dir (expand-file-name "pdf/" my-notes-dir)
  "Root directory for exported PDFs.
Subfolders mirror the notes silo structure automatically.")

(defun my/--pdf-dest-dir (org-file)
  "Return the PDF output subdirectory for ORG-FILE.
Mirrors the silo subfolder under `my-pdf-output-dir'.
Example: ~/notes/pks/foo.org -> ~/notes/pdf/pks/"
  (let* ((notes-root (expand-file-name my-notes-dir))
         (file-dir   (expand-file-name (file-name-directory org-file)))
         (rel        (when (string-prefix-p notes-root file-dir)
                       (substring file-dir (length notes-root))))
         (silo       (when (and rel (not (string-empty-p rel)))
                       (car (split-string rel "/" t))))
         (dest-dir   (if silo
                         (expand-file-name (concat silo "/") my-pdf-output-dir)
                       my-pdf-output-dir)))
    (unless (file-exists-p dest-dir)
      (make-directory dest-dir t))
    dest-dir))

(defun my/ensure-pdf-dir ()
  "Create `my-pdf-output-dir' root if it does not exist."
  (unless (file-exists-p my-pdf-output-dir)
    (make-directory my-pdf-output-dir t)))

;; ============================================================
;; OVERWRITE HANDLING
;; ============================================================

(defun my/--next-available-path (path)
  "Return PATH if it does not exist, else append (2), (3)... until free."
  (if (not (file-exists-p path))
      path
    (let* ((dir  (file-name-directory path))
           (base (file-name-base path))
           (ext  (file-name-extension path t))
           (n    2)
           candidate)
      (while (progn
               (setq candidate
                     (expand-file-name (format "%s (%d)%s" base n ext) dir))
               (file-exists-p candidate))
        (cl-incf n))
      candidate)))

(defun my/org-export-resolve-destination (pdf-dest)
  "Prompt if PDF-DEST exists: overwrite, rename with index, or cancel.
Returns resolved path or nil if cancelled."
  (if (not (file-exists-p pdf-dest))
      pdf-dest
    (let* ((fname   (file-name-nondirectory pdf-dest))
           (renamed (my/--next-available-path pdf-dest))
           (choice  (read-char-choice
                     (format "'%s' exists.  [o]verwrite  [r]ename -> '%s'  [q]uit: "
                             fname (file-name-nondirectory renamed))
                     '(?o ?r ?q))))
      (pcase choice
        (?o pdf-dest)
        (?r renamed)
        (?q nil)))))

;; ============================================================
;; INTERNAL HELPERS
;; ============================================================

(defun my/org-buffer-title (org-file)
  "Return #+title: value from ORG-FILE, or nil."
  (with-temp-buffer
    (insert-file-contents org-file)
    (goto-char (point-min))
    (when (re-search-forward "^#\\+title:[ \t]*\\(.+\\)" nil t)
      (string-trim (match-string 1)))))

(defun my/org-export-title-to-filename (title)
  "Convert TITLE to a safe filename; keep spaces, diacritics, capitalisation.
Strips only: / \\ : * ? \" < > | and control characters."
  (replace-regexp-in-string "[/\\\\:*?\"<>|[:cntrl:]]" "" title))

(defun my/--org-has-tag-p (org-file tag)
  "Return non-nil if ORG-FILE has TAG in its #+filetags: line."
  (with-temp-buffer
    (insert-file-contents org-file nil 0 2000)
    (goto-char (point-min))
    (when (re-search-forward "^#\\+filetags:[ \t]*\\(.+\\)" nil t)
      (member tag (split-string (match-string 1) ":" t " \t")))))

(defun my/--org-latex-class (org-file)
  "Return the LaTeX class name to use when exporting ORG-FILE.

Decision matrix:
  journal + en tag -> journal-article-en  (Playpen Sans + English)
  journal, no en   -> journal-article     (Playpen Sans + Polish)
  no journal + en  -> article-en          (default font + English)
  no journal, no en -> article            (default font + Polish)"
  (let ((journal-p (my/--org-has-tag-p org-file "journal"))
        (english-p (my/--org-has-tag-p org-file "en")))
    (cond
     ((and journal-p english-p) "journal-article-en")
     (journal-p                 "journal-article")
     (english-p                 "article-en")
     (t                         "article"))))

(defun my/--denote-all-keywords ()
  "Sorted, deduplicated list of all Denote keywords in use across notes."
  (let ((keywords '()))
    (dolist (f (my/notes-files my-notes-dir "\\.org\\'" t))
      (with-temp-buffer
        (insert-file-contents f nil 0 2000)
        (goto-char (point-min))
        (when (re-search-forward "^#\\+filetags:[ \t]*\\(.+\\)" nil t)
          (dolist (tag (split-string (match-string 1) ":" t " \t"))
            (push tag keywords)))))
    (sort (delete-dups keywords) #'string<)))

;; ============================================================
;; INTERNAL: export one .org file to PDF
;; ============================================================

(defun my/--export-file-to-pdf (org-file)
  "Export ORG-FILE to PDF in the appropriate ~/notes/pdf/<silo>/ subfolder.

Class and language are chosen automatically from #+filetags::
  :journal: -> Playpen Sans Hebrew font
  :en:       -> English hyphenation and quotation marks
  (both can be combined; absence of :en: defaults to Polish)

Filename from #+title:; fallback to Denote base name.
Prompts on overwrite.  All build files go to /tmp and are deleted.
Returns destination path on success, nil on failure or cancel."
  (let* ((raw-title   (my/org-buffer-title org-file))
         (pdf-name    (if raw-title
                          (my/org-export-title-to-filename raw-title)
                        (file-name-base org-file)))
         (dest-dir    (my/--pdf-dest-dir org-file))
         (pdf-dest    (expand-file-name (concat pdf-name ".pdf") dest-dir))
         (pdf-dest    (my/org-export-resolve-destination pdf-dest)))
    ;; Cancelled: a message and nil.  Until 2026-10-22 this was a
    ;; `cl-return-from' in a plain `defun', which has no block to return
    ;; from: cancelling stopped with "No catch for tag" instead (a batch
    ;; export listed the file with that error).  Only the compiler of
    ;; Emacs 31 says so (weekly check, tests/weekly/compile.el).
    (if (not pdf-dest)
        (progn
          (message "Export cancelled: %s" (file-name-nondirectory org-file))
          nil)
      (let* ((latex-class (my/--org-latex-class org-file))
             (build-dir   (make-temp-file "org-latex-" t))
             (tex-file    (expand-file-name (concat pdf-name ".tex") build-dir))
             (pdf-src     (expand-file-name (concat pdf-name ".pdf") build-dir))
             (result      nil))
	(unwind-protect
            (progn
              (with-current-buffer (find-file-noselect org-file)
		(let ((org-latex-default-class latex-class))
                  (org-export-to-file 'latex tex-file)))
              (let ((exit-code
                     (call-process
                      "latexmk" nil
                      (get-buffer-create "*org-pdf-build-log*")
                      nil
                      "-lualatex"
                      "-interaction=nonstopmode"
                      (concat "-output-directory=" build-dir)
                      "-f"
                      tex-file)))
		(if (and (zerop exit-code) (file-exists-p pdf-src))
                    (progn
                      (rename-file pdf-src pdf-dest t)
                      (setq result pdf-dest))
                  (message "Build failed for %s (exit %s) - see *org-pdf-build-log*"
                           (file-name-nondirectory org-file) exit-code))))
          (when (file-exists-p build-dir)
            (delete-directory build-dir t)))
	result))))

;; ============================================================
;; SINGLE FILE EXPORT  (C-c p)
;; ============================================================

(defun my/org-export-to-pdf ()
  "Export current Org buffer to PDF -> ~/notes/pdf/<silo>/.
Language detected from #+filetags:: :en: -> English, default -> Polish.
Journal files use Playpen Sans Hebrew; others use default font.
Filename from #+title:. Prompts if PDF already exists."
  (interactive)
  (unless (buffer-file-name)
    (user-error "Buffer is not visiting a file"))
  (unless (string-suffix-p ".org" (buffer-file-name))
    (user-error "Current buffer is not an .org file"))
  (my/ensure-pdf-dir)
  (message "Exporting to PDF...")
  (let ((dest (my/--export-file-to-pdf (buffer-file-name))))
    (if dest
        (message "✓ PDF saved to: %s" dest)
      (message "✗ Export cancelled or failed"))))

;; ============================================================
;; INTERNAL: batch export helper
;; ============================================================

(defun my/--batch-export-and-report (matching label)
  "Export all files in MATCHING list to PDF, then show results buffer.
LABEL is a string describing the search (shown in results header)."
  (let ((ok '()) (err '()))
    (message "Found %d file(s). Exporting..." (length matching))
    (dolist (f matching)
      (message "  Exporting: %s" (file-name-nondirectory f))
      (condition-case e
          (let ((dest (my/--export-file-to-pdf f)))
            (if dest
                (push (file-name-nondirectory dest) ok)
              (push (file-name-nondirectory f) err)))
        (error
         (push (format "%s  [%s]" (file-name-nondirectory f)
                       (error-message-string e))
               err))))
    (with-current-buffer (get-buffer-create "*PDF Export Results*")
      (erase-buffer)
      (insert (format "PDF export — %s\n" label))
      (insert (make-string 50 ?-) "\n")
      (if ok
          (progn
            (insert (format "\n✓ OK (%d):\n" (length ok)))
            (dolist (f (nreverse ok)) (insert (format "  %s\n" f))))
        (insert "\nNo files exported successfully.\n"))
      (when err
        (insert (format "\n✗ Failed/cancelled (%d):\n" (length err)))
        (dolist (f (nreverse err)) (insert (format "  %s\n" f))))
      (insert (format "\nOutput directory: %s\n" my-pdf-output-dir))
      (display-buffer (current-buffer)))))

(defun my/--all-notes-org-files ()
  "Return list of all .org files under note directories."
  (seq-mapcat (lambda (dir) (my/notes-files dir "\\.org\\'" t))
              my-tasks-agenda-dirs))

;; ============================================================
;; BATCH EXPORT - ANY mode  (files with ANY of the keywords)
;; ============================================================

(defun my/org-export--file-keywords (file)
  "Return the Denote keywords in FILE's name: the part after `__'.
Whole keywords: until 2026-10-24 a keyword was looked for anywhere in
the file name, so \"ai\" also exported every note titled with \"mail\"
or \"kraina\" (outside audits of 2026-10-24)."
  (let ((name (file-name-base file)))
    (when (string-match "__\\([^.]*\\)\\'" name)
      (split-string (match-string 1 name) "_" t))))

(defun my/org-export-pdf-by-keyword (keywords-input)
  "Batch export: notes carrying ANY of the given keywords.

Keywords selected with completion (TAB) from all Denote tags in use.
Separate multiple keywords with commas. Each file exported at most once.
Output mirrors notes structure: ~/notes/pdf/pks/, ~/notes/pdf/journal/ etc."
  (interactive
   (list
    (mapconcat #'identity
               (completing-read-multiple
                "ANY keyword(s) [comma-sep, TAB]: "
                (my/--denote-all-keywords)
                nil nil)
               " ")))
  (when (string-empty-p (string-trim keywords-input))
    (user-error "Please provide at least one keyword"))
  (my/ensure-pdf-dir)
  (let* ((keywords (split-string (string-trim keywords-input) "[ ,\t]+" t))
         (matching
          (delete-dups
           (seq-filter
            (lambda (f)
              (let ((own (my/org-export--file-keywords f)))
                (seq-some (lambda (kw) (member kw own)) keywords)))
            (my/--all-notes-org-files)))))
    (if (null matching)
        (message "No files found matching ANY of: %s" (string-join keywords ", "))
      (my/--batch-export-and-report
       matching
       (format "ANY of: %s"
               (mapconcat (lambda (k) (format "\"%s\"" k)) keywords ", "))))))

;; ============================================================
;; BATCH EXPORT - ALL mode  (files with ALL keywords simultaneously)
;; ============================================================

(defun my/org-export-pdf-by-all-keywords (keywords-input)
  "Batch export: notes carrying ALL of the given keywords.

A note is included only if it carries EVERY keyword.
Keywords selected with completion (TAB) from all Denote tags in use.
Separate multiple keywords with commas.
Output mirrors notes structure: ~/notes/pdf/pks/, ~/notes/pdf/journal/ etc."
  (interactive
   (list
    (mapconcat #'identity
               (completing-read-multiple
                "ALL keyword(s) [comma-sep, TAB]: "
                (my/--denote-all-keywords)
                nil nil)
               " ")))
  (when (string-empty-p (string-trim keywords-input))
    (user-error "Please provide at least one keyword"))
  (my/ensure-pdf-dir)
  (let* ((keywords (split-string (string-trim keywords-input) "[ ,\t]+" t))
         (matching
          (delete-dups
           (seq-filter
            (lambda (f)
              (let ((own (my/org-export--file-keywords f)))
                (seq-every-p (lambda (kw) (member kw own)) keywords)))
            (my/--all-notes-org-files)))))
    (if (null matching)
        (message "No files found matching ALL of: %s" (string-join keywords ", "))
      (my/--batch-export-and-report
       matching
       (format "ALL of: %s"
               (mapconcat (lambda (k) (format "\"%s\"" k)) keywords ", "))))))

;; ============================================================
;; KEY AND MENU
;; ============================================================
;; C-c p was bound in 208-keybindings.el and the three entries declared
;; in 212-transient.el; both live here since 2026-10-19, so that a
;; configuration without this module has neither a key nor menu entries
;; pointing at commands that do not exist.  The menu entries go before
;; Quit, the one entry of the Export menu no module owns; 29, 46 and 47
;; insert theirs the same way, after these, in load order.

(global-set-key (kbd "C-c p") #'my/org-export-to-pdf)

(with-eval-after-load '212-transient
  (when (fboundp 'my/transient-insert)
    (my/transient-insert 'my/notes-export-menu "q"
                         '("p" "Export to PDF"            my/org-export-to-pdf))
    (my/transient-insert 'my/notes-export-menu "q"
                         '("P" "Batch PDF — ANY keyword"  my/org-export-pdf-by-keyword))
    (my/transient-insert 'my/notes-export-menu "q"
                         '("Q" "Batch PDF — ALL keywords" my/org-export-pdf-by-all-keywords))))

(provide '716-org-export)
;;; 716-org-export.el ends here
