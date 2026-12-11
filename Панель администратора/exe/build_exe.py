"""
Сборка «Панель_администратора.exe» (без установки чего-либо на целевом компьютере;
exe работает внутри папки проекта и берёт из неё код сервисов, SQL-скрипты и PostgreSQL).

Нужно только на компьютере сборщика: Python 3.11+ и интернет при первой сборке.
Всё остальное скрипт докачивает сам, если этого нет:
  * пакеты из requirements-build.txt (PyInstaller, Flask, psycopg, waitress, pefile) — через pip;
  * ZIP «PostgreSQL binaries» для Windows x64 (EDB, последняя версия 17.x) — скачивается
    в %LOCALAPPDATA%\\OnlineSchoolPanelBuild и распаковывается там же (повторно не качается).

Запуск (из любой папки):
  python build_exe.py                       # всё нужное будет скачано автоматически
  python build_exe.py --pg "C:\\pg17\\pgsql"  # использовать уже распакованный PostgreSQL

Что делает:
  0. докачивает недостающие пакеты и PostgreSQL;
  1. отбирает из pgsql только нужное серверу и утилитам (postgres, initdb, pg_ctl, psql,
     pg_dump, pg_restore, их DLL, расширения, часовые пояса) и добавляет рантайм VC++
     (msvcp140 / vcruntime140) — на «чистой» Windows его может не быть — и кладёт их в проект: «Панель администратора/exe/runtime/pgsql.zip» + pgsql.json
     (версия и список файлов с размерами — для самовосстановления распакованного сервера);
  2. собирает PyInstaller'ом один .exe: Python, Flask, psycopg, waitress и запускатель
     (код панели, ядра и сервиса копий вшивается только ради анализа зависимостей —
     при запуске он берётся из папок проекта) — и кладёт его в корень проекта.
SQL-скрипты и PostgreSQL не встраиваются в exe: такой файл антивирус основной системы
удаляет из общей папки VirtualBox как подозрительный (а exe только с кодом — нет).
"""
import argparse
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent            # …/Панель администратора/exe

# модуль -> имя пакета на PyPI (версии закреплены в requirements-build.txt)
REQUIRED_MODULES = {"PyInstaller": "pyinstaller", "flask": "Flask", "psycopg": "psycopg",
                    "psycopg_binary": "psycopg-binary", "waitress": "waitress", "pefile": "pefile"}


def ensure_packages():
    """Устанавливает через pip пакеты сборки, которых нет в текущем Python."""
    missing = [m for m in REQUIRED_MODULES if importlib.util.find_spec(m) is None]
    if not missing:
        return
    print(f"[0] Не хватает пакетов: {', '.join(REQUIRED_MODULES[m] for m in missing)} — установка через pip …")
    subprocess.run([sys.executable, "-m", "pip", "install", "--disable-pip-version-check",
                    "-r", str(HERE / "requirements-build.txt")], check=True)
    importlib.invalidate_caches()
    still = [m for m in REQUIRED_MODULES if importlib.util.find_spec(m) is None]
    if still:
        sys.exit(f"Не удалось установить: {', '.join(still)}")


ensure_packages()
import pefile  # noqa: E402  (импорт после автоматической установки)

# кэш скачанного PostgreSQL: латинский путь, переживает пересборки
PG_CACHE = Path(os.environ.get("LOCALAPPDATA", tempfile.gettempdir())) / "OnlineSchoolPanelBuild"
PG_URL = "https://get.enterprisedb.com/postgresql/postgresql-{v}-1-windows-x64-binaries.zip"
PG_MAJOR = 17
PG_EXTRACT = ("pgsql/bin/", "pgsql/lib/", "pgsql/share/")   # pgAdmin, StackBuilder, doc не нужны
PANEL = HERE.parent                               # …/Панель администратора
ROOT = PANEL.parent                               # корень курсового проекта
CORE = ROOT / "Ядро API"                          # ядро REST API + веб-кабинет
BACKUP = ROOT / "Сервис резервного копирования"   # микросервис резервного копирования
EXE_NAME = "00_Панель_администратора.exe"         # «00_» — первым в списке файлов корня
RUNTIME = HERE / "runtime"                        # pgsql.zip + pgsql.json — их читает exe

PG_EXES = ["postgres.exe", "initdb.exe", "pg_ctl.exe", "psql.exe", "pg_dump.exe",
           "pg_restore.exe", "pg_isready.exe"]
VC_RUNTIME = ["msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"]
SHARE_SKIP = {"locale", "doc", "man"}            # переводы сообщений не нужны (lc_messages = C)
SYSTEM32 = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32"


def imports(path: Path):
    pe = pefile.PE(str(path), fast_load=True)
    pe.parse_data_directories(directories=[pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_IMPORT"]])
    return [e.dll.decode().lower() for e in getattr(pe, "DIRECTORY_ENTRY_IMPORT", [])]


def resolve(pg: Path):
    """Минимальный набор файлов bin + список DLL расширений из lib, у которых есть все зависимости."""
    bin_dir, lib_dir = pg / "bin", pg / "lib"
    local = {f.name.lower(): f for f in bin_dir.iterdir()}
    vc = {n.lower() for n in VC_RUNTIME}

    def available(name):
        return name in local or name in vc or name.startswith("api-ms-") or (SYSTEM32 / name).exists()

    keep, todo = set(), [bin_dir / e for e in PG_EXES]
    while todo:
        f = todo.pop()
        if f.name.lower() in keep:
            continue
        keep.add(f.name.lower())
        for dep in imports(f):
            if dep in local and dep not in keep:
                todo.append(local[dep])
    libs = []
    for f in sorted(lib_dir.glob("*.dll")):
        deps = imports(f)
        if all(available(d) for d in deps):
            libs.append(f)
            for dep in deps:
                if dep in local and dep not in keep:
                    keep.add(dep)               # зависимости расширений (libxml2 и т. п.)
                    todo.append(local[dep])
        else:
            print(f"  пропущено расширение {f.name} (нет зависимостей: "
                  f"{', '.join(d for d in deps if not available(d))})")
    while todo:                                   # зависимости зависимостей расширений
        f = todo.pop()
        for dep in imports(f):
            if dep in local and dep not in keep:
                keep.add(dep)
                todo.append(local[dep])
    return [local[n] for n in sorted(keep)], libs


def _url_exists(url):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=30) as r:
            return r.status == 200 and "zip" in r.headers.get("Content-Type", "")
    except (urllib.error.URLError, TimeoutError):
        return False


def latest_pg_version():
    """Последняя доступная на сервере EDB версия 17.x (проверка сверху вниз)."""
    for minor in range(30, -1, -1):
        v = f"{PG_MAJOR}.{minor}"
        if _url_exists(PG_URL.format(v=v)):
            return v
    sys.exit("Не удалось найти PostgreSQL 17 на get.enterprisedb.com — проверьте интернет "
             "или укажите распакованный PostgreSQL ключом --pg")


def download(url, dst: Path):
    part = dst.with_suffix(dst.suffix + ".part")
    print(f"  скачивание {url}")
    with urllib.request.urlopen(url, timeout=60) as r, open(part, "wb") as f:
        total = int(r.headers.get("Content-Length", 0))
        done = 0
        while chunk := r.read(1 << 20):
            f.write(chunk)
            done += len(chunk)
            if total:
                print(f"\r  {done / 1048576:6.0f} / {total / 1048576:.0f} МБ", end="", flush=True)
    print()
    if total and part.stat().st_size != total:
        part.unlink(missing_ok=True)
        sys.exit("Загрузка прервана — запустите сборку ещё раз")
    part.replace(dst)


def ensure_pg():
    """Папка pgsql из кэша; при отсутствии — скачивание и распаковка последней 17.x."""
    pg = PG_CACHE / "pgsql"
    if (pg / "bin" / "postgres.exe").exists():
        print(f"[0] PostgreSQL уже скачан: {pg}")
        return pg
    PG_CACHE.mkdir(parents=True, exist_ok=True)
    zips = sorted(PG_CACHE.glob(f"postgresql-{PG_MAJOR}.*-windows-x64-binaries.zip"))
    archive = None
    for z in reversed(zips):                       # уже скачанный архив, если он цел
        try:
            with zipfile.ZipFile(z) as zf:
                if zf.testzip() is None:
                    archive = z
                    break
        except zipfile.BadZipFile:
            pass
        print(f"  архив {z.name} повреждён — будет скачан заново")
        z.unlink()
    if archive is None:
        v = latest_pg_version()
        print(f"[0] Скачивание PostgreSQL {v} (около 400 МБ, один раз)")
        archive = PG_CACHE / f"postgresql-{v}-1-windows-x64-binaries.zip"
        download(PG_URL.format(v=v), archive)
    print(f"  распаковка {archive.name} …")
    with zipfile.ZipFile(archive) as zf:
        members = [m for m in zf.namelist() if m.startswith(PG_EXTRACT)]
        zf.extractall(PG_CACHE, members)
    if not (pg / "bin" / "postgres.exe").exists():
        sys.exit(f"В архиве {archive} нет pgsql\\bin\\postgres.exe")
    return pg


def make_pg_zip(pg: Path, out: Path):
    """Собирает pgsql.zip и возвращает {путь в архиве: размер} для проверки целостности в exe."""
    bins, libs = resolve(pg)
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for f in bins:
            z.write(f, f"pgsql/bin/{f.name}")
        for name in VC_RUNTIME:
            z.write(SYSTEM32 / name, f"pgsql/bin/{name}")
        for f in libs:
            z.write(f, f"pgsql/lib/{f.name}")
        for f in (pg / "share").rglob("*"):
            rel = f.relative_to(pg / "share")
            if f.is_file() and rel.parts[0] not in SHARE_SKIP:
                z.write(f, f"pgsql/share/{rel.as_posix()}")
        for lic in ("LICENSE", "COPYRIGHT"):
            for f in pg.glob(lic + "*"):
                z.write(f, f"pgsql/{f.name}")
        files = {i.filename: i.file_size for i in z.infolist() if not i.is_dir()}
    print(f"  bin: {len(bins)} файлов + VC++ рантайм, lib: {len(libs)} DLL, "
          f"архив {out.stat().st_size / 1048576:.1f} МБ")
    return files


def main():
    ap = argparse.ArgumentParser()
    postgres = ap.add_mutually_exclusive_group()
    postgres.add_argument("--pg", help="папка pgsql из ZIP «PostgreSQL binaries» (EDB); "
                                       "без ключа PostgreSQL будет скачан автоматически")
    postgres.add_argument("--reuse-pg", action="store_true", help="использовать готовые pgsql.zip и pgsql.json")
    ap.add_argument("--out", default=str(ROOT / EXE_NAME))
    a = ap.parse_args()
    if a.reuse_pg:
        manifest = json.loads((RUNTIME / "pgsql.json").read_text(encoding="utf-8"))
        version = manifest["pg_bundle"].split("-", 1)[0]
        with zipfile.ZipFile(RUNTIME / "pgsql.zip") as archive:
            if archive.testzip() is not None:
                sys.exit("Архив портативного PostgreSQL повреждён")
        print(f"[1/2] Использую готовый архив PostgreSQL {version}")
    else:
        pg = Path(a.pg) if a.pg else ensure_pg()
        if not (pg / "bin" / "postgres.exe").exists():
            sys.exit(f"В {pg} нет bin/postgres.exe")
        missing_vc = [n for n in VC_RUNTIME if not (SYSTEM32 / n).exists()]
        if missing_vc:
            sys.exit(f"В {SYSTEM32} нет {', '.join(missing_vc)} — установите Microsoft Visual C++ Redistributable x64")
        version = subprocess.run([str(pg / "bin" / "postgres.exe"), "--version"], capture_output=True,
                                 text=True, check=True).stdout.split()[-1]
    work = Path(tempfile.mkdtemp(prefix="osp_build_"))   # латинский путь для PyInstaller
    if not a.reuse_pg:
        print(f"[1/2] PostgreSQL {version} -> {RUNTIME.relative_to(ROOT) / 'pgsql.zip'}")
        RUNTIME.mkdir(exist_ok=True)
        pg_files = make_pg_zip(pg, work / "pgsql.zip")
        shutil.copyfile(work / "pgsql.zip", RUNTIME / "pgsql.zip")
        (RUNTIME / "pgsql.json").write_text(json.dumps(
            {"pg_bundle": f"{version}-osp1", "pg_files": pg_files}, ensure_ascii=False, indent=1),
            encoding="utf-8")

    print("[2/2] PyInstaller (только Python и библиотеки; SQL и PostgreSQL остаются в проекте)")
    cmd = [sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--onefile", "--console",
           "--name", "OnlineSchoolPanel",
           "--distpath", str(work / "dist"), "--workpath", str(work / "pyi"), "--specpath", str(work),
           "--paths", str(PANEL), "--paths", str(CORE), "--paths", str(BACKUP),
           "--hidden-import", "app", "--hidden-import", "config", "--hidden-import", "backup_client",
           "--hidden-import", "core_api", "--hidden-import", "backup_api", "--hidden-import", "backup_core",
           "--collect-all", "psycopg_binary", "--hidden-import", "psycopg_binary",
           "--version-file", str(write_version_file(work, version)),
           str(HERE / "launcher.py")]
    subprocess.run(cmd, check=True)
    out = Path(a.out)
    shutil.copyfile(work / "dist" / "OnlineSchoolPanel.exe", out)
    shutil.rmtree(work, ignore_errors=True)
    print(f"\nГотово: {out}  ({out.stat().st_size / 1048576:.1f} МБ)")
    print("exe работает внутри папки проекта: рядом нужны папки сервисов, скрипты БД и exe\\runtime")


def write_version_file(work: Path, pg_version: str) -> Path:
    f = work / "version.txt"
    f.write_text(f"""VSVersionInfo(
  ffi=FixedFileInfo(filevers=(1, 0, 0, 0), prodvers=(1, 0, 0, 0)),
  kids=[StringFileInfo([StringTable('041904B0', [
    StringStruct('FileDescription', 'Платформа онлайн-школы: панель, REST API, кабинет (PostgreSQL {pg_version})'),
    StringStruct('ProductName', 'Платформа для онлайн-школы'),
    StringStruct('FileVersion', '1.0.0'), StringStruct('ProductVersion', '1.0.0'),
    StringStruct('OriginalFilename', '{EXE_NAME}')])]),
    VarFileInfo([VarStruct('Translation', [1049, 1200])])])
""", encoding="utf-8")
    return f


if __name__ == "__main__":
    main()
