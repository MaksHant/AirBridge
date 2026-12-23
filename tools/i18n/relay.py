#!/usr/bin/env python3
"""Adds the new texts of "My server" to every language and rebuilds what the apps read: tools/i18n/relay.py

The apps ask for these texts with tr("…") / W.t("…") / {w:T '…'}, so collect.py finds their English and lists them in
i18n/keys.json. The words themselves are in i18n/relay.json: English text → its line in each language. A language that
already has a line keeps it. Run with no arguments: collects, adds the missing lines, says which English texts still
have no translation anywhere, then rebuilds (build.py)."""

import io, json, os, re, runpy, sys

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(os.path.join(HERE, '..', '..'))
sys.path.insert(0, HERE)

# 1. What the code says now: i18n/keys.json, and every language trimmed to the texts still in use.
import collect
collect.main()

# 2. The new lines, for every language that has none yet.
new = json.load(io.open('i18n/relay.json', encoding='utf-8'))
files = sorted(f for f in os.listdir('i18n') if re.fullmatch(r'[a-z]{2,3}(-[A-Z][a-z]{3})?\.json', f))
loaded = {}
for f in files:
    lang = f[:-5]
    path = 'i18n/' + f
    own = json.load(io.open(path, encoding='utf-8'))
    added = [k for k in new if k not in own and lang in new[k]]
    for k in added:
        own[k] = new[k][lang]
    if added:
        json.dump(own, io.open(path, 'w', encoding='utf-8'), ensure_ascii=False, indent=0)
    loaded[lang] = own
    print(lang, len(added), 'added')

# 3. What no language has yet (older texts of the author's, or ones not put in i18n/relay.json): the English keys, so
# they can be translated. Until then the apps show them in English.
keys = json.load(io.open('i18n/keys.json', encoding='utf-8'))
missing = [k for k in keys if all(k not in own for own in loaded.values())]
print('no translation yet:', len(missing))
for k in missing:
    print('  -', k)

# 4. Words.json, the .strings files and AirWeb's page are made from the same i18n/*.json.
runpy.run_path(os.path.join(HERE, 'build.py'), run_name='__main__')
