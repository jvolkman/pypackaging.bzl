"""A small PubGrub version solver, to measure the library in a resolver.

This is a port of `benchmarks/_pubgrub.py` of pypa/packaging (Apache 2.0 /
BSD), which its `TimePubGrubSuite` benchmark runs; see that file for how the
algorithm works. Each dependency specifier is converted to a range with
`specifiers.set_to_range(specifiers.parse_set(...))` and the solver operates
directly on `pypackaging.ranges`.

A domain is a `(version_range, absent)` tuple, where `absent` means that not
installing the package is allowed. An incompatibility is a dict of package
names to domains, whose terms must not all hold.

Starlark has no `while` loops, so the loops are bounded `for` loops that fail
when the bound is reached.
"""

load("@pypackaging.bzl", "pypackaging")

_ranges = pypackaging.ranges
_specifiers = pypackaging.specifiers
_version = pypackaging.version

_FULL = _ranges.full()
_UNCONSTRAINED = (_FULL, True)

# More iterations than any of the loops need for the benchmark catalogues.
_MAX_STEPS = 10000

def _inter(a, b):
    return (_ranges.intersection(a[0], b[0]), a[1] and b[1])

def _union(a, b):
    return (_ranges.union(a[0], b[0]), a[1] or b[1])

def _inverse(a):
    return (_ranges.complement(a[0]), not a[1])

def _is_empty(a):
    return not a[1] and _ranges.is_empty(a[0])

def _is_full(a):
    return a[1] and a[0] == _FULL

def _is_subset(a, b):
    return (not a[1] or b[1]) and _ranges.is_subset(a[0], b[0])

def _is_disjoint(a, b):
    return not (a[1] and b[1]) and _ranges.is_disjoint(a[0], b[0])

def _to_range(spec_str):
    """Parses a specifier set string and returns its version range."""
    version_range = _specifiers.set_to_range(_specifiers.parse_set(spec_str))
    if version_range == None:
        fail("arbitrary equality specifier is not supported in solver: " + spec_str)
    return version_range

def _prepare(releases, requirements):
    """Parses the versions and the specifiers of the catalogue.

    Args:
        releases: A dict of package names to dicts of version strings to
            dicts of dependency names to specifier set strings.
        requirements: A dict of package names to specifier set strings.

    Returns:
        A struct with the parsed catalogue.
    """
    versions = {}
    for package, by_version in releases.items():
        parsed = [_version.parse(v) for v in by_version]
        versions[package] = sorted(
            parsed,
            key = lambda v: v.key,
            reverse = True,
        )

    deps = {}
    for package, by_version in releases.items():
        for i, v in enumerate(versions[package]):
            dependencies = by_version[v.version_str]
            deps[(package, i)] = {
                name: _to_range(spec)
                for name, spec in dependencies.items()
            }

    roots = {
        name: _to_range(spec)
        for name, spec in requirements.items()
    }
    return struct(versions = versions, deps = deps, roots = roots)

def _resolve(conflict, cause, pivot):
    resolved = dict(conflict)
    for package, term in cause.items():
        if package == pivot:
            resolved[package] = _union(resolved[package], term)
        else:
            current = resolved.get(package, _UNCONSTRAINED)
            resolved[package] = _inter(current, term)

    # An always-true term adds nothing to a forbidden conjunction.
    if _is_full(resolved[pivot]):
        resolved.pop(pivot)
    return resolved

def _assign(state, package, domain, cause):
    current = state.domains.get(package, _UNCONSTRAINED)
    narrowed = _inter(current, domain)
    if _is_empty(narrowed):
        fail("internal error: assigned an empty domain to " + package)
    state.domains[package] = narrowed
    state.trail.append(struct(
        package = package,
        domain = domain,
        level = state.level[0],
        cause = cause,
    ))

def _propagate(state):
    """Applies the forced deductions, returns a conflict or None."""
    for _ in range(_MAX_STEPS):
        changed = False
        for incompatibility in state.incompatibilities:
            undetermined = None
            skip = False
            for package, term in incompatibility.items():
                current = state.domains.get(package, _UNCONSTRAINED)
                rel = _ranges.relation(current[0], term[0])
                if not (current[1] and term[1]) and rel.is_disjoint:
                    skip = True
                    break
                if not ((not current[1] or term[1]) and rel.is_subset):
                    if undetermined != None:
                        skip = True
                        break
                    undetermined = package
            if skip:
                continue
            if undetermined == None:
                return incompatibility
            _assign(
                state,
                undetermined,
                _inverse(incompatibility[undetermined]),
                incompatibility,
            )
            changed = True
        if not changed:
            return None
    fail("internal error: propagation did not terminate")

def _satisfiers(state, incompatibility):
    domains = {}
    found = {}
    for index, assignment in enumerate(state.trail):
        package = assignment.package
        current = domains.get(package, _UNCONSTRAINED)
        domains[package] = _inter(current, assignment.domain)
        if package not in incompatibility or package in found:
            continue
        term = incompatibility[package]
        if _is_full(term):
            continue
        if _is_subset(domains[package], term):
            found[package] = (index, assignment)
    return list(found.values())

def _previous_satisfier_level(state, incompatibility, satisfiers):
    index, latest = satisfiers[-1]
    previous_level = 0
    for _, entry in satisfiers[:-1]:
        previous_level = max(previous_level, entry.level)

    package = latest.package
    residual = _inter(latest.domain, _inverse(incompatibility[package]))
    if _is_empty(residual):
        return previous_level

    prefix = _UNCONSTRAINED
    for entry in state.trail[:index]:
        if entry.package != package:
            continue
        prefix = _inter(prefix, entry.domain)
        if _is_disjoint(prefix, residual):
            return max(previous_level, entry.level)
    return previous_level

def _backtrack(state, level):
    trail = [entry for entry in state.trail if entry.level <= level]
    state.trail.clear()
    state.trail.extend(trail)

    decisions = {}
    for entry in trail:
        if entry.cause == None:
            decisions[entry.package] = state.decisions[entry.package]
    state.decisions.clear()
    state.decisions.update(decisions)

    state.domains.clear()
    for entry in trail:
        current = state.domains.get(entry.package, _UNCONSTRAINED)
        state.domains[entry.package] = _inter(current, entry.domain)
    state.level[0] = level

def _learn(state, incompatibility):
    learned = False
    for _ in range(_MAX_STEPS):
        satisfiers = _satisfiers(state, incompatibility)
        if not satisfiers:
            fail("no solution")
        _, latest = satisfiers[-1]
        if latest.level == 0:
            fail("no solution")
        previous_level = _previous_satisfier_level(
            state,
            incompatibility,
            satisfiers,
        )
        if latest.cause == None or previous_level < latest.level:
            if learned:
                state.incompatibilities.append(incompatibility)
            _backtrack(state, previous_level)
            return
        incompatibility = _resolve(
            incompatibility,
            latest.cause,
            latest.package,
        )
        learned = True
    fail("internal error: conflict resolution did not terminate")

def _decide(state, package):
    domain = state.domains[package]
    choice = None
    choice_version = None
    for i, v in enumerate(state.versions.get(package, [])):
        if _ranges.contains(domain[0], v):
            choice = i
            choice_version = v
            break
    if choice == None:
        # The fixed catalogue makes this unavailable range a permanent fact.
        state.incompatibilities.append({package: (domain[0], False)})
        return

    # A decision needs an exact point; `==1` would also admit local versions.
    singleton = (_ranges.singleton(choice_version), False)
    if (package, choice) not in state.expanded:
        for dependency, constraint in state.deps[(package, choice)].items():
            negative = _inverse((constraint, False))
            if dependency == package:
                term = _inter(singleton, negative)
                if _is_empty(term):
                    continue
                state.incompatibilities.append({package: term})
            else:
                state.incompatibilities.append({
                    package: singleton,
                    dependency: negative,
                })
        state.expanded[(package, choice)] = True

    state.level[0] += 1
    state.decisions[package] = choice
    _assign(state, package, singleton, None)

def solve(releases, requirements):
    """Selects a release of every required package.

    Args:
        releases: A dict of package names to dicts of version strings to
            dicts of dependency names to specifier set strings.
        requirements: A dict of package names to specifier set strings.

    Returns:
        A dict of the selected package names to version strings, as written
        in `releases`. Fails if there is no solution.
    """
    catalogue = _prepare(releases, requirements)
    state = struct(
        versions = catalogue.versions,
        deps = catalogue.deps,
        incompatibilities = [],
        domains = {},
        trail = [],
        decisions = {},
        expanded = {},
        # A list, so that it can be changed.
        level = [0],
    )
    for package, constraint in catalogue.roots.items():
        state.incompatibilities.append({
            package: _inverse((constraint, False)),
        })

    for _ in range(_MAX_STEPS):
        conflict = _propagate(state)
        if conflict != None:
            _learn(state, conflict)
            continue

        # Negative constraints alone do not require selecting a package.
        pending = [
            package
            for package, domain in state.domains.items()
            if not domain[1] and package not in state.decisions
        ]
        if not pending:
            return {
                package: state.versions[package][i].version_str
                for package, i in state.decisions.items()
            }
        _decide(state, sorted(pending)[0])
    fail("internal error: the solver did not terminate")
