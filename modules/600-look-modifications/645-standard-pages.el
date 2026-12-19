;;; 645-standard-pages.el --- Prose count: words, growth while writing, standard pages -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/standard-pages-mode

;;; Commentary:
;; How much text a note holds, counted as a reader of the exported
;; document would count it, and how much of it was written since the
;; note was opened.
;;
;; WHAT THE MODE LINE SHOWS
;; ------------------------
;; The words of the prose and, once the count has moved, the GROWTH
;; since the note's writing session began:
;;
;;   2340 +412
;;
;; Growth is net: deleted words are subtracted, so the figure is what
;; is left at the end of the sitting -- the measure of a writing
;; session -- and not how much was typed.  While nothing has changed
;; the growth is not shown; a session that ends shorter than it began
;; shows a minus.
;;
;; The mode line itself belongs to 101-ui.el, which asks this module
;; for both figures through `fboundp' and counts every word of the
;; buffer, without growth, when the module is off or absent.
;;
;; WHEN A SESSION BEGINS
;; ---------------------
;; The first time the note is counted in this Emacs, which is the first
;; time it is shown in a window.  Each buffer keeps its own starting
;; count, so two notes open side by side have two sessions, and nothing
;; has to be started by hand for another file.  `C-c n d W'
;; (`my/standard-pages-session-restart') counts from the present length
;; instead: a second sitting without closing the note.
;;
;; The starting count lives in the buffer, not on disk: killing the
;; buffer or restarting Emacs begins a new session.  It survives
;; `revert-buffer' (an external change, auto-revert) and a re-run of
;; the major mode, which would otherwise reset a buffer-local value.
;;
;; WHY WORDS, NOT PAGES, IN THE MODE LINE
;; --------------------------------------
;; How many pages a text fills depends on the font, the line spacing and
;; the margins of the export, none of which a note knows.  Until
;; 2026-12-19 the mode line showed standard pages beside the words, and
;; read as printed pages they looked about twice too many: a standard
;; page is a unit of rates, not of paper.  Words mean the same in every
;; format.  Standard pages are still in the report (`C-c n d w').
;;
;; WHAT COUNTS AS PROSE
;; --------------------
;; Only what will end up in the exported document.  Skipped:
;;
;;   #+keyword: lines, which includes #+title: and the #+begin_ and
;;     #+end_ directives
;;   property and LOGBOOK drawers, from the opener to :END:
;;   Org comment lines (#)
;;   Markdown code fences and YAML front matter
;;   empty lines: a paragraph break is not text
;;
;; Kept: ordinary paragraphs, headline text without its stars, table
;; rows, and the BODY of a quote or source block.  A block's contents
;; are exported and read as text; only the two directives around them
;; are machinery.
;;
;; MARKUP INSIDE A LINE
;; --------------------
;; Counted as the export shows it, not as it is typed:
;;
;;   [[target][description]]    the description
;;   [[target]]                 one word: something stands there
;;   [cite:@key ...]            one word
;;   [fn:name]                  nothing: a superscript number
;;   [fn::text], [fn:name:text] the text
;;   [text](address)            the text (Markdown; images too)
;;
;; Until 2026-12-19 a link counted with its target: a Denote link,
;; [[denote:20261219T101530][Title]], was three words and over forty
;; characters where the reader sees one word.
;;
;; STANDARD PAGES
;; --------------
;; The Polish publishing and translation convention: 1800 characters
;; INCLUDING SPACES is one page (`strona znormalizowana', 1800 znakow ze
;; spacjami), about 250 Polish words.  It is the unit commissions,
;; translation rates and university requirements are written in.  1600
;; is used in some literary contexts; `my/standard-page-characters' holds
;; the number.
;;
;; Each counted line contributes its trimmed length plus one character
;; for the break that follows it, which is what a space between two
;; words would have been had the paragraph been one long line.  A note
;; written with hard line breaks therefore counts a fraction of a
;; percent differently from the same text soft-wrapped.  No counter that
;; reads Org source matches what a publisher counts in the exported
;; file; this one answers "roughly how long is this".
;;
;; SWITCH
;; ------
;; `my/standard-pages-mode'.  On: the prose count and the growth in the
;; mode line, the column Length in the Document menu (C-c n d w, W).
;; Off: 101-ui.el counts every word of the buffer, without growth; the
;; column is gone and the commands remain for M-x.
;;
;; Docs: ~/.emacs.d/function_helper.org::#standard-pages

;;; Code:

(require 'seq)
(require 'subr-x)

;; Defined by `define-minor-mode' at the end of the file; declared here
;; for the functions that read it before.
(defvar my/standard-pages-mode)

(defgroup my-standard-pages nil
  "Counting prose: words, growth while writing, standard pages.
Named without the slash, matching `my-journal-gaps' in
835-journal-gaps.el: a group sharing a symbol with a command makes both
harder to find, and the pre-commit duplicate scan cannot tell the two
apart."
  :tag "Prose count"
  :group 'mypks-writing)

(defcustom my/standard-page-characters 1800
  "Characters, spaces included, in one standard page.
1800 is the usual Polish convention; 1600 appears in some literary
contracts."
  :type 'integer :group 'my-standard-pages)

(defcustom my/standard-pages-modes '(org-mode markdown-mode text-mode)
  "Modes the counter is computed in.
Derived modes count, so `denote' notes and Markdown notes are both
covered by the entries above."
  :type '(repeat symbol) :group 'my-standard-pages)

;; ============================================================
;; WHICH LINES ARE PROSE
;; ============================================================

(defconst my/standard-pages--drawer-open
  "\\`[ \t]*:[A-Za-z][A-Za-z0-9_@#%-]*:[ \t]*\\'"
  "A line opening a drawer, property or otherwise.")

(defconst my/standard-pages--drawer-close "\\`[ \t]*:END:[ \t]*\\'"
  "The line closing any drawer.")

(defun my/standard-pages--line-prose (line state)
  "Return the prose of LINE, or nil, given and updating parser STATE.

STATE is a cons of (IN-DRAWER . IN-FRONT-MATTER), destructively
updated, because the classification of a line depends on the ones
before it and a line-at-a-time scan is what keeps this cheap enough to
run from the mode line."
  (cond
   ;; Inside a drawer: nothing until :END:, which is itself skipped.
   ((car state)
    (when (string-match-p my/standard-pages--drawer-close line)
      (setcar state nil))
    nil)
   ;; Inside Markdown YAML front matter: nothing until the closing ---.
   ((cdr state)
    (when (string-match-p "\\`---[ \t]*\\'" line)
      (setcdr state nil))
    nil)
   ((string-match-p my/standard-pages--drawer-open line)
    (setcar state t)
    nil)
   ;; #+keyword:, #+begin_src, #+end_quote -- machinery, not prose.
   ((string-match-p "\\`[ \t]*#\\+" line) nil)
   ;; Org comment.
   ((string-match-p "\\`[ \t]*#\\([ \t]\\|\\'\\)" line) nil)
   ;; Markdown code fence.
   ((string-match-p "\\`[ \t]*\\(```\\|~~~\\)" line) nil)
   ;; Headline: the stars are markup, the text is prose.
   ((string-match "\\`\\*+[ \t]+\\(.*\\)\\'" line) (match-string 1 line))
   (t line)))

;; ============================================================
;; MARKUP INSIDE A LINE
;; ============================================================
;; Every construct below starts with "[", so a line without one is
;; returned as it is and costs nothing more than the search for it.
;; The order matters: an inline footnote before a footnote reference,
;; which would otherwise swallow its text.

(defconst my/standard-pages--markup
  '(;; Org link with a description: the description.
    ("\\[\\[[^]]*\\]\\[\\([^]]*\\)\\]\\]" . "\\1")
    ;; Org link without one: a single word stands in the export.
    ("\\[\\[[^]]*\\]\\]" . "link")
    ;; Footnote with its text inline: the text.
    ("\\[fn:[^]:]*:\\([^]]*\\)\\]" . "\\1")
    ;; Footnote reference: a superscript number, no word.
    ("\\[fn:[^]]*\\]" . "")
    ;; Org citation: one word, as an author-year reference reads.
    ("\\[cite[/:][^]]*\\]" . "cite")
    ;; Markdown link or image: its text.
    ("!?\\[\\([^]]*\\)\\]([^)]*)" . "\\1"))
  "Pairs (REGEXP . REPLACEMENT) reducing markup to what the export shows.")

(defun my/standard-pages--reading-text (prose)
  "Return PROSE with links, citations and footnotes as the export shows them."
  (if (not (string-search "[" prose))
      prose
    (let ((text prose))
      (pcase-dolist (`(,regexp . ,replacement) my/standard-pages--markup)
        ;; FIXEDCASE t: the replacement keeps its own case whatever
        ;; the case of the text it replaces.
        (setq text (replace-regexp-in-string regexp replacement text t)))
      text)))

(defun my/standard-pages--string-words (text)
  "Return the number of words in TEXT.
A word is a run of word-constituent characters by the current buffer's
syntax table, the definition `count-words' uses, so both counts split
the same text the same way."
  (let ((count 0)
        (start 0))
    (while (string-match "\\w+" text start)
      (setq count (1+ count)
            start (match-end 0)))
    count))

;; ============================================================
;; COUNTING
;; ============================================================

(defun my/standard-pages-count (beg end)
  "Return (CHARACTERS . WORDS) of the prose between BEG and END.
See the header of 645-standard-pages.el for what counts as prose, how
markup inside a line is read, and the one-character-per-line-break
approximation of the characters."
  (save-excursion
    (save-restriction
      (narrow-to-region beg end)
      (goto-char (point-min))
      ;; The front-matter flag starts true only when the region opens on
      ;; the `---' of a Markdown file; anywhere else a `---' line is a
      ;; horizontal rule and must not swallow the rest of the note.
      (let* ((state (cons nil (and (derived-mode-p 'markdown-mode)
                                   (= (point-min) (point))
                                   (looking-at-p "---[ \t]*$"))))
             (characters 0)
             (words 0))
        (when (cdr state) (forward-line 1))
        (while (not (eobp))
          (let* ((line (buffer-substring-no-properties
                        (line-beginning-position) (line-end-position)))
                 (prose (my/standard-pages--line-prose line state)))
            (when prose
              (let ((text (string-trim (my/standard-pages--reading-text prose))))
                (unless (string-empty-p text)
                  ;; +1 stands for the break after the line, which is a
                  ;; space once the paragraph is exported.
                  (setq characters (+ characters (length text) 1)
                        words (+ words (my/standard-pages--string-words text)))))))
          (forward-line 1))
        ;; The last line has no break after it.
        (cons (max 0 (1- characters)) words)))))

(defun my/standard-pages-characters (beg end)
  "Return the number of prose characters between BEG and END."
  (car (my/standard-pages-count beg end)))

;; ============================================================
;; CACHE
;; ============================================================
;; The mode line is redrawn after every keystroke, and scanning a long
;; note line by line that often is not free.  `buffer-chars-modified-tick'
;; changes exactly when the text does, so a count taken at one tick is
;; still correct at the same tick.  Several spans are kept per tick: the
;; visible part of a narrowed note and the whole of it are both asked
;; for at every redraw, and must not evict each other.

(defconst my/standard-pages--cache-size 4
  "Spans kept per text state: enough for a region, the visible part and the note.")

(defvar-local my/standard-pages--cache nil
  "Counts at one text state, as (TICK . ENTRIES).
ENTRIES is an alist ((BEG . END) . (CHARACTERS . WORDS)), newest first,
at most `my/standard-pages--cache-size' long, so that a region moving
without an edit does not grow it.")

(defun my/standard-pages--cached (beg end)
  "Return (CHARACTERS . WORDS) between BEG and END, from cache when valid."
  (let ((tick (buffer-chars-modified-tick))
        (key (cons beg end)))
    (unless (eql tick (car my/standard-pages--cache))
      (setq my/standard-pages--cache (list tick)))
    (or (cdr (assoc key (cdr my/standard-pages--cache)))
        (let ((counts (my/standard-pages-count beg end)))
          (setcdr my/standard-pages--cache
                  (seq-take (cons (cons key counts) (cdr my/standard-pages--cache))
                            my/standard-pages--cache-size))
          counts))))

(defun my/standard-pages-words (beg end)
  "Return the number of prose words between BEG and END."
  (cdr (my/standard-pages--cached beg end)))

(defun my/standard-pages-note-words ()
  "Return the prose words of the whole note, whatever is narrowed."
  (save-restriction
    (widen)
    (my/standard-pages-words (point-min) (point-max))))

;; ============================================================
;; GROWTH IN THE SESSION
;; ============================================================

(defvar-local my/standard-pages--session-start nil
  "Prose words of the whole note when its writing session began, or nil.")
;; Kept by `revert-buffer' and by a re-run of the major mode, which kill
;; ordinary buffer-local values: a session does not end because the
;; file changed on disk.
(put 'my/standard-pages--session-start 'permanent-local t)

(defun my/standard-pages-session-growth ()
  "Return the words added to this note since its session began.
Net: deleted words are subtracted.  The first call in a buffer begins
its session and returns 0.  Counted over the whole note, whatever is
narrowed."
  (let ((now (my/standard-pages-note-words)))
    (unless my/standard-pages--session-start
      (setq my/standard-pages--session-start now))
    (- now my/standard-pages--session-start)))

(defun my/standard-pages-growth-string ()
  "Return \" +N\" for the session's growth, \" -N\" for a loss, \"\" for none."
  (let ((growth (my/standard-pages-session-growth)))
    (if (zerop growth) "" (format " %+d" growth))))

;;;###autoload
(defun my/standard-pages-session-restart ()
  "Count this note's growth from its present length.
For a second sitting without closing the note; opening a note begins a
session by itself."
  (interactive)
  (unless (my/standard-pages-active-p)
    (user-error "No prose count in this buffer (%s)" major-mode))
  (setq my/standard-pages--session-start (my/standard-pages-note-words))
  (force-mode-line-update)
  (message "Growth counted from now, at %d words" my/standard-pages--session-start))

;; ============================================================
;; MODE LINE
;; ============================================================

(defun my/standard-pages-active-p ()
  "Return non-nil when the module is on and counts in this buffer."
  (and my/standard-pages-mode
       (apply #'derived-mode-p my/standard-pages-modes)))

;; ============================================================
;; REPORT
;; ============================================================

;;;###autoload
(defun my/standard-pages-report ()
  "Report prose words, characters and standard pages for this buffer.
Describes the region when one is active, the whole buffer otherwise;
for the buffer, the session's growth as well."
  (interactive)
  (let* ((region (use-region-p))
         (beg (if region (region-beginning) (point-min)))
         (end (if region (region-end) (point-max)))
         (counts (my/standard-pages-count beg end))
         (characters (car counts)))
    (message "%s: %d words, %d prose characters, %.2f standard pages (%d each)%s"
             (if region "Region" "Buffer")
             (cdr counts) characters
             (/ (float characters) (max 1 my/standard-page-characters))
             my/standard-page-characters
             (if (and (not region) (my/standard-pages-active-p))
                 (format "; this session %+d words" (my/standard-pages-session-growth))
               ""))))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/standard-pages-mode' is this module's switch (module contract,
;; rule 12).  On: the column Length in the Document menu (C-c n d),
;; inserted before its Quit column, a place that belongs to
;; 212-transient.el itself; the prose count in the mode line, which
;; 101-ui.el reads through `my/standard-pages-active-p'.  Off: the
;; column is gone, the mode line counts every word, and the commands
;; stay for M-x.
;;
;; In the Document menu because the length is a property of the note,
;; as its name and keywords are.  "W" is the capital of "w": the second,
;; rarer command about the same figure.

(defconst my/standard-pages--menu-entries
  '((insert my/notes-doc-menu (0 1)
            ["Length"
             ("w" "Words and pages"  my/standard-pages-report)
             ("W" "Growth from now"  my/standard-pages-session-restart)]))
  "Menu entries of this module, for `my/transient-entries'.")

(define-minor-mode my/standard-pages-mode
  "The prose count as a module, switched on and off.
On: the mode line counts the words of the prose and the growth since
the note's session began; the column Length in the Document menu
\(C-c n d w, W).  Off: the mode line counts every word of the buffer,
without growth; the column is gone and the commands remain for M-x.
Customize saves the position in this machine's settings."
  :global t
  :init-value t
  :group 'my-standard-pages
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/standard-pages-mode my/standard-pages--menu-entries)))
  (force-mode-line-update t))

(my/standard-pages-mode (if my/standard-pages-mode 1 -1))

(provide '645-standard-pages)
;;; 645-standard-pages.el ends here
