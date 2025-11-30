"""Simple test cases to verify pytest-mode parsing."""

def test_pass():
    """A test that passes."""
    assert True


def test_fail():
    """A test that fails with a simple message."""
    assert False, "This test should fail"


def test_fail_long_message():
    """A test that fails with a long message that will be truncated in summary."""
    assert False, "This is a very long assertion message that will definitely be truncated in the short test summary info section but should be available in full in the FAILURES section"