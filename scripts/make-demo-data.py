#!/usr/bin/env python3
"""Invented workday for screenshots: no real speech, names or voices.

    python3 scripts/make-demo-data.py ~/Library/Application\ Support/Earshot-Demo

Then run a Debug build with EARSHOT_DATA pointing there (models stay shared), for example:

    open --env "EARSHOT_DATA=$HOME/Library/Application Support/Earshot-Demo" --env EARSHOT_OPEN=main \\
         --env EARSHOT_PAGE=feed build/Build/Products/Debug/Earshot.app --args -ownerNames "Алексей, Alexey" \\
         -microphoneEnabled NO

Utterances fall into the last hour, so "Последние 30 минут"/"Последний час" questions see them. Three of them get
phrase audio synthesized with `say` into files (nothing is played aloud).
"""
import datetime as dt
import json
import os
import subprocess
import sys
import uuid

LINES = [
    ("mic", "Я", "ru", "Анна, привет! Начнём с релиза?"),
    ("system", "Собеседник 1", "ru", "Привет, Алексей. Да, сборка почти готова, осталось починить экспорт отчётов."),
    ("mic", "Я", "ru", "Экспорт возьму на себя, сделаю до четверга."),
    ("system", "Собеседник 1", "ru", "Отлично. Тогда я подготовлю тексты для магазина приложений до пятницы."),
    ("system", "Собеседник 2", "en", "Hi everyone, this is Mark from the client side. Can we move the demo to Monday?"),
    ("mic", "Я", "en", "Sure, Mark. Monday at eleven works for us."),
    ("system", "Собеседник 2", "en", "Great. Please send me the release notes by Friday."),
    ("system", "Собеседник 1", "ru", "Пришлю, Марк, вместе с текстами для магазина."),
    ("mic", "Рядом 1", "ru", "Лёш, не забудь, в три созвон с дизайнерами по новой иконке."),
    ("mic", "Я", "ru", "Помню, спасибо. Бюджет на рекламу оставляем двести тысяч?"),
    ("system", "Собеседник 1", "ru", "Да, двести тысяч, как договорились, но запуск рекламы только после релиза."),
    ("system", "Собеседник 2", "en", "One more thing: the analytics dashboard must be ready before the demo."),
    ("mic", "Я", "ru", "Хорошо, дашборд будет к понедельнику."),
    ("system", "Собеседник 1", "ru", "Фиксирую: экспорт к четвергу, тексты и релиз-ноты к пятнице, демо в понедельник в одиннадцать."),
]
NAMES = {"Собеседник 1": "Анна", "Собеседник 2": "Mark"}
WITH_AUDIO = (1, 4, 8)


def main(root: str) -> None:
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    start = now - dt.timedelta(minutes=48)
    day = dt.datetime.now().strftime("%Y-%m-%d")
    for folder in ("Transcripts", "Speakers", f"Audio/{day}"):
        os.makedirs(os.path.join(root, folder), exist_ok=True)
    rows = []
    for i, (source, speaker, lang, text) in enumerate(LINES):
        begin = start + dt.timedelta(seconds=i * 200)
        end = begin + dt.timedelta(seconds=max(2, len(text) // 14))
        rows.append({"end": end.strftime("%Y-%m-%dT%H:%M:%SZ"), "id": str(uuid.uuid4()).upper(), "lang": lang,
                     "source": source, "speaker": speaker, "start": begin.strftime("%Y-%m-%dT%H:%M:%SZ"), "text": text})
    with open(os.path.join(root, "Transcripts", f"{day}.jsonl"), "w", encoding="utf-8") as f:
        for row in rows:
            f.write(json.dumps(row, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n")
    names = {"entries": {label: {"name": name, "manual": False} for label, name in NAMES.items()}}
    with open(os.path.join(root, "Speakers", f"{day}-names.json"), "w", encoding="utf-8") as f:
        json.dump(names, f, ensure_ascii=False)
    for i in WITH_AUDIO:
        row = rows[i]
        base = os.path.join(root, "Audio", day, row["id"])
        voice = "Samantha" if row["lang"] == "en" else "Milena"
        subprocess.run(["say", "-v", voice, "-o", base + ".aiff", row["text"]], check=True)
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac@16000", "-c", "1", "-b", "32000", base + ".aiff", base + ".m4a"],
                       check=True)
        os.remove(base + ".aiff")
    print(f"{len(rows)} utterances, {len(WITH_AUDIO)} clips in {root}")


if __name__ == "__main__":
    main(sys.argv[1])
