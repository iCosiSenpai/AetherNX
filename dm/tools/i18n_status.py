#!/usr/bin/env python3
"""What each language still lacks, per app and per table (dm/tools/l10n_check.py): the texts with no translation, the translations of texts no source
has any more, the problems of what is there (arguments, plural forms), and the entries marked /* review */. For a translator, and for the release gate
(a language ships when it lacks nothing and has nothing left to review).
  python3 dm/tools/i18n_status.py                   a summary: one line per language and table
  python3 dm/tools/i18n_status.py --language de     that language's lists in full
  python3 dm/tools/i18n_status.py --json            all of it as JSON
The reference of a table is what every language must hold: the English templates of a message table (Engine, Tools), and for a table keyed by the
sources' English (Localizable, InfoPlist, Settings) the Italian table, which the apps' tests hold to every key the compiler finds in the sources."""
import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import l10n_check as l10n   # noqa: E402


def status():
    rows = []
    for app, folder, listing, tables in l10n.app_tables():
        shipped = l10n.shipped(listing)
        for table, kind in tables:
            ref, counted = l10n.reference(folder, table, kind)
            for code in l10n.LANGUAGES:
                if code == 'en' and kind != 'fields': continue   # the sources' own language
                s, d = l10n.files_of(folder, table, code)
                have = ({k for k, _, _ in l10n.strings(s)} if s.is_file() else set()) | set(l10n.stringsdict(d))
                rows.append({'app': app, 'table': table, 'language': code, 'shipped': code in shipped, 'total': len(set(ref) | set(counted)),
                             'missing': sorted((set(ref) | set(counted)) - have), 'unused': sorted(have - set(ref) - set(counted)),
                             'problems': [p for p in l10n.check(code, kind, table, ref, counted, s, d, complete=False) if 'no source uses' not in p],
                             'review': l10n.reviews(s)})
    return rows


def main(argv=None):
    ap = argparse.ArgumentParser(description='What each language still lacks, per app and per table (dm/tools/l10n_check.py)')
    ap.add_argument('--language', choices=l10n.LANGUAGES)
    ap.add_argument('--json', action='store_true')
    args = ap.parse_args(argv)
    rows = [r for r in status() if not args.language or r['language'] == args.language]
    if args.json:
        print(json.dumps(rows, ensure_ascii=False, indent=1)); return 0
    for r in rows:
        done = r['total'] - len(r['missing'])
        mark = 'shipped' if r['shipped'] else 'draft'
        print(f"{r['app']:16} {r['table']:12} {r['language']:8} {mark:8} {done:5}/{r['total']:<5} missing {len(r['missing']):5}  unused {len(r['unused']):4}  "
              f"problems {len(r['problems']):3}  to review {r['review']:4}")
        if args.language:
            for name in ('missing', 'unused', 'problems'):
                for item in r[name]: print(f'    {name}: {item}')
    return 1 if any(r['shipped'] and (r['missing'] or r['problems']) for r in rows) else 0


if __name__ == '__main__':
    sys.exit(main())
