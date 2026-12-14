"""Tests for ranges.bzl and specifiers.to_range.

The conformance tests compare the ranges with `packaging`, see
`test_packaging_conformance.bzl`.
"""

load("@rules_testing//lib:util.bzl", "util")

# buildifier: disable=bzl-visibility
load("//pypackaging/private/ranges:ranges.bzl", "ranges")

# buildifier: disable=bzl-visibility
load("//pypackaging/private/specifiers:specifiers.bzl", "specifiers")

# buildifier: disable=bzl-visibility
load("//pypackaging/private/version:version.bzl", "version")
load(":test_helpers.bzl", "expect_failure_test", "unit_test_suite")

def _to_range(spec):
    return specifiers.set_to_range(specifiers.parse_set(spec))

def _test_to_range_impl(env, _target):
    # A release and its local versions, but not its post-releases.
    got = _to_range("==3.13")
    for v, want in [
        ("3.12.9", False),
        ("3.13rc1", False),
        ("3.13", True),
        ("3.13.0+local", True),
        ("3.13.post1", False),
    ]:
        env.expect.where(version = v).that_bool(ranges.contains(got, v)).equals(want)

    # A set is the intersection of its specifiers, and the empty set matches
    # every version.
    env.expect.that_bool(
        _to_range(">=3.9,<3.13") == ranges.intersection(_to_range(">=3.9"), _to_range("<3.13")),
    ).equals(True)
    env.expect.that_bool(_to_range("") == ranges.full()).equals(True)

    # Specifier structs that were not created by parse.
    spec = struct(operator = ">=", version = "3.13")
    env.expect.that_bool(specifiers.to_range(spec) == _to_range(">=3.13")).equals(True)

def _test_contains_impl(env, _target):
    env.expect.that_bool(ranges.contains(ranges.full(), version.parse("1.0"))).equals(True)
    env.expect.that_bool(ranges.contains(ranges.empty(), "1.0")).equals(False)

    supported = ranges.union(_to_range("<3.10"), _to_range(">=3.12,<3.14"))
    for v, want in [
        ("3.9", True),
        ("3.10", False),
        ("3.12", True),
        ("3.14.dev0", False),
    ]:
        env.expect.where(version = v).that_bool(ranges.contains(supported, v)).equals(want)
    env.expect.that_collection(
        ranges.filter(supported, ["3.9", "3.11", "not a version", version.parse("3.13")]),
    ).contains_exactly(["3.9", version.parse("3.13")]).in_order()

def _test_single_representation_impl(env, _target):
    # The same set of versions always has the same range.
    for spec, other in [
        ("<3.13.0rc1", ">=3.13.0rc1"),
        ("==3.13", "!=3.13"),
        ("==3.13.*", "!=3.13.*"),
    ]:
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.union(_to_range(spec), _to_range(other)) == ranges.full(),
        ).equals(True)
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.is_empty(ranges.intersection(_to_range(spec), _to_range(other))),
        ).equals(True)
        env.expect.where(spec = spec).that_bool(
            ranges.complement(_to_range(spec)) == _to_range(other),
        ).equals(True)

    for spec, other, want in [
        ("<3.13", "<3.13.0", True),
        ("==3", "==3.0.0", True),
        # `~=` does not match the pre-releases of `3.13.0`.
        ("~=3.13.0", "==3.13.*", False),
        # The bounds next to a version are that version.
        ("==0.*", "<1", True),
        ("<3.13", "<3.13.dev0", True),
        ("==3.13.*", ">=3.13.dev0,<3.14", True),
        ("<3.13.post1", "<3.13.post1.dev0", True),
        (">3.13a1", ">=3.13a2.dev0", True),
        (">3.13.post0", ">=3.13.post1.dev0", True),
        (">3.13.dev0", ">=3.13.dev1", True),
        # No version is below `0.dev0`.
        (">=0.dev0", "", True),
        ("==0.dev0", "<0.dev1", True),
        ("<=0.dev0", "<0.dev1", True),
        (">0.dev0", ">=0.dev1", True),
        ("!=0.dev0", ">=0.dev1", True),
    ]:
        env.expect.where(spec = spec, other = other).that_bool(
            _to_range(spec) == _to_range(other),
        ).equals(want)

    for spec in ["<0", "<0.dev0", ">=2,<1"]:
        env.expect.where(spec = spec).that_bool(_to_range(spec) == ranges.empty()).equals(True)

    env.expect.that_bool(
        ranges.union(_to_range("<=3.13"), _to_range(">=3.13.post0.dev0")) == ranges.full(),
    ).equals(True)

    compatible = ranges.intersection(_to_range(">=3.13.0"), _to_range("==3.13.*"))
    env.expect.that_bool(_to_range("~=3.13.0") == compatible).equals(True)

    # Neither `<=3.13` nor `>3.13` matches the post-releases of `3.13`.
    env.expect.that_bool(ranges.complement(_to_range(">3.13")) == _to_range("<=3.13")).equals(False)

    env.expect.that_bool(ranges.complement(ranges.full()) == ranges.empty()).equals(True)
    env.expect.that_bool(ranges.complement(ranges.empty()) == ranges.full()).equals(True)

    # Ranges are hashable.
    cache = {_to_range(">=3.9,<3.13"): "supported"}
    env.expect.that_str(cache[ranges.intersection(_to_range("<3.13"), _to_range(">=3.9"))]).equals("supported")

def _test_singleton_impl(env, _target):
    got = ranges.singleton("3.13")
    env.expect.that_bool(ranges.contains(got, "3.13.0")).equals(True)

    # Unlike `==3.13`, without the local versions.
    env.expect.that_bool(ranges.contains(got, "3.13+local")).equals(False)
    env.expect.that_bool(ranges.is_subset(got, _to_range("==3.13"))).equals(True)
    env.expect.that_bool(ranges.singleton("3.13+local") == _to_range("==3.13+local")).equals(True)
    env.expect.that_bool(ranges.singleton(version.parse("3.13")) == got).equals(True)

def _test_relations_impl(env, _target):
    for spec, other, want in [
        ("<3.13", "<3.13.0rc1", True),
        ("<3.13.0rc1", "<3.13", False),
        ("==3.13", "<=3.13", True),
        ("==3.13", "==3.13.*", True),
        ("==3.13.0+local", "==3.13", True),
        (">3.13", ">=3.13", True),
        (">=3.13", ">3.13", False),
        ("~=3.13.0", "==3.13.*", True),
        ("<1", "==0.*", True),
        ("<0", "==3.13", True),
    ]:
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.is_subset(_to_range(spec), _to_range(other)),
        ).equals(want)
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.is_superset(_to_range(other), _to_range(spec)),
        ).equals(want)

    for spec, other, want in [
        ("<3.13", ">=3.13", True),
        ("<=3.13", ">3.13", True),
        # `>3.13` starts above all the post-releases of `3.13`.
        ("<=3.13.post1", ">3.13", True),
        ("<=3.13.0.1", ">3.13", False),
        ("==3.13.*", "~=3.13.0", False),
    ]:
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.is_disjoint(_to_range(spec), _to_range(other)),
        ).equals(want)

    env.expect.that_bool(ranges.is_subset(ranges.empty(), _to_range("==3.13"))).equals(True)
    env.expect.that_bool(ranges.is_subset(_to_range("==3.13"), ranges.full())).equals(True)
    env.expect.that_bool(ranges.is_empty(_to_range(">=3.13,<3.13"))).equals(True)
    env.expect.that_bool(ranges.is_empty(_to_range("==3.13"))).equals(False)

def _test_relation_impl(env, _target):
    relation = ranges.RangeRelation
    for spec, other, want in [
        (">=1,<3", ">=2,<4", relation.OVERLAPPING),
        (">=2,<3", ">=1,<4", relation.SUBSET),
        ("<1", ">=1", relation.DISJOINT),
        (">=2,<1", ">=1", relation.EMPTY),
        # A segment that spans the gap between two segments of `other`.
        (">=1,<4", "!=2.*", relation.OVERLAPPING),
        ("==1.*", "!=2.*", relation.SUBSET),
        ("==2.*", "!=2.*", relation.DISJOINT),
    ]:
        got = ranges.relation(_to_range(spec), _to_range(other))
        env.expect.where(spec = spec, other = other).that_str(got.name).equals(want.name)
        env.expect.where(spec = spec, other = other).that_bool(got.is_subset).equals(
            ranges.is_subset(_to_range(spec), _to_range(other)),
        )
        env.expect.where(spec = spec, other = other).that_bool(got.is_disjoint).equals(
            ranges.is_disjoint(_to_range(spec), _to_range(other)),
        )

def _test_from_bounds_impl(env, _target):
    # Only the order of the versions, without the exclusions of `>` and `<=`.
    window = ranges.from_bounds("1.0", "2.0", include_lower = False)
    for v, want in [
        ("1.0", False),
        ("1.0+local", True),
        ("1.0.post1", True),
        ("2.0", True),
        ("2.0+local", False),
    ]:
        env.expect.where(version = v).that_bool(ranges.contains(window, v)).equals(want)
    env.expect.that_bool(ranges.contains(_to_range(">1.0,<=2.0"), "1.0.post1")).equals(False)

    env.expect.that_bool(ranges.from_bounds() == ranges.full()).equals(True)
    env.expect.that_bool(ranges.from_bounds("1.0", "1.0") == ranges.singleton("1.0")).equals(True)
    env.expect.that_bool(ranges.from_bounds("1.0") == _to_range(">=1.0")).equals(True)
    env.expect.that_bool(ranges.from_bounds("0.dev0") == ranges.full()).equals(True)
    for lower, upper, include_lower, include_upper in [
        ("2.0", "1.0", True, True),
        ("1.0", "1.0", False, True),
        ("1.0", "1.0", True, False),
        (None, "0.dev0", True, False),
    ]:
        env.expect.where(lower = lower, upper = upper).that_bool(ranges.is_empty(ranges.from_bounds(
            lower,
            upper,
            include_lower = include_lower,
            include_upper = include_upper,
        ))).equals(True)

def _test_snap_bounds_impl(env, _target):
    versions = ["2.1", "1.5", "1.2", "1.8"]
    env.expect.that_bool(
        ranges.snap_bounds(_to_range(">=1.0,<2.0"), versions) == ranges.from_bounds("1.2", "1.8"),
    ).equals(True)

    # The unbounded ends and the segments without any of the versions stay.
    got = ranges.snap_bounds(_to_range("<1.0,>=3.0"), versions)
    env.expect.that_bool(got == _to_range("<1.0,>=3.0")).equals(True)
    got = ranges.snap_bounds(ranges.union(_to_range("<1.6"), _to_range(">=3")), versions)
    env.expect.that_bool(got == ranges.union(ranges.from_bounds(None, "1.5"), _to_range(">=3"))).equals(True)

    # The same items of the versions are in the snapped range.
    snapped = ranges.snap_bounds(_to_range("~=1.1"), versions)
    env.expect.that_collection(ranges.filter(snapped, versions)).contains_exactly(
        ranges.filter(_to_range("~=1.1"), versions),
    ).in_order()
    env.expect.that_bool(ranges.is_subset(snapped, _to_range("~=1.1"))).equals(True)
    env.expect.that_bool(ranges.snap_bounds(snapped, versions) == snapped).equals(True)
    env.expect.that_bool(ranges.snap_bounds(ranges.empty(), versions) == ranges.empty()).equals(True)

def _test_combine_impl(env, _target):
    # >=3.9,<3.13 and ==3.10.* or ==3.12.*
    supported = _to_range(">=3.9,<3.13")
    selected = ranges.union(_to_range("==3.10.*"), _to_range("==3.12.*"))
    both = ranges.intersection(supported, selected)
    for v, want in [
        ("3.9", False),
        ("3.10.4", True),
        ("3.11", False),
        ("3.12.0", True),
        ("3.13rc1", False),
    ]:
        env.expect.where(version = v).that_bool(ranges.contains(both, v)).equals(want)
    env.expect.that_bool(ranges.is_subset(both, supported)).equals(True)
    env.expect.that_bool(
        ranges.difference(supported, selected) == ranges.union(_to_range(">=3.9,<3.10"), _to_range(">=3.11.dev0,<3.12")),
    ).equals(True)

def _test_not_ported_impl(env, _target):
    # `===` compares strings, not versions.
    env.expect.that_bool(specifiers.to_range(specifiers.parse("===3.13")) == None).equals(True)
    env.expect.that_bool(_to_range(">=3.9,===3.13") == None).equals(True)

    # Only versions are in the full range, unlike `VersionRange.full()`.
    env.expect.that_bool(ranges.contains(ranges.full(), "not a version")).equals(False)

    # There is no pre-release policy: the pre-releases are always in the
    # range, like with `prereleases=True`.
    env.expect.that_bool(ranges.contains(_to_range(">=3.9"), "3.14rc1")).equals(True)

    # There is no conversion back to a specifier set.
    env.expect.that_bool(hasattr(ranges, "to_specifier_set")).equals(False)

def _failure_subject_impl(ctx):
    if ctx.attr.case == "contains":
        ranges.contains(ranges.full(), 3)
    elif ctx.attr.case == "from_bounds":
        ranges.from_bounds(upper = "not a version")
    elif ctx.attr.case == "snap_bounds":
        ranges.snap_bounds(ranges.full(), ["1.0", "not a version"])
    else:
        ranges.singleton("not a version")
    return []

_failure_subject = rule(
    implementation = _failure_subject_impl,
    attrs = {"case": attr.string(mandatory = True)},
)

# The calls that fail: (name, expected failure).
_FAILURES = [
    ("contains", "version must be a string or a struct returned by version.parse, got int: 3"),
    ("from_bounds", "Invalid version: not a version"),
    ("snap_bounds", "Invalid version: not a version"),
    ("singleton", "Invalid version: not a version"),
]

def ranges_test_suite(name):
    """Sets up the tests.

    Args:
        name: The name of the test suite.
    """
    failure_tests = []
    for case, expected in _FAILURES:
        test_name = "{}_{}_failure".format(name, case)
        util.helper_target(_failure_subject, name = test_name + "_subject", case = case)
        expect_failure_test(test_name, test_name + "_subject", expected)
        failure_tests.append(test_name)

    unit_test_suite(
        name = name,
        tests = {
            "test_ranges_combine": _test_combine_impl,
            "test_ranges_contains": _test_contains_impl,
            "test_ranges_from_bounds": _test_from_bounds_impl,
            "test_ranges_not_ported": _test_not_ported_impl,
            "test_ranges_relation": _test_relation_impl,
            "test_ranges_relations": _test_relations_impl,
            "test_ranges_single_representation": _test_single_representation_impl,
            "test_ranges_singleton": _test_singleton_impl,
            "test_ranges_snap_bounds": _test_snap_bounds_impl,
            "test_specifier_to_range": _test_to_range_impl,
        },
        extra_tests = failure_tests,
    )
