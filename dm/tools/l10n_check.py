#!/usr/bin/env python3
"""The string tables of AetherNX's apps in every language, read and checked one way (dm/tools/tests/test_l10n.py, studio/tests/test_studio.py,
companion/tests/test_companion.py, dm/tools/tests/test_launcher_strings.py, dm/tools/i18n_status.py).

A table is <language>.lproj/<Name>.strings ("key" = "text"; per line, comments between) and, for counted texts, <Name>.stringsdict. Two kinds:
  printf   the key is the English text of a source (Localizable, InfoPlist, Settings): a translation takes the key's arguments (%@ %lld, numbered %1$@
           to reorder them);
  fields   the key is a message code (Engine, Tools: dm/tools/messages.py): a translation takes the English template's {name} fields, in any order;
  plain    the key is an English text shown as it is, never a format (the game apps' Settings: the settings list's texts, where % is a percent sign).
A language an app ships (its CFBundleLocalizations) has every key of its reference table (the sources' English keys, which the Italian table holds
complete, or the English templates of a message table), none left over, and a complete plural rule: every CLDR category its language has, for
integers, in each counted entry. A language not shipped yet is a draft: its folder has every table, and what it holds is checked the same way, but
nothing it lacks is an error. An entry marked by a comment `/* review */` right above it is translated and not reviewed yet: counted, not refused.
"""
import json
import plistlib
import re
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
# The languages AetherNX is translated into, English the sources' own; an app ships those it lists in CFBundleLocalizations
LANGUAGES = ['en', 'it', 'es', 'fr', 'de', 'pt-BR', 'pt-PT', 'nl', 'ja', 'zh-Hans', 'zh-Hant', 'ko']
# CLDR plural categories of each language for whole numbers (what a count takes): a counted entry needs every one of them
PLURALS = {'en': {'one', 'other'}, 'de': {'one', 'other'}, 'nl': {'one', 'other'},
           'it': {'one', 'many', 'other'}, 'es': {'one', 'many', 'other'}, 'fr': {'one', 'many', 'other'}, 'pt-BR': {'one', 'many', 'other'},
           'pt-PT': {'one', 'many', 'other'}, 'ja': {'other'}, 'zh-Hans': {'other'}, 'zh-Hant': {'other'}, 'ko': {'other'}}
CATEGORIES = {'zero', 'one', 'two', 'few', 'many', 'other'}

ESCAPES = {'n': '\n', 't': '\t', '"': '"', '\\': '\\'}
ENTRY = re.compile(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";')
ARGUMENT = re.compile(r'%(?:(\d+)\$)?(#@\w+@|lld|ld|d|s|@|%)')
FIELD = re.compile(r'\{([a-z][a-z0-9_]*)\}')
REVIEW = '/* review */'


def unescape(text):
    return re.sub(r'\\(.)', lambda m: ESCAPES[m.group(1)], text)


def strings(path):
    """A .strings file as [(key, text, marked for review)] in file order: comments, and one "key" = "text"; per line, nothing else. Raises ValueError on
    anything else"""
    pairs, review = [], False
    text = Path(path).read_text(encoding='utf-8')
    for chunk in re.split(r'(/\*.*?\*/)', text, flags=re.S):
        if chunk.startswith('/*'):
            review = chunk.strip() == REVIEW
            continue
        for line in chunk.splitlines():
            if not line.strip(): continue
            m = ENTRY.fullmatch(line.strip())
            if not m: raise ValueError(f'{path}: not "key" = "text";: {line}')
            pairs.append((unescape(m.group(1)), unescape(m.group(2)), review))
            review = False
    return pairs


def stringsdict(path):
    """A .stringsdict as {key: entry}; {} when there is none"""
    path = Path(path)
    if not path.is_file(): return {}
    with open(path, 'rb') as f: data = plistlib.load(f)
    if not isinstance(data, dict): raise ValueError(f'{path}: not a dictionary')
    return data


def read_back(path):
    """The keys of a .strings file as Foundation reads it (plutil), or None without plutil"""
    try: r = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(path)], capture_output=True, text=True)
    except OSError: return None
    if r.returncode: raise ValueError(f'{path}: plutil cannot read it: {r.stderr.strip()}')
    return set(json.loads(r.stdout))


def arguments(text):
    """The printf arguments a text takes, in the order they are passed: %@ %lld %d %s (a stringsdict variable %#@name@ as one), or numbered (%1$@) in any
    order"""
    found = [(n, 'lld' if kind.startswith('#@') else kind) for n, kind in ARGUMENT.findall(text) if kind != '%']
    if any(n for n, _ in found): return [kind for _, kind in sorted(found, key=lambda f: int(f[0]) if f[0] else 0)]
    return [kind for _, kind in found]


def positions(text):
    """{position: type} of a text's printf arguments: numbered (%2$@) as numbered, the others in their order"""
    out, n = {}, 0
    for num, kind in ARGUMENT.findall(text):
        if kind == '%': continue
        n += 1
        out[int(num) if num else n] = 'lld' if kind.startswith('#@') else kind
    return out


def expansions(entry):
    """[(category, the format with that form of one variable in place)] of a counted entry: each form of each variable, the others as their count"""
    fmt = entry.get('NSStringLocalizedFormatKey', '')
    variables = re.findall(r'%(?:\d+\$)?#@(\w+)@', fmt)
    out = []
    for name in variables:
        spec = entry.get(name) if isinstance(entry.get(name), dict) else {}
        for category, form in spec.items():
            if category not in CATEGORIES or not isinstance(form, str): continue
            text = fmt
            for other in variables:
                text = re.sub(r'%(\d+\$)?#@' + other + '@', (lambda m, form=form: form) if other == name else (lambda m: f'%{m.group(1) or ""}lld'), text)
            out.append((category, text))
    return out


def fields(text):
    return set(FIELD.findall(text))


def shipped(path):
    """The languages an app lists in CFBundleLocalizations: its Info.plist (a template with @VERSION@ is read as text), or its XcodeGen project.yml"""
    text = Path(path).read_text(encoding='utf-8')
    if path.name == 'project.yml':
        m = re.search(r'^\s*CFBundleLocalizations:\s*\[([^\]]*)\]', text, re.M)
        return [x.strip() for x in m.group(1).split(',')] if m else []
    m = re.search(r'<key>CFBundleLocalizations</key>\s*<array>(.*?)</array>', text, re.S)
    return re.findall(r'<string>([^<]+)</string>', m.group(1)) if m else []


def excluded(project):
    """The .lproj folders an XcodeGen project leaves out of its sources (a language not shipped yet): every `- <code>.lproj` of its excludes lists"""
    return sorted(set(re.findall(r'\b([A-Za-z-]+)\.lproj\b', '\n'.join(re.findall(r'excludes:\s*\[([^\]]*)\]', Path(project).read_text(encoding='utf-8'))))))


def plural_problems(entry, language, kind, reference=None):
    """What is wrong with one counted entry of a .stringsdict: a category its language needs and lacks, one no language has, other arguments than the
    reference's"""
    out = []
    fmt = entry.get('NSStringLocalizedFormatKey')
    if not isinstance(fmt, str): return ['no NSStringLocalizedFormatKey']
    variables = re.findall(r'%(?:\d+\$)?#@(\w+)@', fmt)
    if not variables: return [f'NSStringLocalizedFormatKey {fmt!r} names no %#@variable@']
    for name in variables:
        spec = entry.get(name)
        if not isinstance(spec, dict) or spec.get('NSStringFormatSpecTypeKey') != 'NSStringPluralRuleType':
            out.append(f'{name}: no NSStringPluralRuleType'); continue
        forms = {k: v for k, v in spec.items() if k in CATEGORIES}
        if unknown := set(spec) - CATEGORIES - {'NSStringFormatSpecTypeKey', 'NSStringFormatValueTypeKey'}: out.append(f'{name}: not a plural category: {sorted(unknown)}')
        if missing := PLURALS[language] - set(forms): out.append(f'{name}: no {", ".join(sorted(missing))} (the plural rule of {language})')
        for category, form in forms.items():
            if not isinstance(form, str) or not form.strip(): out.append(f'{name}.{category}: empty'); continue
            if kind == 'fields':
                if '%' in form: out.append(f'{name}.{category}: a % in a counted form')
                if reference is not None:
                    want = set().union(*(fields(t) for t in reference)) if isinstance(reference, list) else fields(reference)
                    have = fields(form)
                    if have - want or (want - {'count'}) - have or ('count' not in have and category == 'other' and 'count' in want):
                        out.append(f'{name}.{category}: fields {sorted(have)}, the English takes {sorted(want)}')
            else:
                extra = [a for a in arguments(form) if a != 'lld']
                if extra and not re.search(r'%\d+\$', form): out.append(f'{name}.{category}: arguments beside the count need their numbers (%2$@)')
    return out


def check(language, kind, table, ref_strings, ref_dict, path_strings, path_dict, complete):
    """[problem] of one table of one language. ref_strings: {key: English text or template} the table must have (the .strings part); ref_dict: {key: the
    English forms ([text] for a printf key, the English entry's forms for a message code)} its counted part; complete: whether every key must be there"""
    out = []
    try: pairs = strings(path_strings) if Path(path_strings).is_file() else None
    except ValueError as e: return [str(e)]
    if pairs is None: return [f'{table}: no {Path(path_strings).name}']
    keys = [k for k, _, _ in pairs]
    if twice := sorted({k for k in keys if keys.count(k) > 1}): out.append(f'{table}: keys given twice (only the later text shows): {twice}')
    back = read_back(path_strings)
    if back is not None and back != set(keys): out.append(f'{table}: keys plutil does not read back as written: {sorted(set(keys) ^ back)}')
    try: counted = stringsdict(path_dict)
    except (ValueError, plistlib.InvalidFileException) as e: return out + [str(e)]
    have = set(keys) | set(counted)
    if complete:
        if missing := sorted(set(ref_strings) - have): out.append(f'{table}: {len(missing)} texts with no translation: {missing[:20]}')
        if missing := sorted(set(ref_dict) - set(counted)): out.append(f'{table}: {len(missing)} counted texts with no plural forms in {Path(path_dict).name}: {missing[:20]}')
    if unused := sorted(have - set(ref_strings) - set(ref_dict)): out.append(f'{table}: {len(unused)} translations of keys no source uses: {unused[:20]}')
    for key, text, _ in pairs:
        if key not in ref_strings and key not in ref_dict: continue
        if not text.strip(): out.append(f'{table}: an empty translation of {key!r}'); continue
        if kind == 'plain': continue
        if kind == 'printf':
            if arguments(text) != arguments(key): out.append(f'{table}: {key!r}: arguments {arguments(text)}, the key takes {arguments(key)} (reordered ones need their numbers: %1$@)')
            if '%' in ARGUMENT.sub('', key + text): out.append(f'{table}: {key!r}: an argument the checks do not know')
        else:
            want = fields(ref_strings.get(key, ''))
            if fields(text) != want: out.append(f'{table}: {key}: fields {sorted(fields(text))}, the English takes {sorted(want)}')
    for key, entry in counted.items():
        if key not in ref_dict: continue
        if not isinstance(entry, dict): out.append(f'{table}: {key!r}: not a dictionary'); continue
        if kind == 'printf':
            # Each form, put in the format, takes the key's arguments at their positions: the other form all of them, another form may leave some out
            # (one: "A folder is not recognised as a game. It says: %2$@")
            want = positions(key)
            for category, text in expansions(entry):
                got = positions(text)
                if any(want.get(n) != t for n, t in got.items()) or (category == 'other' and got != want):
                    out.append(f'{table}: {key!r}: the {category} form takes {sorted(got.items())}, the key {sorted(want.items())}')
        out += [f'{table}: {key!r}: {p}' for p in plural_problems(entry, language, kind, ref_dict.get(key))]
    return out


def reviews(path):
    """How many entries of a .strings file are marked /* review */"""
    try: return sum(1 for _, _, r in strings(path) if r) if Path(path).is_file() else 0
    except ValueError: return 0


def forms_of(entry):
    """The English forms of a counted message entry (Engine, Tools: one variable, count)"""
    spec = entry.get('count') or next((v for v in entry.values() if isinstance(v, dict)), {})
    return [v for k, v in spec.items() if k in CATEGORIES]


# ---- the apps' tables ----

def app_tables():
    """Each app's tables: (app, folder holding <language>.lproj, the file that lists its languages, [(table, kind, has an English file of its own)])"""
    return [
        ('Studio', REPO / 'studio/Resources', REPO / 'studio/Info.plist', [('Localizable', 'printf'), ('InfoPlist', 'printf'), ('Tools', 'fields')]),
        ('Companion', REPO / 'companion/Resources', REPO / 'companion/project.yml', [('Localizable', 'printf'), ('InfoPlist', 'printf')]),
        ('Engine messages', REPO / 'dm/i18n', REPO / 'studio/Info.plist', [('Engine', 'fields')]),
        ('Game apps', REPO / 'dm/ios/Sources', REPO / 'dm/ios/project.yml', [('Localizable', 'printf'), ('Settings', 'plain')]),
    ]


def reference(folder, table, kind):
    """(the keys a table has to hold {key: English}, its counted keys {key: English forms}): for a message table, its English templates; for a source
    table, the Italian one, which the tests hold to every key the compiler finds in the sources"""
    if kind == 'fields':
        en = folder / 'en.lproj'
        return ({k: t for k, t, _ in strings(en / f'{table}.strings')}, {k: forms_of(e) for k, e in stringsdict(en / f'{table}.stringsdict').items()})
    it = folder / 'it.lproj'
    return ({k: k for k, _, _ in strings(it / f'{table}.strings')}, {k: [k] for k in stringsdict(it / f'{table}.stringsdict')})


def files_of(folder, table, language):
    lproj = folder / f'{language}.lproj'
    return lproj / f'{table}.strings', lproj / f'{table}.stringsdict'
