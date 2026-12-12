;;; 313-centered-writing.el --- Simple centered cursor for writing -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; Docs: ~/.emacs.d/function_helper.org::#fn-my-toggle-writeroom

;;; Commentary:
;; Simple, reliable cursor centering that ONLY recenters when you type.
;; Mouse scrolling and all navigation work normally - no interference!
;;
;; KEY FEATURES:
;; - Recenters cursor ONLY when typing (not on scrolling/clicking)
;; - Mouse scrolling works perfectly (no interference)
;; - Keyboard scrolling works perfectly
;; - Works with soft wrapping
;; - Works when editing anywhere in document
;; - Holds its position in notes containing inline images (see
;;   `my/writing-recenter-pixelwise')
;; - Shows "W" after the word/page count in the mode line (plain ASCII:
;;   see `my/writing-mode-line-construct' for why no emoji)
;; - Buffer-local: enable per note
;; - On by itself in the notes of the silos named in
;;   `my/writing-auto-silos' (the journal by default, since 2026-12-12h)
;;
;; USAGE:
;; - Transient menu: C-c n W (toggle writing mode)
;; - Manual: M-x my/toggle-centered-writing

;;; Code:

;; ============================================================
;; CONFIGURATION
;; ============================================================

(defvar my/writing-recenter-position nil
  "Position for recentering cursor while writing.
nil = center of window (default)
Number = specific line from top (e.g., 10 = 10 lines from top)

Recommended: nil (center) - works well for all window sizes.")

(defvar my/writing-recenter-pixelwise t
  "When non-nil, correct the recentring afterwards by pixel position.

WHY THIS EXISTS
`recenter' counts SCREEN LINES.  An inline image is one screen line
several hundred pixels tall, so in a note containing pictures the line
that `recenter' calls the middle of the window can sit anywhere on
screen -- typically far too low, because the image above it has eaten
the space the line count assumed.  The cursor then stops holding its
position while typing, which is the whole point of the mode.

The correction below scrolls the window one screen line at a time until
the cursor is within `my/writing-recenter-tolerance' of where it should
be measured in PIXELS.  In a buffer of uniform line heights `recenter'
is already inside that tolerance, so the loop does not run and costs one
`pos-visible-in-window-p' call per keystroke.

The other half of the same problem is solved by not drawing the images
at all: `C-c u i' (644-image-display.el).")

(defvar my/writing-recenter-tolerance nil
  "How far from the wanted pixel position the cursor may sit, in pixels.
nil means one default line height, which is the smallest value that does
not make the window scroll an extra line on ordinary text -- `recenter'
is accurate to within half a line there, and a tighter tolerance would
trade the image problem for visible jitter.")

(defvar my/writing-recenter-max-steps 60
  "Upper bound on scrolling steps per correction.
An image taller than the window can make the wanted position
unreachable; the loop then stops rather than scrolling forever.")

;; ============================================================
;; BUFFER-LOCAL MODE VARIABLE
;; ============================================================

(defvar-local my/centered-writing-mode nil
  "Non-nil if centered writing mode is enabled in this buffer.
This is buffer-local so each note can have its own state.")

;; ============================================================
;; MODE-LINE INDICATOR
;; ============================================================

(defface my/writing-mode-indicator
  '((t :inherit (bold success)))
  "Face for the writing-mode indicator in the mode line.
Inherits rather than naming a colour: the previous literal \"black\"
was invisible against a dark mode line."
  :group 'mode-line-faces
  :group 'mypks-interface)

(defvar my/writing-mode-line-construct
  '(:eval (when my/centered-writing-mode
            (concat (propertize "W" 'face 'my/writing-mode-indicator
                                'help-echo "Writing mode: cursor centered when typing")
                    " ")))
  "Mode-line construct marking the buffer while centred writing is on.

A plain letter W, in bold, right after the word and page count (the
front seam of 101-ui.el).  An emoji here (it was a writing hand for a
while) is not free: the first time Emacs displays a character that the
mode-line font lacks, it asks fontconfig for every installed font that
has it, and with a large font collection such as google-fonts that
takes seconds -- long enough to look like the mode hanging on its first
activation.  Plain ASCII never triggers that search.")
(put 'my/writing-mode-line-construct 'risky-local-variable t)

;; CONTRIBUTE A SEGMENT, DO NOT REDEFINE THE MODE LINE
;; --------------------------------------------------
;; This file used to `setq-default mode-line-format' to its own copy of
;; the format from 101-ui.el, plus this indicator.  Two files then
;; declared the same variable and load order decided which one held:
;; editing the format in 101-ui.el had no visible effect, because
;; 313-centered-writing.el loads later and overwrote it.
;;
;; `mode-line-misc-info' is the seam meant for this.  101-ui.el owns the
;; format and lists that variable in it; a module appends its own
;; construct and stays out of the rest.  Deleting this file now removes
;; one indicator instead of reverting the mode line to a stale copy.

;;
;; The indicator goes to the FRONT seam when 101-ui.el provides one:
;; at the right end, after the minor-mode lighters, it was cut off in
;; any narrow window, which is why the mode looked as if it had no
;; indicator at all.  Without 101-ui.el the right-hand seam still works.

(if (boundp 'my/mode-line-front-segments)
    (add-to-list 'my/mode-line-front-segments 'my/writing-mode-line-construct)
  (unless (memq 'my/writing-mode-line-construct mode-line-misc-info)
    (add-to-list 'mode-line-misc-info 'my/writing-mode-line-construct)))

;; ============================================================
;; SIMPLE RECENTERING ON TYPING
;; ============================================================

(defun my/writing--target-pixel (window)
  "Return where in WINDOW the cursor should sit, in pixels from the top.
Derived from `my/writing-recenter-position' so that both spellings of
the setting -- nil for the middle, a line number from the top --
continue to mean the same thing."
  (let ((height (window-body-height window t)))
    (if (null my/writing-recenter-position)
        (/ height 2)
      (max 0 (min height (* my/writing-recenter-position (default-line-height)))))))

(defun my/writing--point-pixel (window)
  "Return the cursor's pixel offset from the top of WINDOW, or nil.
Nil when point is not visible, which is the signal to stop correcting
rather than to scroll blindly."
  (let ((posn (pos-visible-in-window-p (point) window t)))
    (and posn (nth 1 posn))))

(defun my/writing--screen-line (position window lines)
  "Return the buffer position LINES screen lines from POSITION in WINDOW.
Nil when the buffer ends first.  Screen lines rather than logical ones,
because notes are soft-wrapped and a paragraph is one logical line."
  (save-excursion
    (goto-char position)
    (and (= (abs lines) (abs (vertical-motion lines window)))
         (point))))

(defun my/writing-recenter ()
  "Put the cursor where `my/writing-recenter-position' asks, in pixels.

`recenter' does the coarse work, which is enough whenever every line in
the window is the same height.  The loop then corrects what a tall line
-- in practice an inline image -- has thrown off, by moving the window
start one screen line at a time.  It stops when the cursor is close
enough, when a step changes nothing, when the cursor would leave the
window, or after `my/writing-recenter-max-steps' steps."
  (recenter my/writing-recenter-position)
  (when my/writing-recenter-pixelwise
    (let* ((window (selected-window))
           (target (my/writing--target-pixel window))
           (tolerance (or my/writing-recenter-tolerance (default-line-height)))
           (steps my/writing-recenter-max-steps)
           (previous nil)
           (current (my/writing--point-pixel window)))
      (while (and current
                  (> steps 0)
                  (not (equal current previous))
                  (> (abs (- current target)) tolerance))
        (setq previous current
              steps (1- steps))
        (let* ((start (window-start window))
               (next (my/writing--screen-line
                      start window (if (> current target) 1 -1))))
          (if (and next
                   (/= next start)
                   ;; Never scroll the cursor's own line out of sight.
                   (or (< current target) (< next (point))))
              (set-window-start window next t)
            (setq steps 0)))
        (setq current (my/writing--point-pixel window))))))

(defun my/recenter-on-typing ()
  "Recenter cursor ONLY when typing new characters.
Calls `my/writing-recenter' after typing, which is `recenter' plus a
pixel correction for buffers containing images.
Does NOT interfere with scrolling, clicking, or navigation."
  (when (and my/centered-writing-mode
             ;; Only trigger on actual text insertion
             (or (eq this-command 'self-insert-command)
                 (eq this-command 'org-self-insert-command)
                 (eq this-command 'newline)
                 (eq this-command 'electric-newline-and-maybe-indent)
                 (eq this-command 'org-return)
                 (eq this-command 'yank)
                 (eq this-command 'delete-backward-char)
                 (eq this-command 'backward-delete-char-untabify)))
    ;; Only recenter if in a writable buffer
    (unless buffer-read-only
      (my/writing-recenter))))

;; ============================================================
;; ENABLE/DISABLE FUNCTIONS
;; ============================================================

(defun my/enable-centered-writing ()
  "Enable centered cursor for writing.
Only recenters when typing - all scrolling works normally!
The first recentring happens only when the selected window shows this
buffer: turned on while a note is being opened (`my/writing-auto-silos')
the note has no window yet, and `recenter' would act on another
buffer's window, or signal."
  (setq my/centered-writing-mode t)
  ;; Recenter immediately, when this buffer is the one on screen
  (when (eq (window-buffer (selected-window)) (current-buffer))
    (my/writing-recenter))
  ;; Add hook that ONLY recenters when typing
  (add-hook 'post-command-hook #'my/recenter-on-typing nil t)
  ;; Update mode line
  (force-mode-line-update))

(defun my/disable-centered-writing ()
  "Disable centered cursor."
  (setq my/centered-writing-mode nil)
  ;; Remove our hook
  (remove-hook 'post-command-hook #'my/recenter-on-typing t)
  ;; Update mode line
  (force-mode-line-update))

;; ============================================================
;; TOGGLE FUNCTION
;; ============================================================

(defun my/toggle-centered-writing ()
  "Toggle centered cursor for writing.

This is a SIMPLE, RELIABLE implementation that:
- Recenters cursor ONLY when you type
- Does NOT interfere with mouse scrolling
- Does NOT interfere with keyboard scrolling
- Does NOT interfere with clicking or navigation
- Works with soft wrapping
- Works when editing anywhere in document

When enabled:
- Shows \"W\" in mode line (next to word count)
- Cursor centers after typing
- All scrolling and navigation work normally

This is buffer-local, so each note can have it on or off."
  (interactive)
  (if my/centered-writing-mode
      (progn
        (my/disable-centered-writing)
        (message "Writing mode: OFF"))
    (progn
      (my/enable-centered-writing)
      (message "Writing mode: ON (mouse scrolling works normally)"))))

;; Alias for transient menu compatibility
(defalias 'my/toggle-writeroom 'my/toggle-centered-writing)

;; ============================================================
;; POSITION ADJUSTMENT FUNCTIONS
;; ============================================================

(defun my/set-writing-position-center ()
  "Set cursor to window center."
  (interactive)
  (setq my/writing-recenter-position nil)
  (when my/centered-writing-mode
    (my/writing-recenter))
  (message "Writing position: center"))

(defun my/set-writing-position-upper ()
  "Set cursor to upper third (more space below)."
  (interactive)
  (setq my/writing-recenter-position (round (/ (window-height) 3)))
  (when my/centered-writing-mode
    (my/writing-recenter))
  (message "Writing position: upper third"))

(defun my/set-writing-position-lower ()
  "Set cursor to lower third (more space above)."
  (interactive)
  (setq my/writing-recenter-position (round (* 2 (/ (window-height) 3))))
  (when my/centered-writing-mode
    (my/writing-recenter))
  (message "Writing position: lower third"))

;; ============================================================
;; USAGE INSTRUCTIONS
;; ============================================================
;;
;; BASIC USAGE:
;; - C-c n W : Toggle writing mode on/off
;;
;; PRESET POSITIONS:
;; - M-x my/set-writing-position-center (default - window center)
;; - M-x my/set-writing-position-upper (upper third)
;; - M-x my/set-writing-position-lower (lower third)
;;
;; BEHAVIOR:
;; - Cursor recenters AFTER you type a character or newline
;; - Mouse scrolling works perfectly (no interference)
;; - Keyboard scrolling (C-v, M-v) works perfectly
;; - Clicking to move cursor works normally
;; - All navigation commands work normally
;;
;; NOTES CONTAINING IMAGES:
;; - An image is one screen line but many pixels tall, so plain
;;   `recenter' misplaces the cursor.  `my/writing-recenter' corrects
;;   that afterwards by measuring in pixels.
;; - To take the images out of the way entirely: C-c u i
;;   (`my/image-display-toggle', 644-image-display.el).
;;
;; WHY CENTER?
;; - Simple and works for all window sizes
;; - Provides equal context above and below
;; - Tested and reliable
;; - You can adjust to upper/lower if preferred
;;
;; WORKS WITH:
;; ✓ Soft wrapping (visual-line-mode)
;; ✓ Editing anywhere in documents
;; ✓ Long paragraphs that wrap
;; ✓ Window resizing
;; ✓ Multiple buffers (buffer-local)
;; ✓ Horizontal centering (visual-fill-column)
;; ✓ Mouse wheel scrolling (perfect!)
;; ✓ Keyboard scrolling (perfect!)
;;
;; SIMPLE & SAFE:
;; - Only 30 lines of actual code
;; - Only hooks into typing commands
;; - Uses built-in (recenter) function
;; - No external packages
;; - No interference with any other features
;; - Minimal performance impact

;; ============================================================
;; CUSTOMIZATION EXAMPLES
;; ============================================================
;;
;; To change default position permanently, add to custom.el:
;;
;; ;; Upper portion (1/3 from top)
;; (setq my/writing-recenter-position (round (/ (window-height) 3)))
;;
;; ;; Lower portion (2/3 from top)
;; (setq my/writing-recenter-position (round (* 2 (/ (window-height) 3))))
;;
;; ;; Fixed 15 lines from top
;; (setq my/writing-recenter-position 15)
;;
;; ;; Center (default)
;; (setq my/writing-recenter-position nil)

;; ============================================================
;; DEBUGGING
;; ============================================================
;;
;; Check if enabled in current buffer:
;; M-: my/centered-writing-mode RET
;;
;; Check current position setting:
;; M-: my/writing-recenter-position RET
;;
;; Check if hook is active:
;; M-: (member 'my/recenter-on-typing post-command-hook) RET
;;
;; Test recentering manually:
;; M-x recenter RET
;;
;; Disable immediately:
;; C-c n W (or M-x my/toggle-centered-writing)
;;
;; Remove hook manually if needed:
;; M-: (remove-hook 'post-command-hook #'my/recenter-on-typing t) RET

;; ============================================================
;; WHY THIS APPROACH?
;; ============================================================
;;
;; After testing multiple approaches:
;;
;; 1. centered-cursor-mode package:
;;    ✗ Breaks mouse scrolling
;;    ✗ Has compilation warnings
;;    ✗ Overly complex
;;
;; 2. Custom visual-line counting:
;;    ✗ Cursor jumps when editing mid-document
;;    ✗ Complex calculations
;;    ✗ Fragile with soft wrapping
;;
;; 3. Simple recenter on typing (THIS APPROACH):
;;    ✓ Mouse scrolling works perfectly
;;    ✓ No compilation warnings
;;    ✓ Simple and maintainable (30 lines)
;;    ✓ Works everywhere in document
;;    ✓ Works with soft wrapping
;;    ✓ Only recenters when typing
;;    ✓ Uses built-in (recenter) function
;;
;; The key insight: Don't try to be smart about scrolling.
;; Just recenter after typing and leave everything else alone!

;; ============================================================
;; ON BY ITSELF IN CHOSEN SILOS
;; ============================================================
;; Asked 2026-12-12: writing mode on from the start of writing, without
;; C-c n v w, in the journal to begin with.  Which notes is told by the
;; silo they are in, through `my/silo-of' (000-core.el), so a silo is
;; named by its key in `my/silos', never by its folder: renaming the
;; folder changes nothing here.  Replaces the commented-out example that
;; matched "journal" anywhere in the file name.
;;
;; Notes only: a buffer with no file (a capture, the glossary's view of
;; a term) never gets it.  The choice is made when a note is opened;
;; changing the option affects the notes opened afterwards, and C-c n v
;; w still turns the mode off or on in any one note.

(defgroup my/centered-writing nil
  "Writing mode: the cursor kept at one height while typing."
  :tag "Writing mode"
  :group 'mypks-writing)

(defcustom my/writing-auto-silos '(journal)
  "Silos whose notes open with writing mode on (C-c n v w).
A list of silo keys of `my/silos' (journal, pks, docu ...); t for the
notes of every silo; nil for none.  Read when a note is opened: notes
already open keep their state."
  :type '(choice (const :tag "No note" nil)
                 (const :tag "Every note of every silo" t)
                 (repeat :tag "Notes of these silos (keys of my/silos)" symbol))
  :group 'my/centered-writing)

(defun my/writing-auto-p (file)
  "Non-nil when FILE is a note `my/writing-auto-silos' turns writing mode on in."
  (when-let* ((silo (and file (fboundp 'my/silo-of) (my/silo-of file))))
    (or (eq my/writing-auto-silos t)
        (and (listp my/writing-auto-silos)
             (memq silo my/writing-auto-silos)))))

(defun my/writing--auto-enable ()
  "Turn writing mode on in a note of a silo of `my/writing-auto-silos'.
From `org-mode-hook' and `markdown-mode-hook'."
  (when (and buffer-file-name
             (not my/centered-writing-mode)
             (my/writing-auto-p buffer-file-name))
    (my/enable-centered-writing)))

(add-hook 'org-mode-hook #'my/writing--auto-enable)
(add-hook 'markdown-mode-hook #'my/writing--auto-enable)

;; ============================================================
;; KEY AND MENU
;; ============================================================
;; Moved here from 208-keybindings.el and 212-transient.el (2026-10-16e),
;; so that the key and the menu entry go with the module.

(global-set-key (kbd "C-c m w") 'my/toggle-writeroom)       ; Centred writing mode

(with-eval-after-load '212-transient
  (when (fboundp 'my/transient-insert)
    (my/transient-insert 'my/notes-view-menu "q"
                         '("w" "Writing mode" my/toggle-writeroom))))

(provide '313-centered-writing)
;;; 313-centered-writing.el ends here
