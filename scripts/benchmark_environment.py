"""Compare npm and vnpm with large lifecycle environments or colliding package fields."""

from benchmark import main, measure_tasks
from check_environment_scale import verify, workloads


def measure(base, raw, samples, previous=None):
    cases = workloads()
    tasks = [(name, False) for name in cases]
    measure_tasks(base, raw, samples, previous, cases, tasks, compare=verify)


if __name__ == "__main__":
    main(measure, __doc__)
