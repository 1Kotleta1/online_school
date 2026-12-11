"""Учебный контент демонстрационной базы: материалы уроков, итоговые тесты,
направления, профили, отзывы и библиотека. Используется генератором
gen_learning_demo.py, который собирает sql/04_learning_demo.sql."""


def L(mins, intro, points, example, deep, mistakes, practice, quiz):
    """Материалы одного урока.

    points  — [(заголовок, текст)] — ключевые идеи краткой теории;
    example — пример (Markdown, можно с блоком кода);
    deep    — абзацы, которые есть только в полной лекции;
    quiz    — [(вопрос, [варианты], номер_верного, пояснение)] — лёгкий тест после теории.
    """
    return dict(mins=mins, intro=intro, points=points, example=example, deep=deep,
                mistakes=mistakes, practice=practice, quiz=quiz)
