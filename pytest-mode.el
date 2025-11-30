;;; pytest-mode.el --- Generic pytest test runner for Emacs -*- lexical-binding: t; -*-

;; Copyright (C) 2025 Chad Crawford

;; Author: Chad Crawford <chad@cacrawford.org>
;; URL: https://github.com/chadac/pytest-mode
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: tools, testing, python, pytest

;;; Commentary:

;; Generic pytest integration for Emacs with magit-section-based results display.
;;
;; Main features:
;; - Run pytest tests directly via subprocess
;; - Configurable pytest command and arguments
;; - Rich test output rendering with magit-section
;; - Test detection at point (LSP-aware and regex-based)
;; - Extensible via hooks for custom execution strategies
;;
;; Extension Point:
;;
;; Projects with custom test execution needs (like with server-based
;; execution) can override `pytest-mode-run-function` to use custom
;; execution while reusing the parsing and rendering logic.

;;; Code:

(require 'cl-lib)
(require 'ansi-color)
(require 'lsp-mode nil t)  ;; Optional dependency
(require 'magit-section nil t)  ;; Optional dependency
(require 'projectile nil t)  ;; Optional dependency for project detection

;;; Customization

(defgroup pytest-mode nil
  "Generic pytest test runner for Emacs."
  :group 'tools
  :prefix "pytest-mode-")

(defcustom pytest-mode-command '("pytest")
  "Command to run pytest.
Can be a list like '(\"uv\" \"run\" \"pytest\") or '(\"python\" \"-m\" \"pytest\").
This can be customized per-project using .dir-locals.el."
  :type '(repeat string)
  :group 'pytest-mode)

(defcustom pytest-mode-default-args '("-v")
  "Default arguments passed to pytest."
  :type '(repeat string)
  :group 'pytest-mode)

(defcustom pytest-mode-project-root-markers
  '("pyproject.toml" "setup.py" "setup.cfg" "tox.ini" "pytest.ini" ".git")
  "Files/directories that indicate project root."
  :type '(repeat string)
  :group 'pytest-mode)

(defcustom pytest-mode-output-buffer-name "*pytest:%s*"
  "Name of the buffer for test output.
If this contains %s, it will be replaced with the project root directory.
For example, '*pytest:%s*' would create buffers like '*pytest:/path/to/project*'.
Use '*pytest-output*' for a single shared buffer."
  :type 'string
  :group 'pytest-mode)

(defcustom pytest-mode-project-specific-buffers t
  "Whether to use project-specific buffer names.
When non-nil and the buffer name contains %s, creates separate buffers per project."
  :type 'boolean
  :group 'pytest-mode)

(defcustom pytest-mode-debug nil
  "Enable debug output for pytest-mode.
When non-nil, shows additional diagnostic information in *Messages* buffer."
  :type 'boolean
  :group 'pytest-mode)

(defun pytest-mode--get-output-buffer-name (&optional project-root)
  "Get the buffer name for test output.
If pytest-mode-project-specific-buffers is non-nil and the buffer name
contains %s, it will be replaced with the project root directory.
PROJECT-ROOT can be explicitly passed, otherwise uses buffer-local value."
  (let ((root (or project-root pytest-mode-project-root (pytest-mode--find-project-root))))
    (if (and pytest-mode-project-specific-buffers
             (string-match-p "%s" pytest-mode-output-buffer-name)
             root)
        (format pytest-mode-output-buffer-name root)
      pytest-mode-output-buffer-name)))

(defcustom pytest-mode-completion-function nil
  "Function to generate test completion candidates.
If nil, no completion is offered.
Function should return a list of test node ID strings.
The function is called with no arguments and should use the current buffer
to determine which tests are available."
  :type '(choice (const :tag "No completion" nil)
                 (function :tag "Custom function"))
  :group 'pytest-mode)

(defcustom pytest-mode-use-completion t
  "Whether to use completion when running tests interactively."
  :type 'boolean
  :group 'pytest-mode)

(defcustom pytest-mode-use-projectile t
  "Whether to use projectile for project root detection when available.
If non-nil and projectile is loaded, use projectile-project-root.
Otherwise fall back to pytest-mode's built-in detection."
  :type 'boolean
  :group 'pytest-mode)

;;; Hooks and Extension Points

(defvar pytest-mode-before-run-hook nil
  "Hook run before executing tests.
Functions are called with TEST-ARGS.")

(defvar pytest-mode-after-run-hook nil
  "Hook run after tests complete.
Functions are called with TEST-ARGS and OUTPUT.")

(defvar pytest-mode-run-function 'pytest-mode--run-subprocess
  "Function to execute pytest.
Should accept TEST-ARGS and CALLBACK.
CALLBACK is a function that takes one argument: the test output string.

This variable allows projects to override test execution while reusing
the parsing and rendering logic. For example, a project could use a
server-based execution strategy while using pytest-mode for display.

The function should:
1. Execute tests with TEST-ARGS
2. Call CALLBACK with the output when complete
3. Handle errors appropriately

Default: `pytest-mode--run-subprocess'")

;;; State Variables

(defvar-local pytest-mode-project-root nil
  "Cached project root directory.")

(defvar-local pytest-mode-last-test-args nil
  "Last test arguments that were run.")

(defvar-local pytest-mode--last-output nil
  "Store the last raw output for refreshing.")

(defvar-local pytest-mode--last-args nil
  "Store the last test arguments for display.")

;;; Utility Functions

(defun pytest-mode-clear-project-root ()
  "Clear the cached project root.
This forces pytest-mode to re-detect the project root on next run.
Useful when switching between projects."
  (interactive)
  (setq pytest-mode-project-root nil)
  (message "Cleared pytest-mode project root cache"))

(defun pytest-mode--find-project-root ()
  "Find the project root directory.
Uses projectile if available and enabled, otherwise uses built-in detection.
Returns the root directory or nil if not found."
  (or pytest-mode-project-root
      (setq pytest-mode-project-root
            (let ((default-directory (or default-directory ".")))
              (or
               ;; Try projectile first if enabled
               (when (and pytest-mode-use-projectile
                         (featurep 'projectile)
                         (fboundp 'projectile-project-root))
                 (ignore-errors (projectile-project-root)))
               ;; Try each marker
               (cl-some (lambda (marker)
                          (locate-dominating-file default-directory marker))
                        pytest-mode-project-root-markers)
               ;; Fallback to current directory
               default-directory)))))

(defun pytest-mode--colorize-output (output)
  "Apply ANSI color codes to OUTPUT.
INPUT: output (string) - Raw test output with ANSI codes
OUTPUT: String with Emacs text properties for colors"
  (if output
      (ansi-color-apply output)
    ""))

(defun pytest-mode--safe-string-trim (str)
  "Safely trim STR, returning empty string if STR is nil."
  (if str (string-trim str) ""))

(defun pytest-mode--indent-text (text indent)
  "Indent TEXT by INDENT spaces."
  (if (not text)
      ""
    (let ((indent-str (make-string indent ?\s)))
      (mapconcat (lambda (line)
                   (if (string-empty-p line)
                       line
                     (concat indent-str line)))
                 (split-string text "\n")
                 "\n"))))

;;; Test Result Data Structure

(cl-defstruct pytest-mode-result
  "Test result data structure."
  name status duration output error stdout stderr traceback warnings)

;;; Test Output Parsing

(defun pytest-mode--parse-output (output)
  "Parse pytest output into structured test results.
INPUT: output - Raw pytest output string
OUTPUT: List of pytest-mode-result structs"
  (let ((results '())
        (lines (split-string output "\n"))
        (current-test nil)
        (in-failure-section nil)
        (current-failure "")
        (current-failed-test nil)
        (pending-timeout nil)  ; Store timeout content to attach to next test
        (i 0))

    (while (< i (length lines))
      (let ((line (nth i lines)))
        (cond
         ;; Test line with inline status - this is the main test result line
         ;; Match any path ending in .py, not just those starting with "tests/"
         ((string-match "^\\([^[:space:]]+\\.py\\)::\\([^ ]+\\)\\s-+\\(PASSED\\|FAILED\\|SKIPPED\\|ERROR\\)\\s-*\\(\\[.*?%\\]\\)?" line)
          (let ((file (match-string 1 line))
                (test-name (match-string 2 line))
                (status (match-string 3 line))
                (duration (match-string 4 line)))
            ;; Track current test for Timeout section association
            (setq current-test (concat file "::" test-name))
            (push (make-pytest-mode-result
                   :name (concat file "::" test-name)
                   :status status
                   :duration (or duration "")
                   :output ""
                   :error pending-timeout  ; Attach pending timeout if it exists
                   :stdout nil
                   :stderr nil)
                  results)
            ;; Clear pending timeout after attaching
            (setq pending-timeout nil)))

         ;; Short test summary format: FAILED path/file.py::test - reason
         ;; Match any path ending in .py::test, not just those starting with "tests/"
         ((string-match "^\\(FAILED\\|PASSED\\|SKIPPED\\|ERROR\\)\\s-+\\([^[:space:]]+\\.py::[^ ]+\\)\\(?:\\s-+-\\s-+\\(.*\\)\\)?$" line)
          (let* ((status (match-string 1 line))
                 (full-name (match-string 2 line))
                 (raw-reason (match-string 3 line)))
            ;; Track the most recent test for Timeout section association
            (setq current-test full-name)
            ;; Check if we already have this test
            (when full-name  ;; Only process if we have a valid test name
              (let ((existing (cl-find-if (lambda (test)
                                             (let ((test-name (pytest-mode-result-name test)))
                                               (and test-name full-name
                                                    (or (string= full-name test-name)
                                                        (string-suffix-p test-name full-name)
                                                        (string-suffix-p full-name test-name)))))
                                           results)))
                (if existing
                    ;; Update existing test
                    (progn
                      (when (< (length full-name) (length (pytest-mode-result-name existing)))
                        (setf (pytest-mode-result-name existing) full-name))
                      ;; Only update error if we don't already have one from FAILURES section
                      ;; Never override with truncated errors (ending with "...")
                      (when (and raw-reason
                                 (not (pytest-mode-result-error existing))
                                 (not (string-suffix-p "..." raw-reason)))
                        (setf (pytest-mode-result-error existing) raw-reason)))
                  ;; Add new test result only if we have a name and a non-truncated error
                  ;; Skip truncated errors entirely - we'll get the full ones from FAILURES section
                  (when (and full-name
                             (or (not raw-reason)  ; No reason given (might be in FAILURES section)
                                 (not (string-suffix-p "..." raw-reason))))  ; Non-truncated reason
                    (push (make-pytest-mode-result
                           :name full-name
                           :status status
                           :duration ""
                           :output ""
                           :error raw-reason  ; Could be nil, will be filled from FAILURES section
                           :stdout nil
                           :stderr nil)
                          results)))))))

         ;; Capture Timeout section
         ((and (not in-failure-section)
               (string-match "^\\++\\s-*Timeout\\s-*\\++$" line))
          (let ((timeout-content "")
                (start-pos (1- i)))
            (while (and (>= start-pos 0)
                        (let ((prev-line (nth start-pos lines)))
                          (and (not (string-match "^=+\\|^FAILED\\|^PASSED" prev-line))
                               (or (string-match "^\\s-+File \"\\|^\\s-+\\|^~+.*Stack of" prev-line)
                                   (string-empty-p prev-line)))))
              (setq start-pos (1- start-pos)))
            (setq start-pos (1+ start-pos))
            (while (< start-pos i)
              (setq timeout-content (concat timeout-content (nth start-pos lines) "\n"))
              (setq start-pos (1+ start-pos)))
            (when (not (string-empty-p (pytest-mode--safe-string-trim timeout-content)))
              (setq pending-timeout (concat "\n___TIMEOUT_SECTION___\n" (pytest-mode--safe-string-trim timeout-content))))))

         ;; Start of failure details section
         ((string-match "^=+ FAILURES =+" line)
          (setq in-failure-section t))

         ;; Start of errors section
         ((string-match "^=+ ERRORS =+" line)
          (setq in-failure-section t))

         ;; Individual failure/error section header
         ((and in-failure-section
               (or (string-match "^_+ \\(.*\\) _+$" line)
                   (string-match "^_+ ERROR collecting \\(tests/[^ ]+\\) _+$" line)))
          ;; Save previous failure if any
          (when (and current-failed-test (not (string-empty-p current-failure)))
            (catch 'found
              (dolist (test results)
                (when (and current-failed-test (pytest-mode-result-name test)
                           (string-suffix-p current-failed-test (pytest-mode-result-name test)))
                  (setf (pytest-mode-result-error test) (pytest-mode--safe-string-trim current-failure))
                  (throw 'found t)))))
          ;; Start new failure
          (setq current-failed-test (match-string 1 line))
          (setq current-failure "")
          ;; Create placeholder if test doesn't exist yet (only if we have a valid name)
          (when current-failed-test
            (unless (cl-find-if (lambda (test)
                                   (and current-failed-test (pytest-mode-result-name test)
                                        (string-suffix-p current-failed-test (pytest-mode-result-name test))))
                                 results)
              (push (make-pytest-mode-result
                     :name current-failed-test
                     :status "ERROR"
                     :duration ""
                     :output ""
                     :error nil
                     :stdout nil
                     :stderr nil)
                    results))))

         ;; Capture stdout section
         ((and in-failure-section (string-match "^-+ Captured stdout \\(call\\|setup\\|teardown\\) -+$" line))
          (setq current-failure (concat current-failure "\n___STDOUT_SECTION___\n"))
          (setq i (1+ i))
          (while (and (< i (length lines))
                      (not (string-match "^-+ Captured .* -+\\|^-+ .* -+$\\|^_+.*_+$\\|^=+" (nth i lines))))
            (setq current-failure (concat current-failure (nth i lines) "\n"))
            (setq i (1+ i)))
          (setq i (1- i)))

         ;; Capture stderr section
         ((and in-failure-section (string-match "^-+ Captured stderr \\(call\\|setup\\|teardown\\) -+$" line))
          (setq current-failure (concat current-failure "\n___STDERR_SECTION___\n"))
          (setq i (1+ i))
          (while (and (< i (length lines))
                      (not (string-match "^-+ Captured .* -+\\|^-+ .* -+$\\|^_+.*_+$\\|^=+" (nth i lines))))
            (setq current-failure (concat current-failure (nth i lines) "\n"))
            (setq i (1+ i)))
          (setq i (1- i)))

         ;; Capture log section (treat as stderr)
         ((and in-failure-section (string-match "^-+ Captured log \\(call\\|setup\\|teardown\\) -+$" line))
          (setq current-failure (concat current-failure "\n___STDERR_SECTION___\n"))
          (setq i (1+ i))
          (while (and (< i (length lines))
                      (not (string-match "^-+ Captured .* -+\\|^-+ .* -+$\\|^_+.*_+$\\|^=+" (nth i lines))))
            (setq current-failure (concat current-failure (nth i lines) "\n"))
            (setq i (1+ i)))
          (setq i (1- i)))

         ;; Capture failure traceback and error lines
         ((and in-failure-section current-failed-test
               (not (string-match "^_+.*_+$\\|^=+" line))
               (not (string-match "^-+ Captured .* \\(call\\|setup\\|teardown\\) -+$" line))
               (not (string-match "^\\++\\s-*Timeout\\s-*\\++$" line)))
          ;; Look for AssertionError message specifically
          ;; The line format is "E           AssertionError: message" (the > is part of the error traceback context)
          (when (string-match "^E[[:space:]]+\\(AssertionError:.*\\)$" line)
            ;; Extract just the assertion message
            (let ((error-msg (match-string 1 line)))
              ;; Find the test and update its error with just the assertion message
              (let ((test-found nil))
                (catch 'found
                  (dolist (test results)
                    (when (and current-failed-test (pytest-mode-result-name test)
                               (string-suffix-p current-failed-test (pytest-mode-result-name test)))
                      ;; Store just the assertion message, not the full traceback
                      (setf (pytest-mode-result-error test) error-msg)
                      (setq test-found t)
                      (throw 'found t))))
                ;; If test doesn't exist yet, create it with the error message
                (unless test-found
                  (push (make-pytest-mode-result
                         :name current-failed-test
                         :status "FAILED"
                         :duration ""
                         :output ""
                         :error error-msg
                         :stdout nil
                         :stderr nil)
                        results)))))
          (setq current-failure (concat current-failure line "\n")))

         ;; End of failures section
         ((string-match "^=+ .* failed.*=+$\\|^=+ .* passed.*=+$\\|^=+ short test summary info =+$\\|^=+ warnings summary =+$" line)
          ;; Save any remaining failure
          (when (and current-failed-test (not (string-empty-p current-failure)))
            (catch 'found
              (dolist (test results)
                (when (and current-failed-test (pytest-mode-result-name test)
                           (string-suffix-p current-failed-test (pytest-mode-result-name test)))
                  (setf (pytest-mode-result-error test) (pytest-mode--safe-string-trim current-failure))
                  (throw 'found t)))))
          (setq in-failure-section nil)
          (setq current-failed-test nil)
          (setq current-failure ""))))

      (setq i (1+ i)))

    ;; Save any remaining failure
    (when (and current-failed-test (not (string-empty-p current-failure)))
      (catch 'found
        (dolist (test results)
          (when (and current-failed-test (pytest-mode-result-name test)
                     (string-suffix-p current-failed-test (pytest-mode-result-name test)))
            (setf (pytest-mode-result-error test) (string-trim current-failure))
            (throw 'found t)))))

    ;; Parse warnings section
    (let ((warning-section-start nil)
          (warnings-map (make-hash-table :test 'equal)))
      ;; Find warnings section
      (dotimes (j (length lines))
        (when (string-match "^=+ warnings summary =+$" (nth j lines))
          (setq warning-section-start j)))

      ;; Parse warnings if section found
      (when warning-section-start
        (let ((j (1+ warning-section-start)))
          (while (and (< j (length lines))
                     (not (string-match "^=+" (nth j lines))))
            (let ((line (nth j lines)))
              (when (string-match "^\\(tests/[^:]+\\):\\([0-9]+\\)$" line)
                (let ((test-file (match-string 1 line))
                      (line-num (match-string 2 line))
                      (warning-text ""))
                  ;; Collect warning text
                  (setq j (1+ j))
                  (while (and (< j (length lines))
                             (not (string-match "^tests/\\|^=+\\|^-- Docs:" (nth j lines))))
                    (setq warning-text (concat warning-text (nth j lines) "\n"))
                    (setq j (1+ j)))
                  ;; Store warning for the test file
                  (puthash test-file
                          (concat (gethash test-file warnings-map "")
                                 (format "Line %s: %s\n" line-num (pytest-mode--safe-string-trim warning-text)))
                          warnings-map)
                  (setq j (1- j)))))
            (setq j (1+ j))))

        ;; Attach warnings to test results
        (dolist (result results)
          (let* ((test-name (pytest-mode-result-name result))
                 (test-file (when (and test-name
                                       (string-match "^\\([^:]+\\)" test-name))
                             (match-string 1 test-name))))
            (when (and test-file (gethash test-file warnings-map))
              (setf (pytest-mode-result-warnings result)
                    (pytest-mode--safe-string-trim (gethash test-file warnings-map))))))))

    (nreverse results)))

(defun pytest-mode--split-failure-details (error-text)
  "Split error text into traceback, stdout, stderr, and timeout sections.
Returns a plist with :traceback, :stdout, :stderr, and :timeout."
  (if (not error-text)
      (list :traceback "" :stdout "" :stderr "" :timeout "")
    (let ((traceback "")
          (stdout "")
          (stderr "")
          (timeout "")
          (parts (split-string error-text "\n___\\(STDOUT\\|STDERR\\|TIMEOUT\\)_SECTION___\n")))
    (when (>= (length parts) 1)
      (setq traceback (pytest-mode--safe-string-trim (nth 0 parts))))
    (when (>= (length parts) 2)
      (cond
       ((string-match-p "___STDOUT_SECTION___" error-text)
        (setq stdout (pytest-mode--safe-string-trim (nth 1 parts))))
       ((string-match-p "___TIMEOUT_SECTION___" error-text)
        (setq timeout (pytest-mode--safe-string-trim (nth 1 parts))))
       (t
        (setq stderr (pytest-mode--safe-string-trim (nth 1 parts))))))
    (when (>= (length parts) 3)
      (cond
       ((and stdout (not (string-empty-p stdout))
             (string-match-p "___TIMEOUT_SECTION___" error-text))
        (setq timeout (pytest-mode--safe-string-trim (nth 2 parts))))
       ((and stdout (not (string-empty-p stdout))
             (string-match-p "___STDERR_SECTION___" error-text))
        (setq stderr (pytest-mode--safe-string-trim (nth 2 parts))))
       ((and timeout (not (string-empty-p timeout))
             (string-match-p "___STDERR_SECTION___" error-text))
        (setq stderr (pytest-mode--safe-string-trim (nth 2 parts))))))
    (when (>= (length parts) 4)
      (setq stderr (pytest-mode--safe-string-trim (nth 3 parts))))

    ;; Extract Timeout from stdout if present
    (when (and stdout (not (string-empty-p stdout)))
      (let ((timeout-marker-regex "\\+\\{30,\\}\\s-*Timeout\\s-*\\+\\{30,\\}"))
        (when (string-match timeout-marker-regex stdout)
          (let* ((first-marker-start (match-beginning 0))
                 (first-marker-end (match-end 0))
                 (after-first-marker (substring stdout first-marker-end))
                 (second-marker-match (string-match timeout-marker-regex after-first-marker)))
            (if second-marker-match
                (let* ((second-marker-end (+ first-marker-end second-marker-match
                                            (- (match-end 0) (match-beginning 0))))
                       (before-timeout (substring stdout 0 first-marker-start))
                       (timeout-content (substring stdout first-marker-start second-marker-end))
                       (after-timeout (substring stdout second-marker-end)))
                  (setq stdout (pytest-mode--safe-string-trim (concat before-timeout "\n" after-timeout)))
                  (setq timeout (pytest-mode--safe-string-trim timeout-content)))
              (let ((before-timeout (substring stdout 0 first-marker-start))
                    (timeout-content (substring stdout first-marker-start)))
                (setq stdout (pytest-mode--safe-string-trim before-timeout))
                (setq timeout (pytest-mode--safe-string-trim timeout-content))))))))

    (list :traceback traceback :stdout stdout :stderr stderr :timeout timeout))))

;;; Test Result Rendering

(defun pytest-mode--render-magit-sections (output test-args)
  "Render test results using magit-section.
INPUT: output - Raw pytest output, test-args - Test arguments
OUTPUT: None (renders to current buffer)"
  (require 'magit-section)
  (let ((inhibit-read-only t)
        (results (pytest-mode--parse-output output))
        (passed-tests '())
        (failed-tests '())
        (skipped-tests '()))

    ;; Sort results by status and collect unique warnings
    (let ((warnings-map (make-hash-table :test 'equal)))
      (dolist (result results)
        (pcase (pytest-mode-result-status result)
          ("PASSED" (push result passed-tests))
          ("FAILED" (push result failed-tests))
          ("ERROR" (push result failed-tests))
          ("SKIPPED" (push result skipped-tests)))
        ;; Collect unique warnings
        (when (and (pytest-mode-result-warnings result)
                   (pytest-mode-result-name result))  ;; Ensure test has a name
          (let* ((test-file (when (string-match "^\\([^:]+\\)" (pytest-mode-result-name result))
                             (match-string 1 (pytest-mode-result-name result))))
                 (warning-text (pytest-mode-result-warnings result)))
            (when test-file
              (puthash (format "%s:%s" test-file warning-text)
                      (cons test-file warning-text)
                      warnings-map)))))

      (erase-buffer)
      (magit-section-mode)

      (magit-insert-section (root)
        ;; Header
        (insert (propertize (format "Test Results: %s\n\n" test-args)
                            'face 'magit-section-heading))

        ;; Summary
        (if (= (length results) 0)
            ;; No tests ran - show special message
            (insert (propertize "⚠️ No tests were executed - see raw output below for details\n\n"
                                'face 'warning))
          ;; Normal summary
          (progn
            (insert (format "Total: %d | " (length results)))
            (when passed-tests
              (insert (propertize (format "✓ Passed: %d " (length passed-tests))
                                  'face 'success)))
            (when failed-tests
              (insert (propertize (format "✗ Failed: %d " (length failed-tests))
                                  'face 'error)))
            (when skipped-tests
              (insert (propertize (format "⊘ Skipped: %d " (length skipped-tests))
                                  'face 'warning)))
            (when (> (hash-table-count warnings-map) 0)
              (insert (propertize (format "⚠ Warnings: %d " (hash-table-count warnings-map))
                                  'face 'warning)))
            (insert "\n\n")))

      ;; Failed tests section
      (when failed-tests
        (magit-insert-section (failed)
          (magit-insert-heading
            (propertize (format "❌ Failed Tests (%d)" (length failed-tests)) 'face 'error))
          (dolist (test (nreverse failed-tests))
            (magit-insert-section (test test)
              (magit-insert-heading
                (propertize (format "  %s"
                                    (pytest-mode-result-name test))
                            'face '(bold error)))

              ;; Show error details in subsections if available
              (when (pytest-mode-result-error test)
                (let ((failure-parts (pytest-mode--split-failure-details (pytest-mode-result-error test))))

                  ;; Traceback section
                  (when (and (plist-get failure-parts :traceback)
                             (not (string-empty-p (plist-get failure-parts :traceback))))
                    (magit-insert-section (traceback)
                      ;; Extract the AssertionError message if present
                      (let ((traceback-text (plist-get failure-parts :traceback))
                            (error-summary "Test failure"))
                        (when (string-match "E[[:space:]]+\\(AssertionError:.*\\)$" traceback-text)
                          (setq error-summary (match-string 1 traceback-text)))
                        (magit-insert-heading
                          (propertize (format "    🐛 %s" error-summary) 'face 'error)))
                      (insert (pytest-mode--indent-text
                               (pytest-mode--colorize-output
                                (plist-get failure-parts :traceback))
                               6))
                      (insert "\n")))

                  ;; Stdout section
                  (when (and (plist-get failure-parts :stdout)
                             (not (string-empty-p (plist-get failure-parts :stdout))))
                    (magit-insert-section (stdout)
                      (magit-insert-heading
                        (propertize "    📤 stdout" 'face 'warning))
                      (insert (pytest-mode--indent-text
                               (pytest-mode--colorize-output
                                (plist-get failure-parts :stdout))
                               6))
                      (insert "\n")))

                  ;; Stderr section
                  (when (and (plist-get failure-parts :stderr)
                             (not (string-empty-p (plist-get failure-parts :stderr))))
                    (magit-insert-section (stderr)
                      (magit-insert-heading
                        (propertize "    📢 stderr" 'face 'error))
                      (insert (pytest-mode--indent-text
                               (pytest-mode--colorize-output
                                (plist-get failure-parts :stderr))
                               6))
                      (insert "\n")))

                  ;; Timeout section
                  (when (and (plist-get failure-parts :timeout)
                             (not (string-empty-p (plist-get failure-parts :timeout))))
                    (magit-insert-section (timeout nil t)
                      (magit-insert-heading
                        (propertize "    ⏱️ timeout details" 'face 'shadow))
                      (insert (pytest-mode--indent-text
                               (pytest-mode--colorize-output
                                (plist-get failure-parts :timeout))
                               6))
                      (insert "\n")))))

              (insert "\n")))))

        ;; Warnings section (after failed tests)
        (when (> (hash-table-count warnings-map) 0)
          (magit-insert-section (warnings)
            (magit-insert-heading
              (propertize (format "⚠️ Warnings (%d)" (hash-table-count warnings-map)) 'face 'warning))
            (let ((displayed-warnings (make-hash-table :test 'equal)))
              (maphash (lambda (key value)
                        (let ((file (car value))
                              (warning (cdr value)))
                          (unless (gethash warning displayed-warnings)
                            (puthash warning t displayed-warnings)
                            (insert (propertize (format "  %s\n" file) 'face 'bold))
                            (insert (pytest-mode--indent-text
                                    (pytest-mode--colorize-output warning)
                                    4))
                            (insert "\n"))))
                      warnings-map))
            (insert "\n")))

      ;; Passed tests section (collapsed by default)
      (when passed-tests
        (magit-insert-section (passed)
          (magit-insert-heading
            (propertize (format "✅ Passed Tests (%d)" (length passed-tests)) 'face 'success))
          (dolist (test (nreverse passed-tests))
            (magit-insert-section (test test)
              (magit-insert-heading
                (propertize (format "  %s"
                                    (pytest-mode-result-name test))
                            'face '(bold success)))
              (when (pytest-mode-result-output test)
                (insert (pytest-mode--indent-text
                         (pytest-mode--colorize-output
                          (pytest-mode-result-output test))
                         4)))))))

      ;; Raw output section (collapsed by default unless no tests ran)
      (magit-insert-section (raw)
        (magit-insert-heading "📋 Raw Output")
        (insert (pytest-mode--colorize-output output)))))

    ;; Collapse specific sections after creation
    (if (= (length results) 0)
        ;; If no tests ran, expand raw output and show it
        (progn
          (goto-char (point-min))
          (when (search-forward "📋 Raw Output" nil t)
            (beginning-of-line)
            (when-let ((section (magit-section-at (point))))
              (magit-section-show section))))
      ;; Otherwise collapse as normal
      (pytest-mode--collapse-sections))))

(defun pytest-mode--collapse-sections ()
  "Collapse passed tests, raw output, and detail sections."
  (goto-char (point-min))
  (when (search-forward "✅ Passed Tests" nil t)
    (beginning-of-line)
    (when-let ((section (magit-section-at (point))))
      (magit-section-hide section)))
  (goto-char (point-min))
  (when (search-forward "📋 Raw Output" nil t)
    (beginning-of-line)
    (when-let ((section (magit-section-at (point))))
      (magit-section-hide section)))
  ;; Optionally collapse warnings section - keep expanded for now since it's important
  ;; (goto-char (point-min))
  ;; (when (search-forward "⚠️ Warnings" nil t)
  ;;   (beginning-of-line)
  ;;   (when-let ((section (magit-section-at (point))))
  ;;     (magit-section-hide section)))
  ;; Collapse stdout, stderr, timeout subsections
  (dolist (heading '("📤 stdout" "📢 stderr" "⏱️ timeout details"))
    (goto-char (point-min))
    (while (search-forward heading nil t)
      (beginning-of-line)
      (when-let ((section (magit-section-at (point))))
        (magit-section-hide section))
      (forward-line 1)))
  (goto-char (point-min)))

(defun pytest-mode--display-results (output test-args &optional project-root)
  "Display test results in output buffer.
INPUT: output - Raw test output, test-args - Test arguments, project-root - Optional project root
OUTPUT: None"
  ;; Use passed project-root or detect it
  (let* ((root (or project-root (pytest-mode--find-project-root)))
         (output-buffer (get-buffer-create (pytest-mode--get-output-buffer-name root))))
    (with-current-buffer output-buffer
      (let ((inhibit-read-only t))
        ;; Store for refresh
        (setq pytest-mode--last-output output)
        (setq pytest-mode--last-args test-args)
        ;; Clear and render
        (erase-buffer)
        (if (featurep 'magit-section)
            (progn
              (pytest-mode-results-mode)
              (pytest-mode--render-magit-sections output test-args))
          (progn
            (insert (format "Test Results: %s\n\n" test-args))
            (insert (pytest-mode--colorize-output output)))))
      ;; Navigate to top of buffer after rendering
      (goto-char (point-min)))
    ;; Display the buffer
    (display-buffer output-buffer '(display-buffer-reuse-window
                                    display-buffer-in-side-window
                                    (side . bottom)
                                    (window-height . 0.3)))
    ;; If visible, move point there too
    (when-let ((window (get-buffer-window output-buffer)))
      (set-window-point window (point-min)))))

(defun pytest-mode--refresh-results (&optional _ignore-auto _noconfirm)
  "Refresh the test results display."
  (when (and pytest-mode--last-output pytest-mode--last-args)
    (if (featurep 'magit-section)
        (pytest-mode--render-magit-sections pytest-mode--last-output pytest-mode--last-args)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "Test Results: %s\n\n" pytest-mode--last-args))
        (insert (pytest-mode--colorize-output pytest-mode--last-output))))))

;;; Results Mode

(define-derived-mode pytest-mode-results-mode special-mode "Pytest"
  "Major mode for displaying pytest test results."
  (setq truncate-lines t)
  (setq buffer-read-only t)
  (setq-local revert-buffer-function 'pytest-mode--refresh-results)
  (when (featurep 'magit-section)
    (setq-local magit-section-initial-visibility-alist
                '((root . show) (failed . show) (passed . hide) (raw . hide) (test . hide)
                  (traceback . show) (stdout . hide) (stderr . hide)))))

(defvar pytest-mode-results-mode-map
  (let ((map (make-sparse-keymap)))
    (when (featurep 'magit-section)
      (define-key map (kbd "TAB") 'magit-section-toggle)
      (define-key map (kbd "C-<tab>") 'magit-section-cycle)
      (define-key map [backtab] 'magit-section-cycle-global))
    (define-key map (kbd "g") 'pytest-mode--refresh-results)
    (define-key map (kbd "q") 'quit-window)
    map)
  "Keymap for pytest-mode-results-mode.")

;;; Test Detection

(defun pytest-mode--find-test-at-point ()
  "Find the test function or class at point.
Returns string like 'test_file.py::TestClass::test_method' or nil."
  (let* ((file-path (buffer-file-name))
         (test-path (when file-path
                      (file-relative-name file-path
                                          (pytest-mode--find-project-root)))))
    (when (and test-path
               (string-match-p "^tests?/" test-path))
      (cond
       ;; Try LSP first if available
       ((and (featurep 'lsp-mode) (bound-and-true-p lsp-mode) (lsp-workspaces))
        (let* ((symbols (lsp-request "textDocument/documentSymbol"
                                     `(:textDocument (:uri ,(lsp--buffer-uri)))))
               (position (lsp--cur-position))
               (test-name (pytest-mode--find-test-from-symbols symbols position test-path)))
          test-name))
       ;; Fallback to regex-based detection
       (t
        (pytest-mode--find-test-by-regex test-path))))))

(defun pytest-mode--find-test-from-symbols (symbols position path)
  "Find test from LSP symbols at POSITION in PATH.
Returns string like 'path::class::method' or nil."
  (catch 'found
    (dolist (symbol symbols)
      (let* ((range (gethash "range" symbol))
             (start (gethash "start" range))
             (end (gethash "end" range))
             (name (gethash "name" symbol))
             (kind (gethash "kind" symbol)))
        (when (and (>= (plist-get position :line) (gethash "line" start))
                   (<= (plist-get position :line) (gethash "line" end)))
          ;; Check if it's a test function or method
          (when (and (or (= kind 12) (= kind 6))  ;; Function or Method
                     (string-match-p "^test_" name))
            (throw 'found (concat path "::" name)))
          ;; Check children for nested symbols
          (let ((children (gethash "children" symbol)))
            (when children
              (let ((result (pytest-mode--find-test-from-symbols
                             children position (concat path "::" name))))
                (when result (throw 'found result))))))))))

(defun pytest-mode--find-test-by-regex (path)
  "Find test using regex patterns in current buffer for PATH.
Returns string like 'path::function' or just 'path'."
  (save-excursion
    (let ((test-name nil)
          (class-name nil))
      ;; Look backward for test function or class
      (when (re-search-backward
             "^\\(class\\|def\\)\\s-+\\(test_[A-Za-z0-9_]+\\|Test[A-Za-z0-9_]+\\)"
             nil t)
        (let ((type (match-string 1))
              (name (match-string 2)))
          (if (string= type "class")
              (setq class-name name)
            (setq test-name name))))
      ;; If we found a test function, check if it's inside a class
      (when (and test-name (not class-name))
        (save-excursion
          (when (re-search-backward "^class\\s-+\\(Test[A-Za-z0-9_]+\\)" nil t)
            (setq class-name (match-string 1)))))
      ;; Construct the full path
      (cond
       ((and class-name test-name)
        (concat path "::" class-name "::" test-name))
       (test-name
        (concat path "::" test-name))
       (class-name
        (concat path "::" class-name))
       (t path)))))

;;; Test Completion

(defun pytest-mode--collect-test-ids (file-path)
  "Collect all test node IDs from FILE-PATH by parsing the file directly.
This is much faster than running pytest --collect-only.
Returns list of test node ID strings like 'path/to/test.py::TestClass::test_method'."
  (let* ((project-root (pytest-mode--find-project-root))
         (relative-path (file-relative-name file-path project-root))
         (tests '())
         (current-class nil))
    (with-temp-buffer
      (insert-file-contents file-path)
      (goto-char (point-min))
      ;; Find all test classes and functions (including async def)
      (while (re-search-forward "^\\([ \t]*\\)\\(?:async \\)?\\(class\\|def\\)\\s-+\\(\\(?:Test\\|test_\\)[A-Za-z0-9_]*\\)" nil t)
        (let ((indent (match-string 1))
              (type (match-string 2))
              (name (match-string 3)))
          (cond
           ;; Top-level test class
           ((and (string= type "class") (string-prefix-p "Test" name) (string-empty-p indent))
            (setq current-class name))
           ;; Top-level test function
           ((and (string= type "def") (string-prefix-p "test_" name) (string-empty-p indent))
            (push (concat relative-path "::" name) tests)
            (setq current-class nil))
           ;; Test method inside a class (indented)
           ((and (string= type "def") (string-prefix-p "test_" name) current-class (not (string-empty-p indent)))
            (push (concat relative-path "::" current-class "::" name) tests))
           ;; Non-test top-level class resets context
           ((and (string= type "class") (string-empty-p indent))
            (setq current-class nil))))))
    (nreverse tests)))

(defun pytest-mode--get-test-completion-candidates ()
  "Get completion candidates for tests in current file.
Uses fast file parsing to extract test names without running pytest.
Returns list of test node ID strings or nil."
  (let ((file-path (buffer-file-name)))
    (when (and file-path
               (string-match-p "\\.py$" file-path)
               (string-match-p "^tests?/" (file-relative-name file-path (pytest-mode--find-project-root))))
      (condition-case err
          (pytest-mode--collect-test-ids file-path)
        (error
         (message "Error collecting test IDs: %s" (error-message-string err))
         nil)))))

(defun pytest-mode-collect-file-tests ()
  "Collect all test IDs from the current Python test file.
This is a user-facing command that shows the collected tests."
  (interactive)
  (let ((tests (pytest-mode--get-test-completion-candidates)))
    (if tests
        (message "Found %d tests:\n%s" (length tests) (string-join tests "\n"))
      (message "No tests found in current file"))))

(defun pytest-mode-enable-completion ()
  "Enable the built-in test completion for pytest-mode.
This sets up fast file-based completion for test node IDs."
  (setq pytest-mode-completion-function #'pytest-mode--get-test-completion-candidates)
  (message "pytest-mode completion enabled"))

;;; Test Execution

(defvar pytest-mode--current-process nil
  "Current pytest subprocess, if any.")

(defvar pytest-mode--progress-data nil
  "Current test progress data.
Tracks total tests, completed tests, and current test being run.")

(defvar pytest-mode--test-results nil
  "List of test results in order of completion.
Each element is (status percentage) where status is 'passed, 'failed, 'skipped, or 'error.")

(defun pytest-mode--create-colored-progress-bar (filled-blocks total-blocks)
  "Create a colored progress bar based on test results.
FILLED-BLOCKS is the number of blocks that should be filled.
TOTAL-BLOCKS is the total number of blocks in the bar."
  (let* ((results (reverse pytest-mode--test-results))
         (bar "")
         (blocks-per-test (when results (/ (float filled-blocks) (length results)))))

    (if (and results (> (length results) 0))
        ;; Create colored bar based on test results
        (let ((used-blocks 0))
          (dolist (result results)
            (when (< used-blocks filled-blocks)
              (let* ((status (car result))
                     ;; Use the same block character for all statuses
                     (block-char "█")
                     (face (cond
                           ((eq status 'passed) '(:foreground "green"))
                           ((eq status 'failed) '(:foreground "red"))
                           ((eq status 'skipped) '(:foreground "yellow"))
                           ((eq status 'error) '(:foreground "magenta"))
                           (t '(:foreground "gray")))))
                (setq bar (concat bar (propertize block-char 'face face)))
                (setq used-blocks (1+ used-blocks)))))
          ;; Fill remaining space
          (setq bar (concat bar (make-string (- total-blocks filled-blocks) ?░))))
      ;; Fallback to simple bar if no results yet
      (concat (make-string filled-blocks ?█)
              (make-string (- total-blocks filled-blocks) ?░)))
    bar))

(defun pytest-mode--update-progress-display (buffer-name test-name progress-percent &optional status)
  "Update the progress display in BUFFER-NAME with TEST-NAME, PROGRESS-PERCENT and STATUS."
  (when (and buffer-name (stringp buffer-name) progress-percent)
    ;; Track test results
    (when status
      (let ((status-sym (intern (downcase status))))
        (push (list status-sym progress-percent) pytest-mode--test-results)))

    (when-let ((buffer (get-buffer buffer-name)))
      (with-current-buffer buffer
        (let ((inhibit-read-only t)
              (original-point (point)))
          (save-excursion
            (goto-char (point-min))
            ;; Look for either the waiting message OR an existing progress bar
            (let ((found-progress nil))
              ;; First try to find waiting message
              (when (search-forward "⏳ Waiting for results..." nil t)
                (setq found-progress t)
                (beginning-of-line))
              ;; If not found, look for existing progress bar
              (unless found-progress
                (goto-char (point-min))
                (when (search-forward "⏳ Running tests:" nil t)
                  (setq found-progress t)
                  (beginning-of-line)))

              (when found-progress
                ;; Delete the current line
                (delete-region (point) (line-end-position))
                ;; Create colored progress bar
                (let* ((progress-int (string-to-number (replace-regexp-in-string "[^0-9]" "" progress-percent)))
                       (total-blocks 20)
                       (filled-blocks (/ progress-int 5))
                       (progress-bar (pytest-mode--create-colored-progress-bar
                                      filled-blocks total-blocks)))
                  (insert (format "⏳ Running tests: [%s] %d%%" progress-bar progress-int))
                  ;; Add test counts
                  (let ((passed (cl-count-if (lambda (r) (eq (car r) 'passed)) pytest-mode--test-results))
                        (failed (cl-count-if (lambda (r) (eq (car r) 'failed)) pytest-mode--test-results))
                        (skipped (cl-count-if (lambda (r) (eq (car r) 'skipped)) pytest-mode--test-results)))
                    (when (> (+ passed failed skipped) 0)
                      (insert " ")
                      (when (> passed 0)
                        (insert (propertize (format "✓%d " passed) 'face '(:foreground "green"))))
                      (when (> failed 0)
                        (insert (propertize (format "✗%d " failed) 'face '(:foreground "red"))))
                      (when (> skipped 0)
                        (insert (propertize (format "→%d " skipped) 'face '(:foreground "yellow"))))))
                  (when test-name
                    (insert (format " - %s" test-name)))))))
          ;; Force redisplay
          (when-let ((window (get-buffer-window buffer)))
            (set-window-point window original-point)))))))

(defun pytest-mode--parse-progress-line (line)
  "Parse a pytest progress LINE and return (test-name progress-percent status) or nil."
  ;; Match lines like: tests/test_file.py::test_name PASSED [ 20%]
  ;; or just: PASSED [ 20%] (for timeout tests)
  ;; Note: There can be multiple spaces in the brackets like [  9%] or [100%]
  (cond
   ;; Full format with test name and status
   ((string-match "\\([^ ]+\\) \\(PASSED\\|FAILED\\|SKIPPED\\|ERROR\\)\\s-+\\[[[:space:]]*\\([0-9]+\\)%\\]" line)
    (list (match-string 1 line)
          (match-string 3 line)
          (match-string 2 line)))  ; Return status as third element
   ;; Just status and percentage (timeout case)
   ((string-match "^\\s-*\\(PASSED\\|FAILED\\|SKIPPED\\|ERROR\\)\\s-+\\[[[:space:]]*\\([0-9]+\\)%\\]" line)
    (list nil
          (match-string 2 line)
          (match-string 1 line)))))

(defun pytest-mode-check-process ()
  "Check the status of the current pytest subprocess.
Shows information about the running process or indicates if none is running."
  (interactive)
  (if (and pytest-mode--current-process
           (process-live-p pytest-mode--current-process))
      (message "pytest process running: %s (status: %s)"
               (process-command pytest-mode--current-process)
               (process-status pytest-mode--current-process))
    (message "No pytest process currently running")))

(defun pytest-mode-kill-process ()
  "Kill the current pytest subprocess if it's running."
  (interactive)
  (if (and pytest-mode--current-process
           (process-live-p pytest-mode--current-process))
      (progn
        (kill-process pytest-mode--current-process)
        (message "Killed pytest process"))
    (message "No pytest process to kill")))

(defun pytest-mode--run-subprocess (test-args callback)
  "Execute pytest via subprocess with TEST-ARGS.
Calls CALLBACK with output when complete.
This is the default execution function."
  (let* ((project-root (pytest-mode--find-project-root))
         (default-directory project-root)
         (command (append pytest-mode-command
                         (unless (and test-args
                                     (string-match-p "\\(^\\| \\)-v\\($\\| \\)" test-args))
                           '("-v"))
                         (when test-args
                           (split-string test-args))))
         (process-buffer (generate-new-buffer " *pytest-subprocess*"))
         (output-buffer-name (pytest-mode--get-output-buffer-name project-root)))

    (message "Running: %s" (mapconcat #'identity command " "))

    (let ((process (apply #'start-process
                          "pytest"
                          process-buffer
                          (car command)
                          (cdr command))))

      ;; Track current process
      (setq pytest-mode--current-process process)

      ;; Set up process filter for live progress updates
      (set-process-filter
       process
       (lambda (_proc string)
         (condition-case err
             (progn
               ;; Accumulate output in process buffer
               (when (buffer-live-p process-buffer)
                 (with-current-buffer process-buffer
                   (goto-char (point-max))
                   (insert string)))
               ;; Parse for progress updates
               (when string
                 (dolist (line (split-string string "\n"))
                   (when (and line (not (string-empty-p line)))
                     (let ((progress-info (pytest-mode--parse-progress-line line)))
                       (when progress-info
                         (apply #'pytest-mode--update-progress-display
                                output-buffer-name progress-info)))))))
           (error
            (when pytest-mode-debug
              (message "Error in pytest process filter: %s" (error-message-string err)))))))

      (set-process-sentinel
       process
       (lambda (proc _event)
         (when (memq (process-status proc) '(exit signal))
           (let ((output (with-current-buffer (process-buffer proc)
                           (buffer-string))))
             (kill-buffer (process-buffer proc))
             (setq pytest-mode--current-process nil) ; Clear when done
             (funcall callback output test-args))))))))

(defun pytest-mode-run (test-args)
  "Run tests with TEST-ARGS.
Uses the function specified in `pytest-mode-run-function' for execution."
  (interactive
   (let* ((candidates (when (and pytest-mode-use-completion
                                 pytest-mode-completion-function)
                        (funcall pytest-mode-completion-function)))
          (default (or (pytest-mode--find-test-at-point)
                      pytest-mode-last-test-args
                      "")))
     (list (if candidates
               (completing-read "Test arguments: " candidates nil nil default)
             (read-string "Test arguments: " default)))))

  ;; Save for rerun
  (setq pytest-mode-last-test-args test-args)

  ;; Get project root in current buffer context
  (let ((project-root (pytest-mode--find-project-root)))
    ;; Reset test results for new run
    (setq pytest-mode--test-results nil)

    ;; Setup output buffer and show waiting message
    (let ((output-buffer (get-buffer-create (pytest-mode--get-output-buffer-name project-root))))
      (with-current-buffer output-buffer
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert (format "Running tests: %s\n\n" test-args))
          (insert "⏳ Waiting for results...")))
      (display-buffer output-buffer '(display-buffer-reuse-window
                                      display-buffer-in-side-window
                                      (side . bottom)
                                      (window-height . 0.3))))

    ;; Run before hook
    (run-hook-with-args 'pytest-mode-before-run-hook test-args)

    ;; Debug logging if enabled
    (when pytest-mode-debug
      (message "pytest-mode: Running tests")
      (message "  Args: %s" test-args)
      (message "  Project: %s" project-root)
      (message "  Directory: %s" default-directory)
      (message "  Function: %s" pytest-mode-run-function))

    ;; Execute using configured function
    (funcall pytest-mode-run-function
             test-args
             (lambda (output args)
               ;; Display results with captured project root
               (pytest-mode--display-results output args project-root)
               ;; Run after hook
               (run-hook-with-args 'pytest-mode-after-run-hook args output)))))

(defun pytest-mode-rerun-last ()
  "Rerun the last test that was executed."
  (interactive)
  (if pytest-mode-last-test-args
      (pytest-mode-run pytest-mode-last-test-args)
    (error "No previous test to rerun")))

(defun pytest-mode-run-at-point ()
  "Run test at point."
  (interactive)
  (let ((test-name (pytest-mode--find-test-at-point)))
    (if test-name
        (pytest-mode-run test-name)
      (error "No test found at point"))))

(defun pytest-mode-run-current-file ()
  "Run all tests in current file."
  (interactive)
  (let* ((file-path (buffer-file-name))
         (test-path (when file-path
                      (file-relative-name file-path
                                          (pytest-mode--find-project-root)))))
    (if (and test-path (string-match-p "^tests?/" test-path))
        (pytest-mode-run test-path)
      (error "Current file is not a test file"))))

(defun pytest-mode-run-in-project (project-dir test-args)
  "Run TEST-ARGS in PROJECT-DIR.
This allows running tests in a specific project directory,
useful when working with multiple projects."
  (interactive
   (list
    (if (and pytest-mode-use-projectile
             (featurep 'projectile)
             (fboundp 'projectile-completing-read))
        (projectile-completing-read
         "Project: "
         (projectile-relevant-known-projects))
      (read-directory-name "Project directory: "))
    (read-string "Test arguments: " pytest-mode-last-test-args)))

  (let ((default-directory project-dir))
    ;; Clear the cached root to force re-detection in new project
    (setq pytest-mode-project-root nil)
    (pytest-mode-run test-args)))

;;; Projectile Integration

(defun pytest-mode--projectile-switch-project-hook ()
  "Hook to clear project root cache when switching projectile projects."
  (when (and pytest-mode-use-projectile
             (featurep 'projectile))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (and (boundp 'pytest-mode) pytest-mode)
          (setq pytest-mode-project-root nil))))))

;; Add hook when projectile is available
(with-eval-after-load 'projectile
  (add-hook 'projectile-after-switch-project-hook
            #'pytest-mode--projectile-switch-project-hook))

;;; Minor Mode

(defvar pytest-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c t r") 'pytest-mode-rerun-last)
    (define-key map (kbd "C-c t t") 'pytest-mode-run)
    (define-key map (kbd "C-c t .") 'pytest-mode-run-at-point)
    (define-key map (kbd "C-c t f") 'pytest-mode-run-current-file)
    (define-key map (kbd "C-c t p") 'pytest-mode-run-in-project)
    (define-key map (kbd "C-c t c") 'pytest-mode-clear-project-root)
    map)
  "Keymap for pytest-mode.")

(define-minor-mode pytest-mode
  "Minor mode for running pytest tests."
  :lighter " Pytest"
  :keymap pytest-mode-map
  :group 'pytest-mode)

(provide 'pytest-mode)
;;; pytest-mode.el ends here
