# Performance of the Starlark code

The versions, the specifiers and the markers are usually handled for every
requirement, for every target platform and for every Python version of a
project, so this code is executed many times in the loading and analysis
phases. This directory has the tools to ensure that it stays fast.

It is a separate Bazel module, because the tools need Python and the library
itself does not. Run the commands below in this directory.

The measured workloads are in `workloads.bzl`. The marker and version
workloads have the same names and inputs as the ones in `tests/perf` of
[rules_python](https://github.com/bazel-contrib/rules_python), where these
tools come from, so that the results can be compared.

The `resolver_*` workloads are the `TimeResolverSuite` and
`TimePubGrubSuite` benchmarks of `benchmarks/resolver.py` of `packaging`.
`resolver_loop` filters a list of versions with specifier sets and
`resolver_pubgrub` runs the PubGrub solver of `pubgrub.bzl` on a catalogue
that makes it recover from several bad choices. The solver is a port of
`benchmarks/_pubgrub.py` of `packaging` built directly on
`pypackaging.ranges`, so it exercises `specifiers.set_to_range` and the
`ranges` set operations (`intersection`, `union`, `complement`, `relation`,
`is_subset`, `is_disjoint`, `contains`, and `singleton`) end to end.

## Counting the steps

Bazel cannot count how many steps the Starlark interpreter executes. However,
the `.bzl` files that only have pure functions are almost valid Python, so
`starlark_shim.py` executes them with CPython and counts the executed lines of
the `.bzl` files, which we call _steps_.

The number of steps does not depend on the machine and it changes when the
amount of work that the code does changes. It only slightly depends on the
Python version, hence the test below has a tolerance of 5%.

The shim is not a Starlark interpreter, it only supports what the measured
files need. If you start using something that is not supported, extend the
shim.

Print the number of steps that the workloads take:

```shell
bazel run //:benchmark
```

Only run the workloads that have `version` in the name:

```shell
bazel run //:benchmark -- version
```

The same works without Bazel, which is handy when iterating on the code:

```shell
python3 benchmark.py version
```

`//:steps_test` fails if the number of steps of a workload changes by more
than the tolerance. If the code got slower, then either fix the code or, if
the extra work is necessary, update the numbers in `steps_test.py`. If the
code got faster, then update the numbers, so that it stays that way. In both
cases update the results below.

## Measuring with Bazel

The steps are a proxy, so there is also a benchmark that measures the
workloads with Bazel itself:

```shell
bazel run //:bazel_benchmark
```

It builds `//:bazel_benchmark_analysis`, which executes the workload that is
selected with `--//:workload` for `--//:iterations` times during the analysis.
Starlark does not have a clock, so the time of a single iteration is the
difference of the wall time of 2 builds divided by the difference of the
iterations. This takes a long time and the results depend on the machine,
hence it is not a test.

If you run Bazel with startup options, pass the same ones to the benchmark,
otherwise the Bazel server restarts for every build:

```shell
bazel --host_jvm_args=-Xmx2g run //:bazel_benchmark -- \
    --bazel="bazel --host_jvm_args=-Xmx2g"
```

The same target can be used to profile the code with `--starlark_cpu_profile`,
see https://bazel.build/rules/performance#performance-profiling:

```shell
bazel build //:bazel_benchmark_analysis \
    --//:workload=evaluate_long \
    --//:iterations=10000 \
    --starlark_cpu_profile=/tmp/profile.gz
```

## Results

The time is of Bazel 8.5.0 on a laptop, only the ratios are meaningful.

| Workload                     |  Steps | Bazel, µs |
| ---------------------------- | -----: | --------: |
| `evaluate_long`              |   2046 |     288.5 |
| `evaluate_long_parsed`       |    658 |      87.8 |
| `evaluate_long_prepared`     |    636 |      82.2 |
| `evaluate_partial`           |    312 |      49.5 |
| `evaluate_string`            |    124 |      19.0 |
| `evaluate_two_strings`       |    255 |      37.3 |
| `evaluate_version`           |    214 |      38.3 |
| `evaluate_version_parsed`    |    119 |      20.6 |
| `evaluate_version_prepared`  |     98 |      16.3 |
| `parse_long`                 |   1389 |     215.6 |
| `ranges_combine`             |     55 |       9.3 |
| `ranges_contains`            |    109 |      23.4 |
| `ranges_is_subset`           |     37 |       5.2 |
| `requirement_parse`          |    369 |      68.4 |
| `resolver_loop`              |   6661 |    1276.2 |
| `resolver_pubgrub`           | 112547 |   18971.8 |
| `specifier_set_contains`     |     66 |      11.7 |
| `specifier_set_parse`        |    147 |      26.2 |
| `specifier_set_to_range`     |    178 |      23.3 |
| `tags_get_supported`         |   1227 |     186.0 |
| `version_is_compatible`      |     29 |       6.3 |
| `version_is_eq_prefix`       |     24 |       5.7 |
| `version_is_ge`              |     21 |       4.2 |
| `version_is_lt`              |     24 |       4.0 |
| `version_normalize`          |     46 |       9.2 |
| `version_parse_all_segments` |    201 |      42.6 |
| `version_parse_invalid`      |     20 |       4.0 |
| `version_parse_pre_release`  |     96 |      17.9 |
| `version_parse_release`      |     30 |       5.5 |
| `wheel_filename_parse`       |    190 |      40.3 |
