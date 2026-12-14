"""Sets of PEP 440 versions.

Derived from pypa/packaging: packaging/ranges.py (Apache 2.0 / BSD).
Baseline: pypa/packaging 26.4

A version range is the set of versions that a specifier or a specifier set
matches, see `specifiers.to_range` and `specifiers.set_to_range`, and the
functions below combine and compare them like the methods of
`packaging.ranges.VersionRange`.

Differences from `packaging.ranges.VersionRange`:

* A range is an immutable and hashable tuple, so ranges can be compared with
  `==` and used as dict keys. Each set of versions has a single
  representation, so two ranges are equal if and only if they contain the
  same versions. Treat the tuple as opaque, its layout can change.
* Ranges contain pre-releases, like `SpecifierSet.to_range()` of a set
  constructed with `prereleases=True`, which is how the environment markers
  compare versions. There is no pre-release policy: `contains` and `filter`
  have no `prereleases` argument, and the set operations do not track the
  pre-releases that a specifier opts into.
* Only versions are in a range: `full()` is `VersionRange.full(
  admit_arbitrary=False)`, and strings that are not valid versions are not
  in any range. `specifiers.to_range` returns `None` for `===`, which
  compares strings rather than versions.
* `to_specifier_set` is not provided.
* The operators (`&`, `|`, `~`, `-` and `in`) are the functions
  `intersection`, `union`, `complement`, `difference` and `contains`.
* The members of `RangeRelation` are structs rather than an enum.
"""

load(
    "//pypackaging/private/version:version.bzl",
    "after_post_releases_key",
    "dev0_key",
    "dev0_of_key",
    "next_dev_key",
    "next_post_dev0_key",
    "next_pre_dev0_key",
    "try_parse_version",
)

visibility(["//", "//pypackaging/..."])

# A range is a sorted tuple of disjoint segments, each a `(lower,
# lower_inclusive, upper, upper_inclusive)` tuple, where `None` means
# unbounded and the bounds are version keys (see `_cmpkey` in version.bzl).
#
# Each set of versions has a single representation, so that ranges can be
# compared with `==`, because:
#
# * A bound is the key of a version, except for the upper end of `<=V` and
#   similar, which is the smallest version above `V` and its local versions,
#   and the lower end of `>V`, which is the smallest version above the
#   post-releases of `V` too, see `_after_local_versions` and `_greater`.
#   Only the lower end of `>V` for a final release `V` has no smallest
#   version above it, so it is a key that no version has (see
#   `after_post_releases_key`), and it is inclusive as a lower bound and
#   exclusive as an upper bound.
# * No version is just below or just above another one, because there is
#   always a local version in between, so different bounds always have
#   versions between them.
# * An inclusive lower bound at the smallest version, `0.dev0`, is `None`,
#   and a segment that ends before it is dropped, see `_segment`.
# * The segments that touch each other are merged, see `_union`.
#
# This is how `packaging.ranges.VersionRange` keeps a single representation
# too, but it uses the bounds between the versions instead of the smallest
# versions above them.

_EMPTY = ()
_FULL = ((None, False, None, False),)

# The key of `0.dev0`, the smallest version.
_MIN_KEY = dev0_key(0, (0,))

def _segment(lower, lower_inclusive, upper, upper_inclusive):
    """Returns the range of a single segment."""
    if lower == _MIN_KEY and lower_inclusive:
        lower, lower_inclusive = None, False
    if upper == _MIN_KEY and not upper_inclusive:
        return _EMPTY
    return ((lower, lower_inclusive, upper, upper_inclusive),)

def _after_local_versions(v):
    """Returns the key of the smallest version above `v` and its local versions.

    Args:
        v: A version without a local segment.

    Returns:
        The key of `v.dev(N+1)` if `v` is a development release, otherwise of
        the `.dev0` of the post-release after `v`.
    """
    if v.dev != None:
        return next_dev_key(v)
    return next_post_dev0_key(v)

def _greater(v):
    """Returns the lower bound of `>v`, which is inclusive.

    Args:
        v: A version without a local segment.

    Returns:
        The smallest version above `v`, its local versions and, unless `v` is
        a post- or a development release, its post-releases.
    """
    if v.dev != None or v.post != None:
        return _after_local_versions(v)
    if v.pre != None:
        return next_pre_dev0_key(v)
    return after_post_releases_key(v.epoch, v.release)

def _less(v):
    """Returns the upper bound of `<v`, which is exclusive.

    Args:
        v: A version without a local segment.

    Returns:
        `v` if it is a pre-release, otherwise the smallest pre-release of `v`.
    """
    if v.is_prerelease:
        return v.key
    return dev0_of_key(v)

def specifier_range(operator, v, wildcard):
    """Returns the range of a valid specifier.

    Internal helper for `specifiers.to_range`; not part of the public API.

    Args:
        operator: The operator of the specifier, other than `===`.
        v: The parsed version of the specifier, without the `.*` suffix.
        wildcard: Whether the version of the specifier ends with `.*`.

    Returns:
        The range of the specifier.
    """
    if operator == ">=":
        return _segment(v.key, True, None, False)
    if operator == "<":
        return _segment(None, False, _less(v), False)
    if operator == "<=":
        return _segment(None, False, _after_local_versions(v), False)
    if operator == ">":
        return _segment(_greater(v), True, None, False)
    if operator == "~=":
        prefix = v.release[:-1]
        upper = dev0_key(v.epoch, prefix[:-1] + (prefix[-1] + 1,))
        return _segment(v.key, True, upper, False)

    if wildcard:
        lower = dev0_key(v.epoch, v.release)
        upper = dev0_key(v.epoch, v.release[:-1] + (v.release[-1] + 1,))
        equal = _segment(lower, True, upper, False)
    elif v.local != None:
        equal = _segment(v.key, True, v.key, True)
    else:
        equal = _segment(v.key, True, _after_local_versions(v), False)
    if operator == "==":
        return equal
    if operator == "!=":
        return _complement(equal)
    fail("Invalid specifier: unknown operator {}".format(operator))

def _coerce(version):
    """Returns the parsed version, or None if it is an invalid string."""
    if type(version) == "string":
        return try_parse_version(version)
    if type(version) != "struct":
        fail("version must be a string or a struct returned by version.parse, got {}: {}".format(type(version), repr(version)))
    return version

def _empty():
    """Returns the range that contains no versions.

    Returns:
        The empty range.
    """
    return _EMPTY

def _full():
    """Returns the range that contains every version.

    Unlike `packaging.ranges.VersionRange.full()`, it does not contain the
    strings that are not valid versions.

    Returns:
        The full range.
    """
    return _FULL

def _singleton(version):
    """Returns the range that contains only one version.

    Unlike the range of `==version`, it does not contain the local versions
    of `version`.

    Args:
        version: A version string or a struct returned by `version.parse`.

    Returns:
        The range of `version`.
    """
    v = _parse(version)
    return _segment(v.key, True, v.key, True)

def _parse(version):
    """Returns the parsed version, failing if it is an invalid string."""
    v = _coerce(version)
    if v == None:
        fail("Invalid version: {}".format(version))
    return v

def _from_bounds(
        lower = None,
        upper = None,
        include_lower = True,
        include_upper = True):
    """Returns the range of the versions between two bounds.

    This is `VersionRange.from_bounds()`: the bounds are compared with the
    PEP 440 order of the versions only, without the exclusions of the
    specifiers. E.g. unlike `>1.0,<=2.0`, the range from `1.0` (excluded) to
    `2.0` contains `1.0.post1` and `1.0+local`, but not `2.0+local`.

    Args:
        lower: The lower version: a string or a struct returned by
            `version.parse`, or None for no lower bound.
        upper: The upper version, or None for no upper bound.
        include_lower: Whether the range contains `lower`. Ignored if `lower`
            is None.
        include_upper: Whether the range contains `upper`. Ignored if `upper`
            is None.

    Returns:
        The range. It is empty if `lower` is above `upper`, or if they are
        equal and either of them is excluded, and it is `full()` without
        bounds.
    """
    lower_key, lower_inclusive = None, False
    if lower != None:
        lower_key, lower_inclusive = _parse(lower).key, include_lower
    upper_key, upper_inclusive = None, False
    if upper != None:
        upper_key, upper_inclusive = _parse(upper).key, include_upper
    if _is_empty_segment(
        lower_key,
        lower_inclusive,
        upper_key,
        upper_inclusive,
    ):
        return _EMPTY
    return _segment(lower_key, lower_inclusive, upper_key, upper_inclusive)

def _below(key, lower, lower_inclusive):
    """Checks if a version key is below a lower bound."""
    if lower == None:
        return False
    return key < lower or (key == lower and not lower_inclusive)

def _above(key, upper, upper_inclusive):
    """Checks if a version key is above an upper bound."""
    if upper == None:
        return False
    return key > upper or (key == upper and not upper_inclusive)

def _snap_bounds(version_range, versions):
    """Narrows the bounds of a range to the given versions.

    This is `VersionRange.snap_bounds()`: each bound of a segment becomes the
    first or the last of `versions` that is in the segment, e.g. the range
    of `>=1.0,<2.0` snapped to `["1.2", "1.5", "1.8", "2.1"]` is the range
    from `1.2` to `1.8`, both included. Unbounded ends and the segments that
    contain none of `versions` stay the same.

    The result is a subset of `version_range` that contains the same items
    of `versions`, which makes it shorter to describe, e.g. in an error
    message. Keep the original range to compare it with other ranges,
    because the versions that are not in `versions` are lost.

    Args:
        version_range: A range, see `specifiers.to_range`.
        versions: A list of version strings or structs returned by
            `version.parse`, in any order. Fails if a string is not a valid
            PEP 440 version.

    Returns:
        The snapped range.
    """
    keys = sorted([_parse(version).key for version in versions])
    result = []
    i = 0
    for segment in version_range:
        lower, lower_inclusive, upper, upper_inclusive = segment
        for _ in range(len(keys) - i):
            if not _below(keys[i], lower, lower_inclusive):
                break
            i += 1
        start = i
        for _ in range(len(keys) - i):
            if _above(keys[i], upper, upper_inclusive):
                break
            i += 1
        if start == i:
            result.append(segment)
            continue
        if lower != None:
            lower, lower_inclusive = keys[start], True
        if upper != None:
            upper, upper_inclusive = keys[i - 1], True
        result.extend(_segment(lower, lower_inclusive, upper, upper_inclusive))
    return tuple(result)

def _lower_key(segment):
    """Returns the key to sort the segments by their lower bounds."""
    if segment[0] == None:
        return (0,)
    return (1, segment[0], 0 if segment[1] else 1)

def _is_tighter(bound, inclusive, other, other_inclusive, direction):
    """Checks if a bound allows fewer versions than another one.

    Args:
        bound: The key of the bound, `None` if unbounded.
        inclusive: Whether the bound is inclusive.
        other: The key of the other bound of the same side.
        other_inclusive: Whether the other bound is inclusive.
        direction: `1` for the lower bounds and `-1` for the upper bounds.

    Returns:
        True if `bound` is tighter than `other`.
    """
    if bound == None:
        return False
    if other == None:
        return True
    if bound == other:
        return other_inclusive and not inclusive
    if direction > 0:
        return bound > other
    return bound < other

def _has_gap(upper, upper_inclusive, lower, lower_inclusive):
    """Checks if there are versions between an upper and a lower bound."""
    if upper == None or lower == None:
        return False
    if lower == upper:
        return not (upper_inclusive or lower_inclusive)
    return lower > upper

def _is_empty_segment(lower, lower_inclusive, upper, upper_inclusive):
    """Checks if there are no versions between a lower and an upper bound."""
    if lower == None or upper == None:
        return False
    if lower == upper:
        return not (lower_inclusive and upper_inclusive)
    return lower > upper

def _union(version_range, other):
    """Returns the versions that are in either of two ranges.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: Another range.

    Returns:
        The union of the ranges.
    """
    result = []
    for segment in sorted(version_range + other, key = _lower_key):
        if result:
            last = result[-1]
            if not _has_gap(last[2], last[3], segment[0], segment[1]):
                if _is_tighter(last[2], last[3], segment[2], segment[3], -1):
                    result[-1] = last[:2] + segment[2:]
                continue
        result.append(segment)
    return tuple(result)

def _intersection(version_range, other):
    """Returns the versions that are in both of two ranges.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: Another range.

    Returns:
        The intersection of the ranges.
    """
    result = []
    for segment in version_range:
        for lower, lower_inclusive, upper, upper_inclusive in other:
            if _is_tighter(segment[0], segment[1], lower, lower_inclusive, 1):
                lower, lower_inclusive = segment[0], segment[1]
            if _is_tighter(segment[2], segment[3], upper, upper_inclusive, -1):
                upper, upper_inclusive = segment[2], segment[3]
            if not _is_empty_segment(lower, lower_inclusive, upper, upper_inclusive):
                result.append((lower, lower_inclusive, upper, upper_inclusive))
    return tuple(result)

def _complement(version_range):
    """Returns the versions that are not in a range.

    Args:
        version_range: A range, see `specifiers.to_range`.

    Returns:
        The complement of the range.
    """
    result = []
    lower, lower_inclusive = None, False
    for segment in version_range:
        if segment[0] != None:
            result.append((lower, lower_inclusive, segment[0], not segment[1]))
        if segment[2] == None:
            return tuple(result)
        lower, lower_inclusive = segment[2], not segment[3]
    result.append((lower, lower_inclusive, None, False))
    return tuple(result)

def _difference(version_range, other):
    """Returns the versions that are in a range but not in another one.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: The range of the versions to remove.

    Returns:
        The difference of the ranges.
    """
    return _intersection(version_range, _complement(other))

def _contains_key(version_range, key):
    for lower, lower_inclusive, upper, upper_inclusive in version_range:
        if lower != None and (key < lower or (key == lower and not lower_inclusive)):
            # Below this segment, so below all the following ones.
            return False
        if upper == None or key < upper or (key == upper and upper_inclusive):
            return True
    return False

def _contains(version_range, version):
    """Checks if a version is in a range.

    Args:
        version_range: A range, see `specifiers.to_range`.
        version: The version to check: a string or a struct returned by
            `version.parse`. A string that is not a valid PEP 440 version is
            in no range.

    Returns:
        True if the range contains the version, False otherwise.
    """
    v = _coerce(version)
    if v == None:
        return False
    return _contains_key(version_range, v.key)

def _filter(version_range, versions):
    """Returns the versions that are in a range.

    Args:
        version_range: A range, see `specifiers.to_range`.
        versions: A list of version strings or structs returned by
            `version.parse`. The strings that are not valid PEP 440 versions
            are dropped.

    Returns:
        The items of `versions` that are in the range, in order.
    """
    result = []
    for version in versions:
        v = _coerce(version)
        if v != None and _contains_key(version_range, v.key):
            result.append(version)
    return result

def _is_empty(version_range):
    """Checks if a range contains no versions.

    Args:
        version_range: A range, see `specifiers.to_range`.

    Returns:
        True if the range is empty, False otherwise.
    """
    return not version_range

def _relate(version_range, other, only = None):
    """Returns `(is_subset, is_disjoint)` of two ranges in one pass.

    The segments of both ranges are sorted and there are versions between any
    two segments of a range, so a segment of `version_range` is a subset of
    `other` only if a single segment of `other` contains it.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: Another range.
        only: `"subset"` or `"disjoint"` to stop as soon as that answer is
            known to be False, None to compute both.

    Returns:
        A `(is_subset, is_disjoint)` tuple of bools.
    """
    subset = True
    disjoint = True
    j = 0
    for lower, lower_inclusive, upper, upper_inclusive in version_range:
        # Skip the segments of `other` that end below this segment: nothing
        # is between this lower bound and their upper bounds.
        for _ in range(len(other) - j):
            o = other[j]
            if not _is_empty_segment(lower, lower_inclusive, o[2], o[3]):
                break
            j += 1
        if j == len(other):
            return False, disjoint

        o = other[j]
        if _is_empty_segment(o[0], o[1], upper, upper_inclusive):
            # `o` starts above this segment.
            subset = False
        else:
            disjoint = False
            if _is_tighter(o[0], o[1], lower, lower_inclusive, 1):
                subset = False
            elif _is_tighter(o[2], o[3], upper, upper_inclusive, -1):
                subset = False

        if not subset and (only == "subset" or not disjoint):
            break
        if not disjoint and only == "disjoint":
            break
    return subset, disjoint

def _is_subset(version_range, other):
    """Checks if all the versions of a range are in another range.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: Another range.

    Returns:
        True if `version_range` is a subset of `other`, False otherwise.
    """
    return _relate(version_range, other, only = "subset")[0]

def _is_superset(version_range, other):
    """Checks if a range contains all the versions of another range.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: Another range.

    Returns:
        True if `version_range` is a superset of `other`, False otherwise.
    """
    return _relate(other, version_range, only = "subset")[0]

def _is_disjoint(version_range, other):
    """Checks if two ranges have no versions in common.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: Another range.

    Returns:
        True if the ranges have no versions in common, False otherwise.
    """
    return _relate(version_range, other, only = "disjoint")[1]

# The results of `relation`, like `packaging.ranges.RangeRelation`. Structs
# with the same fields are equal, so compare a result with `==`.
_RANGE_RELATION = struct(
    # `version_range` has no versions.
    EMPTY = struct(name = "EMPTY", is_subset = True, is_disjoint = True),
    # `version_range` has versions and all of them are in `other`.
    SUBSET = struct(name = "SUBSET", is_subset = True, is_disjoint = False),
    # `version_range` has versions and none of them is in `other`.
    DISJOINT = struct(name = "DISJOINT", is_subset = False, is_disjoint = True),
    # The ranges share a version and `version_range` has one that `other`
    # does not.
    OVERLAPPING = struct(
        name = "OVERLAPPING",
        is_subset = False,
        is_disjoint = False,
    ),
)

def _relation(version_range, other):
    """Returns how a range relates to another one.

    This is `VersionRange.relation()`: one pass over both ranges gives what
    `is_subset` and `is_disjoint` would.

    Args:
        version_range: A range, see `specifiers.to_range`.
        other: Another range.

    Returns:
        One of the structs of `ranges.RangeRelation`: `EMPTY`, `SUBSET`,
        `DISJOINT` or `OVERLAPPING`. Each has the `name`, `is_subset` and
        `is_disjoint` fields.
    """
    subset, disjoint = _relate(version_range, other)
    if subset:
        if disjoint:
            return _RANGE_RELATION.EMPTY
        return _RANGE_RELATION.SUBSET
    if disjoint:
        return _RANGE_RELATION.DISJOINT
    return _RANGE_RELATION.OVERLAPPING

ranges = struct(
    RangeRelation = _RANGE_RELATION,
    complement = _complement,
    contains = _contains,
    difference = _difference,
    empty = _empty,
    filter = _filter,
    from_bounds = _from_bounds,
    full = _full,
    intersection = _intersection,
    is_disjoint = _is_disjoint,
    is_empty = _is_empty,
    is_subset = _is_subset,
    is_superset = _is_superset,
    relation = _relation,
    singleton = _singleton,
    snap_bounds = _snap_bounds,
    union = _union,
)
