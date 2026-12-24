"""Compare warm shell completion with the pinned npm and optionally a previous vnpm."""

from benchmark import main, measure_tasks
from check_completion import benchmark_cases


def measure(base, raw, samples, previous=None):
    cases = benchmark_cases()
    tasks = [(name, False) for name in cases]
    measure_tasks(base, raw, samples, previous, cases, tasks)


if __name__ == "__main__":
    main(measure, __doc__)
