# pytest-mode

Generic pytest integration for Emacs with rich test result rendering.

## Features

- **Rich Test Result Display**: Uses `magit-section` for expandable/collapsible test results
- **Live Progress Updates**: Real-time colored progress bar during test execution
- **Smart Test Detection**: LSP-aware and regex-based test detection at point
- **Extensible Architecture**: Customizable execution via hooks and function overrides
- **Detailed Error Reporting**: Organized display of tracebacks, stdout, stderr, and timeout information
- **Project-Aware**: Automatic project root detection with Projectile integration
- **Fast Completion**: Built-in test name completion using file parsing

## Installation

### Manual Installation

1. Clone this repository:
   ```bash
   git clone https://github.com/chadac/pytest-mode.git
   ```

2. Add to your Emacs configuration:
   ```elisp
   (add-to-list 'load-path "/path/to/pytest-mode")
   (require 'pytest-mode)
   ```

### Using use-package

```elisp
(use-package pytest-mode
  :vc (:url "https://github.com/chadac/pytest-mode.git")
  :hook (python-mode . pytest-mode)
  :config
  ;; Optional: Enable built-in test completion
  (pytest-mode-enable-completion))
```

## Requirements

- Emacs 27.1 or later
- `magit-section` (optional, for rich display)
- `lsp-mode` (optional, for LSP-aware test detection)
- `projectile` (optional, for project detection)
- `pytest` installed in your Python environment

## Usage

### Key Bindings

When `pytest-mode` is enabled:

- `C-c t t` - Run tests (with completion if enabled)
- `C-c t .` - Run test at point
- `C-c t f` - Run all tests in current file
- `C-c t r` - Rerun last test
- `C-c t p` - Run tests in a specific project
- `C-c t c` - Clear cached project root

### Running Tests

#### Run test at point:
```elisp
M-x pytest-mode-run-at-point
```

#### Run specific test:
```elisp
M-x pytest-mode-run
```

#### Run all tests in file:
```elisp
M-x pytest-mode-run-current-file
```

### Results Buffer

The test results buffer displays:

- **Test Summary**: Overview with pass/fail counts and warnings
- **Failed Tests**: Expandable sections with detailed error information
  - Traceback with syntax highlighting
  - Captured stdout (collapsible)
  - Captured stderr (collapsible)
  - Timeout details (collapsible)
- **Passed Tests**: Collapsible list of successful tests
- **Raw Output**: Complete pytest output (collapsible)

#### Navigation

- `TAB` - Toggle section at point
- `C-TAB` - Cycle section visibility
- `S-TAB` - Cycle all sections
- `g` - Refresh display
- `q` - Quit window

## Configuration

### Basic Options

```elisp
;; Customize pytest command (default: '("pytest"))
(setq pytest-mode-command '("uv" "run" "pytest"))

;; Default arguments (default: '("-v"))
(setq pytest-mode-default-args '("-v" "--tb=short"))

;; Project-specific buffers (default: t)
(setq pytest-mode-project-specific-buffers t)

;; Enable debug output (default: nil)
(setq pytest-mode-debug t)
```

### Per-Project Configuration

Use `.dir-locals.el` for project-specific settings:

```elisp
((python-mode . ((pytest-mode-command . ("poetry" "run" "pytest"))
                 (pytest-mode-default-args . ("-v" "-x")))))
```

### Custom Test Execution

Override test execution for custom needs (e.g., server-based execution):

```elisp
(defun my-custom-pytest-runner (test-args callback)
  "Run tests via custom method."
  ;; Your custom execution logic here
  ;; Call CALLBACK with output when complete
  (funcall callback output test-args))

(setq pytest-mode-run-function #'my-custom-pytest-runner)
```

## Development

### Running Tests

This project includes a test suite to verify output parsing:

```bash
# Install dependencies
uv sync

# Run tests
uv run pytest

# Run specific test
uv run pytest tests/test_output_parsing.py
```

### Sample Tests

The `sample-tests/` directory contains example test files you can use to verify pytest-mode functionality:

```bash
cd sample-tests
uv run pytest test_simple.py -v
```

## Architecture

pytest-mode is designed to be extensible:

1. **Execution Layer**: Pluggable test execution via `pytest-mode-run-function`
2. **Parsing Layer**: Robust output parser handles various pytest formats
3. **Rendering Layer**: Rich magit-section-based display
4. **Detection Layer**: Multiple strategies for finding tests (LSP, regex, file parsing)

This separation allows projects with custom execution needs to override just the execution while reusing parsing and display logic.

## License

MIT License - see [LICENSE](LICENSE) file for details.

## Contributing

Contributions are welcome! Please feel free to submit issues or pull requests.
