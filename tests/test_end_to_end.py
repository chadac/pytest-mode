"""End-to-end tests for pytest-mode buffer generation."""
import subprocess
import tempfile
from pathlib import Path
import pytest


def run_emacs_parser(pytest_output: str) -> str:
    """Run the Emacs batch parser and return the generated buffer content."""
    with tempfile.NamedTemporaryFile(mode='w', suffix='.txt', delete=False) as input_file:
        input_file.write(pytest_output)
        input_file.flush()

        try:
            # Run emacs batch parser
            result = subprocess.run(
                [
                    'emacs', '-batch',
                    '-l', str(Path(__file__).parent / 'batch-parse-no-raw.el'),
                    '--eval', f'(batch-parse-pytest-output-no-raw "{input_file.name}")'
                ],
                capture_output=True,
                text=True,
                timeout=10
            )

            # The batch script prints the buffer to stdout
            return result.stdout.strip()
        finally:
            Path(input_file.name).unlink()


def run_pytest_on_file(test_file: Path, args: str = "-vv --tb=short") -> str:
    """Run pytest on a test file and return the output."""
    # Run from tests directory where uv environment is set up
    tests_dir = Path(__file__).parent
    # Get relative path from tests dir to test file
    rel_test_file = test_file.relative_to(tests_dir.parent)

    result = subprocess.run(
        f"uv run python -u -m pytest {args} ../{rel_test_file}",
        shell=True,
        capture_output=True,
        text=True,
        cwd=str(tests_dir)  # Run from tests directory with uv environment
    )
    return result.stdout + result.stderr


@pytest.fixture
def sample_test_dir():
    """Return the sample-tests directory."""
    return Path(__file__).parent.parent / "sample-tests"


def test_simple_tests(sample_test_dir, snapshot):
    """Test parsing of simple pass/fail tests."""
    test_file = sample_test_dir / "test_simple.py"
    pytest_output = run_pytest_on_file(test_file)
    parsed_buffer = run_emacs_parser(pytest_output)

    # Just use snapshot - it will capture the exact output
    assert parsed_buffer == snapshot


def test_parametrized_tests(sample_test_dir, snapshot):
    """Test parsing of parametrized tests."""
    test_file = sample_test_dir / "test_parametrized.py"
    pytest_output = run_pytest_on_file(test_file)
    parsed_buffer = run_emacs_parser(pytest_output)

    assert parsed_buffer == snapshot


def test_mixed_results(sample_test_dir, snapshot):
    """Test parsing of mixed pass/fail/skip/error results."""
    test_file = sample_test_dir / "test_mixed.py"
    pytest_output = run_pytest_on_file(test_file)
    parsed_buffer = run_emacs_parser(pytest_output)

    assert parsed_buffer == snapshot


def test_verbosity_v(sample_test_dir, snapshot):
    """Test parsing with -v verbosity."""
    test_file = sample_test_dir / "test_simple.py"
    pytest_output = run_pytest_on_file(test_file, "-v --tb=short")
    parsed_buffer = run_emacs_parser(pytest_output)
    assert parsed_buffer == snapshot


def test_verbosity_vv(sample_test_dir, snapshot):
    """Test parsing with -vv verbosity."""
    test_file = sample_test_dir / "test_simple.py"
    pytest_output = run_pytest_on_file(test_file, "-vv --tb=short")
    parsed_buffer = run_emacs_parser(pytest_output)
    assert parsed_buffer == snapshot


def test_verbosity_quiet(sample_test_dir, snapshot):
    """Test parsing with no verbosity flags."""
    test_file = sample_test_dir / "test_simple.py"
    pytest_output = run_pytest_on_file(test_file, "--tb=short")
    parsed_buffer = run_emacs_parser(pytest_output)
    assert parsed_buffer == snapshot