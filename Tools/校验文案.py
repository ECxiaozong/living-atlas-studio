"""Check the Swift accessors and every translation against the development catalogs."""
import collections
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "Sources"
BANNED = ("画布", "白板", "设计画板", "图版", "画布入口", "移除入口", "定位入口", "入口", "地域", "受管资产", "受管备份",
          "文本快照", "操作对象", "参照对象", "聊天原档", "原档", "弱关联", "跟随当前", "共享入口", "引用入口",
          "工作区", "画布对象", "主题地域", "聊天档案")
ENTRY = re.compile(r'\s+|/\*.*?\*/|//[^\n]*|("(?:\\.|[^"\\])*")\s*=\s*"(?:\\.|[^"\\])*"\s*;', re.S)
CALL = re.compile(r'\btr\("([^"]+)"([^()]*)\)')
FORMAT = re.compile(r'%(?:%|(?:(\d+)\$)?(@|lld|llu|ld|lu|d|u|f))')


def read_table(path):
    # Foundation's parser decides syntax validity. It coalesces duplicate keys,
    # so check the original entries before trusting its dictionary.
    parsed = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", "--", path])
    table = json.loads(parsed)
    text = path.read_text()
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
        if path.parent.name == "zh-Hans.lproj":
            forbidden = [word for word in BANNED if word in value]
            if forbidden or "..." in value or re.search(r'(?<!Living )\bAtlas\b', value):
                raise ValueError(f"{path}: {key}: {forbidden} {value}")
    return table


def signature(value, count):
    if not count:
        # Format-free labels can contain an ordinary percent sign.
        if re.search(r'%(?:\d+\$)?(?:@|lld|llu|ld|lu|d|u|f)', value):
            raise ValueError(f"unexpected placeholder in {value}")
        return []
    specs = []
    pos = 0
    while (pos := value.find("%", pos)) >= 0:
        spec = FORMAT.match(value, pos)
        if not spec:
            raise ValueError(f"invalid format near {value[pos:]}")
        if spec[2]:
            specs.append((int(spec[1]) if spec[1] else None, spec[2]))
        pos = spec.end()
    if any(index is not None for index, _ in specs):
        if sorted(index or 0 for index, _ in specs) != list(range(1, count + 1)):
            raise ValueError(f"invalid positional arguments in {value}")
        specs.sort()
    return [kind for _, kind in specs]


def check(target, accessor_files):
    catalog = ROOT / target / "Resources"
    source = read_table(catalog / "zh-Hans.lproj/Localizable.strings")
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
                params = dict(re.findall(r"_ (\w+): (String|Int64|Int|Double)\b", decl))
                abi = {"String": "@", "Int": "ld", "Int64": "lld", "Double": "f"}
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
    for language in sorted(catalog.glob("*.lproj")):
        path = language / "Localizable.strings"
        translation = read_table(path)
        if source.keys() != translation.keys():
            raise ValueError(f"{path}: unmatched keys {sorted(source.keys() ^ translation.keys())}")
        for key, types in expected.items():
            count = len(types)
            spec = signature(translation[key], count)
            if spec != types or spec != signature(source[key], count):
                raise ValueError(f"{path}: {key}: expected {count} matching placeholders, got {spec}")
    print(f"{target}: {len(source)} keys")
    return {path.name for path in catalog.glob("*.lproj")}


if __name__ == "__main__":
    ui = check("LivingAtlas", ["LivingAtlas/AtlasL10n.swift"])
    core = check("AtlasCore", ["AtlasCore/CoreL10n.swift", "AtlasIPC/IPCL10n.swift"])

    if ui != core:
        raise ValueError(f"Missing translation directories: {sorted(ui ^ core)}")
