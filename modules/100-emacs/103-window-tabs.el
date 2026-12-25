;;; 103-window-tabs.el --- Tabs of the buffers shown in a window (tab line) -*- lexical-binding: t; -*-

;; MyPKS-Requires: 101-ui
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
;; A BUFFER THAT HAS ITS OWN TAB-BAR TAB
;; -------------------------------------
;; A tab whose buffer is also shown in a window of ANOTHER tab-bar tab
;; is drawn with the face `my/window-tabs-elsewhere' (italic): the
;; buffer has a place of its own.  Found by Emacs's
;; `tab-bar-get-buffer-tab', which reads the buffers of the other tabs'
;; saved window layouts -- the buffers their windows show, not those
;; windows' histories.
;;
;; A click (or RET) on such a tab goes to that tab-bar tab, selects the
;; window showing the buffer, and takes the buffer out of the clicked
;; window's tab line; the buffer stays open.  Around
;; `tab-line-select-tab-buffer', which only the click and RET call:
;; C-x <left>/<right> show the buffer where they are, as before.  The
;; tab of the buffer the window shows now is marked but not redirected.
;;
;; THE x CLOSES THE BUFFER
;; -----------------------
;; `tab-line-close-tab-function' is `my/window-tabs-close': the x kills
;; the buffer (asking first when it has unsaved changes, as C-x k does),
;; except a buffer marked as above, which only leaves this tab line --
;; killing it would also empty the window of the other tab-bar tab.  Set
;; only while nothing was saved for that option in Customize.
;;
;; A TAB-BAR TAB MAY KEEP ITS BUFFERS OPEN
;; ---------------------------------------
;; The session trim of 101-ui.el closes file buffers not used lately.
;; In the tab-bar tabs named by `my/window-tabs-keep-open' it leaves
;; every buffer of the tab line alone: a tab there goes away only when
;; its buffer is closed by hand.  Default: "Journal".
;;
;; Every other choice -- names, buttons, cycling, which buffers become
;; tabs outside the filtered tab-bar tabs -- is Emacs's own option, left
;; at its default and reachable from the settings (group "Tab Line"
;; inside "Window tabs").  The defaults are described in
;; function_helper.org.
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
;; PER TAB-BAR TAB: BUFFERS THAT STAY OPEN
;; ============================================================

(defvar my/desktop-protect-functions)
(declare-function my/window-state-buffers "101-ui" (state))

(defcustom my/window-tabs-keep-open '("Journal")
  "Tab-bar tabs whose tab line loses a buffer only when it is closed by hand.
The session trim (101-ui.el, \\[my/desktop-show-protected]) keeps every
buffer in the tab lines of these tab-bar tabs, however many and however
long ago they were used, and they come back after a restart.  Buffers
the tab's filter leaves out of the line (`my/window-tabs-tab-filters')
are trimmed as anywhere else: with no tab, they could not be closed
from the line."
  :type '(repeat (string :tag "Tab-bar tab name"))
  :tag "Tabs that keep their buffers open"
  :group 'my-window-tabs)

(defun my/window-tabs--tab-line-buffers (tab frame)
  "Live buffers in the tab lines of the tab-bar TAB of FRAME.
The current tab is read from its windows, any other from its saved
window state."
  (let* ((held (if (eq (car tab) 'current-tab)
                   (seq-mapcat (lambda (window)
                                 (append (list (window-buffer window))
                                         (mapcar #'car (window-prev-buffers window))
                                         (copy-sequence (window-next-buffers window))))
                               (window-list frame 'no-minibuf))
                 (my/window-state-buffers (alist-get 'ws tab))))
         (buffers (seq-filter #'buffer-live-p
                              (mapcar (lambda (b) (if (stringp b) (get-buffer b) b))
                                      held)))
         (test (and (boundp 'tab-line-tabs-window-buffers-filter-function)
                    (cdr (assoc (alist-get 'name tab) my/window-tabs-tab-filters)))))
    (if (functionp test) (seq-filter test buffers) buffers)))

(defun my/window-tabs-kept-buffers ()
  "Buffers in the tab lines of the tabs of `my/window-tabs-keep-open'.
All frames, so a tab detached to a frame of its own counts too.  One of
`my/desktop-protect-functions'."
  (delete-dups
   (seq-mapcat
    (lambda (frame)
      (seq-mapcat (lambda (tab)
                    (when (member (alist-get 'name tab) my/window-tabs-keep-open)
                      (my/window-tabs--tab-line-buffers tab frame)))
                  (funcall tab-bar-tabs-function frame)))
    (frame-list))))

;; ============================================================
;; A BUFFER THAT HAS ITS OWN TAB-BAR TAB
;; ============================================================

(defface my/window-tabs-elsewhere
  '((t :slant italic))
  "Tab of a buffer also shown in another tab-bar tab."
  :group 'my-window-tabs)

(defun my/window-tabs--elsewhere-tab (buffer &optional window)
  "Return the other tab-bar tab whose windows show BUFFER, or nil.
Tabs of WINDOW's frame (default: the selected window) other than the
current one.  The result is `tab-bar-get-buffer-tab's: the tab's data,
with `index' (from 0) added."
  (when (buffer-live-p buffer)
    (tab-bar-get-buffer-tab buffer (window-frame window) t)))

(defun my/window-tabs--tab-buffer (tab)
  "The buffer of tab-line TAB, a buffer or an alist with `buffer'."
  (if (bufferp tab) tab (alist-get 'buffer tab)))

(defun my/window-tabs--face-elsewhere (tab _tabs face _buffer-p _selected-p)
  "Add `my/window-tabs-elsewhere' to FACE when TAB's buffer is elsewhere.
One of `tab-line-tab-face-functions'."
  (if (my/window-tabs--elsewhere-tab (my/window-tabs--tab-buffer tab))
      (list 'my/window-tabs-elsewhere face)
    face))

(defun my/window-tabs--cache-key (orig tabs)
  "ORIG's cache keys for TABS, plus which of them are elsewhere.
Around `tab-line-cache-key-function': the tab line is redrawn only when
its key changes, and opening or closing a buffer in another tab-bar tab
changes nothing else in this one."
  (append (funcall orig tabs)
          (list (mapcar (lambda (tab)
                          (and (my/window-tabs--elsewhere-tab
                                (my/window-tabs--tab-buffer tab))
                               t))
                        tabs))))

(defun my/window-tabs--forget (buffer window)
  "Take BUFFER out of WINDOW's tab line without killing it.
Removes it from the window's history (previous and next buffers) and
from the order kept by `tab-line-tabs-fixed-window-buffers'; when the
window shows BUFFER, it switches to the previous buffer first, as
`bury-buffer' does."
  (when (eq (window-buffer window) buffer)
    (switch-to-prev-buffer window 'bury))
  (set-window-prev-buffers
   window (assq-delete-all buffer (copy-sequence (window-prev-buffers window))))
  (set-window-next-buffers
   window (delq buffer (copy-sequence (window-next-buffers window))))
  (set-window-parameter
   window 'tab-line-buffers
   (delq buffer (copy-sequence (window-parameter window 'tab-line-buffers)))))

(defun my/window-tabs--select (orig buffer &optional window)
  "Go to BUFFER's own tab-bar tab instead of showing it in WINDOW.
Around `tab-line-select-tab-buffer' (a click or RET on a tab).  When
another tab-bar tab shows BUFFER and WINDOW does not show it now:
BUFFER leaves WINDOW's tab line (`my/window-tabs--forget'), that tab
is selected, and so is its window showing BUFFER.  Otherwise ORIG."
  (let* ((window (or window (selected-window)))
         (tab (and (not (eq (window-buffer window) buffer))
                   (my/window-tabs--elsewhere-tab buffer window))))
    (if (not tab)
        (funcall orig buffer window)
      (my/window-tabs--forget buffer window)
      (tab-bar-select-tab (1+ (alist-get 'index tab)))
      (let ((target (get-buffer-window buffer)))
        (when target (select-window target)))
      (when (fboundp 'tab-line-force-update)
        (tab-line-force-update t)))))

(defun my/window-tabs-close (tab)
  "Close tab-line TAB: kill its buffer, unless it is elsewhere.
The value of `tab-line-close-tab-function' while this module is on.
A buffer shown in another tab-bar tab only leaves this window's tab
line (`my/window-tabs--forget'); any other is killed with `kill-buffer',
which asks first when it has unsaved changes."
  (let ((buffer (my/window-tabs--tab-buffer tab)))
    (when (buffer-live-p buffer)
      (if (my/window-tabs--elsewhere-tab buffer)
          (my/window-tabs--forget buffer (selected-window))
        (kill-buffer buffer)))))

(defvar my/window-tabs--close-set nil
  "Non-nil when this module set `tab-line-close-tab-function'.")

(defun my/window-tabs--elsewhere-apply (on)
  "Install the marking, the click and the x when ON, remove them otherwise.
`tab-line-close-tab-function' is set only when Customize holds no value
for it, and put back only when this module set it."
  (if on
      (progn
        (add-hook 'tab-line-tab-face-functions #'my/window-tabs--face-elsewhere t)
        (add-function :around tab-line-cache-key-function
                      #'my/window-tabs--cache-key)
        (advice-add 'tab-line-select-tab-buffer :around #'my/window-tabs--select)
        (unless (or (get 'tab-line-close-tab-function 'saved-value)
                    (get 'tab-line-close-tab-function 'customized-value))
          (setq tab-line-close-tab-function #'my/window-tabs-close
                my/window-tabs--close-set t)))
    (remove-hook 'tab-line-tab-face-functions #'my/window-tabs--face-elsewhere)
    (remove-function tab-line-cache-key-function #'my/window-tabs--cache-key)
    (advice-remove 'tab-line-select-tab-buffer #'my/window-tabs--select)
    (when my/window-tabs--close-set
      (setq tab-line-close-tab-function
            (eval (car (get 'tab-line-close-tab-function 'standard-value)) t)
            my/window-tabs--close-set nil)))
  (when (fboundp 'tab-line-force-update)
    (tab-line-force-update t)))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/window-tabs-mode' is this module's switch (module contract, rule
;; 12).  On: the tab line in every window but side windows, the
;; per-tab filter, the marking and click of buffers with their own
;; tab-bar tab, the x that closes, the buffers kept open, C-c u l and l
;; in the View menu.  Off: no tab line, no key, no entry.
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
        (my/window-tabs--elsewhere-apply t)
        (add-hook 'my/desktop-protect-functions #'my/window-tabs-kept-buffers)
        (global-tab-line-mode 1))
    (remove-hook 'window-buffer-change-functions
                 #'my/window-tabs--hide-in-side-windows)
    (my/window-tabs--show-in-side-windows)
    (my/window-tabs--filter-apply nil)
    (my/window-tabs--elsewhere-apply nil)
    (remove-hook 'my/desktop-protect-functions #'my/window-tabs-kept-buffers)
    (global-tab-line-mode -1))
  (my/module-keys my/window-tabs-mode my/window-tabs--keys)
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/window-tabs-mode my/window-tabs--menu-entries))))

(my/window-tabs-mode (if my/window-tabs-mode 1 -1))

(provide '103-window-tabs)
;;; 103-window-tabs.el ends here
