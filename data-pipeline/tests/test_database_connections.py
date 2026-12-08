import unittest

from pipeline.database.connections import mysql_url_from_dsn, provision_database


class FakeConnection:
    def __init__(self):
        self.statements = []

    def exec_driver_sql(self, statement):
        self.statements.append((statement, None))

    def execute(self, statement, parameters):
        self.statements.append((str(statement), parameters))


class TestDatabaseConnections(unittest.TestCase):
    def test_go_dsn_conversion_preserves_credentials_and_network(self):
        url = mysql_url_from_dsn("advisor:secret:part@tcp(mysql:3307)/advisor?parseTime=true&loc=UTC")

        self.assertEqual(url.drivername, "mysql+pymysql")
        self.assertEqual(url.host, "mysql")
        self.assertEqual(url.port, 3307)
        self.assertEqual(url.database, "advisor")
        self.assertEqual(url.username, "advisor")
        self.assertEqual(url.password, "secret:part")

    def test_admin_dsn_can_drop_its_database_name(self):
        url = mysql_url_from_dsn("root:secret@tcp(mysql:3306)/advisor", database=None)
        self.assertIsNone(url.database)

    def test_sqlalchemy_url_password_is_encoded_and_redacted(self):
        url = mysql_url_from_dsn("mysql://advisor:p%40ss@db.example/advisor")
        self.assertEqual(url.password, "p@ss")
        self.assertNotIn("p@ss", str(url))

    def test_invalid_dsn_does_not_echo_secret(self):
        secret_dsn = "do-not-print-this-password"
        with self.assertRaises(ValueError) as error:
            mysql_url_from_dsn(secret_dsn)
        self.assertNotIn(secret_dsn, str(error.exception))

    def test_provisioning_uses_bound_password_and_database_only_grants(self):
        app_url = mysql_url_from_dsn("advisor:top-secret@tcp(mysql:3306)/advisor")
        admin_url = mysql_url_from_dsn("root:root@tcp(mysql:3306)/", database=None)
        connection = FakeConnection()

        provision_database(connection, app_url, admin_url, "10.0.%")

        self.assertEqual(len(connection.statements), 4)
        self.assertIn("CREATE DATABASE IF NOT EXISTS `advisor`", connection.statements[0][0])
        self.assertNotIn("top-secret", " ".join(statement for statement, _ in connection.statements))
        self.assertEqual(connection.statements[1][1], {"password": "top-secret"})
        self.assertIn("'10.0.%%'", connection.statements[1][0])
        self.assertIn("ON `advisor`.*", connection.statements[3][0])
        self.assertNotIn("ALL PRIVILEGES", connection.statements[3][0])
        self.assertNotIn("*.*", connection.statements[3][0])

    def test_provisioning_rejects_unsafe_identifiers(self):
        app_url = mysql_url_from_dsn("advisor:secret@tcp(mysql:3306)/advisor")
        admin_url = mysql_url_from_dsn("root:root@tcp(mysql:3306)/", database=None)
        connection = FakeConnection()
        with self.assertRaises(ValueError):
            provision_database(connection, app_url.set(database="advisor;DROP"), admin_url)
        self.assertEqual(connection.statements, [])


if __name__ == "__main__":
    unittest.main()