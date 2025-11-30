"""Parametrized tests to check multiple test result handling."""
import pytest


@pytest.mark.parametrize("n", [0, 1, 2, 3, 4])
def test_param_mixed(n):
    """Parametrized test with mixed pass/fail results."""
    if n < 3:
        assert False, f"Test {n}: This should fail"
    else:
        assert True, f"Test {n}: This should pass"


@pytest.mark.parametrize("value", ["short", "medium length message", "this is a very long message that will be truncated"])
def test_param_messages(value):
    """Test different message lengths."""
    assert False, f"Failed with: {value}"