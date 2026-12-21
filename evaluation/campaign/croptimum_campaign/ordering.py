"""Deterministic counterbalanced arm ordering (Williams design)."""

from __future__ import annotations

import random


def williams_rows(n: int) -> list[list[int]]:
    """Rows of a Williams design: each arm appears in every position equally
    often and, for even n, follows every other arm equally often. For odd n the
    square is doubled with reversed rows to achieve the same balance."""
    if n < 1:
        raise ValueError("n must be positive")
    first = [0]
    low, high = 1, n - 1
    while len(first) < n:
        first.append(low)
        low += 1
        if len(first) < n:
            first.append(high)
            high -= 1
    rows = [[(x + i) % n for x in first] for i in range(n)]
    if n % 2:
        rows += [list(reversed(row)) for row in rows]
    return rows


def arm_order(arms: list[str], seed: int | str, block_index: int) -> list[str]:
    """Order of arms for one block (device, scenario, trace, repetition).

    The arm labels are shuffled once by the seed so the design is not tied to
    the order they were listed; the block index then selects a design row.
    Identical (arms, seed, block_index) always give the same answer.
    """
    labelled = list(arms)
    random.Random(f"{seed}:labels").shuffle(labelled)
    rows = williams_rows(len(labelled))
    row = rows[block_index % len(rows)]
    return [labelled[i] for i in row]
