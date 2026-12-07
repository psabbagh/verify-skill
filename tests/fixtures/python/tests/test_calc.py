import pytest

from calc import add, divide


def test_adds_two_numbers():
    assert add(2, 3) == 5


def test_adds_negative_numbers():
    assert add(-2, -3) == -5


def test_divides():
    assert divide(10, 4) == 2.5


def test_refuses_to_divide_by_zero():
    with pytest.raises(ValueError):
        divide(1, 0)
