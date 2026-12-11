"""
UML-диаграммы классов платформы онлайн-школы.

Из одного описания строятся три формы каждой диаграммы:
  *.drawio — редактируемая диаграмма (открывается в draw.io / diagrams.net);
  *.png    — рисунок для пояснительной записки (200 dpi);
  *.mmd    — текст Mermaid (classDiagram), можно вставить на https://mermaid.live.

Диаграммы:
  1. «предметная_область» — классы предметной области (по таблицам БД, процедурам и
     функциям недель 3–8): пользователи и роли, обучение, оплата, безопасность;
  2. «приложение» — программные классы и модули трёх сервисов (панель администратора,
     ядро REST API, сервис резервного копирования) и запускателя exe.

Запуск: pip install matplotlib
        python gen_class_diagrams.py
"""
from dataclasses import dataclass, field
from html import escape
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.patches import FancyArrowPatch, Polygon, Rectangle  # noqa: E402

OUT = Path(__file__).resolve().parent
plt.rcParams["font.family"] = "Arial"

FS = 11            # размер шрифта, px
LH = 16            # высота строки
HEAD = 44          # заголовок класса: имя + вторая строка
PAD = 6
INK = "#1d2433"
MUTED = "#5b6475"
PALETTE = {        # заливка, рамка
    "user": ("#e8eefe", "#2f5bea"), "learn": ("#dcefe3", "#1a7f4b"), "money": ("#fff1d6", "#9a6200"),
    "sec": ("#f1e6fb", "#7a3fb0"), "enum": ("#f3f4f6", "#6b7280"), "panel": ("#e5f3f8", "#1f7a99"),
    "core": ("#dcefe3", "#1a7f4b"), "backup": ("#fff1d6", "#9a6200"), "launch": ("#e8eefe", "#2f5bea"),
    "ext": ("#f3f4f6", "#9ca3af"), "db": ("#f1e6fb", "#7a3fb0"),
}


@dataclass
class Cls:
    key: str
    name: str
    sub: str                      # вторая строка заголовка: русское имя или стереотип
    attrs: list
    ops: list
    x: int
    y: int
    w: int
    kind: str = "user"
    abstract: bool = False
    enum: bool = False

    @property
    def h(self):
        a = len(self.attrs) * LH if self.attrs else 10
        o = len(self.ops) * LH if self.ops else 10
        if self.enum:
            return HEAD + PAD + a + PAD
        return HEAD + PAD + a + PAD + o + PAD


@dataclass
class Edge:
    kind: str                     # assoc | gen | comp | aggr | dep
    src: str
    dst: str
    pts: list                     # ломаная от границы src до границы dst
    label: str = ""
    m_src: str = ""
    m_dst: str = ""
    at: tuple = None              # точка подписи (иначе — середина длиннейшего отрезка)
    align: str = "center"


@dataclass
class Diagram:
    file: str
    title: str
    w: int
    h: int
    classes: list
    edges: list = field(default_factory=list)

    def c(self, key):
        return next(c for c in self.classes if c.key == key)


# =========================================================================== 1. предметная область
def domain():
    C = [
        Cls("Role", "Role", "Роль", ["- id: int", "- code: string {unique}", "- name: string",
                                     "- description: string"], [], 40, 40, 230, "user"),
        Cls("UserRole", "UserRole", "Назначение роли", ["- assignedBy: User [0..1]", "- assignedAt: datetime"],
            [], 330, 40, 250, "user"),
        Cls("User", "User", "Пользователь", [
            "- id: int", "- email: string {unique}", "- passwordHash: string {bcrypt}",
            "- fullName: string {маска}", "- fullNameEnc: bytes {AES-256}", "- phone: string {маска}",
            "- phoneEnc: bytes {AES-256}", "- isActive: bool", "- failedLogins: int",
            "- lockedUntil: datetime [0..1]", "- lastLoginAt: datetime [0..1]", "- createdAt: datetime"],
            ["+ login(email, password): Token", "+ logout()", "+ changePassword(old, new)",
             "+ hasRole(code): bool", "+ switchRole(code)"], 640, 40, 330, "user", abstract=True),
        Cls("EncryptionKey", "EncryptionKey", "Ключ шифрования ПДн", [
            "- id: int", "- keyValue: string {≥ 32 симв.}", "- isActive: bool", "- createdAt: datetime",
            "- retiredAt: datetime [0..1]"], ["+ rotate(actor)"], 1060, 40, 250, "sec"),
        Cls("AuditLog", "AuditLog", "Журнал аудита", [
            "- id: int", "- action: string", "- entityType: string", "- entityId: int [0..1]",
            "- changedAt: datetime"], ["+ write(user, action, entity)", "+ archive(olderThan)"],
            1390, 40, 240, "sec"),
        Cls("BackupRecord", "BackupRecord", "Резервная копия", [
            "- id: int", "- kind: string", "- fileName: string", "- fileSize: long", "- format: string",
            "- checksum: string {SHA-256}", "- status: string", "- startedAt: datetime",
            "- finishedAt: datetime [0..1]"], ["+ create(): BackupRecord", "+ restoreCheck(): bool"],
            1690, 40, 240, "sec"),
        # роли пользователей
        Cls("Parent", "Parent", "Родитель", [], [
            "+ children(): Student[*]", "+ childProgress(student)", "+ payForChild(student, course): Payment",
            "+ refundQuote(payment): decimal", "+ requestRefund(payment, reason)"], 40, 460, 280, "user"),
        Cls("Student", "Student", "Ученик", [], [
            "+ enroll(course): Enrollment", "+ schedule(): Lesson[*]", "+ submitHomework(hw)",
            "+ loyaltySummary(): int", "+ progress(from, to)"], 350, 460, 290, "user"),
        Cls("Teacher", "Teacher", "Преподаватель", [], [
            "+ lessons(): Lesson[*]", "+ updateLesson(lesson, status, url)", "+ assignHomework(lesson, deadline)",
            "+ gradeHomework(hw, score, feedback)", "+ workload()"], 680, 460, 300, "user"),
        Cls("Methodist", "Methodist", "Методист", [], [
            "+ studyPlans(): StudyPlan[*]", "+ createCourse(plan, title, price)", "+ updateCourse(course)",
            "+ archiveStudyPlan(plan)", "+ issueCertificate(enrollment)"], 1020, 460, 300, "user"),
        Cls("Administrator", "Administrator", "Администратор", [], [
            "+ createUser(email, name, role): User", "+ grantRole(user, role)", "+ revokeRole(user, role)",
            "+ setActive(user, active)", "+ resetPassword(user, password)", "+ unlock(user)",
            "+ revealPII(user): string", "+ rotateKey()", "+ archiveTeacher(teacher)",
            "+ createBackup(): BackupRecord", "+ exportReport(name, from, to)"], 1360, 460, 300, "user"),
        # обучение
        Cls("ParentStudentLink", "ParentStudentLink", "Связь родитель – ученик",
            ["- relationType: string", "- confirmedAt: datetime [0..1]"], ["+ isConfirmed(): bool"],
            40, 800, 260, "user"),
        Cls("Enrollment", "Enrollment", "Зачисление на курс", [
            "- id: int", "- enrolledAt: datetime", "- status: EnrollmentStatus", "- groupName: string"],
            ["+ certificateEligibility(): bool", "+ drop()"], 330, 800, 270, "learn"),
        Cls("HomeworkSubmission", "HomeworkSubmission", "Домашнее задание", [
            "- deadlineAt: datetime", "- submittedAt: datetime [0..1]", "- score: decimal {0..100}",
            "- feedback: string", "- status: HomeworkStatus"],
            ["+ submit()", "+ grade(score, feedback)", "+ markOverdue()"], 650, 800, 280, "learn"),
        Cls("Lesson", "Lesson", "Урок", [
            "- id: int", "- title: string", "- videoUrl: string [0..1]", "- scheduledAt: datetime",
            "- status: LessonStatus"], ["+ start()", "+ complete()", "+ cancel()"], 1010, 800, 240, "learn"),
        Cls("Course", "Course", "Курс", [
            "- id: int", "- title: string", "- price: decimal {≥ 0}", "- loyaltyPoints: int",
            "- maxStudents: int [0..1]", "- status: CourseStatus"], ["+ publish()", "+ freeSeats(): int"],
            1330, 800, 250, "learn"),
        Cls("StudyPlan", "StudyPlan", "Учебный план", [
            "- id: int", "- title: string", "- discipline: string", "- criteria: json",
            "- archivedAt: datetime [0..1]"], ["+ archive()", "+ snapshot()"], 1660, 800, 250, "learn"),
        # оплата и результаты
        Cls("Payment", "Payment", "Оплата", [
            "- id: int", "- amount: decimal {≥ 0}", "- status: PaymentStatus", "- paidAt: datetime [0..1]"],
            ["+ calcRefund(): decimal", "+ refund(reason): Refund"], 40, 1080, 260, "money"),
        Cls("Certificate", "Certificate", "Сертификат", [
            "- certificateNo: string {unique}", "- issuedBy: User", "- issuedAt: datetime",
            "- loyaltyBalance: int", "- status: string"], ["+ verify(no): bool", "+ revoke()"],
            340, 1080, 260, "learn"),
        Cls("Refund", "Refund", "Возврат оплаты", [
            "- amount: decimal", "- reason: string", "- processedBy: User", "- processedAt: datetime"], [],
            40, 1300, 260, "money"),
    ]
    enums = [("CourseStatus", ["draft", "published", "archived"]),
             ("LessonStatus", ["planned", "live", "completed", "cancelled"]),
             ("EnrollmentStatus", ["active", "completed", "dropped", "suspended"]),
             ("HomeworkStatus", ["pending", "submitted", "graded", "late"]),
             ("PaymentStatus", ["pending", "paid", "failed", "refunded"])]
    for i, (name, values) in enumerate(enums):
        C.append(Cls(name, name, "«enumeration»", values, [], 680 + i * 250, 1080, 230, "enum", enum=True))
    d = Diagram("диаграмма_классов_предметная_область", "Предметная область", 1960, 1470, C)
    c = d.c

    def bottom(k):
        return c(k).y + c(k).h

    # обобщение: роли пользователей
    for k in ("Parent", "Student", "Teacher", "Methodist", "Administrator"):
        cx = c(k).x + c(k).w // 2
        d.edges.append(Edge("gen", k, "User", [(cx, c(k).y), (cx, 420), (805, 420), (805, bottom("User"))]))
    E = d.edges.append
    E(Edge("assoc", "Role", "UserRole", [(270, 100), (330, 100)], m_src="1", m_dst="0..*"))
    E(Edge("assoc", "User", "UserRole", [(640, 100), (580, 100)], m_src="1", m_dst="0..*"))
    E(Edge("assoc", "User", "EncryptionKey", [(970, 100), (1060, 100)], m_src="0..*", m_dst="0..1"))
    E(Edge("assoc", "User", "AuditLog", [(970, 240), (1510, 240), (1510, bottom("AuditLog"))],
           "действия", "0..1", "0..*", at=(1240, 234)))
    E(Edge("assoc", "Administrator", "BackupRecord",
           [(1650, 460), (1650, 340), (1810, 340), (1810, bottom("BackupRecord"))],
           "создаёт", "0..1", "0..*", at=(1730, 334)))
    E(Edge("assoc", "Parent", "ParentStudentLink", [(150, bottom("Parent")), (150, 800)],
           "родитель", "1", "0..*", at=(156, 720), align="left"))
    E(Edge("assoc", "Student", "ParentStudentLink", [(400, bottom("Student")), (400, 700), (250, 700), (250, 800)],
           "ученик", "1", "0..*", at=(325, 694)))
    E(Edge("assoc", "Student", "Enrollment", [(480, bottom("Student")), (480, 800)],
           "записан", "1", "0..*", at=(486, 745), align="left"))
    E(Edge("assoc", "Student", "HomeworkSubmission", [(600, bottom("Student")), (600, 740), (710, 740), (710, 800)],
           "выполняет", "1", "0..*", at=(655, 734)))
    E(Edge("assoc", "Teacher", "Lesson", [(900, bottom("Teacher")), (900, 760), (1070, 760), (1070, 800)],
           "ведёт", "1", "0..*", at=(985, 754)))
    E(Edge("assoc", "Methodist", "StudyPlan", [(1280, bottom("Methodist")), (1280, 760), (1780, 760), (1780, 800)],
           "составляет", "1", "0..*", at=(1530, 754)))
    E(Edge("comp", "Lesson", "HomeworkSubmission", [(1010, 880), (930, 880)], m_src="1", m_dst="0..*"))
    E(Edge("comp", "Course", "Lesson", [(1330, 880), (1250, 880)], m_src="1", m_dst="0..*"))
    E(Edge("aggr", "StudyPlan", "Course", [(1660, 880), (1580, 880)], m_src="1", m_dst="1..*"))
    E(Edge("comp", "Enrollment", "Certificate", [(470, bottom("Enrollment")), (470, 1080)],
           "выдаётся", "1", "0..1", at=(476, 1030), align="left"))
    E(Edge("assoc", "Enrollment", "Payment",
           [(370, bottom("Enrollment")), (370, 1030), (170, 1030), (170, 1080)],
           "оплачивается", "1", "0..*", at=(270, 1024)))
    E(Edge("assoc", "Enrollment", "Course",
           [(560, bottom("Enrollment")), (560, 1040), (1455, 1040), (1455, bottom("Course"))],
           "на курс", "0..*", "1", at=(1010, 1034)))
    E(Edge("assoc", "Parent", "Payment", [(40, 540), (20, 540), (20, 1160), (40, 1160)],
           "оплачивает", "1", "0..*", at=(26, 1060), align="left"))
    E(Edge("assoc", "Payment", "Refund", [(170, bottom("Payment")), (170, 1300)],
           "возврат", "1", "0..1", at=(176, 1272), align="left"))
    return d


# =========================================================================== 2. программные классы
def application():
    C = [
        Cls("BackupClient", "backup_client", "«module» Панель администратора", [], [
            "+ health(cfg): dict", "+ list_dumps(cfg): list", "+ create_backup(cfg, actor)",
            "+ restore_check(cfg, name, actor)", "+ open_download(cfg, name)",
            "- _request(cfg, method, path, actor)"], 40, 40, 320, "panel"),
        Cls("Launcher", "launcher", "«module» exe/launcher.py", [
            "- PROJECT: Path", "- HOME: Path", "- PGBIN: Path", "- RUNTIME: Path"], [
            "+ main(): int", "+ find_project(): Path", "+ load_manifest(): dict", "+ install_binaries(manifest)",
            "+ init_cluster(cfg): bool", "+ start_server(cfg)", "+ build_database(cfg, manifest)",
            "+ run_tests(cfg, manifest): bool", "+ start_services(cfg)", "+ stop_server()"],
            660, 40, 360, "launch"),
        Cls("ProjectSources", "_ProjectSources", "«meta path finder»", ["+ NAMES: set"],
            ["+ find_spec(name, path, target)"], 1100, 40, 260, "launch"),
        Cls("Exception", "Exception", "«Python»", [], [], 1600, 40, 200, "ext"),
        Cls("ApiError", "ApiError", "«exception» core_api, backup_api",
            ["+ status: int", "+ code: string", "+ message: string"], [], 1460, 180, 230, "ext"),
        Cls("BackupError", "BackupError", "«exception» backup_core, backup_client", [], [],
            1710, 180, 240, "ext"),
        Cls("PanelApp", "app", "«Flask app» Панель, :5000", ["- app: Flask", "- cfg: Config"], [
            "+ login(), logout()", "+ dashboard()", "+ users(), users_reveal()", "+ user_detail(), user_action()",
            "+ roles()", "+ audit(), audit_export()", "+ stats(), stats_export(name)",
            "+ backups(), backup_create(), backup_check()", "+ archive(), security(), monitoring()",
            "- security_checks()", "- security_headers(resp)", "- run_action(sql, params)",
            "- q(sql, params): list"], 40, 420, 340, "panel"),
        Cls("CoreAPI", "core_api", "«Flask app» Ядро REST API, :5001", ["- app: Flask", "- cfg: Config"], [
            "+ login(), logout(), me(), switch_role()", "+ catalog(), certificate_verify(no)",
            "+ student_*()       — 8 методов", "+ parent_*()        — 7 методов",
            "+ teacher_*()       — 6 методов", "+ methodist_*()   — 8 методов",
            "+ admin_*()          — 5 методов", "+ stats_*()          — 11 методов",
            "+ reports_list(), report_csv(name)", "+ openapi_json(), docs_page(), cabinet()",
            "- issue_token(user, role): str", "- read_token(token)", "- db(role): Connection"],
            620, 420, 380, "core"),
        Cls("BackupAPI", "backup_api", "«Flask app» Сервис копий, :5002", ["- app: Flask", "- cfg: Config"], [
            "+ health()", "+ list_backups()", "+ create_backup()", "+ restore_check(name)", "+ download(name)",
            "- _auth()", "- _actor(): int", "- _register(info)"], 1240, 420, 320, "backup"),
        Cls("PanelConfig", "Config", "«config» config.py", [
            "+ DB_HOST, DB_PORT, DB_NAME", "+ DB_USER = os_admin", "+ BACKUP_SERVICE_URL",
            "+ BACKUP_SERVICE_TOKEN", "+ CORE_API_URL", "+ SECRET_KEY", "+ SESSION_IDLE_MINUTES = 30"],
            ["+ dsn(user, password, dbname): dict"], 40, 820, 300, "panel"),
        Cls("CoreConfig", "Config", "«config» core_api", [
            "+ DB_HOST, DB_PORT, DB_NAME", "+ DB_PASSWORDS: dict[роль]", "+ SECRET_KEY, TOKEN_TTL",
            "+ BACKUP_SERVICE_URL, _TOKEN", "+ PANEL_URL"], ["+ dsn(role): dict"], 560, 820, 270, "core"),
        Cls("JSONProvider", "JSONProvider", "core_api", ["+ ensure_ascii = False"], ["+ default(o)"],
            880, 820, 230, "core"),
        Cls("DefaultJSONProvider", "DefaultJSONProvider", "«Flask»", [], [], 880, 980, 230, "ext"),
        Cls("BackupConfig", "Config", "«config» backup_api", [
            "+ BACKUP_DB_USER = os_backup", "+ PG_BIN, BACKUP_DIR", "+ RESTORE_CHECK_DB", "+ TOKEN",
            "+ HOST, PORT"], ["+ dsn(user, password, dbname)"], 1200, 820, 300, "backup"),
        Cls("BackupCore", "backup_core", "«module» pg_dump / pg_restore", [], [
            "+ list_dumps(cfg): list", "+ dump_path(cfg, name): Path", "+ sha256(path): str",
            "+ create_backup(cfg): dict", "+ restore_check(cfg, name): dict"], 1580, 820, 300, "backup"),
        Cls("Database", "online_school", "«database» PostgreSQL 17", [
            "учётные записи: os_admin (панель), os_guest … os_admin по ролям (ядро), os_backup (сервис копий)",
            "fn_admin_*, fn_stat_*, fn_api_session_valid, sp_* (процедуры), v_my_* (представления с RLS)"],
            [], 40, 1120, 1890, "db"),
    ]
    d = Diagram("диаграмма_классов_приложение", "Приложение", 1960, 1250, C)
    c = d.c

    def bottom(k):
        return c(k).y + c(k).h

    E = d.edges.append
    E(Edge("dep", "Launcher", "PanelApp", [(700, bottom("Launcher")), (700, 370), (300, 370), (300, 420)],
           "«create»", at=(500, 364)))
    E(Edge("dep", "Launcher", "CoreAPI", [(800, bottom("Launcher")), (800, 420)],
           "«create», waitress", at=(806, 395), align="left"))
    E(Edge("dep", "Launcher", "BackupAPI", [(980, bottom("Launcher")), (980, 370), (1300, 370), (1300, 420)],
           "«create»", at=(1140, 364)))
    E(Edge("dep", "Launcher", "ProjectSources", [(1020, 120), (1100, 120)], "«install»", at=(1060, 114)))
    E(Edge("dep", "PanelApp", "BackupClient", [(120, 420), (120, bottom("BackupClient"))],
           "«use»", at=(126, 330), align="left"))
    E(Edge("dep", "BackupClient", "BackupAPI", [(300, 40), (300, 28), (1400, 28), (1400, 420)],
           "HTTP, Bearer-токен", at=(850, 22)))
    E(Edge("dep", "CoreAPI", "BackupAPI", [(1000, 560), (1240, 560)], "HTTP, Bearer", at=(1120, 554)))
    E(Edge("gen", "ApiError", "Exception", [(1575, 180), (1575, 150), (1700, 150), (1700, bottom("Exception"))]))
    E(Edge("gen", "BackupError", "Exception", [(1830, 180), (1830, 150), (1700, 150), (1700, bottom("Exception"))]))
    E(Edge("assoc", "PanelApp", "PanelConfig", [(150, bottom("PanelApp")), (150, 820)], m_dst="1"))
    E(Edge("assoc", "CoreAPI", "CoreConfig", [(700, bottom("CoreAPI")), (700, 820)], m_dst="1"))
    E(Edge("assoc", "CoreAPI", "JSONProvider", [(960, bottom("CoreAPI")), (960, 820)], m_dst="1"))
    E(Edge("gen", "JSONProvider", "DefaultJSONProvider", [(995, bottom("JSONProvider")), (995, 980)]))
    E(Edge("assoc", "BackupAPI", "BackupConfig", [(1300, bottom("BackupAPI")), (1300, 820)], m_dst="1"))
    E(Edge("dep", "BackupAPI", "BackupCore", [(1560, 600), (1710, 600), (1710, 820)], "«use»",
           at=(1635, 594)))
    E(Edge("dep", "PanelApp", "Database", [(360, bottom("PanelApp")), (360, 1120)], "SQL (psycopg 3)",
           at=(366, 1060), align="left"))
    E(Edge("dep", "CoreAPI", "Database", [(855, bottom("CoreAPI")), (855, 1120)], "SQL от роли пользователя",
           at=(861, 1090), align="left"))
    E(Edge("dep", "BackupAPI", "Database", [(1530, bottom("BackupAPI")), (1530, 1120)], "SQL",
           at=(1536, 1060), align="left"))
    E(Edge("dep", "BackupCore", "Database", [(1710, bottom("BackupCore")), (1710, 1120)], "pg_dump",
           at=(1716, 1060), align="left"))
    return d


# =========================================================================== общие функции
def label_point(e):
    if e.at:
        return e.at
    best = max(zip(e.pts, e.pts[1:]), key=lambda s: abs(s[0][0] - s[1][0]) + abs(s[0][1] - s[1][1]))
    return ((best[0][0] + best[1][0]) / 2, (best[0][1] + best[1][1]) / 2 - 6)


def mult_offset(p0, p1):
    """Смещение подписи кратности от конца линии: вдоль линии на 6 px и вбок на 4 px."""
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    if dx == 0:      # вертикальный отрезок
        return (5, 14 if dy > 0 else -6)
    return (6 if dx > 0 else -8, -5)


# --------------------------------------------------------------------------- PNG
def render_png(d: Diagram):
    fig = plt.figure(figsize=(d.w / 100, d.h / 100))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, d.w)
    ax.set_ylim(d.h, 0)
    ax.axis("off")
    pt = 0.72          # 1 px диаграммы = 0.72 pt при figsize = px / 100
    for c in d.classes:
        fill, edge = PALETTE[c.kind]
        ax.add_patch(Rectangle((c.x, c.y), c.w, c.h, facecolor=fill, edgecolor=edge, linewidth=1.3, zorder=2))
        if c.enum:
            ax.text(c.x + c.w / 2, c.y + 15, c.sub, ha="center", va="center", fontsize=FS * pt * 0.9,
                    color=MUTED, zorder=3)
            ax.text(c.x + c.w / 2, c.y + 31, c.name, ha="center", va="center", fontsize=FS * pt * 1.05,
                    weight="bold", color=INK, zorder=3)
        else:
            ax.text(c.x + c.w / 2, c.y + 15, c.name, ha="center", va="center", fontsize=FS * pt * 1.1,
                    weight="bold", style="italic" if c.abstract else "normal", color=INK, zorder=3)
            ax.text(c.x + c.w / 2, c.y + 31, c.sub, ha="center", va="center", fontsize=FS * pt * 0.9,
                    color=MUTED, zorder=3)
        y = c.y + HEAD
        ax.plot([c.x, c.x + c.w], [y, y], color=edge, linewidth=1, zorder=3)
        y += PAD
        for a in c.attrs:
            ax.text(c.x + 7, y + LH / 2, a, ha="left", va="center", fontsize=FS * pt, color=INK, zorder=3)
            y += LH
        if not c.attrs:
            y += 10
        if c.enum:
            continue
        y += PAD
        ax.plot([c.x, c.x + c.w], [y, y], color=edge, linewidth=1, zorder=3)
        y += PAD
        for o in c.ops:
            ax.text(c.x + 7, y + LH / 2, o, ha="left", va="center", fontsize=FS * pt, color=INK, zorder=3)
            y += LH
    for e in d.edges:
        xs, ys = zip(*e.pts)
        ax.plot(xs, ys, color=INK, linewidth=1.1, linestyle=(0, (5, 3)) if e.kind == "dep" else "-", zorder=1)
        p_end, p_prev = e.pts[-1], e.pts[-2]
        if e.kind == "gen":            # полый треугольник у родителя
            tri = arrow_head(p_prev, p_end, 13, 7)
            ax.add_patch(Polygon(tri, closed=True, facecolor="white", edgecolor=INK, linewidth=1.1, zorder=4))
        elif e.kind == "dep":
            ax.add_patch(FancyArrowPatch(p_prev, p_end, arrowstyle="->", mutation_scale=12, color=INK,
                                         linewidth=1.1, zorder=4, shrinkA=0, shrinkB=0))
        if e.kind in ("comp", "aggr"):  # ромб у целого (источник)
            dia = diamond(e.pts[1], e.pts[0], 16, 6)
            ax.add_patch(Polygon(dia, closed=True, facecolor=INK if e.kind == "comp" else "white",
                                 edgecolor=INK, linewidth=1.1, zorder=4))
        for text, p0, p1 in ((e.m_src, e.pts[0], e.pts[1]), (e.m_dst, e.pts[-1], e.pts[-2])):
            if text:
                ox, oy = mult_offset(p0, p1)
                ax.text(p0[0] + ox, p0[1] + oy, text, ha="left" if ox >= 0 else "right", va="baseline",
                        fontsize=FS * pt * 0.95, color=INK, zorder=5)
        if e.label:
            lx, ly = label_point(e)
            ax.text(lx, ly, e.label, ha=e.align, va="baseline", fontsize=FS * pt * 0.95, color=MUTED,
                    style="italic", zorder=5,
                    bbox=dict(boxstyle="square,pad=0.1", fc="white", ec="none", alpha=0.85))
    fig.savefig(OUT / f"{d.file}.png", dpi=200, facecolor="white")
    plt.close(fig)


def _unit(p, q):
    dx, dy = q[0] - p[0], q[1] - p[1]
    n = (dx * dx + dy * dy) ** 0.5 or 1
    return dx / n, dy / n


def arrow_head(p_prev, p_end, length, half):
    ux, uy = _unit(p_prev, p_end)
    bx, by = p_end[0] - ux * length, p_end[1] - uy * length
    return [p_end, (bx - uy * half, by + ux * half), (bx + uy * half, by - ux * half)]


def diamond(p_next, p_tip, length, half):
    ux, uy = _unit(p_next, p_tip)
    mx, my = p_tip[0] - ux * length / 2, p_tip[1] - uy * length / 2
    back = (p_tip[0] - ux * length, p_tip[1] - uy * length)
    return [p_tip, (mx - uy * half, my + ux * half), back, (mx + uy * half, my - ux * half)]


# --------------------------------------------------------------------------- draw.io
def class_html(c):
    def p(text, center=False, bold=False, italic=False, muted=False, size=None):
        style = "margin:0px;" + ("text-align:center;" if center else "margin-left:6px;")
        style += f"color:{MUTED};" if muted else ""
        style += f"font-size:{size}px;" if size else ""
        t = escape(text)
        if bold:
            t = f"<b>{t}</b>"
        if italic:
            t = f"<i>{t}</i>"
        return f'<p style="{style}">{t}</p>'

    if c.enum:
        head = p(c.sub, center=True, muted=True, size=10) + p(c.name, center=True, bold=True)
    else:
        head = p(c.name, center=True, bold=True, italic=c.abstract) + p(c.sub, center=True, muted=True, size=10)
    body = "".join(p(a) for a in c.attrs) or '<p style="margin:0px;">&nbsp;</p>'
    html = f'<div style="padding-top:5px;">{head}</div><hr size="1"/>{body}'
    if not c.enum:
        html += '<hr size="1"/>' + ("".join(p(o) for o in c.ops) or '<p style="margin:0px;">&nbsp;</p>')
    return html


def render_drawio(d: Diagram):
    ids = {c.key: f"c_{c.key}" for c in d.classes}
    cells = ['<mxCell id="0"/>', '<mxCell id="1" parent="0"/>']
    for c in d.classes:
        fill, edge = PALETTE[c.kind]
        style = (f"verticalAlign=top;align=left;overflow=fill;html=1;whiteSpace=wrap;fontSize={FS};"
                 f"fontFamily=Arial;fillColor={fill};strokeColor={edge};")
        cells.append(f'<mxCell id="{ids[c.key]}" value="{escape(class_html(c))}" style="{style}" vertex="1" '
                     f'parent="1"><mxGeometry x="{c.x}" y="{c.y}" width="{c.w}" height="{c.h}" as="geometry"/>'
                     f'</mxCell>')
    for i, e in enumerate(d.edges):
        s, t = d.c(e.src), d.c(e.dst)
        p0, p1 = e.pts[0], e.pts[-1]
        style = ("edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;fontSize=10;fontFamily=Arial;"
                 f"exitX={(p0[0] - s.x) / s.w:.4f};exitY={(p0[1] - s.y) / s.h:.4f};exitDx=0;exitDy=0;exitPerimeter=0;"
                 f"entryX={(p1[0] - t.x) / t.w:.4f};entryY={(p1[1] - t.y) / t.h:.4f};entryDx=0;entryDy=0;"
                 "entryPerimeter=0;")
        style += {"assoc": "endArrow=none;startArrow=none;",
                  "gen": "endArrow=block;endFill=0;endSize=12;",
                  "comp": "startArrow=diamondThin;startFill=1;startSize=16;endArrow=none;",
                  "aggr": "startArrow=diamondThin;startFill=0;startSize=16;endArrow=none;",
                  "dep": "endArrow=open;endSize=10;dashed=1;"}[e.kind]
        eid = f"e{i}"
        pts = "".join(f'<mxPoint x="{x}" y="{y}"/>' for x, y in e.pts[1:-1])
        cells.append(f'<mxCell id="{eid}" style="{style}" edge="1" parent="1" source="{ids[e.src]}" '
                     f'target="{ids[e.dst]}"><mxGeometry relative="1" as="geometry">'
                     f'{"<Array as=" + chr(34) + "points" + chr(34) + ">" + pts + "</Array>" if pts else ""}'
                     f'</mxGeometry></mxCell>')
        for j, (text, rel, p_a, p_b) in enumerate(((e.m_src, -1, e.pts[0], e.pts[1]),
                                                    (e.m_dst, 1, e.pts[-1], e.pts[-2]))):
            if text:
                ox, oy = mult_offset(p_a, p_b)
                cells.append(f'<mxCell id="{eid}_m{j}" value="{escape(text)}" style="edgeLabel;html=1;'
                             f'resizable=0;fontSize=10;align={"left" if ox >= 0 else "right"};'
                             f'verticalAlign=bottom;labelBackgroundColor=none;" vertex="1" connectable="0" '
                             f'parent="{eid}"><mxGeometry x="{rel}" relative="1" as="geometry">'
                             f'<mxPoint x="{ox}" y="{oy + 3}" as="offset"/></mxGeometry></mxCell>')
        if e.label:
            lx, ly = label_point(e)
            rel, base = along(e.pts, (lx, ly))
            cells.append(f'<mxCell id="{eid}_l" value="{escape(e.label)}" style="edgeLabel;html=1;resizable=0;'
                         f'fontSize=10;fontStyle=2;fontColor={MUTED};align={e.align};verticalAlign=bottom;" '
                         f'vertex="1" connectable="0" parent="{eid}"><mxGeometry x="{rel:.4f}" relative="1" '
                         f'as="geometry"><mxPoint x="{lx - base[0]:.0f}" y="{ly - base[1] + 3:.0f}" as="offset"/>'
                         f'</mxGeometry></mxCell>')
    xml = ('<mxfile host="gen_class_diagrams.py"><diagram name="' + escape(d.title) + '" id="' + d.file[-12:] + '">'
           f'<mxGraphModel dx="1600" dy="1000" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" '
           f'arrows="1" fold="1" page="1" pageScale="1" pageWidth="{d.w}" pageHeight="{d.h}" math="0" shadow="0">'
           f'<root>{"".join(cells)}</root></mxGraphModel></diagram></mxfile>')
    (OUT / f"{d.file}.drawio").write_text(xml, encoding="utf-8")


def along(pts, p):
    """Относительная координата draw.io (-1 … 1) ближайшей к p точки ломаной и сама эта точка."""
    segs = list(zip(pts, pts[1:]))
    lens = [abs(a[0] - b[0]) + abs(a[1] - b[1]) for a, b in segs]
    total = sum(lens) or 1
    best, acc, run = None, 0, 0
    for (a, b), ln in zip(segs, lens):
        if a[0] == b[0]:
            y = min(max(p[1], min(a[1], b[1])), max(a[1], b[1]))
            q, dist = (a[0], y), abs(p[0] - a[0]) + abs(p[1] - y)
            t = abs(y - a[1])
        else:
            x = min(max(p[0], min(a[0], b[0])), max(a[0], b[0]))
            q, dist = (x, a[1]), abs(p[1] - a[1]) + abs(p[0] - x)
            t = abs(x - a[0])
        if best is None or dist < best[0]:
            best = (dist, run + t, q)
        run += ln
    _, pos, q = best
    return 2 * pos / total - 1, q


# --------------------------------------------------------------------------- Mermaid
def render_mermaid(d: Diagram):
    names = {c.key: c.key for c in d.classes}
    lines = ["---", f"title: Диаграмма классов — {d.title.lower()}", "---", "classDiagram", "    direction TB"]
    for c in d.classes:
        label = f"{c.name} · {c.sub}".replace('"', "'")
        lines.append(f'    class {names[c.key]}["{label}"]')
        if c.enum:
            lines.append(f"    <<enumeration>> {names[c.key]}")
        elif c.abstract:
            lines.append(f"    <<abstract>> {names[c.key]}")
        for m in c.attrs + c.ops:
            lines.append(f"    {names[c.key]} : {m.replace('{', '(').replace('}', ')')}")
    arrows = {"assoc": "--", "gen": "<|--", "comp": "*--", "aggr": "o--", "dep": "<.."}
    for e in d.edges:
        if e.kind == "gen":
            lines.append(f"    {e.dst} <|-- {e.src}")
            continue
        if e.kind == "dep":
            rel = f"    {e.dst} <.. {e.src}"
        else:
            ms = f' "{e.m_src}"' if e.m_src else ""
            md = f'"{e.m_dst}" ' if e.m_dst else ""
            rel = f"    {e.src}{ms} {arrows[e.kind]} {md}{e.dst}"
        if e.label:
            rel += f" : {e.label.replace('«', '').replace('»', '')}"
        lines.append(rel)
    (OUT / f"{d.file}.mmd").write_text("\n".join(lines) + "\n", encoding="utf-8")


def check_widths(d: Diagram):
    """Предупреждает, если строка не помещается в ширину класса."""
    fig = plt.figure(figsize=(d.w / 100, d.h / 100), dpi=100)
    r = fig.canvas.get_renderer()
    for c in d.classes:
        for line in c.attrs + c.ops:
            t = fig.text(0, 0, line, fontsize=FS * 0.72)
            wpx = t.get_window_extent(renderer=r).width
            t.remove()
            if wpx + 14 > c.w:
                print(f"  ! {c.key}: «{line}» шире класса ({wpx:.0f} px > {c.w - 14})")
    plt.close(fig)


if __name__ == "__main__":
    for diagram in (domain(), application()):
        check_widths(diagram)
        render_png(diagram)
        render_drawio(diagram)
        render_mermaid(diagram)
        print(f"  + {diagram.file}.png / .drawio / .mmd")
