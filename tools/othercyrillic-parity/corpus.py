#!/usr/bin/env python3
"""Детермінований корпус (SEED): трійки «російська / українська / англійська» за таблицями ЙЦУКЕН.
Це синтетичні входи для порівняння рішень; читання справжніх розкладок macOS перевіряє selftest."""
import gzip, os, random, sys

dicts, out = sys.argv[1], sys.argv[2]
rnd = random.Random(int(os.environ.get("SEED", "1")))
EN = "`qwertyuiop[]asdfghjkl;'zxcvbnm,./"
RU = "ёйцукенгшщзхъфывапролджэячсмитьбю."
UA = "'йцукенгшщзхїфівапролджєячсмитьбю."
EN += 'QWERTYUIOP{}ASDFGHJKL:"ZXCVBNM<>'
RU += "ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ"
UA += "ЙЦУКЕНГШЩЗХЇФІВАПРОЛДЖЄЯЧСМИТЬБЮ"

def table(a, b):
    return {x: y for x, y in zip(a, b)}
en_ru, en_ua, ru_en, ua_en = table(EN, RU), table(EN, UA), table(RU, EN), table(UA, EN)

def keys(text, t):
    return "".join(t.get(c, c) for c in text)

def load(name):
    return gzip.open(os.path.join(dicts, name), "rt", encoding="utf-8").read().split()

uk, en, ru = load("uk.txt.gz"), load("en.txt.gz"), load("ru.txt.gz")
typed = []  # набране — як клавіші англійської розкладки
typed += [keys(w, ua_en) for w in rnd.sample([w for w in uk if set(w) & set("іє")], 8000)]
typed += [keys(w, ua_en) for w in rnd.sample(uk, 4000)]
typed += rnd.sample(en, 8000) + en[:3000]
typed += [keys(w, ru_en) for w in rnd.sample(ru, 8000)]  # справжні російські: негативні
plain = "привет спасибо сегодня стороны этот объект выход был мышь ещё пожалуйста работа хорошо который человек время мир дом кот нет как что".split()
typed += [keys(w, ru_en) for w in plain]
alphabet = EN + "0123456789@#$%^&*_=+~!?-()"
typed += ["".join(rnd.choice(alphabet) for _ in range(rnd.randint(1, 10))) for _ in range(6000)]

with open(out, "w", encoding="utf-8") as f:
    for w in typed:
        r = rnd.random()
        if r < 0.08: w += rnd.choice([".", ",", "!", "?", ";", ":", '"', ")", "»", "..."])
        elif r < 0.12: w = w[:1].upper() + w[1:]
        elif r < 0.14: w = w.upper()
        flags = rnd.choice(["110"] * 14 + ["100"] * 2 + ["010"] * 2 + ["000", "111"])
        f.write("%s\t%s\t%s\t%s\n" % (flags, keys(w, en_ru), keys(w, en_ua), w))
