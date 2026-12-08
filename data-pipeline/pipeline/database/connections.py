"""MySQL URL handling and least-privilege database/account provisioning."""

from re import compile as compile_regex
from urllib.parse import urlsplit

from sqlalchemy import create_engine, text
from sqlalchemy.engine import URL, make_url

_UNSET = object()
_GO_DSN = compile_regex(
    r"^(?:(?P<userinfo>[^@]*)@)?(?P<network>tcp|unix)\((?P<address>[^)]+)\)/(?P<database>[^?]*)(?:\?.*)?$"
)
_DATABASE = compile_regex(r"^[A-Za-z0-9_]{1,64}$")
_USER = compile_regex(r"^[A-Za-z0-9_]{1,32}$")
_USER_HOST = compile_regex(r"^[A-Za-z0-9_.%:-]{1,255}$")
GRANTS = "SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES"


def mysql_url_from_dsn(dsn: str, *, database=_UNSET) -> URL:
    """Convert a Go MySQL DSN or SQLAlchemy MySQL URL without exposing credentials."""
    if not dsn:
        raise ValueError("MySQL DSN is required")

    try:
        if "://" in dsn:
            url = make_url(dsn)
            if url.drivername not in {"mysql", "mysql+pymysql"}:
                raise ValueError
            query = {
                key: value
                for key, value in url.query.items()
                if key.lower() not in {"parsetime", "loc", "time_zone"}
            }
            return url.set(
                drivername="mysql+pymysql",
                database=url.database if database is _UNSET else database,
                query=query,
            )

        match = _GO_DSN.fullmatch(dsn)
        if match is None:
            raise ValueError
        userinfo = match.group("userinfo")
        username = password = None
        if userinfo:
            username, separator, password_value = userinfo.partition(":")
            password = password_value if separator else None

        network = match.group("network")
        address = match.group("address")
        host = port = None
        query = {}
        if network == "tcp":
            parsed = urlsplit(f"//{address}")
            host = parsed.hostname
            if host is None:
                raise ValueError
            port = parsed.port or 3306
        else:
            query["unix_socket"] = address

        dsn_database = match.group("database") or None
        return URL.create(
            "mysql+pymysql",
            username=username,
            password=password,
            host=host,
            port=port,
            database=dsn_database if database is _UNSET else database,
            query=query,
        )
    except Exception:
        raise ValueError("MySQL DSN must use Go driver syntax or a MySQL SQLAlchemy URL") from None


def create_mysql_engine(dsn: str, *, database=_UNSET):
    url = mysql_url_from_dsn(dsn, database=database)
    return create_engine(
        url,
        pool_pre_ping=True,
        hide_parameters=True,
        connect_args={
            "charset": "utf8mb4",
            "init_command": "SET time_zone = '+00:00'",
        },
    )


def provision_database(connection, app_url: URL, admin_url: URL, user_host: str = "%") -> None:
    """Create the database and, when needed, a database-scoped application account."""
    database = app_url.database
    username = app_url.username
    password = app_url.password
    if not database or not _DATABASE.fullmatch(database):
        raise ValueError("DATABASE_URL must name a valid MySQL database")
    if username and not _USER.fullmatch(username):
        raise ValueError("application MySQL username is invalid")
    if username and username != admin_url.username:
        if not _USER_HOST.fullmatch(user_host):
            raise ValueError("DATABASE_USER_HOST is invalid")
        if not password:
            raise ValueError("application MySQL account needs a password")

    connection.exec_driver_sql(
        f"CREATE DATABASE IF NOT EXISTS `{database}` "
        "CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
    )
    if not username or username == admin_url.username:
        return

    account_host = user_host.replace("%", "%%")
    account = f"'{username}'@'{account_host}'"
    connection.execute(
        text(f"CREATE USER IF NOT EXISTS {account} IDENTIFIED BY :password"),
        {"password": password},
    )
    connection.execute(
        text(f"ALTER USER {account} IDENTIFIED BY :password"),
        {"password": password},
    )
    connection.exec_driver_sql(f"GRANT {GRANTS} ON `{database}`.* TO {account}")