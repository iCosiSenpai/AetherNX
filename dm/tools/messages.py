#!/usr/bin/env python3
"""Messages a front end can show in the player's language (docs/frontends.md, Messages in the player's language).

A message is an English text that also carries a stable code and its named arguments: Message, a str, so every f-string, comparison, log line and
test that took the English text still does. A catalog maps each code to its English template, with {name} fields for the arguments
(`'no base game NSP found in {folder}'`), or for a counted message a dict of plural forms keyed by CLDR category with the count in the argument
`count` (`{'one': '{count} file', 'other': '{count} files'}`). A writer of JSON adds, beside a field whose value is a Message, the field
`<name>_i18n` holding `{"code", "args"}` (annotate); a front end shows its own translation of the code with those arguments, else the English
field. Codes are stable: a new meaning takes a new code.

Two catalogs, by license (LICENSE): the engine's, ENGINE below (the packing script and its tools, MIT), and the tools' (scripts/tool_messages.py:
the aethernx command, its device install and engine adapters, PolyForm Strict). Each writes its English table, which the apps bundle:
  python3 dm/tools/messages.py --write-tables     dm/i18n/en.lproj/Engine.strings and Engine.stringsdict, and new codes into dm/i18n/engine_codes.tsv
  python3 dm/tools/messages.py --check            exit 1 when those differ from the catalog (dm/tools/tests/test_messages.py runs it)
A code's translations are in dm/i18n/<language>.lproj/Engine.strings (.stringsdict for counted ones), keyed by code, with the same {name} fields.

The English text of an argument: a Message or a str as it is; an integer with thousands separators; a list joined with ", "; an integer named
*_bytes as GB with one decimal. A front end formats them for its locale the same way, by type and by name. Identifiers (versions, title IDs, exit
codes) are passed as strings, never as integers, so no separator goes into them. An integer named *_ibytes is a size in binary units (1 GB = 2^30 bytes,
with GB, MB or KB), as the packing script writes its sizes.
"""
import plistlib
import re
import sys
from pathlib import Path

FIELD = re.compile(r'\{([a-z][a-z0-9_]*)\}')
CODE = re.compile(r'[a-z][a-z0-9_]*(\.[a-z0-9_]+)+')
CATEGORIES = ('zero', 'one', 'two', 'few', 'many', 'other')   # CLDR's plural categories, the keys a stringsdict takes
REPO = Path(__file__).resolve().parents[2]
I18N = REPO / 'dm' / 'i18n'


def fields(template):
    """The argument names a template takes: for a counted message, those of every form"""
    if isinstance(template, dict): return set().union(*(fields(t) for t in template.values()))
    return set(FIELD.findall(template))


def english(name, value):
    """An argument as the English text shows it"""
    if isinstance(value, bool): raise TypeError(f'{name}: a message argument is a string, a number, a list of strings or a message, not a bool')
    if isinstance(value, int) and name.endswith('_ibytes'):   # binary units, as the packing script's sizes: 1 GB = 2^30 bytes
        unit, d = next(((u, d) for u, d in (('GB', 2**30), ('MB', 2**20)) if value >= d), ('KB', 2**10))
        return f'{value / d:.1f} {unit}'
    if isinstance(value, int): return f'{value / 1e9:.1f} GB' if name.endswith('_bytes') else f'{value:,}'
    if isinstance(value, (list, tuple)): return ', '.join(map(str, value))
    return str(value)


def fill(template, args):
    return FIELD.sub(lambda m: english(m.group(1), args[m.group(1)]), template)


def plural_form(template, count):   # English's rule: one for 1, other for the rest
    return template['one'] if count == 1 and 'one' in template else template['other']


def wire(value):
    """An argument as the JSON object carries it: a string, a number, a list of strings, or a nested message's {code, args}"""
    if isinstance(value, Message): return value.wire()
    if isinstance(value, (list, tuple)): return [str(v) for v in value]
    if isinstance(value, (int, float)) and not isinstance(value, bool): return value
    return str(value)


class Message(str):
    """An English text with its code and arguments (the module's docstring). Made by a Catalog; wrap() gives the same code with a prefix or a suffix
    around its English (a timestamp, '[RED] '), which a front end strips before it shows its own text"""
    code: str
    args: dict
    table: str

    def __new__(cls, text, code, args, table):
        self = super().__new__(cls, text)
        self.code, self.args, self.table = code, args, table
        return self

    def wire(self):
        return {'code': self.code, 'args': {k: wire(v) for k, v in self.args.items()}}

    def wrap(self, prefix='', suffix=''):
        return Message(f'{prefix}{self}{suffix}', self.code, self.args, self.table)


def wrap(prefix, text, suffix=''):
    """prefix + text + suffix, a Message still when text is one"""
    return text.wrap(prefix, suffix) if isinstance(text, Message) else f'{prefix}{text}{suffix}'


def i18n(value):
    """The <field>_i18n object of a field's value: {code, args} for a Message, else None"""
    return value.wire() if isinstance(value, Message) else None


def annotate(obj):
    """Adds <key>_i18n beside every key whose value is a Message, in obj and every dict and list inside it; for a list of strings with a Message among
    them, <key>_i18n is a list as long, each entry an object or null. Returns obj"""
    if isinstance(obj, dict):
        for k, v in list(obj.items()):
            if isinstance(v, Message): obj[f'{k}_i18n'] = v.wire()
            elif isinstance(v, list) and any(isinstance(x, Message) for x in v): obj[f'{k}_i18n'] = [i18n(x) for x in v]
            else: annotate(v)
    elif isinstance(obj, list):
        for v in obj: annotate(v)
    return obj


class Catalog:
    """The codes of one table and their English templates: catalog('code', name=value, …) is that Message"""
    def __init__(self, table, texts, notes=None):
        self.table, self.texts, self.notes = table, texts, notes or {}

    def __call__(self, code, /, **args):   # positional: a message may have an argument named code
        template = self.texts[code]   # an unknown code is a KeyError: a test lists every code a source names
        want = fields(template) | ({'count'} if isinstance(template, dict) else set())
        if set(args) != want: raise TypeError(f'{code}: arguments {sorted(args)}, the template takes {sorted(want)}')
        args = {k: (v if isinstance(v, (Message, int, float, list, tuple)) and not isinstance(v, bool) else str(v)) for k, v in args.items()}
        text = fill(plural_form(template, args['count']) if isinstance(template, dict) else template, args)
        return Message(text, code, args, self.table)

    def __contains__(self, code): return code in self.texts


# ---- the tables (.strings for single messages, .stringsdict for counted ones) ----

def quote(text):
    return '"' + text.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\t', '\\t') + '"'


def strings_text(catalog, header):
    lines = [f'/* {header} */', '']
    for code, template in catalog.texts.items():
        if isinstance(template, dict): continue
        if code in catalog.notes: lines.append(f'/* {catalog.notes[code]} */')
        lines.append(f'{quote(code)} = {quote(template)};')
    return '\n'.join(lines) + '\n'


def stringsdict_entry(forms):
    # %#@count@ picks the form by the count, which each form shows as {count} (no printf directive, so no % in a form): the front end fills it
    return {'NSStringLocalizedFormatKey': '%#@count@',
            'count': {'NSStringFormatSpecTypeKey': 'NSStringPluralRuleType', 'NSStringFormatValueTypeKey': 'lld', **forms}}


def stringsdict_bytes(catalog):
    entries = {code: stringsdict_entry(t) for code, t in catalog.texts.items() if isinstance(t, dict)}
    return plistlib.dumps(entries, sort_keys=True)


def english_tables(catalog, folder, header):
    """{path: bytes} of a catalog's English tables in folder/en.lproj"""
    return {folder / 'en.lproj' / f'{catalog.table}.strings': strings_text(catalog, header).encode('utf-8'),
            folder / 'en.lproj' / f'{catalog.table}.stringsdict': stringsdict_bytes(catalog)}


# ---- the ledger: every code a catalog ever had, with the arguments it takes ----
# Codes are stable: a front end that knows a code shows it in its own words, so a code keeps its meaning and its arguments for good. The ledger records
# each code once, when --write-tables first sees it, and is never rewritten; the tests hold every catalog code to its row. A code whose meaning would
# change takes a new name; one no source says any more stays in its catalog (a front end may still meet it from an older engine).

LEDGER_HEADER = '# code\tplural\targuments   (written by --write-tables when a code is new; a code keeps its arguments for good: a new meaning takes a new code)\n'


def ledger_row(code, template):
    want = sorted(fields(template) | ({'count'} if isinstance(template, dict) else set()))
    return f'{code}\t{"plural" if isinstance(template, dict) else "-"}\t{",".join(want) or "-"}'


def read_ledger(path):
    """{code: row} of a ledger file"""
    rows = {}
    if path.is_file():
        for line in path.read_text(encoding='utf-8').splitlines():
            if line and not line.startswith('#'): rows[line.split('\t', 1)[0]] = line
    return rows


def ledger_bytes(catalog, path):
    """The ledger with the catalog's new codes added at its end; rows already there stay as written"""
    old = read_ledger(path)
    text = path.read_text(encoding='utf-8') if path.is_file() else LEDGER_HEADER
    new = [ledger_row(c, t) for c, t in catalog.texts.items() if c not in old]
    return (text + ''.join(f'{row}\n' for row in new)).encode('utf-8')


def write_or_check(catalog, folder, header, ledger, argv, script):
    """--write-tables writes the English tables and adds new codes to the ledger; --check exits 1 naming what differs"""
    files = {**english_tables(catalog, folder, header), ledger: ledger_bytes(catalog, ledger)}
    if argv == ['--write-tables']:
        for path, data in files.items():
            path.parent.mkdir(parents=True, exist_ok=True); path.write_bytes(data)
        return 0
    if argv == ['--check']:
        stale = [str(p.relative_to(REPO)) for p, data in files.items() if not p.is_file() or p.read_bytes() != data]
        if stale: print(f'[RED] not written from the catalog: {", ".join(stale)}: run python3 {script} --write-tables', file=sys.stderr)
        return 1 if stale else 0
    print(f'usage: python3 {script} --write-tables | --check', file=sys.stderr)
    return 2


ENGINE_HEADER = 'English, written by dm/tools/messages.py --write-tables from its catalog ENGINE: change the catalog, not this file'

# ---- the engine's catalog: the packing script's stages, steps, summaries and messages that reach a front end ----
# A code names its area, then what it says. Comments a translator needs go in ENGINE_NOTES.

ENGINE_TEXTS = {
    # ---- how a run ended (the last say, after '[RED] ') ----
    'run.interrupted': 'interrupted',
    'run.stopped': 'stopped ({signal})',
    'run.stopped_word': 'stopped',
    'run.install_stopped': 'the install stopped ({reason}); nothing was changed',
    'run.tool_failed': '{reason} (full output: {log})',
    'run.tool_exit': '{tool} exit code {status}',
    # ---- stages (stage.name) ----
    'stage.decompress_nsz': 'decompress NSZ',
    'stage.build_id_lookup': 'build ID lookup',
    'stage.survey_romfs': 'survey: RomFS manifest',
    'stage.survey_modules': 'survey: code modules',
    'stage.survey_imports': 'survey: imports vs host hooks',
    'stage.extract': 'extract {name}',
    'stage.unpack': 'unpack {name}',
    'stage.check_files': 'check {version} files',
    'stage.pack': 'pack {name}',
    'stage.external_dlc': 'stage external DLC',
    'stage.unpack_dlc': 'unpack DLC',
    'stage.pack_dlc': 'pack DLC',
    'stage.extract_dlc': 'extract DLC',
    'stage.rewrite': 'rewrite',
    'stage.nro_capture': 'NRO capture',
    'stage.glslc_capture': 'GLSLC capture',
    'stage.ue_shader_decode': 'UE shader decode',
    'stage.jit_capture': 'JIT capture',
    'stage.shader_capture': '{api} shader capture',
    'stage.heap_check': 'heap check',
    'stage.address_regions': 'address regions',
    'stage.shader_split': 'shader split',
    'stage.mac_shaders': 'Mac shaders',
    'stage.ios_shaders': 'iOS shaders',
    'stage.vulkan_shaders': 'Vulkan shaders',
    'stage.gl_shaders': 'GL shaders',
    'stage.ipa_pack': 'IPA pack',
    'stage.mac_host': 'Mac host',
    'stage.pipeline_prebuild': 'Pipeline prebuild',
    'stage.pipeline_archive': 'Pipeline archive',
    'stage.mac_app': 'Mac app',
    'stage.prepare_xcode': 'prepare Xcode',
    'stage.app_build': 'app build',
    'stage.acnh_60fps': 'prepare Animal Crossing 60 fps',
    # ---- steps within a stage (stage.step, step.step, progress.step) ----
    'step.reading_modules': 'reading the code modules',
    'step.main_of_base': 'main of the base game',
    'step.main_of_update': 'main of update v{version}',
    'step.reading': 'reading',
    'step.rewrite_sites': 'rewrite sites in {module}',
    'step.reading_file_heads': 'reading file heads',
    'step.checking_inputs': 'checking inputs',
    'step.copying_images': 'copying images',
    'step.unpacking': 'unpacking',
    'step.packing': 'packing',
    'step.extracting': 'extracting',
    'step.checking_the_inputs': 'checking the inputs',
    'step.modules': '{modules}',
    'step.modules_nros': '{modules} and {count} NROs',
    'step.finding_nros': 'finding the NROs {count} NRR files register',
    'step.building_host': 'building the Mac host',
    'step.building_host_oodle': "building the Mac host for the game's Oodle decoder",
    'step.booting': 'booting the game',
    'step.booting_named': 'booting the game ({name})',
    'step.image': 'image',
    'step.ue_archives': '{version}: shader archives out of the paks',
    'step.ue_archives_iostore': '{version}: shader archives out of the paks and IoStore containers',
    'step.ue_decoding': '{version}: decoding {count} shaders in the Mac host',
    'step.nsz_decompressing': 'decompressing {name}',
    'build.no_such_option_folder': 'no such folder ({option}): {path} (is its drive connected?)',
    'build.scratch_same_fs': "the build folder is on a {fs} drive, where the shader steps' small files are slow, and {root} is on {root_fs} too: they stay in {folder}",
    'build.scratch_low_space': "the build folder is on a {fs} drive, where the shader steps' small files are slow, but {root} has less than {gb} GB free: they stay in {folder}",
    'build.dump_no_program': '{folder} holds no program {program}',
    'build.dump_version_missing': 'the version to pack (-p / PACKAGE) is not in the folder, which holds v0',
    'build.overlay_missing': '--romfs-overlay folder does not exist: {path}',
    'build.arm32_exit': 'arm32_xlate exit code {status} on {item} (full output: {log})',
    'build.arm32_outputs': 'arm32_xlate finished without expected outputs: {files}',
    'build.capture_route_columns': '{title_id}: glslc_capture_route needs seconds, DM_KEYS and optional keyboard text in separate columns',
    'build.ue_archives_reused': 'reusing the decoded shader archives: {folders}',
    'build.ue_dlc_changed': 'DLC: Unreal shader inputs changed while decoding; run again when inputs are stable',
    'build.bad_program_index': '--program / PROGRAM_INDEX must be a non-negative integer: {value}',
    'build.aoc_dir_needs_nup': '--aoc-dir requires a NUP without embedded DLC, or a dump folder without DLC of its own',
    'build.aoc_dir_needs_dump': '--aoc-dir requires a dump folder without DLC of its own: {folder}',
    'build.build_root': 'build folders in {folder} (--build-root / BUILD_ROOT)',
    'build.bad_expect_title_id': '--expect-title-id takes a title ID, 16 hex digits: {value}',
    'build.title_id_mismatch': 'selected program title ID {title_id} does not match expected {expected} (--expect-title-id)',
    'build.mac_app_suffix': 'the Mac app (-o / OUT_IPA) must end in .app: {path}',
    'build.bad_graphics': '{title_id}: graphics must be vulkan, nvn or gl: {graphics}',
    'build.seen_shaders_nvn': '--seen-shaders is for NVN games: this one is {api}, whose shaders build whole in minutes',
    'build.shaderless': 'shaderless program: no game shader library',
    'step.arm32_modules': '{modules} (arm32)',
    'step.prewarm_arch': 'prewarm ({arch})',
    'summary.arm32': '{modules} (arm32)',
    'summary.arm32_reused': '{modules} (arm32), reused (inputs unchanged)',
    'nup.unsupported_header': '{path}: unsupported NUP header',
    'nup.truncated': '{path}: {size} bytes, but its table of contents ends at {end} (copied or downloaded partly?)',
    'nup.unsupported_codec': '{path}: file {name} uses unsupported codec {codec} or codec flags {flags}',
    'nup.lz4b_truncated_header': '{where}: truncated LZ4B header',
    'nup.lz4b_invalid_header': '{where}: invalid LZ4B header',
    'nup.lz4b_block_count': '{where}: invalid LZ4B block count',
    'nup.lz4b_offset_table': '{where}: truncated LZ4B offset table',
    'nup.lz4b_extent': '{where}: invalid LZ4B extent bounds',
    'nup.lz4_module': 'reading LZ4B NUP files needs the lz4 module: pip install lz4',
    'dump.packing': 'packing {own} over {under} → {image}',
    'dump.packing_reused': 'packing {own} over {under} → {image} (reused)',
    'dump.romfs_changed': '{own}: RomFS changed while packing; run the packer again when its files are stable',
    'dump.entries': '{entries} entries, {size} GB',
    'build.trinity_script': 'could not prepare the Trinity movement script (see {log})',
    'step.splitting': 'splitting',
    'step.checking_regressions': 'checking for regressions',
    'step.pruning': 'pruning old libraries and cache entries',
    'step.translating': 'translating',
    'step.arch_compiling': '{arch}: compiling',
    'step.arch_render': '{arch}: render',
    'step.arch_compute': '{arch}: compute',
    'step.generating_sources': 'generating sources',
    'step.pipeline_archive': 'pipeline archive (metal-tt)',
    'step.listing_files': 'listing the files',
    'step.building': 'building',
    'step.shared_fonts': 'shared fonts',
    'step.pipeline_archive_arch': '{arch} (metal-tt, minutes when its inputs changed)',
    'step.starting': 'starting',
    'step.packing_derived_data': 'packing Xcode derived data',
    # ---- a stage's summary (stage_end.summary) and a count's note (progress.note) ----
    'summary.reused': 'reused',
    'summary.reused_note': '{note}, reused (inputs unchanged)',
    'summary.nsz': '{converted} converted, {reused} reused ({folder})',
    'summary.build_id_profile': "main {build} is game profile {profile}'s {version}",
    'summary.no_profile_build': 'no profile registers its main build',
    'summary.files_size': {'one': '{count} file, {size_ibytes}', 'other': '{count} files, {size_ibytes}'},
    'summary.size': '{size_ibytes}',
    'summary.size_reused': '{size_ibytes}, reused (inputs unchanged)',
    'summary.size_checked': '{size_ibytes}, reused (image checked)',
    'summary.damaged': '{count} damaged',
    'summary.ok': 'ok',
    'summary.dlc': '{count} DLC',
    'summary.dlc_reused': '{count} DLC, reused (inputs unchanged)',
    'summary.modules': '{modules}',
    'summary.modules_nros': '{modules} and {count} NROs',
    'summary.modules_reused': '{modules}, reused (inputs unchanged)',
    'summary.modules_nros_reused': '{modules} and {count} NROs, reused (inputs unchanged)',
    'summary.shaders_in': {'one': '{count} shader in {time}', 'other': '{count} shaders in {time}'},
    'summary.files_compiled': {'one': '{count} file compiled', 'other': '{count} files compiled'},
    'summary.archive_failed': 'failed, the app is packed without one',
    'summary.no_archive': 'no archive to bundle',
    'summary.arch_size': '{arch}, {size_ibytes}',
    'summary.app_reused': '{app}, reused (inputs unchanged)',
    'summary.app_size': '{app}, {size_ibytes}',
    'note.files': {'one': '{count} file', 'other': '{count} files'},
    'note.entries': {'one': '{count} entry', 'other': '{count} entries'},
    # ---- what stops a build, and what the scan of a game folder reports ----
    'build.no_readable_meta': 'no game package with a readable content meta in {folder}',
    'build.no_such_title': 'no game {title_id} (--title-id / TITLE_ID) in {folder}, which holds {titles}',
    'build.several_games': 'more than one game in the folder: {titles}; keep one game per folder, or name the one to pack with --title-id / TITLE_ID (a cartridge '
                           'dump that holds two games)',
    'build.no_base': 'no base game NSP found in {folder} (title ID {title_id})',
    'build.no_update_nsp': 'no NSP for update {version} (the game profile needs these versions: {versions})',
    'build.not_a_folder_or_nup': 'not a folder or a NUP file: {path}',
    'build.several_nups': 'more than one NUP in {folder}: {files}; keep one game per folder, or give the .nup file to pack in place of the folder',
    'build.not_a_folder': 'not a folder: {folder}',
    'build.no_such_file': 'no such file: {path}',
    'build.in_use': '{folder} is in use by another build or move of this game: wait for it to end, or stop it',
    'build.not_given_json': '{what} not given: JSON mode does not prompt; give it on the command line (-h for usage)',
    'build.not_given': '{what} not given and there is no keyboard input to ask for it: give it on the command line (-h for usage)',
    'build.no_language': 'the game has no {code} ({language}); its languages: {languages} (--language / LANGUAGE)',
    'build.nsz_missing': 'NSZ / XCZ files need the nsz tool in the current Python ({python}: pip install nsz) or an nsz 5.0 or later executable on PATH ({tools})',
    'build.nsz_missing_checked': 'NSZ / XCZ files need the nsz tool in the current Python ({python}: pip install nsz) or an nsz 5.0 or later executable on PATH '
                                 '({tools}); checked: {checked}',
    'build.damaged': '{report}\nPack again from a good copy of the game (--allow-damaged packs these files as they are)',
    'build.capstone': 'Capstone {version} is unsupported; the rewriter requires Capstone 5.x. Run: {command}',
    'build.python_modules': 'the current Python ({python}) is missing modules: {modules} (pip install lz4 "capstone>=5,<6" fonttools zbic backports.zstd; '
                            'backports.zstd only before Python 3.14)',
    'build.python_modules_short': 'the current Python ({python}) is missing modules: {modules}',
    'build.tools_missing': 'tools not found: {tools}',
    'build.metal_missing': 'the Metal compiler does not run ({error}): install it with xcodebuild -downloadComponent MetalToolchain',
    'build.command_line_tools': 'the selected developer folder is the Command Line Tools ({folder}), which have no iOS SDK: select Xcode with sudo xcode-select -s '
                                '/Applications/Xcode.app',
    'build.no_ios_sdk': 'the iOS SDK is not installed: install the iOS platform in Xcode → Settings → Components, or with xcodebuild -downloadPlatform iOS',
    'build.glslang_missing': "glslangValidator not found (brew install glslang): it compiles an OpenGL game's GLSL shaders",
    'build.intel_mac': "this step boots the game in the Mac host, which runs the game's own arm64 code natively: it needs a Mac with Apple silicon, and this Mac has "
                       'an Intel processor',
    'build.disk_full': 'less than {gb} GB free on the volume of {folder}',
    'build.no_game_name': 'no game name in {file} or the game profile: give --app-name',
    'build.no_game_name_old': 'no game name in the base extraction ({file}; an older extraction did not save it: delete extract/ and run again, or give --app-name)',
    'build.version_missing': 'the version to pack (-p / PACKAGE) is not in the folder, which holds {versions}',
    'build.native_defaults_failed': 'Cannot set native defaults in {where} ({error}). Using the original game image.',
    'keys.too_old': '{file}: prod.keys has no {key} (master key {revision}, which came with firmware {firmware}): the keys are older than the game; dump prod.keys '
                    'again from a console on firmware {firmware} or later',
    'keys.too_old_more': '{file} (and {more} more files): prod.keys has no {key} (master key {revision}, which came with firmware {firmware}): the keys are older than '
                         'the game; dump prod.keys again from a console on firmware {firmware} or later',
    'keys.no_title_key': '{file}: no title key for rights ID {rights_id}: the package has no common ticket for it',
    'keys.no_title_key_more': '{file} (and {more} more files): no title key for rights ID {rights_id}: the package has no common ticket for it',
}

ENGINE_NOTES = {
    'run.stopped': 'signal: SIGTERM (the app stopped it) or SIGHUP (its terminal closed)',
    'run.stopped_word': 'The summary of a stage that was stopped',
    'run.tool_exit': 'tool: a program\'s file name (nx_extract, xcodebuild); status: its exit code',
    'stage.extract': 'A stage of the build; name: the version extracted (base, v65536)',
    'stage.unpack': 'A stage of the build; name: the version unpacked from a NUP',
    'stage.pack': 'A stage of the build; name: the version whose RomFS image is packed',
    'stage.shader_capture': 'A stage of the build; api: a graphics API (GL, Vulkan)',
    'stage.rewrite': 'A stage of the build: the code modules rewritten for Apple\'s rules',
    'step.reading': 'A step of a build stage',
    'step.image': 'A step of a build stage: the memory image of the game is written',
    'step.modules': 'A step of a build stage: the code modules being rewritten (main, subsdk0, …)',
    'summary.ok': 'The summary of a stage that checked the game files and found nothing wrong',
    'summary.reused_note': 'note: what the stage made the last time, as it wrote it then (English)',
    'summary.damaged': 'How many game files are damaged',
    'build.disk_full': 'gb: a whole number of gigabytes',
    'build.damaged': 'report: the list of damaged files (English)',
}

ENGINE = Catalog('Engine', ENGINE_TEXTS, ENGINE_NOTES)


ENGINE_LEDGER = I18N / 'engine_codes.tsv'


if __name__ == '__main__':
    sys.exit(write_or_check(ENGINE, I18N, ENGINE_HEADER, ENGINE_LEDGER, sys.argv[1:], 'dm/tools/messages.py'))
