# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
While the version is 0.x, breaking changes are released as minor versions.

## [Unreleased]

Aligns the library with `pypa/packaging` 26.4.

### Breaking changes

- `specifiers.parse`, `specifiers.parse_set` and `requirements.parse` reject
  `===` without a version, e.g. `===` or `foo===` (`pypa/packaging#1430`).
- `requirements.parse` ends a URL at any whitespace, including line breaks and
  Unicode whitespace such as U+00A0, and then requires a space or a tab
  (`pypa/packaging#1379`).
- `markers.parse` and `requirements.parse` fail for parentheses that are
  nested more than 200 levels deep (`pypa/packaging#1450`).
- `markers.evaluate` and `markers.evaluate_partial` fail when `extras` or
  `dependency_groups` is a string instead of a collection
  (`pypa/packaging#1507`).
- `utils.parse_wheel_filename` rejects a build tag that contains a line feed
  (`pypa/packaging#1427`).

### Fixed

- `requirements.parse` parses the whole specifier list as a specifier set
  first, so an `===` version ends at a comma and `foo===abc,>= 1` is valid
  (`pypa/packaging#1531`).

### Added

- `markers.prepare_environment(environment)` and
  `markers.evaluate_prepared(markers, environment)` evaluate many markers
  against one environment without validating and normalizing it every time
  (`pypa/packaging#1469`).
- `markers.VARIABLES` is the sorted tuple of the canonical marker variable
  names.
- `markers.try_parse(marker_str)` returns `None` instead of failing on an
  invalid marker.
- `specifiers.to_range(spec)` and `specifiers.set_to_range(spec_set)` return
  the set of versions that a specifier or a specifier set matches as a range,
  like `to_range()` of `packaging` with `prereleases=True`, and the `ranges`
  module has the functions of `packaging.ranges.VersionRange` to work with
  them: `empty`, `full`, `singleton`, `union`, `intersection`, `complement`,
  `difference`, `contains`, `filter`, `is_subset`, `is_superset`,
  `is_disjoint` and `is_empty`.
- `ranges.relation(version_range, other)` returns one of
  `ranges.RangeRelation`: `EMPTY`, `SUBSET`, `DISJOINT` or `OVERLAPPING`,
  like `VersionRange.relation()` of `packaging` 26.4, with one pass over the
  ranges. `is_subset`, `is_superset` and `is_disjoint` use the same pass
  instead of building the difference or the intersection.
- `ranges.from_bounds(lower, upper, include_lower, include_upper)` makes the
  range of the versions between two versions, like
  `VersionRange.from_bounds()` of `packaging` 26.4.
- `ranges.snap_bounds(version_range, versions)` narrows the bounds of a range
  to the known versions that it contains, like `VersionRange.snap_bounds()`
  of `packaging` 26.4.
- `specifiers.parse_set` also takes a list or a tuple of specifier strings
  and structs, like `SpecifierSet([...])` of `packaging` 26.4
  (`pypa/packaging#1485`).
- `specifiers.replace(spec, operator, version)` returns a specifier with the
  given parts replaced, like `Specifier.__replace__` of `packaging` 26.4
  (`pypa/packaging#1377`).
- `requirements.replace(req, name, url, extras, specifier, marker)` returns a
  requirement with the given fields replaced and parsed again, like
  `Requirement.__replace__` of `packaging` 26.4 (`pypa/packaging#1377`).

### Changed

- `markers.to_string` escapes backslashes, newlines, carriage returns and NUL
  characters, and writes `"` as `\x22` when a value contains both quote
  characters, instead of failing, so that its output always parses to the same
  marker.

## [0.4.1] - 2026-11-23

### Added

- `markers.format_full_version(version_info)` formats a `sys.version_info`-style
  struct or dict as a PEP 440 / PEP 508 full version string (e.g. `"3.14.0rc1"`,
  `"3.15.0a0"`).
- `markers.variables(markers)` returns the sorted list of canonical variable
  names referenced by a parsed marker tree.

## [0.4.0] - 2026-11-22

Aligns the library with `pypa/packaging` 26.3 (plus `#1438` set-of-extras
marker evaluation), adds `markers.evaluate_partial` and Bazel 7/8 `WORKSPACE`
support, and speeds up Starlark hot paths by 1.5x to 4x.

### Breaking changes

- Native `linux_<arch>` tags now rank ahead of `manylinux_*` and `musllinux_*`
  tags (`pypa/packaging#1187`).
- Empty `extra` collections (`[]`, `()`, `set()`) now evaluate like `""`
  (`extra == ""` is `True`), matching `pypa/packaging#1438`.
- Trailing newlines are rejected by `markers.parse` and `requirements.parse`
  (`pypa/packaging#1345`).
- `tags.parse_tag` rejects empty tag components and non-identifier interpreters
  (`pypa/packaging#1234`, `pypa/packaging#1351`).
- `utils.parse_wheel_filename` and `utils.parse_sdist_filename` reject empty
  project names (`pypa/packaging#1305`).
- `markers.to_string` quotes strings with single quotes when the value contains
  `"` and fails if a value contains both `"` and `'` (`pypa/packaging#1213`).

### Added

- `WORKSPACE` is supported again with Bazel 7 and 8: define the repository with
  the name `pypackaging.bzl` (see the README; tested by `e2e/workspace`).
- `markers.evaluate_partial(markers, environment)` evaluates a marker with a
  partial environment and returns `True`, `False`, or a simplified marker tree.
- `environment["extra"]` now accepts a `set` in addition to `list` and `tuple`
  (`pypa/packaging#1438`).
- Standalone `perf/` (CPython line-step counter + Bazel analysis wall-time
  benchmark) and `conformance/` (test cases generated from the
  `packaging==26.3` sdist) developer modules.

### Changed

- Starlark performance optimizations across `markers`, `tags`, `version`,
  `specifiers`, `requirements`, and `utils` (1.5x–4x across hot paths, plus an
  additional 12%–23% speedup in `markers.evaluate` via single environment type
  checks, per-call specifier caching, direct parsed-specifier matching, and
  frequency-ordered variable matching).
- Consolidated `pypackaging/private/tags/` into a single `tags.bzl` module.
- Updated `.bcr/presubmit.yml` from `debian12` to `debian13` and excluded
  `e2e/workspace` from release archives.
- Release notes now link to `CHANGELOG.md` and inline the matching version
  section.

### Fixed

- Fixed macOS `"fat32"` binary format typo to `"fat3"` (`pypa/packaging#1199`).
- Deduplicated `abi3t` tags and scanned all ABIs on free-threaded CPython
  (`pypa/packaging#1245`, `pypa/packaging#1555`).
- Normalized string literals compared against `extras` and `dependency_groups`
  at parse time (`pypa/packaging#1310`).
- Emitted upstream's clearer error message when `.*` follows `==` or `!=` on
  pre-release, post-release, dev, or local versions (`pypa/packaging#1299`).
- Wrapped invalid `===` comma-split specifier errors with
  `Invalid requirement:` (`pypa/packaging#1332`).
- Guarded `package_metadata`'s `purl` when `module_name()` or
  `module_version()` is empty or `None`.

## [0.3.0] - 2026-10-16

Aligns version, specifier, marker, requirement, tag, and filename handling with
`packaging` 26.2 and removes the `re.bzl` dependency.

### Breaking changes

Packaging and Bazel support:

- `load("@pypackaging.bzl", "pypackaging")` (`//:pypackaging.bzl`) and the
  `@pypackaging.bzl//:pypackaging` `bzl_library` are the only public
  entrypoints. `@pypackaging.bzl//pypackaging:pypackaging.bzl` is removed, and
  `//pypackaging/private/...` is private.
- Bazel 7.1 or newer with Bzlmod is required (`bazel_compatibility = [">=7.1.0"]`).
  `WORKSPACE.bazel` is removed.

Versions and specifiers:

- The second parameter of `specifiers.contains` and `specifiers.set_contains`
  is renamed from `version_str` to `version` (accepting either a string or a
  parsed version struct).
- `specifiers.parse` rejects `===` specifiers whose version contains Unicode
  whitespace.

Markers:

- `markers.evaluate` uses packaging's string operator table for non-version
  markers: `<` and `>` return `False`, `<=` and `>=` test equality, and `~=`
  and `===` fail with `"Undefined comparison"`.
- `markers.evaluate` validates environment value types and restricts list/tuple
  `extra` values to `==` and `!=`.
- `markers.parse` rejects dangling boolean operators, invalid string literals,
  and `\N{...}` escapes.
- Parsed marker string nodes hold decoded string values, `extra` comparisons
  are normalized at all nesting levels, and `python_implementation` normalizes
  to `platform_python_implementation`.

Requirements:

- `requirements.parse` enforces packaging's PEP 508 grammar and error messages.
- `extras` is deduplicated as well as normalized and sorted.

Tags and utilities:

- `utils.canonicalize_name(name, validate = True)` fails on invalid PEP 508
  project names.
- `utils.canonicalize_version` returns invalid version strings unchanged instead
  of failing, and strips surrounding whitespace.
- `tags.get_supported` matches packaging 26.2 and pip:
  - Places `linux_<arch>` after all `manylinux` and `musllinux` tags.
  - Lowercases all generated tags.
  - Falls back to `["any"]` when platform expansion produces no platforms.
  - Expands custom `macosx*`/`ios*` platform prefixes and normalizes Android
    and iOS ABIs.
  - Detects free-threaded CPython ABIs (`cp313t`) after filtering `abi3`/`none`.
- `tags.parse_tag` and `utils.parse_wheel_filename(...).tags` deduplicate
  expanded tags and accept empty tag components.

### Added

- `version.to_string` and `version.try_parse`.
- `specifiers.filter`, `specifiers.set_filter`, `specifiers.prereleases`, and
  `specifiers.set_prereleases`, plus `prereleases` and `installed` parameters on
  `contains`/`set_contains` and `parsed_version` on specifier structs.
- `markers.to_string` and `requirements.to_string`, plus `marker_str`,
  `raw_name`, and `raw_extras` fields on parsed requirement structs.
- Support for list/tuple `environment["extra"]` in `markers.evaluate`.
- `tags.priority_map`, `tags.select_compatible`, and `tags.tag_str`.
- [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and upstream license files under
  [LICENSES/](LICENSES/).

### Fixed

- `~=` zero-pads short candidate releases (e.g. `1` matches `~=1.0.0`).
- `specifiers.contains` and `specifiers.set_contains` return `False` for invalid
  PEP 440 candidate strings instead of failing (except `===`).
- `version.parse` and `specifiers.parse` strip ASCII and Unicode whitespace
  across all supported Bazel versions.
- `specifiers.parse_set` ignores empty comma-separated items (`">=1.0,"`).
- Version-keyed markers (`python_version`, `python_full_version`,
  `implementation_version`, `platform_release`) fall back to string comparison
  when the RHS is not a valid specifier and return `False` when the environment
  value is not a valid PEP 440 version.
- `python_full_version` values ending in `+` have `local` appended before
  evaluation.
- Marker parsing and evaluation no longer cap iteration at 1000 steps.
- `manylinux_X_Y` platforms with glibc major version >= 3 are supported.
- Release `docs.tar.gz` archives now ship extracted `.binaryproto` Stardoc
  targets, and dev-only packages are excluded from the release archive.

### Removed

- The `re.bzl` dependency.

## [0.2.2] and earlier

See the [GitHub releases](https://github.com/jvolkman/pypackaging.bzl/releases).

[0.4.1]: https://github.com/jvolkman/pypackaging.bzl/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/jvolkman/pypackaging.bzl/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/jvolkman/pypackaging.bzl/compare/v0.2.2...v0.3.0
[0.2.2]: https://github.com/jvolkman/pypackaging.bzl/releases/tag/v0.2.2
