"""Verifica il catalogo prima di generare le risorse del bundle."""
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
K = json.loads((HERE / 'keys.json').read_text(encoding='utf-8'))
NAMES = {'en':'en', 'es':'es', 'fr':'fr', 'de':'de', 'pt':'pt-BR', 'ja':'ja', 'zh':'zh-Hans'}


def specs(text):
    # L'ordine conta: scambiare %@ e %.1f cambia il tipo atteso da String(format:).
    return re.findall(r'%(?:\d+\$)?[-+0-9.]*[a-zA-Z@%]|%', text)


def load(lang):
    if lang not in NAMES:
        raise ValueError(f'Lingua sconosciuta: {lang}')
    if len(set(K)) != len(K):
        raise ValueError('Chiavi duplicate in keys.json')
    values = {}
    for path in sorted((HERE / 'translations').glob(f'{lang}_*.txt')):
        for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
            if not line.strip():
                continue
            where = f'{path.name}:{number}'
            fields = line.split('|', 2)
            if len(fields) != 3 or not fields[0].isdigit():
                raise ValueError(f'{where}: formato non valido')
            index, prefix, text = fields
            i = int(index)
            if i >= len(K) or i in values:
                raise ValueError(f'{where}: indice duplicato o fuori intervallo {i}')
            key = K[i]
            if not key.startswith(prefix.rstrip('…')):
                raise ValueError(f'{where}: prefisso errato per {i}')
            if text == '=':
                text = key
            else:
                if not text.strip():
                    raise ValueError(f'{where}: testo mancante')
                text = key[:len(key)-len(key.lstrip(' '))] + text.strip() + key[len(key.rstrip(' ')):]
            if specs(text) != specs(key) or text.count('\\n') != key.count('\\n'):
                raise ValueError(f'{where}: segnaposto o a capo errati per {i}')
            values[i] = text
    missing = sorted(set(range(len(K))) - values.keys())
    if missing:
        raise ValueError(f'{lang}: indici mancanti {missing}')
    return values


if __name__ == '__main__':
    for lang in sys.argv[1:] or NAMES:
        print(lang, len(load(lang)), 'voci verificate')
