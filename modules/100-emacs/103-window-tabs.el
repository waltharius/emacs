;;; 103-window-tabs.el --- Tabs of the buffers shown in a window (tab line) -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/window-tabs-mode
;; Docs: ~/.emacs.d/function_helper.org::#window-tabs

;;; Commentary:
;; The tab line: a row of small tabs at the top of each window, one per
;; buffer that window has shown.  Built into Emacs since 27.1
;; (lisp/tab-line.el, `global-tab-line-mode'); the menu bar has it as
;; Options -> Show/Hide -> Window Tab Line.  This module turns it on at
;; every start and adds a key and a menu entry for switching it.
;;
;; TWO LEVELS OF TABS
;; ------------------
;;   tab bar   (top of the frame, 101-ui.el)  a tab is a PLACE: a saved
;;             window layout -- Dashboard, Journal, a writing project.
;;             323-fixed-tabs.el builds on that.
;;   tab line  (top of each window, here)    a tab is a BUFFER this
;;             window has shown, in the order it was first shown.
;;
;; The two answer different questions -- "which place am I in" and
;; "what have I opened in this place" -- so the second nests inside the
;; first instead of competing with it.  In the Journal tab the line
;; holds the days opened there; switching tab-bar tabs brings back that
;; tab's windows and with them their own tab lines.
;;
;; WHY THE BUILT-IN TAB LINE AND NOT centaur-tabs
;; ----------------------------------------------
;; 534-appearance.el records centaur-tabs as rejected: buffer tabs
;; grouped by its own rules (project, mode) would be a second model of
;; "where things are" beside the tab bar.  The built-in tab line, left
;; at Emacs's default `tab-line-tabs-function'
;; (`tab-line-tabs-fixed-window-buffers' since Emacs 30), lists only
;; what this window has shown, so it stays inside the tab bar's model.
;; It is also part of Emacs: nothing to install, styled by the theme
;; (modus-themes colour `tab-line-*' faces from the same palette entries
;; as the tab bar, `bg-tab-*'), and maintained with Emacs.
;;
;; WHAT IS SET HERE, AND WHAT IS NOT
;; ---------------------------------
;; The mode on; no tab line in SIDE windows; per tab-bar tab, which
;; buffers may be tabs (below).  A
;; side window -- the glossary entry (451-glossary.el), Denote's
;; backlinks (204-denote.el), which-key -- is a panel beside the text,
;; not a place where buffers follow one another; its tab line would
;; hold a single tab.  It is hidden through the window parameter
;; `tab-line-format' set to `none', which Emacs reads before the
;; buffer's own `tab-line-format' (window.c, `window_wants_tab_line').
;; A window parameter rather than an exclusion by buffer name or mode:
;; the glossary buffer is a cloned indirect buffer of an Org note, so it
;; inherits the note's tab line and matches no mode to exclude, and a
;; future panel is covered without being named here.
;;
;; A TAB-BAR TAB MAY ADMIT ONLY SOME BUFFERS
;; -----------------------------------------
;; `my/window-tabs-tab-filters' maps a tab-bar tab's name to a test of
;; buffers: in that tab, the tab line lists only the buffers passing
;; it, plus the one the window shows now (a window without a tab for
;; its own buffer would have nothing to switch away from).  Default:
;; "Journal" admits journal notes, `my/journal-file-p' from
;; 205-notes.el -- the `journal' keyword in the file name, the same
;; test the journal commands use.  The other buffers are not closed:
;; they stay in the window's history and in C-x b, out of the line and
;; out of C-x <left>/<right>, which follow the line.
;;
;; Applied through Emacs 31's `tab-line-tabs-window-buffers-filter-
;; function' (`add-function', so a filter set there by hand keeps
;; working after this one).  Emacs 30 has no such option: there every
;; tab-bar tab shows every buffer, as without this module.
;;
;; Every other choice -- which buffers become tabs outside the
;; filtered tab-bar tabs, what the x does, names, buttons, cycling -- is
;; Emacs's own option, left at its default and reachable from the
;; settings (group "Tab Line" inside "Window tabs").  The defaults are
;; described in function_helper.org.
;;
;; KEYS
;;   C-x <left> / C-x <right>   previous / next tab of this window (Emacs
;;                              30 and later rebind these from
;;                              `previous-buffer' / `next-buffer')
;;   C-c u l, View -> l         tab line on or off for this session
;;
;; Without this module: no tab line unless switched on by hand from the
;; Options menu; nothing else changes.

;;; Code:

(require 'tab-line)

(declare-function my/module-keys "000-core" (on bindings))
(declare-function my/transient-entries "212-transient" (on entries))

(defgroup my-window-tabs nil
  "The tab line: tabs of the buffers shown in each window."
  :tag "Window tabs"
  :group 'mypks-interface)

;; Emacs's own options appear inside this group, so they are found from
;; the settings (C-c n , ,) without knowing their package's name.
(custom-add-to-group 'my-window-tabs 'tab-line 'custom-group)

;; ============================================================
;; SIDE WINDOWS: NO TAB LINE
;; ============================================================

(defun my/window-tabs--hide-in-side-windows (frame)
  "Hide the tab line in every side window of FRAME.
Run from `window-buffer-change-functions' (default value, so once per
frame whose windows changed buffers).  Sets the window parameter
`tab-line-format' to `none' and marks the window with
`my/window-tabs-hidden', so that turning the module off restores only
windows this function changed."
  (dolist (window (window-list frame 'no-minibuf))
    (when (and (window-parameter window 'window-side)
               (null (window-parameter window 'tab-line-format)))
      (set-window-parameter window 'tab-line-format 'none)
      (set-window-parameter window 'my/window-tabs-hidden t))))

(defun my/window-tabs--show-in-side-windows ()
  "Undo `my/window-tabs--hide-in-side-windows' in every frame."
  (dolist (frame (frame-list))
    (dolist (window (window-list frame 'no-minibuf))
      (when (window-parameter window 'my/window-tabs-hidden)
        (set-window-parameter window 'tab-line-format nil)
        (set-window-parameter window 'my/window-tabs-hidden nil)))))

;; ============================================================
;; PER TAB-BAR TAB: WHICH BUFFERS ARE TABS
;; ============================================================

(declare-function my/journal-file-p "205-notes" (file))

(defun my/window-tabs-journal-buffer-p (buffer)
  "Non-nil when BUFFER visits a journal note.
The `journal' keyword in the file name, `my/journal-file-p' of
205-notes.el.  Without 205-notes.el every buffer passes, so the Journal
tab falls back to the unfiltered line instead of an empty one."
  (if (fboundp 'my/journal-file-p)
      (let ((file (buffer-file-name (or (buffer-base-buffer buffer) buffer))))
        (and file (my/journal-file-p file)))
    t))

(defcustom my/window-tabs-tab-filters
  '(("Journal" . my/window-tabs-journal-buffer-p))
  "Tab-bar tabs whose tab line admits only some buffers.
Each element is (TAB-NAME . PREDICATE).  In the tab-bar tab called
TAB-NAME, the tab line of every window lists only the buffers for which
PREDICATE, called with the buffer, returns non-nil -- and the buffer the
window shows now, always.  Tab-bar tabs not named here list every
buffer the window has shown.

Buffers left out are not closed: they stay in the window's history and
in \\[switch-to-buffer].  Needs Emacs 31
\(`tab-line-tabs-window-buffers-filter-function'); on Emacs 30 this
option has no effect."
  :type '(alist :key-type (string :tag "Tab-bar tab name")
                :value-type (function :tag "Buffer test"))
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'tab-line-force-update)
           (tab-line-force-update t)))
  :group 'my-window-tabs)

(defun my/window-tabs--filter (orig buffers)
  "Keep the BUFFERS the current tab-bar tab admits, then call ORIG.
Around `tab-line-tabs-window-buffers-filter-function'.  Evaluated while
the tab line of the selected window is being drawn, so the window's
frame and buffer are those of that tab line.  A test that is not a
function admits everything rather than breaking redisplay."
  (let* ((name (alist-get 'name (tab-bar--current-tab nil (window-frame))))
         (test (cdr (assoc name my/window-tabs-tab-filters)))
         (shown (window-buffer)))
    (funcall orig
             (if (functionp test)
                 (seq-filter (lambda (b) (or (eq b shown) (funcall test b)))
                             buffers)
               buffers))))

(defun my/window-tabs--filter-apply (on)
  "Install the per-tab filter when ON, remove it otherwise.
Nothing on Emacs 30, which has no filter option."
  (when (boundp 'tab-line-tabs-window-buffers-filter-function)
    (if on
        (add-function :around tab-line-tabs-window-buffers-filter-function
                      #'my/window-tabs--filter)
      (remove-function tab-line-tabs-window-buffers-filter-function
                       #'my/window-tabs--filter))
    (when (fboundp 'tab-line-force-update)
      (tab-line-force-update t))))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/window-tabs-mode' is this module's switch (module contract, rule
;; 12).  On: the tab line in every window but side windows, the
;; per-tab filter, C-c u l and l in the View menu.  Off: no tab line, no key, no entry.
;; `global-tab-line-mode' itself, bound to C-c u l, switches the tab line
;; for this session only; the switch is what is saved (Customize, or
;; C-c n , m for the whole module).

(defconst my/window-tabs--menu-entries
  '((insert my/notes-view-menu "q" ("l" "Tabs in windows (tab line)" global-tab-line-mode)))
  "Menu entries of this module, for `my/transient-entries'.")

(defconst my/window-tabs--keys
  '(("C-c u l" . global-tab-line-mode))
  "Global keys of this module, for `my/module-keys'.")

(define-minor-mode my/window-tabs-mode
  "Window tabs (the tab line) as a module, switched on and off.
On: a row of tabs at the top of every window except side windows, one
per buffer the window has shown; C-c u l and l in the View menu
\(C-c n v) switch it for the session.  Off: none of them.  Customize
saves the position in this machine's settings."
  :global t
  :init-value t
  :group 'my-window-tabs
  (if my/window-tabs-mode
      (progn
        (add-hook 'window-buffer-change-functions
                  #'my/window-tabs--hide-in-side-windows)
        (dolist (frame (frame-list))
          (my/window-tabs--hide-in-side-windows frame))
        (my/window-tabs--filter-apply t)
        (global-tab-line-mode 1))
    (remove-hook 'window-buffer-change-functions
                 #'my/window-tabs--hide-in-side-windows)
    (my/window-tabs--show-in-side-windows)
    (my/window-tabs--filter-apply nil)
    (global-tab-line-mode -1))
  (my/module-keys my/window-tabs-mode my/window-tabs--keys)
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/window-tabs-mode my/window-tabs--menu-entries))))

(my/window-tabs-mode (if my/window-tabs-mode 1 -1))

(provide '103-window-tabs)
;;; 103-window-tabs.el ends here
