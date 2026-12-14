"""PEP 440 Version handling.

Derived from pypa/packaging: packaging/version.py (Apache 2.0 / BSD).
Baseline: pypa/packaging 26.4

Differences from `packaging.version.Version`:

* A version is a struct. Compare versions through their `key` field, and use
  `to_string` for the normalized string (`str(Version)`).
* `pre`, `post` and `dev` are tuples such as `("rc", 1)`, `("post", 2)` and
  `("dev", 3)` rather than a tuple and two ints.
* The `public`, `base_version`, `major`, `minor` and `micro` properties are
  not provided; derive them from the struct fields.
* `parse` fails on invalid input, since Starlark has no exceptions. Use
  `try_parse` to get None instead.
"""

visibility(["//", "//pypackaging/..."])

def _fail_invalid_version(version):
    fail("Invalid version: {}".format(version))

# Versions are parsed by hand rather than with a regex: it is much faster in
# Starlark. The accepted grammar is packaging's VERSION_PATTERN, matched
# case-insensitively against the whole (stripped) string:
#
#   v?
#   (?:[0-9]+!)?                                       epoch
#   [0-9]+(?:\.[0-9]+)*                                release
#   (?:[._-]?(?:alpha|a|beta|b|preview|pre|c|rc)[._-]?[0-9]*)?          pre
#   (?:-[0-9]+|[._-]?(?:post|rev|r)[._-]?[0-9]*)?                       post
#   (?:[._-]?dev[._-]?[0-9]*)?                                          dev
#   (?:\+[a-z0-9]+(?:[._-][a-z0-9]+)*)?                                 local
#
# Taking every optional part greedily (and the longest label) gives the same
# result as the backtracking regex: no label is a prefix of a label that can
# follow it, and a separator consumed by one part is never required by the
# next one (a separator followed by digits is always taken as the number).

_DIGITS = "0123456789"
_LOCAL_CHARS = "abcdefghijklmnopqrstuvwxyz0123456789"
_SEPARATORS = "._-"

# Longest labels first.
_PRE_LABELS = ("alpha", "a", "beta", "b", "preview", "pre", "c", "rc")
_POST_LABELS = ("post", "rev", "r")
_DEV_LABELS = ("dev",)
_PRE_FIRST = "abcpr"
_POST_FIRST = "pr"

# Sort ranks for pre-release: dev-only < a < b < rc < stable (no pre-release).
_PRE_RANK = {"a": 0, "b": 1, "rc": 2}
_PRE_RANK_DEV_ONLY = -1  # sorts before a(0)
_PRE_RANK_STABLE = 3  # sorts after rc(2)

# In local version segments, strings sort before ints per PEP 440.
_LOCAL_STR_RANK = -1  # sorts before all non-negative ints

# Pre-computed suffix for stable releases (no pre, post, or dev segments).
_STABLE_SUFFIX = (_PRE_RANK_STABLE, 0, 0, 0, 1, 0)

def _trim_release(release):
    if release and release[-1] == 0:
        i = len(release) - 1
        for _ in range(i):
            if i and release[i - 1] == 0:
                i -= 1
            else:
                break
        return release[:i]
    return release

# The keys of the versions compare like the versions: `(epoch, release,
# suffix[, local])`, where the release has no trailing zeros and the suffix is
# `(pre_rank, pre_n, post_rank, post_n, dev_rank, dev_n)`. ranges.bzl builds
# the bounds of the ranges with the `*_key` helpers below, which depend on
# this layout, so keep them next to it.
def _cmpkey(epoch, release, pre, post, dev, local):
    # Strip trailing zeros: 1.0.0 compares equal to 1.
    trimmed = _trim_release(release)

    # Fast path: stable release with no local segment.
    if pre == None and post == None and dev == None and local == None:
        return (epoch, trimmed, _STABLE_SUFFIX)

    if pre == None and post == None and dev != None:
        # dev-only (e.g. 1.0.dev1) sorts before all pre-releases.
        pre_rank, pre_n = _PRE_RANK_DEV_ONLY, 0
    elif pre == None:
        pre_rank, pre_n = _PRE_RANK_STABLE, 0
    else:
        pre_rank, pre_n = _PRE_RANK[pre[0]], pre[1]

    post_rank = 0 if post == None else 1
    post_n = 0 if post == None else post[1]

    dev_rank = 1 if dev == None else 0
    dev_n = 0 if dev == None else dev[1]

    suffix = (pre_rank, pre_n, post_rank, post_n, dev_rank, dev_n)

    if local == None:
        return (epoch, trimmed, suffix)

    cmp_local = tuple([
        (seg, "") if type(seg) == "int" else (_LOCAL_STR_RANK, seg)
        for seg in local
    ])

    return (epoch, trimmed, suffix, cmp_local)

# The keys of the versions that bound the ranges in ranges.bzl. They are
# derived from the key of a version without a local segment by changing its
# suffix, which is cheaper than building them with `_cmpkey`. Internal helpers
# for ranges.bzl; not part of the public API.

_DEV0_SUFFIX = (_PRE_RANK_DEV_ONLY, 0, 0, 0, 0, 0)

def dev0_key(epoch, release):
    """Returns the key of `epoch!release.dev0`, the smallest version of it."""
    return (epoch, _trim_release(release), _DEV0_SUFFIX)

def dev0_of_key(v):
    """Returns the key of `v.dev0` for a version `v` that is no pre-release."""
    if v.post == None:
        return (v.key[0], v.key[1], _DEV0_SUFFIX)
    return (v.key[0], v.key[1], v.key[2][:4] + (0, 0))

def next_dev_key(v):
    """Returns the key of `v.dev(N+1)` for a development release `v.devN`."""
    s = v.key[2]
    return (v.key[0], v.key[1], s[:5] + (s[5] + 1,))

def next_post_dev0_key(v):
    """Returns the key of the `.dev0` of the post-release after `v`.

    `v` must not be a development release.
    """
    s = v.key[2]
    post_n = s[3] + 1 if s[2] else 0
    return (v.key[0], v.key[1], s[:2] + (1, post_n, 0, 0))

def next_pre_dev0_key(v):
    """Returns the key of `X{a,b,rc}(N+1).dev0` for a pre-release `v`.

    `v` must be neither a post- nor a development release.
    """
    s = v.key[2]
    return (v.key[0], v.key[1], (s[0], s[1] + 1, 0, 0, 0, 0))

# Above the suffix of a final release and of its post-releases, whose post
# rank is at most 1, and below the next release, whose release tuple is
# longer or larger.
_AFTER_POST_RELEASES_SUFFIX = (_PRE_RANK_STABLE, 0, 2)

def after_post_releases_key(epoch, release):
    """Returns the key between a final release and the release after it.

    Internal helper for ranges.bzl; not part of the public API.

    The key is above the final release `epoch!release`, its post-releases and
    their local versions, and below every other version above them. No
    version has this key, and there is no smallest version above it: e.g.
    `3.13.0.0.1` is below `3.13.0.1`.

    Args:
        epoch: The epoch.
        release: The release tuple.

    Returns:
        A key, comparable with the `key` field of versions.
    """
    return (epoch, _trim_release(release), _AFTER_POST_RELEASES_SUFFIX)

_PRE_NORMALIZATION = {
    "alpha": "a",
    "beta": "b",
    "c": "rc",
    "pre": "rc",
    "preview": "rc",
}

def get_public_key(v):
    """Returns the sort key of a version without its local segment.

    This is the `key` of upstream's `Version.public`: `1.0+abc` and `1.0`
    have the same public key.

    Args:
        v: A version struct returned by `parse`.

    Returns:
        A sort key, comparable with the `key` field of other versions.
    """
    return v.key if v.local == None else v.key[:3]

def make_version(epoch, release, pre, post, dev, local, version_str = ""):
    """Creates a Version struct and calculates its key."""
    key = _cmpkey(epoch, release, pre, post, dev, local)
    return struct(
        version_str = version_str,
        epoch = epoch,
        release = release,
        pre = pre,
        post = post,
        dev = dev,
        local = local,
        key = key,
        is_prerelease = (pre != None or dev != None),
        is_postrelease = (post != None),
        is_devrelease = (dev != None),
    )

_DIGITS_AND_DOT = ".0123456789"

# UTF-8 encodings of the non-ASCII code points for which Python's str.isspace()
# is true. Bazel strings are byte strings, so these show up as multi-character
# sequences. The ASCII ones (" \t\n\r\v\f" and \x1c-\x1f) are listed below.
_UNICODE_WHITESPACE = (
    "\302\205",  # U+0085 NEXT LINE
    "\302\240",  # U+00A0 NO-BREAK SPACE
    "\341\232\200",  # U+1680 OGHAM SPACE MARK
    "\342\200\200",  # U+2000 EN QUAD
    "\342\200\201",  # U+2001 EM QUAD
    "\342\200\202",  # U+2002 EN SPACE
    "\342\200\203",  # U+2003 EM SPACE
    "\342\200\204",  # U+2004 THREE-PER-EM SPACE
    "\342\200\205",  # U+2005 FOUR-PER-EM SPACE
    "\342\200\206",  # U+2006 SIX-PER-EM SPACE
    "\342\200\207",  # U+2007 FIGURE SPACE
    "\342\200\210",  # U+2008 PUNCTUATION SPACE
    "\342\200\211",  # U+2009 THIN SPACE
    "\342\200\212",  # U+200A HAIR SPACE
    "\342\200\250",  # U+2028 LINE SEPARATOR
    "\342\200\251",  # U+2029 PARAGRAPH SEPARATOR
    "\342\200\257",  # U+202F NARROW NO-BREAK SPACE
    "\342\201\237",  # U+205F MEDIUM MATHEMATICAL SPACE
    "\343\200\200",  # U+3000 IDEOGRAPHIC SPACE
)

_ASCII_WHITESPACE = (" ", "\t", "\n", "\r", "\013", "\014", "\034", "\035", "\036", "\037")

# The same characters as one string, for strip(). Always pass them
# explicitly: the no-argument strip() of Bazel 7 also removes the Latin-1
# characters \205 and \240, which are UTF-8 continuation bytes in Bazel's
# byte strings.
_ASCII_WHITESPACE_CHARS = "".join(_ASCII_WHITESPACE)

_UNICODE_WS_LEAD_BYTES = ("\302", "\341", "\342", "\343")

def strip_whitespace(s):
    """Removes leading and trailing whitespace like Python's `str.strip()`.

    Unlike the built-in `strip()`, this also removes UTF-8 encoded Unicode
    whitespace such as U+00A0.

    Args:
        s: The string to strip.

    Returns:
        The stripped string.
    """
    if not s:
        return s
    first = s[0]
    last = s[-1]
    if first > " " and first < "\200" and last > " " and last < "\200":
        return s
    s = s.strip(_ASCII_WHITESPACE_CHARS)

    # Fast path: both ends are ASCII, so there is nothing more to strip.
    if not s or (s[0] < "\200" and s[-1] < "\200"):
        return s

    for _ in range(len(s)):
        if s.startswith(_UNICODE_WHITESPACE):
            for ws in _UNICODE_WHITESPACE:
                if s.startswith(ws):
                    s = s[len(ws):].strip(_ASCII_WHITESPACE_CHARS)
                    break
        elif s.endswith(_UNICODE_WHITESPACE):
            for ws in _UNICODE_WHITESPACE:
                if s.endswith(ws):
                    s = s[:-len(ws)].strip(_ASCII_WHITESPACE_CHARS)
                    break
        else:
            break
    return s

def contains_whitespace(s):
    """Returns True if `s` contains a character that Python's `\\s` matches.

    Args:
        s: The string to check.

    Returns:
        True if the string contains ASCII or UTF-8 encoded Unicode whitespace.
    """
    for ws in _ASCII_WHITESPACE:
        if ws in s:
            return True
    has_lead = False
    for b in _UNICODE_WS_LEAD_BYTES:
        if b in s:
            has_lead = True
            break
    if not has_lead:
        return False
    for ws in _UNICODE_WHITESPACE:
        if ws in s:
            return True
    return False

def find_whitespace(s, start = 0):
    """Returns the index of the first character that Python's `\\s` matches.

    Args:
        s: The string to search.
        start: The index to start the search at.

    Returns:
        The index of the first ASCII or UTF-8 encoded Unicode whitespace
        character at or after `start`, or -1 if there is none.
    """
    n = len(s)
    end = n
    for ws in _ASCII_WHITESPACE:
        i = s.find(ws, start, end)
        if i != -1:
            end = i
    for b in _UNICODE_WS_LEAD_BYTES:
        if s.find(b, start, end) == -1:
            continue
        for ws in _UNICODE_WHITESPACE:
            i = s.find(ws, start, end)
            if i != -1:
                end = i
        break
    return end if end < n else -1

def whitespace_len_at(s, pos):
    """Returns the length of the whitespace character at `s[pos]`, or 0.

    Like Python's `\\s`, this matches ASCII whitespace and UTF-8 encoded
    Unicode whitespace (which is more than one character long in Bazel).

    Args:
        s: The string to check.
        pos: The position to check.

    Returns:
        The number of characters of the whitespace character, or 0 if there
        is none at `pos`.
    """
    if pos >= len(s):
        return 0
    c = s[pos]
    if c < "\200":
        return 1 if c in _ASCII_WHITESPACE else 0
    if s.startswith(_UNICODE_WHITESPACE, pos):
        for ws in _UNICODE_WHITESPACE:
            if s.startswith(ws, pos):
                return len(ws)
    return 0

def lstrip_whitespace(s):
    """Removes leading whitespace like Python's `str.lstrip()`.

    Args:
        s: The string to strip.

    Returns:
        The string without leading ASCII or UTF-8 encoded Unicode whitespace.
    """

    # Fast path: every whitespace character starts with a byte <= " " or
    # >= "\200".
    c = s[:1]
    if c > " " and c < "\200":
        return s
    s = s.lstrip(_ASCII_WHITESPACE_CHARS)
    for _ in range(len(s)):
        n = whitespace_len_at(s, 0)
        if not n:
            break
        s = s[n:]
    return s

def parse_version(version_str):
    """Parses a version string into a struct.

    Leading and trailing whitespace is ignored, like `packaging.version.Version`.

    Args:
        version_str: The version string to parse. Fails if it isn't a valid
            PEP 440 version.

    Returns:
        A struct representing the parsed version, with these fields:

        * `version_str`: the input string without surrounding whitespace.
        * `epoch`: the epoch as an int.
        * `release`: the release segment as a tuple of ints.
        * `pre`: `("a" | "b" | "rc", int)` or None.
        * `post`: `("post", int)` or None.
        * `dev`: `("dev", int)` or None.
        * `local`: the local segment as a tuple of lowercase strings and ints,
          or None.
        * `key`: a sort key. Compare keys to compare versions.
        * `is_prerelease`, `is_postrelease`, `is_devrelease`: bools.
    """
    v = try_parse_version(version_str)
    if v == None:
        _fail_invalid_version(version_str)
    return v

def try_parse_version(version_str):
    """Like `parse_version`, but returns None instead of failing on invalid input.

    Args:
        version_str: The version string to parse.

    Returns:
        A struct representing the parsed version, or None if `version_str` is
        not a valid PEP 440 version.
    """
    return parse_stripped_version(strip_whitespace(version_str))

def parse_stripped_version(version_str):
    """Parses a version string that must not contain any whitespace.

    Args:
        version_str: The version string to parse.

    Returns:
        A struct representing the parsed version, or None if `version_str` is
        not a valid PEP 440 version.
    """
    if version_str and not version_str.lstrip(_DIGITS_AND_DOT):
        parts = version_str.split(".")
        if "" in parts:
            return None
        release = tuple([int(p) for p in parts])
        trimmed = _trim_release(release)
        return struct(
            version_str = version_str,
            epoch = 0,
            release = release,
            pre = None,
            post = None,
            dev = None,
            local = None,
            key = (0, trimmed, _STABLE_SUFFIX),
            is_prerelease = False,
            is_postrelease = False,
            is_devrelease = False,
        )

    return _parse_version_full(version_str)

def _split_digits(s):
    """Splits `s` into its leading ASCII digits and the rest."""
    rest = s.lstrip(_DIGITS)
    return s[:len(s) - len(rest)], rest

def _take_label(s, labels, first_chars):
    """Matches `[._-]?label` at the start of `s`.

    Returns:
        (label, rest), or (None, s) if no label matches.
    """
    if not s:
        return None, s
    c = s[0]
    if c in _SEPARATORS:
        if len(s) < 2 or s[1] not in first_chars:
            return None, s
        t = s[1:]
    elif c in first_chars:
        t = s
    else:
        return None, s
    for label in labels:
        if t.startswith(label):
            return label, t[len(label):]
    return None, s

def _take_number(s):
    """Matches `[._-]?[0-9]*` at the start of `s`.

    Returns:
        (number or None, rest).
    """
    t = s[1:] if s and s[0] in _SEPARATORS else s
    digits, rest = _split_digits(t)
    if digits:
        return int(digits), rest
    return None, t

def _scan_release(s):
    """Matches `v?(?:[0-9]+!)?[0-9]+(?:\\.[0-9]+)*` at the start of lowercase `s`.

    Returns:
        (epoch, release tuple, rest), or None if there is no match.
    """
    if not s:
        return None
    if s[0] == "v":
        s = s[1:]
        if not s:
            return None

    # Fast path: grab the full [0-9.]+ run in one native lstrip when there is
    # no epoch ("!").
    if s[0] in _DIGITS:
        rest = s.lstrip(_DIGITS_AND_DOT)
        n = len(s) - len(rest)
        if not rest.startswith("!"):
            rel_str = s[:n]
            if rel_str[-1] == ".":
                # A trailing dot may start a suffix like ".post1", ".dev0", or ".*".
                rel_str = rel_str[:-1]
                rest = "." + rest
            if rel_str and ".." not in rel_str and rel_str[-1] != ".":
                return 0, tuple([int(p) for p in rel_str.split(".")]), rest

    digits, s = _split_digits(s)
    if not digits:
        return None
    epoch = 0
    if s.startswith("!"):
        rest_digits, rest = _split_digits(s[1:])
        if rest_digits:
            epoch = int(digits)
            digits, s = rest_digits, rest

    release = [int(digits)]
    if s.startswith("."):
        for _ in range(len(s)):
            nxt = s[1:2]
            if not s.startswith(".") or not nxt or nxt not in _DIGITS:
                break
            digits, s = _split_digits(s[1:])
            release.append(int(digits))
    return epoch, tuple(release), s

def _scan_local(s):
    """Matches `[a-z0-9]+(?:[._-][a-z0-9]+)*` at the start of lowercase `s`.

    Returns:
        (local tuple or None, rest).
    """
    local = []
    for _ in range(len(s)):
        rest = s.lstrip(_LOCAL_CHARS)
        part = s[:len(s) - len(rest)]
        if not part:
            break
        local.append(int(part) if not part.lstrip(_DIGITS) else part)
        s = rest
        nxt = s[1:2]
        if not (s and s[0] in _SEPARATORS and nxt and nxt in _LOCAL_CHARS):
            break
        s = s[1:]
    if not local:
        return None, s
    return tuple(local), s

def _scan_suffix(s, allow_local):
    """Matches the pre, post, dev (and optionally local) parts of a version.

    Every optional part is taken greedily, like the regex, at the start of
    lowercase `s`.

    Returns:
        (pre, post, dev, local, rest).
    """
    if not s:
        return None, None, None, None, s

    pre = None
    label, s = _take_label(s, _PRE_LABELS, _PRE_FIRST)
    if label != None:
        number, s = _take_number(s)
        pre = (_PRE_NORMALIZATION.get(label, label), number or 0)
        if not s:
            return pre, None, None, None, s

    post = None
    if s[0] == "-" and len(s) > 1 and s[1] in _DIGITS:
        digits, s = _split_digits(s[1:])
        post = ("post", int(digits))
    else:
        label, s = _take_label(s, _POST_LABELS, _POST_FIRST)
        if label != None:
            number, s = _take_number(s)
            post = ("post", number or 0)
    if not s:
        return pre, post, None, None, s

    dev = None
    label, s = _take_label(s, _DEV_LABELS, "d")
    if label != None:
        number, s = _take_number(s)
        dev = ("dev", number or 0)
        if not s:
            return pre, post, dev, None, s

    local = None
    if allow_local and s[0] == "+":
        local, rest = _scan_local(s[1:])
        if local != None:
            s = rest

    return pre, post, dev, local, s

def _parse_version_full(version_str):
    m = _scan_release(version_str.lower())
    if m == None:
        return None
    epoch, release, s = m
    pre, post, dev, local, s = _scan_suffix(s, True)
    if s:
        return None
    return make_version(epoch, release, pre, post, dev, local, version_str)

_VERSION_DELIMS = ",;) \t\n"

def scan_version_prefix(s, allow_local = True, allow_wildcard = False, min_release_len = 1):
    """Matches a PEP 440 version at the start of `s`, like an unanchored regex.

    Internal helper for the requirement tokenizer; not part of the public API.
    It follows the version part of packaging's specifier regex: no surrounding
    whitespace, and every optional part is taken greedily.

    Args:
        s: The string to match (case-insensitive).
        allow_local: Whether a `+local` segment may follow.
        allow_wildcard: Whether a `.*` suffix may follow the release segment,
            instead of the pre/post/dev/local parts.
        min_release_len: The minimum number of release segments.

    Returns:
        `(length, version)`: the length of the match and the parsed version
        (for a `.*` match, the version without the suffix), or `(0, None)` if
        there is no match.
    """
    if not s:
        return 0, None

    # Fast path for plain numeric releases like "2.31.0" followed by a delimiter.
    if s[0] in _DIGITS:
        rest = s.lstrip(_DIGITS_AND_DOT)
        n = len(s) - len(rest)
        if (not rest or rest[0] in _VERSION_DELIMS) and s[n - 1] != ".":
            prefix = s[:n]
            if ".." not in prefix:
                parts = prefix.split(".")
                if len(parts) < min_release_len:
                    return 0, None
                release = tuple([int(p) for p in parts])
                trimmed = _trim_release(release)
                return n, struct(
                    version_str = prefix,
                    epoch = 0,
                    release = release,
                    pre = None,
                    post = None,
                    dev = None,
                    local = None,
                    key = (0, trimmed, _STABLE_SUFFIX),
                    is_prerelease = False,
                    is_postrelease = False,
                    is_devrelease = False,
                )

    m = _scan_release(s.lower())
    if m == None:
        return 0, None
    epoch, release, rest = m
    if len(release) < min_release_len:
        return 0, None
    if allow_wildcard and rest.startswith(".*"):
        n = len(s) - len(rest)
        return n + 2, make_version(epoch, release, None, None, None, None, s[:n])
    pre, post, dev, local, rest = _scan_suffix(rest, allow_local)
    n = len(s) - len(rest)
    return n, make_version(epoch, release, pre, post, dev, local, s[:n])

def format_version(v, strip_trailing_zero = False):
    """Formats a parsed version, optionally stripping trailing release zeros.

    Internal helper shared with utils.bzl; not part of the public API.

    Args:
        v: A version struct returned by `parse`.
        strip_trailing_zero: Whether to strip trailing zeros from the release
            segment, keeping at least one segment.

    Returns:
        The formatted version string.
    """
    release = v.release
    if strip_trailing_zero and len(release) > 1 and release[-1] == 0:
        trimmed = _trim_release(release)
        release = trimmed if trimmed else (0,)
    s = ".".join([str(x) for x in release])
    if v.epoch != 0:
        s = "{}!{}".format(v.epoch, s)
    if v.pre != None:
        s += "{}{}".format(v.pre[0], v.pre[1])
    if v.post != None:
        s += ".post{}".format(v.post[1])
    if v.dev != None:
        s += ".dev{}".format(v.dev[1])
    if v.local != None:
        s += "+" + ".".join([str(x) for x in v.local])
    return s

def version_to_string(v):
    """Returns the normalized string form of a parsed version.

    This is upstream's `str(Version)`, e.g. `1.0.0-RC1` becomes `1.0.0rc1` and
    `v1!2.0-post3` becomes `1!2.0.post3`. Trailing zeros are kept.

    Args:
        v: A version struct returned by `parse`.

    Returns:
        The normalized version string.
    """
    return format_version(v)

version = struct(
    parse = parse_version,
    try_parse = try_parse_version,
    to_string = version_to_string,
    get_public_key = get_public_key,
)
