#!/usr/bin/env python3
"""Lists the English keys that have no Vietnamese line, and writes lib/l10n/vi.dart.

  python3 tool/check_l10n.py            report only
  python3 tool/check_l10n.py --write    also (re)write lib/l10n/vi.dart from tool/l10n/vi_*.py

Translations live in tool/l10n/vi_*.py as `VI = { 'English key': 'Vietnamese', ... }`.
A key is any visible English string in the code: generated screens, kit.dart, help topics,
tr('...') calls, chat lines. Keys with a value use {name}; the Vietnamese line must use the same names.
"""
import glob, importlib.util, os, re, sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
LIB = os.path.join(ROOT, 'lib')
STR = r"'((?:\\.|[^'\\\n])*)'"

# named arguments whose value is never shown
NONTEXT = re.compile(r"\b(draft|setting|tone|channel|group|initial):\s*(?:'(?:\\.|[^'\\\n])*'|R\.\w+|kBack|null|\w+)")


def unesc(t):
    return t.replace("\\'", "'").replace('\\n', '\n').replace('\\$', '$').replace('\\\\', '\\')


def looks_like_text(t):
    if not re.search(r'[A-Za-z]{2}', t):
        return False
    if t.startswith(('/', 'package:', 'dart:', 'http', '../', './')) or t.endswith('.dart'):
        return False
    if re.fullmatch(r'\{\w+\}', t):
        return False
    if re.fullmatch(r'[a-z][A-Za-z0-9]*', t) and len(t) < 14:  # draft/setting keys such as nickname
        return False
    return True


def screen_keys():
    keys = {}
    for f in sorted(glob.glob(os.path.join(LIB, 'ui', 'screens', '*.dart'))):
        text = open(f, encoding='utf-8').read()
        text = NONTEXT.sub('', text)
        text = re.sub(r"\{(?:'\w+': s\.\w+(?:, )?)+\}", '', text)  # tr() argument maps
        # drop the Dart bodies of action closures (snack messages are picked up by tr() below)
        text = re.sub(r"act: \(c\)\s*(=>[^,\n]*|\{.*?\})(?=[,)])", '', text)
        for m in re.finditer(STR, text):
            t = unesc(m.group(1))
            if looks_like_text(t) and '${' not in t and not t.startswith('Prototype:'):
                keys.setdefault(t, os.path.relpath(f, ROOT))
    return keys


def tr_keys():
    keys = {}
    for f in glob.glob(os.path.join(LIB, '**', '*.dart'), recursive=True):
        if f.endswith(('l10n/vi.dart', 'l10n/tr.dart', 'l10n/l10n.dart')):
            continue
        text = open(f, encoding='utf-8').read()
        for m in re.finditer(r"\btr\(\s*" + STR, text):
            t = unesc(m.group(1))
            if looks_like_text(t) and '${' not in t:
                keys.setdefault(t, os.path.relpath(f, ROOT))
        for m in re.finditer(r"context\.tr\(\s*" + STR, text):
            t = unesc(m.group(1))
            if looks_like_text(t):
                keys.setdefault(t, os.path.relpath(f, ROOT))
    return keys


def other_keys():
    keys = {}
    f = os.path.join(LIB, 'content', 'help_topics.dart')
    text = open(f, encoding='utf-8').read()
    # adjacent literals ('a ' 'b') are one string
    text = re.sub(r"'\s*\n\s*'", '', text)
    for m in re.finditer(r"\b(chip|title|body|next):\s*" + STR, text):
        keys.setdefault(unesc(m.group(1) and m.group(2)), 'lib/content/help_topics.dart')
    f = os.path.join(LIB, 'content', 'learning_cards.dart')
    text = re.sub(r"'\s*\n\s*'", '', open(f, encoding='utf-8').read())
    for m in re.finditer(r"\b(topic|title|body):\s*" + STR, text):
        keys.setdefault(unesc(m.group(2)), 'lib/content/learning_cards.dart')
    f = os.path.join(LIB, 'store', 'app_store.dart')
    text = open(f, encoding='utf-8').read()
    for m in re.finditer(r"ChatMessage\('(?:pet|ai)',\s*" + STR, text):
        keys.setdefault(unesc(m.group(1)), 'lib/store/app_store.dart')
    for m in re.finditer(r"ChatMessage\(\s*'pet',\s*\n?\s*'" , text):
        pass
    for m in re.finditer(r"const ChatMessage\('(?:pet|ai)',\s*\n?\s*" + STR, text):
        keys.setdefault(unesc(m.group(1)), 'lib/store/app_store.dart')
    m = re.search(r"static String _advisorMessage.*?\n  }\n", text, re.S)
    if m:
        for r in re.finditer(r"return\s+" + STR, m.group(0)):
            keys.setdefault(unesc(r.group(1)), 'lib/store/app_store.dart')
    keys = {k: v for k, v in keys.items() if '${' not in k}
    for f2, pat in [('lib/services/reminder_planner.dart', r"const String k\w+Text = " + STR),
                    ('lib/services/pet_answerer.dart', r"PetAnswer\(\s*'" + r"((?:\\.|[^'\\\n])*)'")]:
        text = open(os.path.join(ROOT, f2), encoding='utf-8').read()
        for m in re.finditer(pat, text):
            keys.setdefault(unesc(m.group(1)), f2)
    # fixed strings in the demo shop and a few literals the generic scan cannot see
    for t in ['No tests logged yet.', 'Keep playing', 'Pause', 'Right on time', 'A bit late', 'Late, and still counted', 'Gentle', 'Standard', 'Strict', 'One reminder at dose time. No follow-ups.', 'A follow-up a little later, for the next 2 days.', 'A follow-up a little later, for the next 3 days.', 'Log out and erase this phone', '{backupStatus}', 'Set a pet-only PIN', 'Save pet-only PIN', 'Turn off pet-only PIN', 'Gaâmtachi is happy you are here.', 'Yum! Thank you.', 'That was fun!', 'Do I look good?', 'Turn on PIN lock', 'Turn off PIN lock', 'Change PIN', 'Save new PIN', 'Erase this phone and start again', 'Keep my data', 'PIN', 'New PIN', 'Current PIN', 'Repeat the PIN', 'Use digits only.', 'Use 4 to 6 digits.', 'That PIN is too easy to guess.', 'Gaâmtachi is thinking of you', 'Come and say hi when you are ready.', '{n} pill', '{n} pills', '{supplyValue}', '{supplyNote}', 'None left', 'Enough for now', 'No pickups logged yet.', 'Needs internet.', "I don't know that one yet. Want to ask the AI Advisor, or find your clinic?", 'Scarf', 'Hat', 'Collar', 'Cape', 'Glasses', 'Bow']:
        keys.setdefault(t, 'shop')
    return keys


def kit_keys():
    keys = {}
    f = os.path.join(LIB, 'ui', 'kit.dart')
    for line in open(f, encoding='utf-8'):
        if re.search(r"WStep\(|^\s*WStep|context\.tr\('|ClinicService\.\w+: '|\? '|: '[A-Z]", line) and 'tone' not in line:
            for m in re.finditer(STR, line):
                t = unesc(m.group(1))
                if looks_like_text(t) and '${' not in t and t not in ('HOME',):
                    keys.setdefault(t, 'lib/ui/kit.dart')
    return keys


def all_keys():
    keys = {}
    for d in (screen_keys(), tr_keys(), other_keys(), kit_keys()):
        for k, v in d.items():
            keys.setdefault(k, v)
    return keys


def load_vi():
    table = {}
    for f in sorted(glob.glob(os.path.join(ROOT, 'tool', 'l10n', 'vi_*.py'))):
        spec = importlib.util.spec_from_file_location('m', f)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        for k, v in mod.VI.items():
            if k in table and table[k] != v:
                print('DUPLICATE with different text:', k)
            table[k] = v
    return table


def dart_str(t):
    return "'" + t.replace('\\', '\\\\').replace("'", "\\'").replace('$', '\\$').replace('\n', '\\n') + "'"


def main():
    keys = all_keys()
    vi = load_vi()
    missing = [k for k in keys if k not in vi]
    unused = [k for k in vi if k not in keys]
    bad = []
    for k, v in vi.items():
        if sorted(re.findall(r'\{\w+\}', k)) != sorted(re.findall(r'\{\w+\}', v)):
            bad.append(k)
        if not v.strip():
            bad.append(k)
    print(f'keys {len(keys)} · translated {len(keys) - len(missing)} · missing {len(missing)} · unused {len(unused)} · bad placeholders {len(bad)}')
    for k in missing[:int(os.environ.get('SHOW', '400'))]:
        print('MISSING', repr(k), '<-', keys[k])
    for k in bad:
        print('BAD', repr(k))
    if '--unused' in sys.argv:
        for k in unused:
            print('UNUSED', repr(k))
    if '--write' in sys.argv:
        lines = ['// Generated by tool/check_l10n.py from tool/l10n/vi_*.py. Do not edit by hand.',
                 '// DRAFT Vietnamese. Clinical and safety wording needs review by a Vietnamese-speaking',
                 '// clinician and counsellor before launch.',
                 'const Map<String, String> kVi = <String, String>{']
        for k in sorted(vi):
            lines.append(f'  {dart_str(k)}: {dart_str(vi[k])},')
        lines.append('};')
        open(os.path.join(LIB, 'l10n', 'vi.dart'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
        print('wrote lib/l10n/vi.dart with', len(vi), 'lines')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
