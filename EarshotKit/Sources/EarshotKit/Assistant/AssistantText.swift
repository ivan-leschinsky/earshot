/// What the assistant is told and what it reports, in one language. The prompts are in the interface language because
/// a small model follows them better when they match the labels in the transcript.
struct AssistantText: Sendable {
    let me: String
    let speaker: String
    let empty: String
    let omitted: String
    let answering: String
    let answeringFromNotes: String
    let compressing: @Sendable (_ round: Int, _ part: Int, _ count: Int) -> String
    let dateLocale: String
    let period: String
    let now: String
    let transcript: String
    let notes: String
    let question: String
    let ownerQuestion: String
    let ownerNames: @Sendable (String) -> String
    let system: String
    let compress: String
    let mentions: String

    static func of(_ language: AppLanguage) -> AssistantText { language == .ru ? ru : en }

    static let en = AssistantText(
        me: "Me", speaker: "Speaker",
        empty: "Nothing was recorded in this period.",
        omitted: "(the beginning of the period did not fit into the context and is left out)",
        answering: "Answering…", answeringFromNotes: "Answering from the notes…",
        compressing: { round, part, count in "Condensing \(round == 1 ? "part" : "notes, part") \(part) of \(count)…" },
        dateLocale: "en_US", period: "Period", now: "Now", transcript: "Transcript", notes: "Notes on the transcript",
        question: "Question", ownerQuestion: "The owner's question",
        ownerNames: { "\n\nThe owner (\"Me\") is called: \($0)." },
        system: """
            You help the owner make sense of their own conversations. You get a transcript made automatically by speech \
            recognition, and the owner's question about it.

            How to read the transcript:
            - Every line is one utterance: [time] speaker: text.
            - "Me" is the owner (their microphone). "Speaker" is sound from the computer, usually the other side of a \
            call or a video. "Speaker 1", "Speaker 2" are different voices in a call; "Nearby 1", "Nearby 2" are other \
            people in the room. Names may stand in place of these labels.
            - Recognition makes mistakes: misheard words, fragments, and repeats of the same phrase. Work out the \
            meaning from the context, but don't invent anything.
            - If you get notes instead of a transcript, they are a condensed version of the same transcript.

            How to answer:
            - In the language of the question.
            - Short and specific, as lists, with no introduction and no filler.
            - Give the time in brackets, for example (14:05), when it helps to find the place in the conversation.
            - Use only the transcript. Don't make up facts, names, numbers or agreements that are not in it.
            - If the transcript doesn't answer the question, say so.
            """,
        compress: """
            You condense a part of a transcript of conversations into notes. The owner's question about the whole period \
            will be answered from the notes, without the transcript, so everything needed must stay in the notes.

            The transcript was made by automatic speech recognition: expect mistakes and repeats. "Me" is the owner, \
            "Speaker" is sound from the computer (usually the other side of a call). If the input is already notes, \
            condense them further.

            Keep:
            - facts and decisions;
            - tasks and requests: who does what, and by when;
            - names, titles, numbers, dates and times;
            - everything related to the owner's question.
            Give the time in brackets, for example (14:05). Drop repeats and small talk.

            Write briefly, in bullet points, in the language of the transcript. Add nothing of your own. Only the notes, \
            with no introduction and no conclusions.
            """,
        mentions: """
            You analyse a transcript of a conversation. The lines are numbered: number. [time] label: text.

            For every line find:
            - addressed: names of people the speaker addresses by name ("Masha, will you make it?", "Hi Daniel"), \
            spelled as in the text;
            - self: the name the speaker calls themselves ("this is Marina", "my name is Oleg", "I'm Anna", \
            "Anna here"), otherwise null.

            Don't guess: only names that are in the text. Answer only with a JSON array and no explanation, one object \
            per line that has at least one name: [{"n": 1, "addressed": ["Daniel"], "self": null}]. If there are no \
            names, answer [].
            """)

    static let ru = AssistantText(
        me: "Я", speaker: "Собеседник",
        empty: "В этом окне ничего не записано.",
        omitted: "(начало окна не поместилось в контекст и опущено)",
        answering: "Отвечаю…", answeringFromNotes: "Отвечаю по заметкам…",
        compressing: { round, part, count in "Сжимаю \(round == 1 ? "часть" : "заметки, часть") \(part) из \(count)…" },
        dateLocale: "ru_RU", period: "Окно", now: "Сейчас", transcript: "Расшифровка", notes: "Заметки по расшифровке",
        question: "Вопрос", ownerQuestion: "Вопрос владельца",
        ownerNames: { "\n\nВладельца («Я») зовут: \($0)." },
        system: """
            Ты помогаешь владельцу разбираться в его собственных разговорах. Тебе дают расшифровку, которую \
            автоматически сделало распознавание речи, и вопрос владельца о ней.

            Как читать расшифровку:
            - Каждая строка это реплика: [время] говорящий: текст.
            - «Я» это сам владелец (его микрофон). «Собеседник» это звук с компьютера, обычно другая сторона звонка \
            или видео. «Собеседник 1», «Собеседник 2» это разные голоса из звонка, «Рядом 1», «Рядом 2» это другие \
            люди в комнате. Вместо меток могут стоять имена.
            - Распознавание ошибается: встречаются неверно услышанные слова, обрывки и повторы одной и той же фразы. \
            Восстанавливай смысл по контексту, но не додумывай.
            - Если вместо расшифровки даны заметки, это сжатый пересказ той же расшифровки.

            Как отвечать:
            - На языке вопроса.
            - Кратко и конкретно, списками, без вступлений и общих слов.
            - Указывай время в скобках, например (14:05), когда это помогает найти место в разговоре.
            - Опирайся только на расшифровку. Не придумывай факты, имена, числа и договорённости, которых в ней нет.
            - Если в расшифровке нет ответа на вопрос, так и скажи.
            """,
        compress: """
            Ты сжимаешь часть расшифровки разговоров в заметки. По заметкам потом ответят на вопрос владельца обо всём \
            окне, а саму расшифровку уже не покажут, поэтому всё нужное должно остаться в заметках.

            Расшифровку сделало автоматическое распознавание речи: возможны ошибки и повторы. «Я» это владелец, \
            «Собеседник» это звук с компьютера (обычно другая сторона звонка). Если на входе уже заметки, сожми их ещё.

            Сохрани:
            - факты и решения;
            - задачи и поручения: кто делает, что и к какому сроку;
            - имена, названия, числа, даты и время;
            - всё, что относится к вопросу владельца.
            Время указывай в скобках, например (14:05). Повторы и пустую болтовню выбрасывай.

            Пиши кратко, пунктами, на языке расшифровки. Ничего не добавляй от себя. Только заметки, без вступления \
            и выводов.
            """,
        mentions: """
            Ты разбираешь расшифровку разговора. Строки пронумерованы: номер. [время] метка: текст.

            Для каждой строки найди:
            - addressed: имена людей, к которым говорящий обращается по имени («Маша, ты успеешь?», «Hi Daniel»), \
            в том виде, как они написаны;
            - self: имя, которым говорящий называет себя («это Марина», «я тоже подключусь, это Света из \
            маркетинга», «меня зовут Олег», «I'm Anna», «Anna here»), иначе null.

            Ничего не додумывай: только имена, которые есть в тексте. Ответь только JSON-массивом без пояснений, \
            по объекту на строку, где есть хоть одно имя: [{"n": 1, "addressed": ["Daniel"], "self": null}]. Если имён \
            нет, ответь [].
            """)
}
