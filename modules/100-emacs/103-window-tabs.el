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
;; Only two things: the mode on, and no tab line in SIDE windows.  A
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
;; Every other choice -- which buffers become tabs, what the x does,
;; names, buttons, cycling -- is Emacs's own option, left at its default
;; and reachable from the settings (group "Tab Line" inside "Window
;; tabs").  The defaults are described in function_helper.org.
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
;; ON AND OFF
;; ============================================================
;; `my/window-tabs-mode' is this module's switch (module contract, rule
;; 12).  On: the tab line in every window but side windows, C-c u l and
;; l in the View menu.  Off: no tab line, no key, no entry.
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
        (global-tab-line-mode 1))
    (remove-hook 'window-buffer-change-functions
                 #'my/window-tabs--hide-in-side-windows)
    (my/window-tabs--show-in-side-windows)
    (global-tab-line-mode -1))
  (my/module-keys my/window-tabs-mode my/window-tabs--keys)
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/window-tabs-mode my/window-tabs--menu-entries))))

(my/window-tabs-mode (if my/window-tabs-mode 1 -1))

(provide '103-window-tabs)
;;; 103-window-tabs.el ends here
