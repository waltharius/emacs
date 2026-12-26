;;; test-observations.el --- ERT tests for 452-observations -*- lexical-binding: t; -*-

;; Tests: 452-observations

;;; Commentary:

;; Observation notes are written in a temporary notes folder through the
;; commands themselves: prompts are answered by replacing
;; `completing-read', `read-string' and `read-key', the capture is Org's
;; own, finished with `org-capture-finalize' or given up with
;; `org-capture-kill'.  The files on disk are read afterwards.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-observations.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "205-notes" "206-similar-names" "212-transient" "306-capture"
                      "452-observations")
(require 'denote)
(require 'org-capture)

(defvar my/ob-test--asked nil
  "Questions asked with `read-key', newest first.")

(defconst my/ob-test--now (encode-time 0 30 14 5 1 2026)
  "The time the tests run at: 2026-01-05 14:30.")

(defmacro my/ob-test--with-notes (&rest body)
  "Run BODY in a fresh notes folder; `notes', `pks' and `journal' name it.
The clock stands at `my/ob-test--now'."
  (declare (indent 0))
  `(let* ((notes (file-name-as-directory (file-truename (make-temp-file "mypks-obs-" t))))
          (pks (expand-file-name "pks/" notes))
          (journal (expand-file-name "journal/" notes))
          (my-notes-dir notes)
          (my-notes-journal journal)
          (my/observations-directory pks)
          (denote-directory notes)
          (my/ob-test--asked nil)
          (inhibit-message t)
          (now my/ob-test--now)
          (format-time (symbol-function 'format-time-string)))
     (ignore now)
     (make-directory pks t)
     (make-directory journal t)
     (unwind-protect
         (cl-letf (((symbol-function 'current-time) (lambda () my/ob-test--now))
                   ((symbol-function 'format-time-string)
                    (lambda (format &optional time zone)
                      (funcall format-time format (or time my/ob-test--now) zone))))
           ,@body)
       (dolist (b (buffer-list))
         (when (buffer-live-p b)
           (let ((f (buffer-file-name (or (buffer-base-buffer b) b))))
             (when (and f (string-prefix-p notes f))
               (with-current-buffer (or (buffer-base-buffer b) b) (set-buffer-modified-p nil))
               (kill-buffer b)))))
       (delete-other-windows)
       (delete-directory notes t))))

(defun my/ob-test--write (file text)
  "Write TEXT to FILE; return FILE."
  (let ((coding-system-for-write 'utf-8))
    (with-temp-file file (insert text)))
  file)

(defun my/ob-test--read (file)
  "Return the text of FILE on disk."
  (with-temp-buffer
    (insert-file-contents file)
    (buffer-string)))

(defun my/ob-test--note (dir id title &optional body)
  "Write in DIR the observation note ID of TITLE with BODY; return its file."
  (my/ob-test--write
   (expand-file-name (format "%s--%s__obserwacja.org" id (downcase title)) dir)
   (format "#+title:      %s\n#+filetags:   :obserwacja:\n#+identifier: %s\n\n%s"
           title id (or body "Opis.\n\n* Wnioski\n"))))

(defun my/ob-test--journal (dir)
  "Write in DIR the journal note of 2026-01-05; return its file."
  (my/ob-test--write
   (expand-file-name "20260105T080000--2026-01-05__journal.org" dir)
   "#+title:      2026-01-05\n#+filetags:   :journal:\n#+identifier: 20260105T080000\n\n* 08:00\nRano.\n"))

(defmacro my/ob-test--answering (choice strings key &rest body)
  "Run BODY; prompts get CHOICE, then the STRINGS, and the character KEY.
CHOICE is matched against the start of the candidates."
  (declare (indent 3))
  `(let ((strings ,strings))
     (cl-letf (((symbol-function 'completing-read)
                (lambda (_p table &rest _)
                  (or (seq-find (lambda (c) (string-prefix-p ,choice c))
                                (all-completions "" table))
                      (error "No candidate %s" ,choice))))
               ((symbol-function 'read-string) (lambda (&rest _) (pop strings)))
               ((symbol-function 'y-or-n-p) (lambda (&rest _) nil))
               ((symbol-function 'read-key)
                (lambda (prompt &rest _) (push prompt my/ob-test--asked) ,key)))
       ,@body)))

(defun my/ob-test--observe (text)
  "Start an observation, write TEXT and finish it."
  (my/observation-add)
  (insert text)
  (org-capture-finalize))

;; ============================================================
;; WRITING AN OBSERVATION
;; ============================================================

(ert-deftest my/ob-test-new-note ()
  "A new note gets the keyword, the description, the dated heading and
the conclusions, in that order; without a journal there is no link to one."
  (my/ob-test--with-notes
    (my/ob-test--answering "[Nowa" '("Dieta" "Bez cukru od stycznia.") ?n
      (my/ob-test--observe "Dzień pierwszy, 50% mniej."))
    (let ((files (directory-files pks t "\\.org\\'")))
      (should (= 1 (length files)))
      (should (string-match-p "--dieta__obserwacja\\.org\\'" (car files)))
      (should (string-match-p
               (concat "\n#\\+language:   pl\n#\\+schema: +[0-9]+\n\nBez cukru od stycznia\\.\n\n"
                       "\\* 2026-01-05 [^ ]+ 14:30\n\nDzień pierwszy, 50% mniej\\.\n\n"
                       "\\* Wnioski\n\\'")
               (my/ob-test--read (car files)))))
    (should-not (directory-files journal t "\\.org\\'"))))

(ert-deftest my/ob-test-next-ones-above-conclusions ()
  "Observations follow one another in order, above the conclusions, which
keep their text; the journal of the day is linked under the heading."
  (my/ob-test--with-notes
    (my/ob-test--journal journal)
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen"
                                  "Opis.\n\n* Wnioski\n- Stary wniosek.\n")))
      (my/ob-test--answering "Sen" nil ?n
        (my/ob-test--observe "Pierwsza.")
        (my/ob-test--observe "Druga.\n\nZ akapitem."))
      (should (string-match-p
               (concat "Opis\\.\n\n"
                       "\\* 2026-01-05 [^ ]+ 14:30\n\\[\\[denote:20260105T080000\\]\\[2026-01-05\\]\\]\n\nPierwsza\\.\n\n"
                       "\\* 2026-01-05 [^ ]+ 14:30\n\\[\\[denote:20260105T080000\\]\\[2026-01-05\\]\\]\n\nDruga\\.\n\nZ akapitem\\.\n\n"
                       "\\* Wnioski\n- Stary wniosek\\.\n\\'")
               (my/ob-test--read file)))
      ;; Not linked in the journal: no identifier added to the heading.
      (should-not (string-search "CUSTOM_ID" (my/ob-test--read file))))))

(ert-deftest my/ob-test-note-without-conclusions ()
  "In a note without that heading the observation goes to the end, a
heading that only starts with the same word not taken for it."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen"
                                  "* Wnioski wstępne\nTekst\n** Wnioski\nNiżej")))
      (my/ob-test--answering "Sen" nil ?n (my/ob-test--observe "Nowa."))
      (should (string-match-p "Niżej\n\n\\* 2026-01-05 [^ ]+ 14:30\n\nNowa\\.\n*\\'"
                              (my/ob-test--read file))))))

(ert-deftest my/ob-test-given-up ()
  "An observation given up asks nothing and leaves both notes as they were."
  (my/ob-test--with-notes
    (let* ((day (my/ob-test--journal journal))
           (file (my/ob-test--note pks "20260101T100000" "Sen"))
           (before (list (my/ob-test--read day) (my/ob-test--read file))))
      (my/ob-test--answering "Sen" nil ?y
        (my/observation-add)
        (insert "Rozmyślam się.")
        (org-capture-kill))
      (should-not my/ob-test--asked)
      (should (equal before (list (my/ob-test--read day)
                                  (with-current-buffer (find-file-noselect file)
                                    (buffer-string))))))))

(ert-deftest my/ob-test-close-title-taken ()
  "A title close to an existing one offers that note; taken, no second
note is made."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note pks "20260101T100000" "Bezsenność")))
      (my/ob-test--answering "[Nowa" '("Bezsennosc") ?n
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
          (my/ob-test--observe "Znowu.")))
      (should (equal (list file) (directory-files pks t "\\.org\\'")))
      (should (string-search "Znowu." (my/ob-test--read file))))))

(ert-deftest my/ob-test-order-of-the-list ()
  "A new note first, then the note one is in, then the one written last;
titles that repeat are told apart; other notes are not offered."
  (my/ob-test--with-notes
    (let ((a (my/ob-test--note pks "20260101T100000" "Sen"))
          (b (my/ob-test--note pks "20260102T100000" "Dieta"))
          (c (my/ob-test--note pks "20260103T100000" "Sen"))
          offered)
      (my/ob-test--write (expand-file-name "20260104T100000--sen__sen.org" pks) "x")
      (set-file-times a (encode-time 0 0 0 1 1 2025))
      (set-file-times b (encode-time 0 0 0 3 1 2025))
      (set-file-times c (encode-time 0 0 0 2 1 2025))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_p table &rest _)
                   (setq offered (all-completions "" table))
                   "Sen (20260101T100000)")))
        (should (equal a (my/observations--read "x" t)))
        (should (equal offered (list my/observations-new-label "Dieta"
                                     "Sen (20260103T100000)" "Sen (20260101T100000)")))
        (with-current-buffer (find-file-noselect a)
          (my/observations--read "x" nil))
        (should (equal offered '("Sen (20260101T100000)" "Dieta" "Sen (20260103T100000)")))))))

;; ============================================================
;; THE LINK IN THE JOURNAL
;; ============================================================

(ert-deftest my/ob-test-linked-in-journal ()
  "On y the journal of the day gets an entry with a link to the heading,
which gets the identifier the link names; text typed there and not saved
is kept."
  (my/ob-test--with-notes
    (let ((day (my/ob-test--journal journal))
          (file (my/ob-test--note pks "20260101T100000" "Sen")))
      (with-current-buffer (find-file-noselect day)
        (goto-char (point-max))
        (insert "Niezapisane.\n"))
      (my/ob-test--answering "Sen" nil ?y (my/ob-test--observe "Źle."))
      (should (= 1 (length my/ob-test--asked)))
      (let ((text (my/ob-test--read file)))
        (should (string-match "^:CUSTOM_ID: +\\(\\S-+\\)$" text))
        (let ((id (match-string 1 text)))
          (should (string-suffix-p
                   (format "Rano.\nNiezapisane.\n\n* 14:30\nObserwacja: [[denote:20260101T100000::#%s][Sen]]\n" id)
                   (my/ob-test--read day)))))
      (should-not my/observations--journal-link))))

(ert-deftest my/ob-test-journal-made-for-link ()
  "With no journal note yet, y makes the day's note with the link in it,
and the window stays where it was."
  (my/ob-test--with-notes
    (my/ob-test--note pks "20260101T100000" "Sen")
    (switch-to-buffer (get-buffer-create "*scratch*"))
    (my/ob-test--answering "Sen" nil ?y (my/ob-test--observe "Źle."))
    (should (string-match-p "Make the journal" (car my/ob-test--asked)))
    (let ((days (directory-files journal t "\\.org\\'")))
      (should (= 1 (length days)))
      (should (string-match-p
               "\n\\* 14:30\nObserwacja: \\[\\[denote:20260101T100000::#[^]]+\\]\\[Sen\\]\\]\n\\'"
               (my/ob-test--read (car days)))))
    (should (equal "*scratch*" (buffer-name (window-buffer))))))

(ert-deftest my/ob-test-past-midnight ()
  "Started before midnight and finished after it, the observation is
linked in the journal of the day in its heading; without that note
nothing is asked."
  (my/ob-test--with-notes
    (my/ob-test--note pks "20260101T100000" "Sen")
    (my/ob-test--answering "Sen" nil ?y
      (my/observation-add)
      (let ((my/ob-test--now (time-add my/ob-test--now 36000)))
        (org-capture-finalize))
      (should-not my/ob-test--asked)
      (should-not (directory-files journal t "\\.org\\'"))
      (let ((day (my/ob-test--journal journal)))
        (my/observation-add)
        (let ((my/ob-test--now (time-add my/ob-test--now 36000)))
          (org-capture-finalize))
        (should (string-search "* 14:30\nObserwacja:" (my/ob-test--read day)))
        (should (= 1 (length (directory-files journal t "\\.org\\'"))))))))

(ert-deftest my/ob-test-journal-failure-is-shown ()
  "When the journal cannot be written the observation stays saved and a
warning holds the link."
  (my/ob-test--with-notes
    (my/ob-test--journal journal)
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen")) warned)
      (cl-letf (((symbol-function 'my/observations--write-journal-link)
                 (lambda (&rest _) (error "Disk full")))
                ((symbol-function 'display-warning)
                 (lambda (_type text &rest _) (setq warned text))))
        (my/ob-test--answering "Sen" nil ?y (my/ob-test--observe "Źle.")))
      (should (string-search "Źle." (my/ob-test--read file)))
      (should (string-search "Disk full" warned))
      (should (string-search "[[denote:20260101T100000::#" warned)))))

(ert-deftest my/ob-test-other-captures-left-alone ()
  "A capture of another template is asked nothing by this module."
  (my/ob-test--with-notes
    (let* ((other (my/ob-test--write (expand-file-name "x.org" notes) "* X\n"))
           (org-capture-templates `(("z" "Z" entry (file ,other) "* %?"))))
      (my/ob-test--answering "" nil ?y
        (org-capture nil "z")
        (insert "Coś")
        (org-capture-finalize))
      (should-not my/ob-test--asked)
      (should-not my/observations--journal-link))))

;; ============================================================
;; THE ORDER BY DATE
;; ============================================================

(defmacro my/ob-test--on-day (answer &rest body)
  "Run BODY, the question for the day being answered with ANSWER.
Org reads the answer itself; only the typing is replaced."
  (declare (indent 1))
  `(let ((org-read-date-popup-calendar nil)
         (read (symbol-function 'org-read-date))
         (decode (symbol-function 'decode-time)))
     (cl-letf (((symbol-function 'decode-time)
                ;; Org counts -2 from the clock of `decode-time'.
                (lambda (&optional time &rest args)
                  (apply decode (or time my/ob-test--now) args)))
               ((symbol-function 'org-read-date)
                (lambda (&optional with-time to-time _from prompt &rest _)
                  (should (stringp prompt))
                  (funcall read with-time to-time ,answer))))
       ,@body)))

(defun my/ob-test--observe-on (day text)
  "Finish an observation of DAY, as typed at the question, with TEXT."
  (my/ob-test--on-day day
    (my/observation-add-dated)
    (insert text)
    (org-capture-finalize)))

(defun my/ob-test--headings (file)
  "Return the top-level headings of FILE on disk, without the weekdays."
  (let (headings)
    (with-temp-buffer
      (insert-file-contents file)
      (while (re-search-forward "^\\* \\(.*\\)$" nil t)
        (push (replace-regexp-in-string
               "\\`\\([0-9-]\\{10\\}\\) [^ 0-9]+" "\\1" (match-string 1))
              headings)))
    (nreverse headings)))

(defconst my/ob-test--three
  "Opis.

* 2026-01-01 czw 08:00

Pierwsza.

** 2025-12-01 podrzędny
Pod spodem.

* 2026-01-03 sob 09:00

Trzecia.

* Wnioski
- Stary wniosek.
"
  "Body of a note with two observations and a conclusion.")

(ert-deftest my/ob-test-earlier-day-goes-between ()
  "An observation of an earlier day goes before the later ones, with its
text; what was there keeps its text, and the conclusions stay last."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen" my/ob-test--three)))
      (my/ob-test--answering "Sen" nil ?n
        (my/ob-test--observe-on "2026-01-02 7:15" "Druga."))
      (should (string-suffix-p
               (concat "Opis.\n\n* 2026-01-01 czw 08:00\n\nPierwsza.\n\n"
                       "** 2025-12-01 podrzędny\nPod spodem.\n\n"
                       (format-time-string "* 2026-01-02 %a 07:15\n\nDruga.\n\n"
                                           (my/date-to-time "2026-01-02"))
                       "* 2026-01-03 sob 09:00\n\nTrzecia.\n\n"
                       "* Wnioski\n- Stary wniosek.\n")
               (my/ob-test--read file)))
      (should-not (buffer-modified-p (find-file-noselect file)))
      ;; Before all, and the same day in the order of the hours.
      (my/ob-test--answering "Sen" nil ?n
        (my/ob-test--observe-on "2025-12-30 10:00" "Przed.")
        (my/ob-test--observe-on "2026-01-03 8:00" "Rano.")
        (my/ob-test--observe "Dziś."))
      (should (equal (my/ob-test--headings file)
                     '("2025-12-30 10:00" "2026-01-01 08:00" "2026-01-02 07:15"
                       "2026-01-03 08:00" "2026-01-03 09:00" "2026-01-05 14:30"
                       "Wnioski"))))))

(ert-deftest my/ob-test-day-without-hour ()
  "Without an hour the heading has the day only, before the others of that
day; a day counted back and a bare day number are in the past."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen" my/ob-test--three)))
      (my/ob-test--answering "Sen" nil ?n
        (my/ob-test--observe-on "-2" "Bez godziny.")
        (my/ob-test--observe-on "4" "Czwartego."))
      (should (equal (my/ob-test--headings file)
                     (list "2026-01-01 08:00" "2026-01-03" "2026-01-03 09:00"
                           "2026-01-04" "Wnioski"))))))

(ert-deftest my/ob-test-jumbled-note-put-in-order ()
  "A note out of order is sorted by the next observation; headings of one
time keep their order, one without a date stays below the one above it,
the conclusions go to the end from anywhere."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note
                 pks "20260101T100000" "Sen"
                 (concat "Opis.\n\n* Wstęp\nW\n\n* 2026-01-03 sob 09:00\nA\n\n* Dygresja\nD\n\n"
                         "* Wnioski\n- W.\n\n* 2026-01-02 pt 9:00\nB\n* 2026-01-02 pt 10:00\nC\n"
                         "* 2026-01-02 pt 09:00 druga\nE"))))
      (my/ob-test--answering "Sen" nil ?n (my/ob-test--observe "Dziś."))
      (should (equal (my/ob-test--headings file)
                     '("Wstęp" "2026-01-02 9:00" "2026-01-02 09:00 druga" "2026-01-02 10:00"
                       "2026-01-03 09:00" "Dygresja" "2026-01-05 14:30" "Wnioski")))
      (should (string-match-p "Opis\\.\n\n\\* Wstęp\nW\n" (my/ob-test--read file)))
      ;; The last one, moved up, is set off by an empty line.
      (should (string-match-p "druga\nE\n\n\\* 2026-01-02" (my/ob-test--read file)))
      (should (string-suffix-p "\n\n* Wnioski\n- W.\n" (my/ob-test--read file))))))

(ert-deftest my/ob-test-date-typed-over ()
  "With another date typed over the heading, the entry goes to its place,
and the weekday, the link to the journal and the journal follow."
  (my/ob-test--with-notes
    (let ((today (my/ob-test--journal journal))
          (then (my/ob-test--write
                 (expand-file-name "20260102T080000--2026-01-02__journal.org" journal)
                 "#+title:      2026-01-02\n#+filetags:   :journal:\n#+identifier: 20260102T080000\n\n* 08:00\nRano.\n"))
          (file (my/ob-test--note pks "20260101T100000" "Sen" my/ob-test--three)))
      (my/ob-test--answering "Sen" nil ?y
        (my/observation-add)
        (insert "Wczoraj.")
        (goto-char (point-min))
        (re-search-forward "2026-01-05")
        (replace-match "2026-01-02")
        (org-capture-finalize))
      (should (equal (my/ob-test--headings file)
                     '("2026-01-01 08:00" "2026-01-02 14:30" "2026-01-03 09:00" "Wnioski")))
      (let ((text (my/ob-test--read file)))
        (should (string-search (format-time-string "* 2026-01-02 %a 14:30\n"
                                                   (my/date-to-time "2026-01-02"))
                               text))
        (should (string-search "[[denote:20260102T080000][2026-01-02]]\n" text))
        (should-not (string-search "20260105T080000" text)))
      (should (string-search "* 14:30\nObserwacja: [[" (my/ob-test--read then)))
      (should-not (string-search "Obserwacja" (my/ob-test--read today)))
      ;; A day without a journal: the link goes away, nothing is asked.
      (setq my/ob-test--asked nil)
      (my/ob-test--answering "Sen" nil ?y
        (my/observation-add)
        (insert "Dawno.")
        (goto-char (point-min))
        (re-search-forward "2026-01-05 [^ ]+")
        (replace-match "2025-12-20 Wyjazd")
        (org-capture-finalize))
      (should-not my/ob-test--asked)
      (should (string-search "* 2025-12-20 Wyjazd 14:30\n\nDawno." (my/ob-test--read file))))))

(ert-deftest my/ob-test-earlier-day-in-its-journal ()
  "The journal of the earlier day gets the link, under the hour, or under
the heading of a later addition without one; a day with no journal note
is not asked about."
  (my/ob-test--with-notes
    (let ((day (my/ob-test--journal journal))
          (file (my/ob-test--note pks "20260101T100000" "Sen"))
          (my/ob-test--now (time-add my/ob-test--now (* 3 86400))))
      (my/ob-test--answering "Sen" nil ?y
        (my/ob-test--observe-on "-3 8:30" "Z godziną.")
        (my/ob-test--observe-on "-3" "Bez."))
      (should (= 2 (length my/ob-test--asked)))
      (should (string-match-p
               (concat "Rano\\.\n\n\\* 08:30\nObserwacja: \\[\\[denote:20260101T100000::#[^\n]+\n\n"
                       "\\* Uzupełnienie\nObserwacja: \\[\\[denote:20260101T100000::#[^\n]+\n\\'")
               (my/ob-test--read day)))
      (should (string-match-p "^\\[\\[denote:20260105T080000\\]" (my/ob-test--read file)))
      (setq my/ob-test--asked nil)
      (my/ob-test--answering "Sen" nil ?y (my/ob-test--observe-on "-2" "Inna."))
      (should-not my/ob-test--asked)
      (should (equal (list day) (directory-files journal t "\\.org\\'"))))))

(ert-deftest my/ob-test-two-at-once ()
  "With another observation still being written the note waits; finishing
that one sorts it, and both keep their text."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen" my/ob-test--three)))
      (my/ob-test--answering "Sen" nil ?n
        (my/observation-add)
        (insert "Dzisiejsza.")
        (let ((first (current-buffer)))
          (my/ob-test--observe-on "2026-01-02" "Wcześniejsza.")
          (should (equal (car (last (my/ob-test--headings file))) "Wnioski"))
          (with-current-buffer first
            (goto-char (point-max))
            (insert "Dalej.")
            (org-capture-finalize))))
      (should (equal (my/ob-test--headings file)
                     '("2026-01-01 08:00" "2026-01-02" "2026-01-03 09:00"
                       "2026-01-05 14:30" "Wnioski")))
      (should (string-match-p "14:30\n\nDzisiejsza\\.\n*Dalej\\.\n+\\* Wnioski"
                              (my/ob-test--read file))))))

(ert-deftest my/ob-test-given-up-is-not-sorted ()
  "An observation given up leaves a note out of order as it was."
  (my/ob-test--with-notes
    (let* ((file (my/ob-test--note pks "20260101T100000" "Sen"
                                   "* 2026-01-03 a\nA\n\n* 2026-01-02 b\nB\n\n* Wnioski\n"))
           (before (my/ob-test--read file)))
      (my/ob-test--answering "Sen" nil ?n
        (my/observation-add)
        (org-capture-kill))
      (should (equal before (my/ob-test--read file))))))

(ert-deftest my/ob-test-sort-failure-keeps-the-rest ()
  "When the note cannot be sorted a warning says so, and the journal gets
its link all the same."
  (my/ob-test--with-notes
    (let ((day (my/ob-test--journal journal)) warned)
      (my/ob-test--note pks "20260101T100000" "Sen")
      (cl-letf (((symbol-function 'my/observations--sort)
                 (lambda (&rest _) (error "No order")))
                ((symbol-function 'display-warning)
                 (lambda (_type text &rest _) (setq warned text))))
        (my/ob-test--answering "Sen" nil ?y (my/ob-test--observe "Źle.")))
      (should (string-search "No order" warned))
      (should (string-search "Obserwacja: [[" (my/ob-test--read day))))))

;; ============================================================
;; CONCLUSIONS
;; ============================================================

(ert-deftest my/ob-test-conclude ()
  "The command goes to a new list item at the end of the conclusions, uses
an empty one again, and adds the heading to a note without it."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen"
                                  "Opis.\n\n* Wnioski\n- Jeden.\n")))
      (my/ob-test--answering "Sen" nil ?n (my/observation-conclude))
      (should (equal file (buffer-file-name)))
      (should (string-suffix-p "* Wnioski\n- Jeden.\n- \n" (buffer-string)))
      (my/observation-conclude)
      (insert "Dwa.")
      (should (string-suffix-p "* Wnioski\n- Jeden.\n- Dwa.\n" (buffer-string)))
      (erase-buffer)
      (insert "#+title: Sen\n\nTekst\n")
      (my/observation-conclude)
      (insert "Trzy.")
      (should (string-match-p "Tekst\n\n\\* Wnioski\n- Trzy\\.\n*\\'" (buffer-string))))))

(ert-deftest my/ob-test-conclude-while-observing ()
  "From an unfinished observation the conclusions of the same note open,
nothing asked, and the observation can still be finished."
  (my/ob-test--with-notes
    (let ((file (my/ob-test--note pks "20260101T100000" "Sen")))
      (my/ob-test--answering "Sen" nil ?n
        (my/observation-add)
        (insert "Obserwacja.")
        (let ((capture (current-buffer)))
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (&rest _) (error "Asked"))))
            (my/observation-conclude))
          (insert "Wniosek.")
          (should (buffer-live-p capture))
          (should (get-buffer-window capture))
          (with-current-buffer capture (org-capture-finalize))))
      (should (string-match-p "14:30\n\nObserwacja\\.\n\n\\* Wnioski\n- Wniosek\\.\n*\\'"
                              (my/ob-test--read file))))))

;; ============================================================
;; THE SWITCH
;; ============================================================

(ert-deftest my/ob-test-switch ()
  "Off, the menu entries and the journal question are gone; on, back."
  (skip-unless (require 'transient nil t))
  (let ((commands (lambda ()
                    (list (ignore-errors (transient-get-suffix 'my/notes-create-menu "o"))
                          (ignore-errors (transient-get-suffix 'my/notes-create-menu "D"))
                          (ignore-errors (transient-get-suffix 'my/notes-create-menu "O"))))))
    (unwind-protect
        (progn
          (should (seq-every-p #'identity (funcall commands)))
          (my/observations-mode -1)
          (should-not (seq-some #'identity (funcall commands)))
          (should-not (memq #'my/observations--finish org-capture-prepare-finalize-hook))
          (should-not (memq #'my/observations--finished org-capture-after-finalize-hook)))
      (my/observations-mode 1))
    (should (seq-every-p #'identity (funcall commands)))
    (should (memq #'my/observations--finish org-capture-prepare-finalize-hook))))

(provide 'test-observations)
;;; test-observations.el ends here
