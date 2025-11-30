"""Configuration and fixtures for pytest-mode tests."""
import subprocess
import tempfile
import textwrap
from pathlib import Path
from typing import Optional

import pytest


@pytest.fixture
def temp_test_file(tmp_path):
    """Create a temporary test file and return its path."""
    def _create_test_file(content: str, filename: str = "test_sample.py"):
        test_file = tmp_path / filename
        test_file.write_text(textwrap.dedent(content).strip())
        return test_file
    return _create_test_file


@pytest.fixture
def run_pytest(tmp_path):
    """Run pytest and capture its output."""
    def _run_pytest(test_file: Path, args: Optional[list] = None) -> str:
        if args is None:
            args = ["-vv", "--tb=short"]

        # Run pytest with unbuffered output
        cmd = ["python", "-u", "-m", "pytest"] + args + [str(test_file)]
        result = subprocess.run(
            cmd,
            cwd=str(test_file.parent),
            capture_output=True,
            text=True,
            timeout=30
        )

        # Combine stdout and stderr as pytest-mode does
        return result.stdout + result.stderr

    return _run_pytest


@pytest.fixture
def parse_pytest_output():
    """Parse pytest output to extract key sections."""
    def _parse(output: str) -> dict:
        lines = output.split('\n')
        sections = {
            'session_header': [],
            'test_results': [],
            'failures': [],
            'summary': [],
            'short_summary': []
        }

        current_section = None

        for line in lines:
            if '=' * 10 in line and 'test session starts' in line:
                current_section = 'session_header'
            elif line.startswith('tests/') and ('PASSED' in line or 'FAILED' in line or 'SKIPPED' in line):
                sections['test_results'].append(line)
            elif '=' * 10 in line and 'FAILURES' in line:
                current_section = 'failures'
            elif '=' * 10 in line and 'short test summary info' in line:
                current_section = 'short_summary'
            elif '=' * 10 in line and ('failed' in line or 'passed' in line):
                current_section = 'summary'
            elif current_section:
                sections[current_section].append(line)

        return sections

    return _parse