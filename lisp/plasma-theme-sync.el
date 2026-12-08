;;; plasma-theme-sync.el --- Follow the KDE Plasma color scheme  -*- lexical-binding: t; -*-

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: faces

;;; Commentary:

;; Recolors the Emacs UI to match the active KDE Plasma color scheme,
;; including the accent color, the way vscode-plasma-theme does for the
;; VS Code workbench.
;;
;; The colors are read from kdeglobals (/etc/xdg, then
;; $XDG_CONFIG_HOME/kdedefaults, then $XDG_CONFIG_HOME, later files
;; winning) and put into a small custom theme, `plasma', that is layered
;; on top of whatever theme you load.  Only UI faces are set: the
;; background, mode line, fringe, selection, line numbers, completion
;; popups, diffs, terminal colors and so on.  Syntax highlighting still
;; comes from your own theme.
;;
;; Commands:
;;
;;   M-x plasma-theme-sync-apply     apply the current Plasma colors once
;;   M-x plasma-theme-sync-restore   remove them again
;;   M-x plasma-theme-sync-mode      apply now and re-apply whenever the
;;                                   Plasma color scheme changes
;;
;; Setup:
;;
;;   (use-package plasma-theme-sync
;;     :ensure nil                  ; not on any package archive
;;     :load-path "lisp"            ; the directory holding this file
;;     :custom
;;     (plasma-theme-sync-dark-theme 'modus-vivendi)
;;     (plasma-theme-sync-light-theme 'modus-operandi)
;;     :config
;;     (plasma-theme-sync-mode 1))

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'filenotify)

(defgroup plasma-theme-sync nil
  "Match Emacs UI colors to the KDE Plasma color scheme."
  :group 'faces
  :prefix "plasma-theme-sync-")

(defcustom plasma-theme-sync-dark-theme nil
  "Theme to load under the Plasma colors when the Plasma scheme is dark.
When nil, the loaded theme is left alone and a light/dark mismatch only
produces a message.  Set this and `plasma-theme-sync-light-theme' to,
for example, `modus-vivendi' and `modus-operandi' to have syntax
colors follow Plasma's light or dark mode too."
  :type '(choice (const :tag "Keep the current theme" nil) symbol))

(defcustom plasma-theme-sync-light-theme nil
  "Theme to load under the Plasma colors when the Plasma scheme is light.
See `plasma-theme-sync-dark-theme'."
  :type '(choice (const :tag "Keep the current theme" nil) symbol))

(defcustom plasma-theme-sync-delay 0.5
  "Seconds to wait after kdeglobals changes before re-applying.
KDE writes the file several times while switching schemes."
  :type 'number)

(deftheme plasma
  "UI colors from the active KDE Plasma color scheme.
Managed by `plasma-theme-sync-apply'; layered over your own theme.")

;;;; Colors
;; A color is a list (R G B A) of integers 0-255; A = 255 is opaque.

(defconst plasma-theme-sync--white '(255 255 255 255))

(defun plasma-theme-sync--clamp (v)
  "Round V half up (like JavaScript) and clamp it to 0-255."
  (min 255 (max 0 (floor (+ v 0.5)))))

(defun plasma-theme-sync--parse-color (value)
  "Parse a KConfig color VALUE, \"r,g,b\" or \"r,g,b,a\".
Return a color, or nil if VALUE is malformed."
  (let ((parts (mapcar #'string-trim (split-string value ","))))
    (when (and (memq (length parts) '(3 4))
               (cl-every (lambda (p) (string-match-p "\\`[0-9]\\{1,3\\}\\'" p)) parts))
      (let ((nums (mapcar #'string-to-number parts)))
        (when (cl-every (lambda (n) (<= n 255)) nums)
          (if (= (length nums) 3) (append nums '(255)) nums))))))

(defun plasma-theme-sync--mix (a b ratio)
  "Blend colors A and B: RATIO 0 gives A, 1 gives B."
  (cl-mapcar (lambda (x y) (plasma-theme-sync--clamp (+ x (* (- y x) ratio)))) a b))

(defun plasma-theme-sync--hex (color &optional over)
  "Return COLOR as \"#rrggbb\".
Emacs colors are opaque: a translucent COLOR is composited over the
color OVER when given, otherwise its alpha is ignored."
  (let ((c (if (and over (< (nth 3 color) 255))
               (plasma-theme-sync--mix over color (/ (nth 3 color) 255.0))
             color)))
    (apply #'format "#%02x%02x%02x" (cl-subseq c 0 3))))

(defun plasma-theme-sync--luminance (color)
  "WCAG relative luminance of COLOR, 0 (black) to 1 (white)."
  (let ((ch (lambda (v)
              (let ((s (/ v 255.0)))
                (if (<= s 0.03928) (/ s 12.92) (expt (/ (+ s 0.055) 1.055) 2.4))))))
    (+ (* 0.2126 (funcall ch (nth 0 color)))
       (* 0.7152 (funcall ch (nth 1 color)))
       (* 0.0722 (funcall ch (nth 2 color))))))

(defun plasma-theme-sync--dark-p (color)
  "Non-nil if COLOR counts as a dark background."
  (< (plasma-theme-sync--luminance color) 0.4))

;;;; kdeglobals

(defvar plasma-theme-sync--system-file "/etc/xdg/kdeglobals"
  "System-wide kdeglobals, the lowest-priority layer.")

(defun plasma-theme-sync--parse-ini (text &optional ini)
  "Parse KConfig TEXT into INI, a hash of section -> hash of key -> value.
Nested group headers like [Colors:Header][Inactive] become the section
\"Colors:Header][Inactive\".  Key modifiers like [$e] are stripped.
Return INI (a new table when nil)."
  (let ((ini (or ini (make-hash-table :test #'equal)))
        current)
    (dolist (raw (split-string text "\r?\n"))
      (let ((line (string-trim raw)))
        (cond
         ((or (string-empty-p line) (string-prefix-p "#" line) (string-prefix-p ";" line)))
         ((and (string-prefix-p "[" line) (string-suffix-p "]" line))
          (let ((name (substring line 1 -1)))
            (setq current (or (gethash name ini)
                              (puthash name (make-hash-table :test #'equal) ini)))))
         (t
          (let ((eq (string-search "=" line)))
            (when (and eq (> eq 0) current)
              (puthash (replace-regexp-in-string
                        "\\[\\$[a-z]+\\]" "" (string-trim (substring line 0 eq)))
                       (string-trim (substring line (1+ eq)))
                       current)))))))
    ini))

(defun plasma-theme-sync--config-home ()
  "The XDG config directory."
  (let ((xdg (getenv "XDG_CONFIG_HOME")))
    (if (and xdg (not (string-empty-p xdg)))
        (file-name-as-directory xdg)
      (expand-file-name "~/.config/"))))

(defun plasma-theme-sync--layers ()
  "The kdeglobals files in increasing priority (later wins)."
  (let ((home (plasma-theme-sync--config-home)))
    (list plasma-theme-sync--system-file
          (expand-file-name "kdedefaults/kdeglobals" home)
          (expand-file-name "kdeglobals" home))))

(defun plasma-theme-sync--load (&optional files)
  "Read and merge FILES (default: `plasma-theme-sync--layers').
Return (INI . FILES-READ); missing or unreadable files are skipped."
  (let ((ini (make-hash-table :test #'equal))
        read)
    (dolist (file (or files (plasma-theme-sync--layers)))
      (when (file-regular-p file)
        (condition-case nil
            (with-temp-buffer
              (insert-file-contents file)
              (plasma-theme-sync--parse-ini (buffer-string) ini)
              (push file read))
          (file-error nil))))
    (cons ini (nreverse read))))

(defconst plasma-theme-sync--color-keys
  '("BackgroundNormal" "BackgroundAlternate" "ForegroundNormal" "ForegroundInactive"
    "ForegroundActive" "ForegroundLink" "ForegroundVisited" "ForegroundNegative"
    "ForegroundNeutral" "ForegroundPositive" "DecorationFocus" "DecorationHover")
  "Keys of a KDE color set.")

(defconst plasma-theme-sync--set-names
  '((window . "Colors:Window")
    (view . "Colors:View")
    (button . "Colors:Button")
    (selection . "Colors:Selection")
    (tooltip . "Colors:Tooltip")
    (complementary . "Colors:Complementary")
    (header . "Colors:Header")
    (header-inactive . "Colors:Header][Inactive"))
  "Color sets and their kdeglobals sections.")

(defconst plasma-theme-sync--breeze-fallback
  '(("BackgroundNormal" 239 240 241 255)
    ("BackgroundAlternate" 227 229 231 255)
    ("ForegroundNormal" 35 38 41 255)
    ("ForegroundInactive" 112 125 138 255)
    ("ForegroundActive" 61 174 233 255)
    ("ForegroundLink" 41 128 185 255)
    ("ForegroundVisited" 155 89 182 255)
    ("ForegroundNegative" 218 68 83 255)
    ("ForegroundNeutral" 246 116 0 255)
    ("ForegroundPositive" 39 174 96 255)
    ("DecorationFocus" 61 174 233 255)
    ("DecorationHover" 147 206 233 255))
  "Breeze Light values, used only when a key is missing from every layer.")

(defun plasma-theme-sync--read-set (section fallback)
  "Color set from SECTION (a hash or nil); missing keys come from FALLBACK.
Return a hash of key -> color."
  (let ((set (make-hash-table :test #'equal)))
    (dolist (key plasma-theme-sync--color-keys)
      (let ((raw (and section (gethash key section))))
        (puthash key
                 (or (and raw (plasma-theme-sync--parse-color raw))
                     (and fallback (gethash key fallback))
                     (cdr (assoc key plasma-theme-sync--breeze-fallback)))
                 set)))
    set))

(defun plasma-theme-sync--read-scheme (ini)
  "Build a scheme plist from merged kdeglobals INI.
Keys: :name, :sets (alist of set -> hash), :present (sets found in
INI) and :wm (alist of [WM] colors).  Signal `user-error' when INI has
no color scheme."
  (cl-flet ((section (set) (gethash (alist-get set plasma-theme-sync--set-names) ini)))
    (unless (or (section 'window) (section 'view))
      (user-error "No KDE color scheme found: kdeglobals has neither [Colors:Window] nor [Colors:View]"))
    ;; Window is the base everything else falls back to; it falls back to View.
    (let* ((window (plasma-theme-sync--read-set
                    (section 'window)
                    (unless (section 'window) (plasma-theme-sync--read-set (section 'view) nil))))
           (header (plasma-theme-sync--read-set (section 'header) window))
           (sets (mapcar (lambda (entry)
                           (let ((set (car entry)))
                             (cons set (pcase set
                                         ('window window)
                                         ('header header)
                                         ('header-inactive
                                          (plasma-theme-sync--read-set (section set) header))
                                         (_ (plasma-theme-sync--read-set (section set) window))))))
                         plasma-theme-sync--set-names))
           (wm-section (gethash "WM" ini))
           (name (let ((general (gethash "General" ini)))
                   (and general (gethash "ColorScheme" general)))))
      (list :name (and name (not (string-empty-p name)) name)
            :sets sets
            :present (mapcar (lambda (entry) (cons (car entry) (and (section (car entry)) t)))
                             plasma-theme-sync--set-names)
            :wm (mapcar (lambda (key)
                          (let ((raw (and wm-section (gethash key wm-section))))
                            (cons key (and raw (plasma-theme-sync--parse-color raw)))))
                        '("activeBackground" "activeForeground"
                          "inactiveBackground" "inactiveForeground"))))))

(defun plasma-theme-sync--get (scheme set key)
  "Color KEY of color SET in SCHEME."
  (gethash key (alist-get set (plist-get scheme :sets))))

(defun plasma-theme-sync--present-p (scheme set)
  "Non-nil if SET was present in kdeglobals for SCHEME."
  (alist-get set (plist-get scheme :present)))

(defun plasma-theme-sync--wm (scheme key)
  "The [WM] color KEY of SCHEME, or nil."
  (cdr (assoc key (plist-get scheme :wm))))

;;;; Face mapping

(defun plasma-theme-sync--face-specs (scheme)
  "Return `custom-theme-set-faces' specs for SCHEME.
Only UI faces are included; syntax highlighting is left to the base
theme.  Roles follow vscode-plasma-theme: Window for chrome, View for
editing areas, Selection for selections, Header for the active mode
line, Negative/Neutral/Positive for diagnostics, diffs and ANSI colors."
  (cl-flet ((c (set key) (plasma-theme-sync--get scheme set key))
            (wm (key) (plasma-theme-sync--wm scheme key))
            (m (a b ratio) (plasma-theme-sync--mix a b ratio)))
    (let* ((wbg (c 'window "BackgroundNormal"))
           (walt (c 'window "BackgroundAlternate"))
           (wfg (c 'window "ForegroundNormal"))
           (winactive (c 'window "ForegroundInactive"))
           (vbg (c 'view "BackgroundNormal"))
           (valt (c 'view "BackgroundAlternate"))
           (vfg (c 'view "ForegroundNormal"))
           (vinactive (c 'view "ForegroundInactive"))
           (sbg (c 'selection "BackgroundNormal"))
           (bbg (c 'button "BackgroundNormal"))
           (bfg (c 'button "ForegroundNormal"))
           (tbg (c 'tooltip "BackgroundNormal"))
           (tfg (c 'tooltip "ForegroundNormal"))
           (focus (c 'view "DecorationFocus"))
           (hover (c 'view "DecorationHover"))
           (neg (c 'view "ForegroundNegative"))
           (neu (c 'view "ForegroundNeutral"))
           (pos (c 'view "ForegroundPositive"))
           (link (c 'view "ForegroundLink"))
           (visited (c 'view "ForegroundVisited"))
           (win-border (m wbg wfg 0.15))
           (view-border (m vbg vfg 0.15))
           (faint (m vbg vfg 0.15))
           (dim (m vbg vfg 0.35))
           (current (m vbg sbg 0.4))
           ;; Active / inactive mode line: Plasma >= 5.25 Header colors, else [WM].
           (header-p (plasma-theme-sync--present-p scheme 'header))
           (ml-bg (if header-p (c 'header "BackgroundNormal") (or (wm "activeBackground") wbg)))
           (ml-fg (if header-p (c 'header "ForegroundNormal") (or (wm "activeForeground") wfg)))
           (mli-bg (if header-p (c 'header-inactive "BackgroundNormal")
                     (or (wm "inactiveBackground") wbg)))
           (mli-fg (if header-p (c 'header-inactive "ForegroundInactive")
                     (or (wm "inactiveForeground") winactive)))
           (cyan (m link pos 0.5))
           (ansi `(("black" ,(m vbg vfg 0.1) ,(m vbg vfg 0.4))
                   ("red" ,neg)
                   ("green" ,pos)
                   ("yellow" ,neu)
                   ("blue" ,link)
                   ("magenta" ,visited)
                   ("cyan" ,cyan)
                   ("white" ,(m vbg vfg 0.85) ,vfg))))
      (cl-flet ((h (color) (plasma-theme-sync--hex color wbg))
                (box (color) `(:line-width 1 :color ,(plasma-theme-sync--hex color wbg))))
        (mapcar
         (lambda (entry) `(,(car entry) ((t ,@(cdr entry)))))
         (append
          `(;; Basics
            (default :background ,(h vbg) :foreground ,(h vfg))
            (cursor :background ,(h focus))
            (fringe :background ,(h vbg) :foreground ,(h vinactive))
            (shadow :foreground ,(h vinactive))
            (border :background ,(h win-border))
            (vertical-border :foreground ,(h win-border))
            (window-divider :foreground ,(h win-border))
            (window-divider-first-pixel :foreground ,(h win-border))
            (window-divider-last-pixel :foreground ,(h win-border))
            (child-frame-border :background ,(h view-border))
            (region :background ,(h (m vbg sbg 0.55)) :extend t)
            (secondary-selection :background ,(h (m vbg sbg 0.3)) :extend t)
            (highlight :background ,(h (m vbg hover 0.3)) :foreground ,(h vfg))
            (hl-line :background ,(h valt) :extend t)
            (line-number :background ,(h vbg) :foreground ,(h vinactive))
            (line-number-current-line :background ,(h valt) :foreground ,(h vfg))
            (fill-column-indicator :foreground ,(h faint))
            (minibuffer-prompt :foreground ,(h link))
            (link :foreground ,(h link) :underline t)
            (link-visited :foreground ,(h visited) :underline t)
            (error :foreground ,(h neg))
            (warning :foreground ,(h neu))
            (success :foreground ,(h pos))
            (tooltip :background ,(h tbg) :foreground ,(h tfg))
            (menu :background ,(h vbg) :foreground ,(h vfg))
            (help-key-binding :background ,(h bbg) :foreground ,(h bfg)
                              :box (:line-width (-1 . -1) :color ,(h (m bbg bfg 0.3))))
            (widget-field :background ,(h valt))
            (trailing-whitespace :background ,(h (m vbg neg 0.4)))

            ;; Mode line, header line, tabs
            (mode-line :background ,(h ml-bg) :foreground ,(h ml-fg) :box ,(box (m ml-bg ml-fg 0.2)))
            (mode-line-active :background ,(h ml-bg) :foreground ,(h ml-fg)
                              :box ,(box (m ml-bg ml-fg 0.2)))
            (mode-line-inactive :background ,(h mli-bg) :foreground ,(h mli-fg)
                                :box ,(box (m mli-bg mli-fg 0.12)))
            (mode-line-highlight :box ,(box focus))
            (header-line :background ,(h walt) :foreground ,(h wfg))
            (tab-bar :background ,(h wbg) :foreground ,(h wfg))
            (tab-bar-tab :background ,(h vbg) :foreground ,(h vfg) :overline ,(h focus))
            (tab-bar-tab-inactive :background ,(h wbg) :foreground ,(h winactive))
            (tab-line :background ,(h wbg) :foreground ,(h wfg))
            (tab-line-tab :background ,(h vbg) :foreground ,(h vfg))
            (tab-line-tab-current :background ,(h vbg) :foreground ,(h vfg) :overline ,(h focus))
            (tab-line-tab-inactive :background ,(h wbg) :foreground ,(h winactive))
            (tab-line-highlight :background ,(h (m wbg hover 0.2)))

            ;; Search and matching
            (isearch :background ,(h neu) :foreground ,(h vbg))
            (isearch-fail :background ,(h (m vbg neg 0.35)) :foreground ,(h vfg))
            (lazy-highlight :background ,(h (m vbg neu 0.3)) :foreground ,(h vfg))
            (match :background ,(h (m vbg neu 0.3)) :foreground ,(h vfg))
            (show-paren-match :background ,(h (m vbg focus 0.3)) :foreground ,(h vfg))
            (show-paren-mismatch :background ,(h neg) :foreground ,(h vbg))

            ;; Completion
            (completions-common-part :foreground ,(h link))
            (completions-highlight :background ,(h current) :foreground ,(h vfg) :extend t)
            (corfu-default :background ,(h valt) :foreground ,(h vfg))
            (corfu-current :background ,(h current) :foreground ,(h vfg))
            (corfu-border :background ,(h view-border))
            (corfu-bar :background ,(h dim))
            (vertico-current :background ,(h current) :foreground ,(h vfg) :extend t)
            (vertico-group-title :foreground ,(h vinactive) :slant italic)
            (vertico-group-separator :foreground ,(h faint) :strike-through t)
            (orderless-match-face-0 :foreground ,(h link) :weight bold)
            (orderless-match-face-1 :foreground ,(h visited) :weight bold)
            (orderless-match-face-2 :foreground ,(h pos) :weight bold)
            (orderless-match-face-3 :foreground ,(h neu) :weight bold)
            (consult-preview-line :background ,(h valt) :extend t)
            (avy-lead-face :background ,(h neg) :foreground ,(h vbg))
            (avy-lead-face-0 :background ,(h link) :foreground ,(h vbg))
            (avy-lead-face-1 :background ,(h vinactive) :foreground ,(h vbg))
            (avy-lead-face-2 :background ,(h visited) :foreground ,(h vbg))
            (avy-background-face :foreground ,(h vinactive))

            ;; Diagnostics
            (flymake-error :underline (:style wave :color ,(h neg)))
            (flymake-warning :underline (:style wave :color ,(h neu)))
            (flymake-note :underline (:style wave :color ,(h link)))

            ;; Diffs and Magit
            (diff-header :background ,(h walt) :foreground ,(h wfg))
            (diff-file-header :background ,(h walt) :foreground ,(h wfg) :weight bold)
            (diff-hunk-header :background ,(h walt) :foreground ,(h winactive))
            (diff-added :background ,(h (m vbg pos 0.15)) :extend t)
            (diff-removed :background ,(h (m vbg neg 0.15)) :extend t)
            (diff-refine-added :background ,(h (m vbg pos 0.35)))
            (diff-refine-removed :background ,(h (m vbg neg 0.35)))
            (diff-indicator-added :foreground ,(h pos))
            (diff-indicator-removed :foreground ,(h neg))
            (magit-section-highlight :background ,(h valt) :extend t)
            (magit-diff-context-highlight :background ,(h valt) :extend t)
            (magit-diff-file-heading-highlight :background ,(h valt) :extend t)
            (magit-diff-hunk-heading :background ,(h walt) :foreground ,(h winactive) :extend t)
            (magit-diff-hunk-heading-highlight :background ,(h (m walt hover 0.2))
                                               :foreground ,(h wfg) :extend t)
            (magit-diff-added :background ,(h (m vbg pos 0.12)) :extend t)
            (magit-diff-added-highlight :background ,(h (m vbg pos 0.2)) :extend t)
            (magit-diff-removed :background ,(h (m vbg neg 0.12)) :extend t)
            (magit-diff-removed-highlight :background ,(h (m vbg neg 0.2)) :extend t)
            (magit-branch-local :foreground ,(h link))
            (magit-branch-remote :foreground ,(h pos))
            (magit-hash :foreground ,(h vinactive))

            ;; Terminals (term, vterm and Eat all inherit `ansi-color-*')
            (eat-shell-prompt-annotation-running :foreground ,(h link))
            (eat-shell-prompt-annotation-success :foreground ,(h pos))
            (eat-shell-prompt-annotation-failure :foreground ,(h neg)))
          (cl-loop for (name normal light) in ansi
                   for bright = (or light (m normal plasma-theme-sync--white 0.25))
                   collect `(,(intern (concat "ansi-color-" name))
                             :foreground ,(h normal) :background ,(h normal))
                   collect `(,(intern (concat "ansi-color-bright-" name))
                             :foreground ,(h bright) :background ,(h bright)))))))))

;;;; Base theme light/dark

(defun plasma-theme-sync--color-to-rgb (name)
  "Color NAME (\"#rrggbb\" or a color name) as an opaque color, or nil."
  (when-let* ((rgb (ignore-errors (color-name-to-rgb name))))
    (append (mapcar (lambda (x) (plasma-theme-sync--clamp (* 255 x))) rgb) '(255))))

(defun plasma-theme-sync--base-theme ()
  "The enabled theme that sets the background under `plasma'.
Return (THEME . DARK-P) for the highest-priority enabled theme other
than `plasma' whose `default' face has a background, or nil."
  (catch 'found
    (dolist (entry (get 'default 'theme-face))
      (let ((theme (car entry)))
        (unless (memq theme '(plasma user))
          (when-let* ((bg (plist-get (face-spec-choose (cadr entry)) :background))
                      (rgb (and (stringp bg) (plasma-theme-sync--color-to-rgb bg))))
            (throw 'found (cons theme (and (plasma-theme-sync--dark-p rgb) t)))))))
    nil))

(defun plasma-theme-sync--enable-base (theme other)
  "Make THEME the base theme, disabling OTHER if it is enabled."
  (unless (custom-theme-enabled-p theme)
    (when (and other (custom-theme-enabled-p other))
      (disable-theme other))
    (if (get theme 'theme-settings)
        (enable-theme theme)
      (load-theme theme t))))

(defun plasma-theme-sync--match-base (dark)
  "Match the base theme to a Plasma scheme that is DARK or not.
Switch themes per `plasma-theme-sync-dark-theme' and
`plasma-theme-sync-light-theme'.  Without those, return a warning
string on a mismatch, else nil."
  (let ((want (if dark plasma-theme-sync-dark-theme plasma-theme-sync-light-theme))
        (other (if dark plasma-theme-sync-light-theme plasma-theme-sync-dark-theme)))
    (if want
        (progn (plasma-theme-sync--enable-base want other) nil)
      (pcase (plasma-theme-sync--base-theme)
        (`(,theme . ,base-dark)
         (unless (eq base-dark dark)
           (format "your Plasma scheme is %s but the theme `%s' is %s, so syntax colors \
may be hard to read; set `plasma-theme-sync-%s-theme' to switch automatically"
                   (if dark "dark" "light") theme (if base-dark "dark" "light")
                   (if dark "dark" "light"))))))))

;;;; Apply / restore

(defvar plasma-theme-sync--applied nil
  "Non-nil between `plasma-theme-sync-apply' and `plasma-theme-sync-restore'.")

(defun plasma-theme-sync--raise (theme)
  "Keep `plasma' above THEME after THEME is enabled.
Added to `enable-theme-functions' while the Plasma colors are applied.
Theme switchers such as `consult-theme' and `modus-themes-toggle'
disable every enabled theme first, so `plasma' is re-enabled even when
it was turned off that way."
  (unless (memq theme '(plasma user))
    (when plasma-theme-sync--applied
      (enable-theme 'plasma))))

;;;###autoload
(defun plasma-theme-sync-apply ()
  "Apply the active KDE Plasma color scheme to the Emacs UI.
The colors are layered over the current theme; syntax highlighting is
unchanged.  Run it again after changing the Plasma scheme, or turn on
`plasma-theme-sync-mode' to have that happen automatically.
Return the message shown."
  (interactive)
  (pcase-let ((`(,ini . ,files) (plasma-theme-sync--load)))
    (unless files
      (user-error "Plasma Theme Sync: no kdeglobals file found (looked in %s and %s)"
                  (abbreviate-file-name (plasma-theme-sync--config-home))
                  (file-name-directory plasma-theme-sync--system-file)))
    (let* ((scheme (plasma-theme-sync--read-scheme ini))
           (specs (plasma-theme-sync--face-specs scheme))
           ;; Switch the base theme first, so `plasma' ends up on top of it.
           (warning (plasma-theme-sync--match-base
                     (plasma-theme-sync--dark-p (plasma-theme-sync--get scheme 'view "BackgroundNormal")))))
      (apply #'custom-theme-set-faces 'plasma specs)
      (enable-theme 'plasma)
      (setq plasma-theme-sync--applied t)
      (add-hook 'enable-theme-functions #'plasma-theme-sync--raise)
      (let ((msg (format "Plasma Theme Sync: applied %d faces%s%s"
                         (length specs)
                         (if-let* ((name (plist-get scheme :name))) (format " (scheme: %s)" name) "")
                         (if warning (concat "; " warning) "."))))
        (message "%s" msg)
        msg))))

(defvar plasma-theme-sync-mode)

(defun plasma-theme-sync--remove ()
  "Disable the `plasma' theme.  Return non-nil if it was enabled."
  (remove-hook 'enable-theme-functions #'plasma-theme-sync--raise)
  (setq plasma-theme-sync--applied nil)
  (when (custom-theme-enabled-p 'plasma)
    (disable-theme 'plasma)
    t))

;;;###autoload
(defun plasma-theme-sync-restore ()
  "Remove the Plasma colors, revealing your own theme again.
Also turns off `plasma-theme-sync-mode'."
  (interactive)
  (let ((was-on (custom-theme-enabled-p 'plasma)))
    (if plasma-theme-sync-mode
        (plasma-theme-sync-mode -1)
      (plasma-theme-sync--remove))
    (message (if was-on
                 "Plasma Theme Sync: removed the Plasma colors; theme restored."
               "Plasma Theme Sync: no Plasma colors to remove."))))

;;;; Sync mode

(defvar plasma-theme-sync--watches nil
  "File notification descriptors for the kdeglobals directories.")

(defvar plasma-theme-sync--timer nil
  "Pending debounced re-apply.")

(defun plasma-theme-sync--timer-apply ()
  "Re-apply from a timer, reporting failures without signaling."
  (setq plasma-theme-sync--timer nil)
  (condition-case err
      (plasma-theme-sync-apply)
    (error (message "Plasma Theme Sync: %s" (error-message-string err)))))

(defun plasma-theme-sync--on-event (event)
  "Schedule a re-apply when file notification EVENT concerns kdeglobals.
KConfig saves by writing a temporary file and renaming it over
kdeglobals, so the target name of a rename is checked too."
  (pcase-let ((`(,_ ,action ,file . ,rest) event))
    (when (and (memq action '(created changed renamed))
               (or (equal (file-name-nondirectory file) "kdeglobals")
                   (and (stringp (car rest))
                        (equal (file-name-nondirectory (car rest)) "kdeglobals"))))
      (when plasma-theme-sync--timer
        (cancel-timer plasma-theme-sync--timer))
      (setq plasma-theme-sync--timer
            (run-with-timer plasma-theme-sync-delay nil #'plasma-theme-sync--timer-apply)))))

(defun plasma-theme-sync--watch ()
  "Watch the directories that hold user kdeglobals layers."
  (let ((home (plasma-theme-sync--config-home)))
    (dolist (dir (list home (expand-file-name "kdedefaults" home)))
      (when (file-directory-p dir)
        (condition-case err
            (push (file-notify-add-watch dir '(change) #'plasma-theme-sync--on-event)
                  plasma-theme-sync--watches)
          (file-notify-error
           (message "Plasma Theme Sync: cannot watch %s: %s" dir (error-message-string err))))))))

(defun plasma-theme-sync--unwatch ()
  "Stop watching and cancel any pending re-apply."
  (mapc #'file-notify-rm-watch plasma-theme-sync--watches)
  (setq plasma-theme-sync--watches nil)
  (when plasma-theme-sync--timer
    (cancel-timer plasma-theme-sync--timer)
    (setq plasma-theme-sync--timer nil)))

;;;###autoload
(define-minor-mode plasma-theme-sync-mode
  "Keep the Emacs UI colors in sync with the KDE Plasma color scheme.
When on, the Plasma colors are applied now and again whenever
kdeglobals changes, such as when you pick another color scheme or the
accent color follows a new wallpaper.  Turning it off removes them."
  :global t
  :group 'plasma-theme-sync
  (plasma-theme-sync--unwatch)
  (if plasma-theme-sync-mode
      (progn
        ;; Never signal here: this usually runs from init.el.
        (plasma-theme-sync--timer-apply)
        (plasma-theme-sync--watch))
    (plasma-theme-sync--remove)))

(provide 'plasma-theme-sync)
;;; plasma-theme-sync.el ends here
