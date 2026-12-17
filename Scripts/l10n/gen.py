"""Rigenera i cataloghi oppure verifica che le risorse siano aggiornate."""
import argparse
from check import HERE, K, NAMES, load

parser = argparse.ArgumentParser()
parser.add_argument('--check', action='store_true')
parser.add_argument('languages', nargs='*')
args = parser.parse_args()
catalogs = {lang: load(lang) for lang in args.languages or NAMES}
for lang, values in catalogs.items():
    name = NAMES[lang]
    lines = [f'/* The Hackintosher — {name}. Chiave = testo italiano del codice sorgente. Generato da Scripts/l10n. */', '']
    lines.extend(f'"{key}" = "{values[i]}";' for i, key in enumerate(K) if values[i] != key)
    content = '\n'.join(lines) + '\n'
    path = HERE.parents[1] / 'Resources' / 'Localization' / f'{name}.lproj' / 'Localizable.strings'
    if args.check:
        if not path.exists() or path.read_text(encoding='utf-8') != content:
            raise SystemExit(f'{path} non aggiornato. Esegui python3 Scripts/l10n/gen.py')
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding='utf-8')
    print(name, len(lines) - 2, 'voci esplicite')
