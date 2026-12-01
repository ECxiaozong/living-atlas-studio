"""Check the Swift accessors and every translation against the development catalogs."""
import collections
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "Sources"
BANNED = ("画布", "白板", "设计画板", "图版", "画布入口", "移除入口", "定位入口", "入口", "地域", "受管资产", "受管备份",
          "文本快照", "操作对象", "参照对象", "聊天原档", "原档", "弱关联", "跟随当前", "共享入口", "引用入口",
          "工作区", "画布对象", "主题地域", "聊天档案")
ENTRY = re.compile(r'\s+|/\*.*?\*/|//[^\n]*|("(?:\\.|[^"\\])*")\s*=\s*"(?:\\.|[^"\\])*"\s*;', re.S)
CALL = re.compile(r'\btr\("([^"]+)"([^()]*)\)')
# Fixed-width printf conversions used by the typed Swift accessors.
FORMAT = re.compile(
    r"%(?:%|(?:(?P<index>[1-9]\d*)\$)?(?P<style>[-+#0 ']*\d*(?:\.\d+)?)"
    r"(?P<kind>@|(?:hh|h|ll|l|j|z|t)?[diouxX]|[aAeEfFgGcCsSp]))"
)
HAN = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\U00020000-\U000323af]")
# The font picker may include the typeface’s original registered name.
ORIGINAL_NAMES = {"center.fontWenkai": "霞鹜文楷", "center.readingFontHint": "霞鹜文楷"}


def read_table(path):
    # Foundation's parser decides syntax validity. It coalesces duplicate keys,
    # so check the original entries before trusting its dictionary.
    subprocess.run(["plutil", "-lint", "--", path], check=True, stdout=subprocess.PIPE)
    parsed = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", "--", path])
    table = json.loads(parsed)
    text = path.read_text(encoding="utf-8")
    pos = 0
    keys = []
    while pos < len(text):
        token = ENTRY.match(text, pos)
        if not token:
            raise ValueError(f"{path}:{text.count(chr(10), 0, pos) + 1}: invalid entry")
        if token[1]:
            keys.append(json.loads(token[1]))
        pos = token.end()
    duplicates = [key for key, count in collections.Counter(keys).items() if count > 1]
    if duplicates or set(keys) != table.keys():
        raise ValueError(f"{path}: duplicate or unrecognized keys {duplicates}")
    for key, value in table.items():
        if not key.strip() or not isinstance(value, str) or not value.strip() or key == value:
            raise ValueError(f"{path}: empty key/value or untranslated key {key!r}")
        if path.parent.name == "en.lproj":
            name = ORIGINAL_NAMES.get(key)
            if HAN.search(value.replace(name, "") if name else value):
                raise ValueError(f"{path}: {key}: untranslated Chinese in {value!r}")
        if path.parent.name == "zh-Hans.lproj":
            forbidden = [word for word in BANNED if word in value]
            if forbidden or "..." in value or re.search(r'(?<!Living )\bAtlas\b', value):
                raise ValueError(f"{path}: {key}: {forbidden} {value}")
    return table


def signature(value, formatted):
    """Return conversions in argument order and the locations of escaped percents."""
    specs = []
    percents = []
    pos = 0
    while (pos := value.find("%", pos)) >= 0:
        if not formatted and value.startswith("% ", pos):
            # "100% complete" is a label, not a space-flagged %c conversion.
            pos += 1
            continue
        match = FORMAT.match(value, pos)
        if not match:
            if formatted:
                raise ValueError(f"invalid format near {value[pos:]!r}")
            pos += 1  # A plain label can contain a literal percent sign.
            continue
        if match[0] == "%%":
            percents.append(len(specs))
        else:
            index = int(match["index"]) if match["index"] else None
            specs.append((index, match["kind"], match["style"]))
        pos = match.end()
    positional = any(index is not None for index, _, _ in specs)
    if positional:
        if sorted(index or 0 for index, _, _ in specs) != list(range(1, len(specs) + 1)):
            raise ValueError(f"invalid positional arguments in {value!r}")
        specs.sort()
    return [(kind, style) for _, kind, style in specs], percents, positional


def check_accessors(target, source, accessor_files):
    expected = {}
    for swift in (ROOT / target).glob("*.swift"):
        for number, line in enumerate(swift.read_text().splitlines(), 1):
            if re.search(r'(?:\b(?:Button|Text|Label|Menu|Toggle|TextField|AtlasTextField|AtlasSectionCard|AtlasSheetHeader|accessibilityLabel|help|invalid|organizationError|ChatImportError)\(\s*(?:title:\s*)?)"[^"\\]*[\u3400-\u9fff]', line):
                raise ValueError(f"{swift}:{number}: hard-coded display text")
            # Keys stay stable across catalog revisions. Search synonyms are input-only.
            if str(swift.relative_to(ROOT)) not in accessor_files:
                for literal in re.findall(r'"((?:\\.|[^"\\])*)"', line):
                    if literal in source:
                        raise ValueError(f"{swift}:{number}: bare localization key {literal}")
                    # An accessor's historical Chinese identifier can occur inside interpolation.
                    visible = re.sub(r'(?:Atlas|Core)L10n\.\w+\.\w+', '', literal)
                    if any(word in visible for word in ("画布", "白板", "设计画板")):
                        if swift.name == "CanvasCommandPalette.swift" and literal in {"画布", "白板"} and "term.replacingOccurrences" in line:
                            continue
                        raise ValueError(f"{swift}:{number}: obsolete board terminology")
            if str(swift.relative_to(ROOT)) not in accessor_files and re.search(r'\btr\(\s*"', line):
                raise ValueError(f"{swift}:{number}: missing typed accessor")
    for accessor in accessor_files:
        text = (ROOT / accessor).read_text()
        for match in CALL.finditer(text):
            key, arguments = match.groups()
            count = arguments.count(",")
            if key in expected:
                raise ValueError(f"{accessor}: duplicate accessor {key}")
            types = []
            if count:
                decl = text[text.rfind("static func ", 0, match.start()):match.start()]
                params = dict(re.findall(r"_ (\w+): (String|Int64|Int32|Int|Double)\b", decl))
                abi = {"String": "@", "Int": "ld", "Int64": "lld", "Int32": "d", "Double": "f"}
                types = [abi[params[name.strip()]] for name in arguments.split(",")[1:]]
                if len(params) != count:
                    raise ValueError(f"{accessor}: {key}: accessor argument count mismatch")
            expected[key] = types
        # Every lookup must be a literal in the checked accessors; calls from
        # feature code go through their typed properties and functions.
        if len(CALL.findall(text)) != len(re.findall(r'(?<!func )\btr\(', text)):
            raise ValueError(f"{accessor}: dynamic lookup")
    if source.keys() != expected.keys():
        raise ValueError(f"{target}: unmatched keys {sorted(source.keys() ^ expected.keys())}")
    return expected


def check(catalog, accessors):
    target = catalog.relative_to(ROOT).parts[0]
    source = read_table(catalog / "zh-Hans.lproj/Localizable.strings")
    expected = check_accessors(target, source, accessors) if accessors else {}
    languages = {path.stem for path in catalog.glob("*.lproj")}
    if "en" not in languages:
        raise ValueError(f"{catalog}: missing en.lproj")
    counts = []
    for language in sorted(languages):
        path = catalog / f"{language}.lproj/Localizable.strings"
        translation = source if language == "zh-Hans" else read_table(path)
        if source.keys() != translation.keys():
            raise ValueError(f"{path}: missing {sorted(source.keys() - translation.keys())}, "
                             f"extra {sorted(translation.keys() - source.keys())}")
        for key, value in source.items():
            types = expected.get(key)
            formatted = bool(types) if types is not None else bool(FORMAT.search(value))
            try:
                source_specs, source_percents, source_positional = signature(value, formatted)
                specs, percents, positional = signature(translation[key], formatted)
            except ValueError as error:
                raise ValueError(f"{path}: {key}: {error}") from error
            if types is not None and [kind for kind, _ in source_specs] != types:
                raise ValueError(f"{target}: {key}: expected accessor types {types}, got {source_specs}")
            # Explicit argument indices allow reordering, including moving a
            # percentage with its argument. Literal percent counts still match.
            if source_positional or positional:
                same_percents = len(percents) == len(source_percents)
            else:
                same_percents = percents == source_percents
            if specs != source_specs or not same_percents:
                raise ValueError(f"{path}: {key}: format mismatch: {value!r} vs {translation[key]!r}")
        counts.append(f"{language} {len(translation)}")
    print(f"{target}: {', '.join(counts)} keys")
    return languages


def main():
    accessors = {
        ROOT / "LivingAtlas/Resources": ["LivingAtlas/AtlasL10n.swift"],
        ROOT / "AtlasCore/Resources": ["AtlasCore/CoreL10n.swift", "AtlasIPC/IPCL10n.swift"],
    }
    # AtlasIPC links to AtlasCore/Resources. Check each physical catalog once.
    catalogs = set(accessors) | {p.parent.parent for p in ROOT.rglob("zh-Hans.lproj/Localizable.strings")}
    languages = [check(path, accessors.get(path)) for path in sorted(catalogs)]
    if any(group != languages[0] for group in languages):
        raise ValueError("Localization directories differ between modules")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
