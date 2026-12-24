"""Balanced run order shared by the local and loopback performance comparisons."""

from itertools import permutations


def ordered(programs, index):
    if len(programs) not in (2, 3):
        raise ValueError("expected npm, vnpm and optionally a previous vnpm")
    start = index % len(programs)
    rotated = programs[start:] + programs[:start]
    if len(programs) == 3 and index // 3 % 2:
        rotated = [rotated[0], *reversed(rotated[1:])]
    return rotated


def check_order():
    for size in (2, 3):
        programs = list(range(size))
        expected = set(permutations(programs))
        for offset in (-1, 0, 1, 9):
            observed = [tuple(ordered(programs, i)) for i in range(offset, offset + len(expected))]
            if set(observed) != expected or programs != list(range(size)):
                raise AssertionError((size, offset, observed))
    if ordered(["npm", "vnpm"], 0) != ["npm", "vnpm"] or ordered(["npm", "vnpm"], -1) != ["vnpm", "npm"]:
        raise AssertionError("two-way benchmark order changed")
