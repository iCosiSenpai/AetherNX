"""Messages in the player's language (dm/tools/messages.py, docs/frontends.md): the engine's catalog and the sources that use it. Every code a source
names is in the catalog and is given exactly its template's arguments; every code is used; a code keeps its arguments for good (the ledger
dm/i18n/engine_codes.tsv); the English tables are the catalog's; the JSON a front end reads carries <field>_i18n beside an English field; and the
count of message sites still written as English literals only goes down (RATCHET). test_tool_messages.py checks the tool's catalog the same way."""
import ast
import importlib
import json
from pathlib import Path
import re
import subprocess
import sys
from typing import TYPE_CHECKING
import unittest

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'dm' / 'tools'))
import messages   # noqa: E402

FRONTENDS = REPO / 'docs' / 'frontends.md'
# Message sites still written as English literals (a say, a stage, a step, a summary or an error raised with an f-string or a string), per file: the
# count may only go down. Code a message with E('code', …) and lower its number here; the test says when it is lower than written
RATCHET = {
    'scripts/build_ipa_from_nsp.py': 270,
    'scripts/pack_nup.py': 57,
    'scripts/pack_dump.py': 15,
}
MESSAGE_CALLS = {'say', 'stage', 'step', 'end', 'set', 'set_step'}   # PROG.stage(name, step=), PROG.end(summary), PROG.set(step=, note=), say(msg)
MESSAGE_KEYWORDS = {'step', 'note', 'summary', 'msg', 'name'}


def literal_text(node):
    """Whether an argument is English written in place: a string, an f-string, or one of those joined with +"""
    if isinstance(node, ast.Constant): return isinstance(node.value, str) and bool(re.search(r'[A-Za-z]{2}', node.value))
    if isinstance(node, ast.JoinedStr): return True
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add): return literal_text(node.left) or literal_text(node.right)
    if isinstance(node, ast.IfExp): return literal_text(node.body) or literal_text(node.orelse)
    return False


def call_name(node):
    f = node.func
    return f.id if isinstance(f, ast.Name) else f.attr if isinstance(f, ast.Attribute) else ''


def english_sites(path):
    """[(line, what)] of the message sites of a source whose text is an English literal: say(…), PROG.stage(…), PROG.end(…), PROG.set(step=…, note=…),
    raise <Something>Error(…)"""
    tree, out = ast.parse(path.read_text(encoding='utf-8')), []
    for node in ast.walk(tree):
        if isinstance(node, ast.Raise) and isinstance(node.exc, ast.Call) and call_name(node.exc).endswith('Error'):
            args = node.exc.args
            if args and literal_text(args[-1] if call_name(node.exc) == 'EngineError' else args[0]): out.append((node.lineno, 'raise'))
        elif isinstance(node, ast.Call) and call_name(node) in MESSAGE_CALLS:
            name = call_name(node)
            if name == 'say' or (isinstance(node.func, ast.Attribute) and isinstance(node.func.value, ast.Name) and node.func.value.id in ('PROG', 'ev', 'rep', 'report')):
                if name in ('say', 'stage', 'end') and any(literal_text(a) for a in node.args): out.append((node.lineno, name))
                out += [(node.lineno, f'{name}({k.arg}=)') for k in node.keywords if k.arg in MESSAGE_KEYWORDS and literal_text(k.value)]
    return out


def catalog_calls(path, names):
    """[(line, code or None when not a literal, {argument names} or None with **)] of the calls of a catalog (E(…), T(…), messages.ENGINE(…)) in a source"""
    out = []
    for node in ast.walk(ast.parse(path.read_text(encoding='utf-8'))):
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id in names and node.args:
            code = node.args[0].value if isinstance(node.args[0], ast.Constant) and isinstance(node.args[0].value, str) else None
            keys = None if any(k.arg is None for k in node.keywords) else {k.arg for k in node.keywords}
            out.append((node.lineno, code, keys))
    return out


def strings_in(path):
    """Every string constant and every literal start of an f-string in a source: a code built as T(f'engines.verify_{…}') counts as used by its start"""
    consts, starts = set(), set()
    for node in ast.walk(ast.parse(path.read_text(encoding='utf-8'))):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            consts.add(node.value)
            if node.value.endswith('_'): starts.add(node.value)   # T('engines.step_' + kind)
        elif isinstance(node, ast.JoinedStr) and node.values and isinstance(node.values[0], ast.Constant): starts.add(node.values[0].value)
    return consts, starts


class Catalog(unittest.TestCase if TYPE_CHECKING else object):
    """The checks every catalog passes (this file's engine catalog, test_tool_messages.py's tool catalog)"""
    catalog: messages.Catalog
    ledger: Path
    sources: list
    names: set
    script: str

    def test_codes_and_templates(self):
        for code, template in self.catalog.texts.items():
            with self.subTest(code=code):
                self.assertRegex(code, messages.CODE)
                forms = template.values() if isinstance(template, dict) else [template]
                if isinstance(template, dict):
                    self.assertTrue({'one', 'other'} <= set(template) <= set(messages.CATEGORIES), 'a counted message has one and other')
                    for form in forms: self.assertNotIn('%', form, 'no % in a counted form: a stringsdict reads it as a format directive')
                for form in forms:
                    self.assertEqual(re.sub(messages.FIELD.pattern, '', form).count('{'), 0, 'braces only around an argument: {name}')
                    self.assertEqual(form, form.strip(), 'no space at either end')
                    self.assertFalse(form.startswith('[RED]'), 'the [RED] prefix goes around the message (messages.wrap), not in it')

    def test_every_call_names_a_code_with_its_arguments(self):
        calls = 0
        for path in self.sources:
            for line, code, keys in catalog_calls(path, self.names):
                if code is None or code not in self.catalog: continue   # a code built at run time (checked by its use below), or the other catalog's
                calls += 1
                template = self.catalog.texts[code]
                want = messages.fields(template) | ({'count'} if isinstance(template, dict) else set())
                if keys is not None: self.assertEqual(keys, want, f'{path.name}:{line} {code}')
        self.assertGreater(calls, 20)

    def test_every_code_is_used(self):
        consts, starts = set(), set()
        for path in self.sources:
            c, s = strings_in(path); consts |= c; starts |= s
        unused = [c for c in self.catalog.texts if c not in consts and not any(c.startswith(s) for s in starts if s.endswith(('_', '.')))
                  and not (c.endswith('_more') and c[:-5] in consts)]
        self.assertEqual(unused, [], 'codes no source says: remove them before they are published, or use them')

    def test_the_ledger_holds_every_code_to_its_arguments(self):
        rows = messages.read_ledger(self.ledger)
        for code, template in self.catalog.texts.items():
            with self.subTest(code=code):
                self.assertIn(code, rows, f'a new code: python3 {self.script} --write-tables')
                self.assertEqual(rows[code], messages.ledger_row(code, template), 'a code keeps its arguments and its plural for good: give the new meaning a new code')
        self.assertEqual(sorted(set(rows) - set(self.catalog.texts)), [], 'a code once published stays in its catalog: an older engine may still send it')

    def test_the_english_tables_are_the_catalogs(self):
        r = subprocess.run([sys.executable, str(REPO / self.script), '--check'], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_the_contract_names_every_area(self):
        text = FRONTENDS.read_text(encoding='utf-8')
        section = text[text.index('## Messages in the player\'s language'):]
        section = section[:section.index('\n## ', 3)]
        for area in sorted({c.split('.', 1)[0] for c in self.catalog.texts}):
            self.assertIn(f'`{area}.`', section, f'docs/frontends.md, Messages in the player\'s language: the area {area}')


class Engine(Catalog, unittest.TestCase):
    catalog = messages.ENGINE
    ledger = messages.ENGINE_LEDGER
    sources = [REPO / 'scripts' / n for n in ('build_ipa_from_nsp.py', 'engine_adapters.py', 'aethernx_cli.py', 'pack_nup.py', 'pack_dump.py', 'companion_install.py')]
    names = {'E'}
    script = 'dm/tools/messages.py'


class Mechanism(unittest.TestCase):
    def test_a_message_is_its_english(self):
        m = messages.ENGINE('build.no_base', folder=Path('/Games/Zelda'), title_id='0100000000010000')
        self.assertEqual(m, 'no base game NSP found in /Games/Zelda (title ID 0100000000010000)')
        self.assertIsInstance(m, str)
        self.assertEqual(m.wire(), {'code': 'build.no_base', 'args': {'folder': '/Games/Zelda', 'title_id': '0100000000010000'}})
        self.assertEqual(f'[RED] {m}', '[RED] ' + m)   # an f-string takes the English, as before
        with self.assertRaises(TypeError): messages.ENGINE('build.no_base', folder='x')   # an argument missing
        with self.assertRaises(KeyError): messages.ENGINE('build.nothing_like_this')

    def test_counts_sizes_and_lists(self):
        E = messages.ENGINE
        self.assertEqual(E('summary.files_size', count=1, size_ibytes=3 * 2**20), '1 file, 3.0 MB')
        self.assertEqual(E('summary.files_size', count=12345, size_ibytes=5 * 2**30), '12,345 files, 5.0 GB')
        self.assertEqual(E('build.tools_missing', tools=['zstd (brew install zstd)', 'make (Xcode)']), 'tools not found: zstd (brew install zstd), make (Xcode)')
        self.assertEqual(E('summary.files_size', count=2, size_ibytes=1).wire(), {'code': 'summary.files_size', 'args': {'count': 2, 'size_ibytes': 1}})

    def test_wrap_and_annotate(self):
        inner = messages.ENGINE('run.tool_exit', tool='nx_extract', status='6')
        m = messages.wrap('[RED] ', messages.ENGINE('run.tool_failed', reason=inner, log='/tmp/x.log'))
        self.assertEqual(m, '[RED] nx_extract exit code 6 (full output: /tmp/x.log)')
        event = messages.annotate({'ev': 'say', 'msg': m, 'notes': ['plain', messages.ENGINE('summary.ok')], 'nested': {'name': messages.ENGINE('stage.rewrite')}})
        self.assertEqual(event['msg_i18n'], {'code': 'run.tool_failed', 'args': {'reason': {'code': 'run.tool_exit', 'args': {'tool': 'nx_extract', 'status': '6'}},
                                                                                'log': '/tmp/x.log'}})
        self.assertEqual(event['notes_i18n'], [None, {'code': 'summary.ok', 'args': {}}])
        self.assertEqual(event['nested']['name_i18n'], {'code': 'stage.rewrite', 'args': {}})
        self.assertEqual(json.loads(json.dumps(event))['msg'], m)   # the English field is as it was
        self.assertEqual(messages.wrap('[RED] ', 'plain'), '[RED] plain')
        self.assertNotIn('msg_i18n', messages.annotate({'msg': 'plain'}))

    def test_the_build_scripts_events(self):
        """The packing script's JSON events carry the code of a stage, a step, a note, a summary and a say beside their English"""
        sys.path.insert(0, str(REPO / 'scripts'))
        b = importlib.import_module('build_ipa_from_nsp')
        import contextlib, io
        out = io.StringIO()
        prog = b.Progress('json')
        with contextlib.redirect_stdout(out):
            prog.plan(1)
            prog.stage(b.E('stage.extract', name='v0'), step=b.E('step.reading'))
            prog.set(step=b.E('step.extracting'), done=1, total=2, note=b.E('note.files', count=3))
            prog.say(messages.wrap('[12:00:00] ', b.E('summary.ok')))
            prog.end(b.E('summary.dlc', count=2))
            prog.close()
        events = [json.loads(line) for line in out.getvalue().splitlines()]
        stage = next(e for e in events if e['ev'] == 'stage')
        self.assertEqual((stage['name'], stage['name_i18n']), ('extract v0', {'code': 'stage.extract', 'args': {'name': 'v0'}}))
        self.assertEqual(stage['step_i18n'], {'code': 'step.reading', 'args': {}})
        progress = [e for e in events if e['ev'] == 'progress'][-1]
        self.assertEqual((progress['note'], progress['note_i18n']['code'], progress['step_i18n']['code']), ('3 files', 'note.files', 'step.extracting'))
        say = next(e for e in events if e['ev'] == 'say')
        self.assertEqual((say['msg'], say['msg_i18n']['code']), ('[12:00:00] ok', 'summary.ok'))
        end = next(e for e in events if e['ev'] == 'stage_end')
        self.assertEqual((end['summary'], end['summary_i18n'], end['name_i18n']['code']), ('2 DLC', {'code': 'summary.dlc', 'args': {'count': 2}}, 'stage.extract'))

    def test_the_keys_message(self):
        sys.path.insert(0, str(REPO / 'scripts'))
        b = importlib.import_module('build_ipa_from_nsp')
        line = ('Game.nsp (and 2 more files): prod.keys has no master_key_13 (master key 13, which came with firmware 17.0.0): the keys are older than the game; '
                'dump prod.keys again from a console on firmware 17.0.0 or later')
        m = b.keys_message(line)
        self.assertEqual(m, line)
        self.assertEqual(m.wire(), {'code': 'keys.too_old_more', 'args': {'file': 'Game.nsp', 'more': 2, 'key': 'master_key_13', 'revision': '13', 'firmware': '17.0.0'}})
        odd = 'Game.nsp: prod.keys has no master_key_20 (master key 20, which came with a firmware after 21.0.0): the keys are older than the game; dump prod.keys again from a console on a firmware after 21.0.0'
        self.assertNotIsInstance(b.keys_message(odd), messages.Message)   # a form the catalog does not write stays as nx_extract wrote it

    def test_the_english_left_in_message_sites_only_goes_down(self):
        for rel, most in RATCHET.items():
            with self.subTest(file=rel):
                n = len(english_sites(REPO / rel))
                self.assertLessEqual(n, most, f'{rel}: a new message written as English: give it a code (E(…)) instead')
                self.assertEqual(n, most, f'{rel}: {n} English message sites now, fewer than RATCHET says: lower it to {n}')


if __name__ == '__main__':
    unittest.main()
