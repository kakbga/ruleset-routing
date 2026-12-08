from pathlib import Path
from urllib.request import Request, urlopen
import sys
import time


ROOT = Path(__file__).resolve().parents[1]
# Blackmatrix7 sets are downloaded for both Clash and Quantumult X.
BLACKMATRIX7_BASE = 'https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/{client}/{name}/{name}.list'
BLACKMATRIX7_NAMES = ['Lan', 'Direct', 'Advertising', 'Privacy', 'OpenAI', 'Claude', 'Gemini', 'TikTok', 'Google', 'SteamCN', 'Telegram', 'GlobalMedia', 'BiliBili', 'Proxy', 'Apple', 'China', 'WeChat',]
# Loyalsoldier text rules. Each name produces {name}.yaml in the Clash ruleset folder.
LOYALSOLDIER_BASE = 'https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/{name}.txt'
LOYALSOLDIER_NAMES = ['applications',]

FETCH_ATTEMPTS = 3
FETCH_BACKOFF_SECONDS = 5
# Refuse to overwrite a generated file when the new rule count is too far from
# the checked-out version. This catches truncated responses and HTML error pages.
MIN_RULE_RATIO = 0.5
MAX_RULE_RATIO = 3.0
# Small lists need absolute growth room so a handful of new rules is not
# rejected by the ratio cap.
MAX_RULE_GROWTH_SLACK = 50
QX_RULE_TYPES = {
    'HOST', 'HOST-SUFFIX', 'HOST-KEYWORD', 'HOST-WILDCARD',
    'IP-CIDR', 'IP6-CIDR', 'IP-CIDR6', 'IP-ASN', 'USER-AGENT',
    'URL-REGEX', 'GEOIP',
}


def fetch_url(url):
    last_error = None
    for attempt in range(1, FETCH_ATTEMPTS + 1):
        try:
            request = Request(url, headers={'User-Agent': 'ruleset-routing'})
            with urlopen(request, timeout=40) as response:
                text = response.read().decode('utf-8-sig')
            head = text.lstrip()[:512].lower()
            if not head:
                raise ValueError('empty response')
            if head.startswith('<') or '<html' in head:
                raise ValueError('HTML response instead of rules')
            return text
        except Exception as error:
            last_error = error
            print(
                f'Fetch attempt {attempt}/{FETCH_ATTEMPTS} failed for {url}: {error}',
                file=sys.stderr,
            )
            if attempt < FETCH_ATTEMPTS:
                time.sleep(FETCH_BACKOFF_SECONDS * attempt)
    raise RuntimeError(f'Unable to fetch {url}: {last_error}')


def fetch(client, name):
    return fetch_url(BLACKMATRIX7_BASE.format(client=client, name=name))


def clean(text):
    out, seen = [], set()
    for line in text.splitlines():
        rule = line.strip()
        if not rule or rule.startswith('#') or rule == 'payload:':
            continue
        if rule.startswith('- '):
            rule = rule[2:].strip()
        if len(rule) >= 2 and rule[0] == rule[-1] and rule[0] in "'\"":
            rule = rule[1:-1]
        if not rule:
            continue
        key = rule.casefold()
        if key not in seen:
            seen.add(key)
            out.append(rule)
    return out


def validate_rules(rules, source):
    for rule in rules:
        rule_type, separator, value = rule.partition(',')
        if not separator or not rule_type.strip() or not value.strip():
            raise RuntimeError(f'{source}: invalid rule line: {rule[:120]!r}')


def count_rules(path):
    """Count rules in an existing generated file, or return None."""
    if not path.is_file():
        return None
    count = 0
    for line in path.read_text(encoding='utf-8', errors='replace').splitlines():
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if path.suffix == '.yaml':
            if line.startswith('- '):
                count += 1
        else:
            count += 1
    return count


def check_rule_count(path, new_count):
    previous = count_rules(path)
    if not previous:
        return
    ratio = new_count / previous
    if ratio < MIN_RULE_RATIO:
        raise RuntimeError(
            f'{path.name}: rule count dropped from {previous} to {new_count} '
            f'({ratio:.2f}x); refusing to overwrite'
        )
    upper = max(previous * MAX_RULE_RATIO, previous + MAX_RULE_GROWTH_SLACK)
    if new_count > upper:
        raise RuntimeError(
            f'{path.name}: rule count grew from {previous} to {new_count} '
            f'({ratio:.2f}x); refusing to overwrite'
        )


def looks_like_generated_yaml(path):
    try:
        lines = path.read_text(encoding='utf-8-sig', errors='replace').splitlines()
    except OSError as error:
        print(f'Cannot read {path}: {error}', file=sys.stderr)
        return False
    first = next((line.strip() for line in lines if line.strip()), '')
    if first != 'payload:':
        return False
    rules = 0
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith('#'):
            continue
        if line.startswith('  - '):
            rules += 1
        elif stripped != 'payload:':
            return False
    return rules > 0


def looks_like_generated_qx(path):
    try:
        lines = path.read_text(encoding='utf-8-sig', errors='replace').splitlines()
    except OSError as error:
        print(f'Cannot read {path}: {error}', file=sys.stderr)
        return False
    rules = 0
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith('#'):
            continue
        if ',' not in stripped:
            return False
        rule_type = stripped.split(',', 1)[0].strip().upper()
        if rule_type not in QX_RULE_TYPES:
            return False
        rules += 1
    return rules > 0


def remove_stale_outputs(directory, suffix, expected_names):
    """Delete generated-looking files that are no longer in the output set."""
    for path in sorted(directory.iterdir()):
        if path.name in expected_names:
            continue
        if not path.is_file() or path.is_symlink():
            continue
        if path.suffix != suffix:
            continue
        if suffix == '.yaml':
            generated = looks_like_generated_yaml(path)
        else:
            generated = looks_like_generated_qx(path)
        if not generated:
            print(f'Leaving unrecognized file in place: {path}', file=sys.stderr)
            continue
        path.unlink()
        print(f'Removed stale generated file: {path}')


def main():
    clash_dir = ROOT / 'clash-verge-rev/ruleset'
    qx_dir = ROOT / 'quantumultx/ruleset'
    clash_dir.mkdir(parents=True, exist_ok=True)
    qx_dir.mkdir(parents=True, exist_ok=True)

    # Prevent two upstream sources from writing the same output filename.
    name_overlap = set(BLACKMATRIX7_NAMES) & set(LOYALSOLDIER_NAMES)
    if name_overlap:
        raise ValueError(f'Rule names overlap between sources: {sorted(name_overlap)}')

    # Download, clean and validate every source before writing a single file.
    generated = {}
    for name in BLACKMATRIX7_NAMES:
        clash = clean(fetch('Clash', name))
        qx = clean(fetch('QuantumultX', name))
        if not clash or not qx:
            raise RuntimeError(f'Empty source for {name}; no files written')
        validate_rules(clash, f'{name} Clash')
        validate_rules(qx, f'{name} QuantumultX')
        clash_path = clash_dir / f'{name}.yaml'
        qx_path = qx_dir / f'{name}.list'
        check_rule_count(clash_path, len(clash))
        check_rule_count(qx_path, len(qx))
        generated[clash_path] = 'payload:\n' + ''.join(f'  - {rule}\n' for rule in clash)
        generated[qx_path] = '\n'.join(qx) + '\n'
        print(f'{name}: Clash {len(clash)}, QuantumultX {len(qx)}')

    for name in LOYALSOLDIER_NAMES:
        source_rules = clean(fetch_url(LOYALSOLDIER_BASE.format(name=name)))
        if not source_rules:
            raise RuntimeError(f'Empty Loyalsoldier source for {name}; no files written')
        validate_rules(source_rules, f'{name} Loyalsoldier')
        output = clash_dir / f'{name}.yaml'
        check_rule_count(output, len(source_rules))
        generated[output] = 'payload:\n' + ''.join(f'  - {rule}\n' for rule in source_rules)
        print(f'{name}: Loyalsoldier {len(source_rules)}')

    if not generated:
        raise RuntimeError('No rules generated; refusing to clean up existing files')

    for path, content in generated.items():
        path.write_text(content, encoding='utf-8')

    clash_expected = {f'{name}.yaml' for name in BLACKMATRIX7_NAMES + LOYALSOLDIER_NAMES}
    qx_expected = {f'{name}.list' for name in BLACKMATRIX7_NAMES}
    remove_stale_outputs(clash_dir, '.yaml', clash_expected)
    remove_stale_outputs(qx_dir, '.list', qx_expected)


if __name__ == '__main__':
    main()
