;;; init.el --- Emacs configuration  -*- lexical-binding: t; -*-

;;; Commentary:

;; Emacs 31 configuration, grown from Emacs Bedrock.
;;
;;   early-init.el   startup tuning, the font and the first frame
;;   init.el         this file; each `;;;' heading is a section
;;                   (jump between them with M-s o)
;;   custom.el       written by M-x customize; don't edit by hand
;;   lisp/           local packages (plasma-theme-sync)

;;; Code:

;;; Settings

(setopt use-package-always-ensure t
        custom-file (locate-user-emacs-file "custom.el")

        ;; Startup
        inhibit-startup-screen t
        initial-major-mode 'fundamental-mode

        ;; Files and history (auto-save files go to one folder: see below)
        make-backup-files nil
        ffap-machine-p-known 'reject
        auto-revert-avoid-polling t
        auto-revert-check-vc-info t

        ;; Editing
        save-interprogram-paste-before-kill t
        kill-do-not-save-duplicates t
        sentence-end-double-space nil
        indent-tabs-mode nil
        ;; Assume left-to-right text: skipping bidi analysis keeps long lines fast.
        bidi-paragraph-direction 'left-to-right
        bidi-inhibit-bpa t

        ;; Windows
        window-combination-resize t
        switch-to-buffer-obey-display-actions t
        ;; Ediff's control panel in a window, not a separate frame.
        ediff-window-setup-function #'ediff-setup-windows-plain

        ;; Minibuffer and completion
        use-short-answers t
        enable-recursive-minibuffers t
        completions-detailed t
        tab-always-indent 'complete
        ;; M-x hides commands that don't apply to the current mode.
        read-extended-command-predicate #'command-completion-default-include-p
        ;; No ispell word completion in text modes: Corfu would offer it everywhere.
        text-mode-ispell-word-completion nil

        ;; Interface
        indicate-buffer-boundaries 'left
        view-lossage-auto-refresh t
        mouse-wheel-tilt-scroll t
        mouse-wheel-flip-direction t
        xterm-update-cursor t
        display-line-numbers-width 3
        global-hl-line-sticky-flag 'window
        show-paren-delay 0
        show-paren-style 'expression
        show-paren-context-when-offscreen 'overlay

        ;; Clock, shown at the right end of the tab bar (see "Tab bar")
        display-time-format "%a %F %T"
        display-time-interval 1
        display-time-default-load-average nil

        ;; Programming
        treesit-enabled-modes t
        ;; Eglot reads large JSON replies from language servers.
        read-process-output-max (* 1024 1024))

(load custom-file 'noerror 'nomessage)

;;; Packages

(with-eval-after-load 'package
  (add-to-list 'package-archives '("melpa" . "https://melpa.org/packages/") t)
  ;; When a package is on several archives, install the signed GNU or
  ;; NonGNU ELPA release rather than a MELPA snapshot.
  (setopt package-archive-priorities '(("gnu" . 10) ("nongnu" . 5) ("melpa" . 0))
          ;; Embark's last GNU ELPA release predates
          ;; `embark-auto-prefix-help-mode', used below.
          package-pinned-packages '((embark . "melpa") (embark-consult . "melpa"))))

;;; Files and history

;; Auto-save into one folder instead of next to each file.
(let ((dir (locate-user-emacs-file "auto-save/")))
  (make-directory dir t)
  (setopt auto-save-file-name-transforms `((".*" ,dir t))))

(global-auto-revert-mode)
(recentf-mode)
(save-place-mode)
(savehist-mode)

;;; Editing

(repeat-mode)
(delete-selection-mode)
(editorconfig-mode)

;;; Multiple cursors

;; C-> and C-< add the next/previous match of the selection, or a cursor
;; on the next/previous line; the rest is under C-c m.  C-g quits, and
;; so does Return in a GUI (in a terminal it inserts a newline at every
;; cursor, as C-j does everywhere).  The first time a command runs with
;; several cursors, you are asked whether to run it at every cursor;
;; answers are kept in .mc-lists.el.
(use-package multiple-cursors
  :bind (("C->"           . mc/mark-next-like-this)
         ("C-<"           . mc/mark-previous-like-this)
         ("C-S-<mouse-1>" . mc/add-cursor-on-click)
         :prefix-map multiple-cursors-prefix-map
         :prefix "C-c m"
         ("m" . mc/mark-more-like-this-extended) ; then arrows: add, skip, remove
         ("n" . mc/mark-next-like-this)
         ("p" . mc/mark-previous-like-this)
         ("a" . mc/mark-all-like-this)
         ("d" . mc/mark-all-like-this-in-defun)
         ("r" . mc/mark-all-in-region)
         ("l" . mc/edit-lines)
         ("b" . mc/edit-beginnings-of-lines)
         ("e" . mc/edit-ends-of-lines)
         ("#" . mc/insert-numbers))
  :init
  ;; Not :config: the commands load their own files and the core, never
  ;; multiple-cursors.el, which is what :config waits for.
  (with-eval-after-load 'multiple-cursors-core
    ;; Corfu's popup follows only the real cursor: pause it while there are others.
    (add-to-list 'mc/unsupported-minor-modes 'corfu-mode)
    ;; M-y: each cursor pastes from its own kill ring, not one consult prompt.
    (keymap-set mc/keymap "<remap> <consult-yank-pop>" #'yank-pop)))

;;; Windows

(windmove-default-keybindings 'control)
(bind-key* "M-o" #'other-window)

;;; Search and navigation

(use-package isearch
  :ensure nil
  :bind (:map isearch-mode-map
         ("C-." . isearch-forward-thing-at-point))
  :custom
  (isearch-lazy-count t)
  (lazy-count-prefix-format "(%s/%s) ")
  (isearch-allow-motion t)
  (isearch-allow-scroll t)
  (isearch-repeat-on-direction-change t)
  (isearch-wrap-pause 'no-ding))

(use-package avy
  :bind (("C-c j" . avy-goto-line)
         ("s-j"   . avy-goto-char-timer)
         :map isearch-mode-map
         ("s-j" . avy-isearch)))

;;; Minibuffer and completion

(use-package vertico
  :init
  (vertico-mode))

(use-package vertico-directory
  :ensure nil
  :after vertico
  :bind (:map vertico-map
         ("RET"   . vertico-directory-enter)
         ("DEL"   . vertico-directory-delete-char)
         ("M-DEL" . vertico-directory-delete-word))
  ;; Typing ~/ or / after a path drops the old path.
  :hook (rfn-eshadow-update-overlay . vertico-directory-tidy))

(use-package marginalia
  :init
  (marginalia-mode))

(use-package orderless
  :custom
  (completion-styles '(orderless basic))
  (completion-category-defaults nil)
  (completion-category-overrides '((file (styles basic partial-completion))))
  ;; Emacs 31: partial-completion matches anywhere in a name, like substring.
  (completion-pcm-leading-wildcard t))

(use-package consult
  :bind (("C-x b"   . consult-buffer)
         ("C-x p b" . consult-project-buffer)
         ("M-y"     . consult-yank-pop)
         ("M-g g"   . consult-goto-line)
         ("M-g M-g" . consult-goto-line)
         ("M-g i"   . consult-imenu)
         ("M-g f"   . consult-flymake)
         ("M-s r"   . consult-ripgrep)
         ("M-s l"   . consult-line)
         ("M-s L"   . consult-line-multi)
         ("M-s o"   . consult-outline)
         :map isearch-mode-map
         ("M-e"   . consult-isearch-history)
         ("M-s e" . consult-isearch-history)
         ("M-s l" . consult-line)
         ("M-s L" . consult-line-multi))
  :custom
  (consult-narrow-key "<")
  ;; Definitions and references (M-., M-?) through Consult, with preview.
  (xref-show-xrefs-function #'consult-xref)
  (xref-show-definitions-function #'consult-xref))

(use-package embark
  :demand t
  :bind (("C-c a" . embark-act)
         ;; On an identifier this is still xref-find-definitions.
         ("M-."   . embark-dwim)
         ("C-h B" . embark-bindings))
  :custom
  (embark-auto-prefix-help-delay 1.0)
  :config
  (embark-auto-prefix-help-mode))

(use-package embark-consult
  :after (embark consult))

;;; In-buffer completion

(use-package corfu
  :init
  (global-corfu-mode)
  :bind (:map corfu-map
         ("SPC" . corfu-insert-separator)))

(use-package corfu-popupinfo
  :ensure nil
  :after corfu
  :custom
  (corfu-popupinfo-delay '(0.25 . 0.1))
  (corfu-popupinfo-hide nil)
  :config
  (corfu-popupinfo-mode))

(use-package cape
  :init
  (add-hook 'completion-at-point-functions #'cape-dabbrev)
  (add-hook 'completion-at-point-functions #'cape-file))

;; Nerd Font icons are text: they follow theme changes and work in a terminal.
(use-package nerd-icons-corfu
  :after corfu
  :config
  (add-to-list 'corfu-margin-formatters #'nerd-icons-corfu-formatter))

;;; Interface

(column-number-mode)
(blink-cursor-mode -1)
(pixel-scroll-precision-mode)
(mouse-shift-adjust-mode)
(context-menu-mode)

(add-hook 'prog-mode-hook #'display-line-numbers-mode)
(add-hook 'text-mode-hook #'visual-line-mode)
(global-hl-line-mode)

;;; Tab bar

;; Shown once there are two tabs, with the clock at its right end.
;; `tab-bar-format-global' has to be in place before `tab-bar-show'
;; turns on `tab-bar-mode': that is when the clock leaves the mode line.
(add-to-list 'tab-bar-format 'tab-bar-format-align-right 'append)
(add-to-list 'tab-bar-format 'tab-bar-format-global 'append)
(setopt tab-bar-show 1)
(display-time-mode)

(use-package transient
  :ensure nil
  :bind ("C-c t" . tab-bar-transient)
  :config
  (transient-define-prefix tab-bar-transient ()
    "Tab bar menu."
    [["Creation"
      ("t" "new tab" tab-bar-new-tab)
      ("n" "next command in new tab" other-tab-prefix)]
     ["Movement"
      ("j" "jump to tab" tab-switch)
      ("h" "move left" tab-bar-move-tab-backward :transient t)
      ("l" "move right" tab-bar-move-tab :transient t)]]
    [["Management"
      ("r" "rename tab" tab-rename)
      ("k" "close tab" tab-close)
      ("u" "reopen closed tab" tab-undo)]]
    [[""
      ("RET" "Done" transient-quit-one)]]))

;;; Theme

;; The font is set in early-init.el, so the first frame opens with it.
(use-package plasma-theme-sync
  :ensure nil
  :load-path "lisp"
  :custom
  (plasma-theme-sync-dark-theme 'modus-vivendi)
  (plasma-theme-sync-light-theme 'modus-operandi)
  :config
  (plasma-theme-sync-mode))

;;; Terminal

(use-package eat
  :custom
  (eat-term-name "xterm")
  :hook ((eshell-load . eat-eshell-mode)
         (eshell-load . eat-eshell-visual-command-mode)))

;;; Programming

(add-hook 'prog-mode-hook #'electric-pair-local-mode)

(use-package project
  :ensure nil
  :custom
  (project-mode-line t))

(use-package eglot
  :ensure nil
  :defer t
  :custom
  (eglot-send-changes-idle-time 0.1)
  (eglot-extend-to-xref t)
  (eglot-events-buffer-config '(:size 0 :format full)))

;; Magit binds C-x g itself.
(use-package magit :defer t)

;; JSON and YAML use the built-in tree-sitter modes (`treesit-enabled-modes').
(use-package markdown-mode :defer t)

;;; init.el ends here
