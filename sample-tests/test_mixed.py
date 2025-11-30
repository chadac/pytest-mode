"""Mixed test results including pass, fail, skip, and errors."""
import pytest
import sys


def test_pass_1():
    """First passing test."""
    assert 1 + 1 == 2


def test_pass_2():
    """Second passing test."""
    assert "hello".upper() == "HELLO"


def test_fail_1():
    """First failing test."""
    assert 1 == 2, "Math doesn't work that way"


def test_fail_2():
    """Second failing test."""
    x = [1, 2, 3]
    assert 4 in x, f"4 is not in the list {x}"


@pytest.mark.skip(reason="Not implemented yet")
def test_skip_1():
    """Skipped test."""
    assert False


@pytest.mark.skipif(sys.version_info < (3, 12), reason="Requires Python 3.12+")
def test_skip_2():
    """Conditionally skipped test."""
    assert True


def test_with_output():
    """Test that produces stdout and stderr."""
    print("This goes to stdout")
    print("Error message", file=sys.stderr)
    assert False, "Test failed after output"


def test_error():
    """Test that raises an unexpected error."""
    raise RuntimeError("Unexpected error occurred")
