"""Structural and read-only source tests for the Day 4 report pack."""

from pathlib import Path
import re
import unittest

import sqlglot
from sqlglot import exp


REPOSITORY_ROOT = Path(__file__).resolve().parents[1]
REPORT_PATH = REPOSITORY_ROOT / "database" / "reports" / "day4_operational_reports.sql"
EXPECTED_BASE_TABLES = {
    ("inventory", "inventory"),
    ("vehicle", "vehicle"),
    ("core", "branch"),
    ("ref", "city"),
    ("acquisition", "purchaseoffer"),
    ("acquisition", "purchaseagreement"),
    ("acquisition", "vehicleacquisition"),
    ("marketplace", "customerenquiry"),
    ("marketplace", "vehiclereservation"),
    ("marketplace", "vehiclelisting"),
    ("sales", "salesorder"),
    ("sales", "salesorderitem"),
    ("finance", "payment"),
    ("finance", "refund"),
    ("delivery", "ownershiptransfer"),
    ("delivery", "vehicledelivery"),
    ("inventory", "inventorymovement"),
    ("core", "employee"),
}


def union_selects(expression):
    """Return UNION leaf SELECTs in output order."""
    if isinstance(expression, exp.Union):
        return union_selects(expression.this) + union_selects(expression.expression)
    return [expression]


class Day4OperationalReportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = REPORT_PATH.read_text(encoding="utf-8")
        cls.statements = sqlglot.parse(cls.source, read="tsql")

    def test_exactly_six_named_select_reports_are_present(self):
        self.assertEqual(len(self.statements), 6)
        self.assertTrue(all(isinstance(s, (exp.Select, exp.Union)) for s in self.statements))
        headings = re.findall(r"/\*\s*(\d+)\.\s+([^*]+?)\s*\*/", self.source)
        self.assertEqual([int(number) for number, _ in headings], [1, 2, 3, 4, 5, 6])
        self.assertEqual(len(headings), 6)

    def test_no_mutating_ddl_or_execution_ast_nodes(self):
        forbidden_names = (
            "Insert", "Update", "Delete", "Merge", "Create", "Drop",
            "Alter", "Execute", "Command",
        )
        forbidden_types = tuple(
            node_type
            for name in forbidden_names
            if (node_type := getattr(exp, name, None)) is not None
        )
        for statement in self.statements:
            self.assertFalse(
                any(isinstance(node, forbidden_types) for node in statement.walk()),
                f"Found mutating or execution SQL in {statement.sql(dialect='tsql')}",
            )

    def test_all_base_tables_match_the_day2_reporting_allowlist(self):
        actual_tables = {
            (table.db.lower(), table.name.lower())
            for statement in self.statements
            for table in statement.find_all(exp.Table)
            if table.db
        }
        self.assertEqual(actual_tables, EXPECTED_BASE_TABLES)

    def test_every_result_set_has_deterministic_ordering(self):
        for statement in self.statements:
            self.assertIsNotNone(statement.args.get("order"))

    def test_listing_children_are_separately_aggregated_and_left_joined(self):
        listing_query = self.statements[2]
        ctes = {cte.alias_or_name.lower(): cte for cte in listing_query.find_all(exp.CTE)}
        self.assertEqual(set(ctes), {"enquirycounts", "reservationcounts"})
        self.assertTrue(all(cte.this.args.get("group") for cte in ctes.values()))
        child_tables = {
            table.name.lower()
            for cte in ctes.values()
            for table in cte.find_all(exp.Table)
        }
        self.assertEqual(child_tables, {"customerenquiry", "vehiclereservation"})
        cte_left_joins = [
            join for join in listing_query.args["joins"]
            if isinstance(join.this, exp.Table) and join.this.name.lower() in ctes
        ]
        self.assertEqual(len(cte_left_joins), 2)
        self.assertTrue(all(join.args.get("side", "").upper() == "LEFT" for join in cte_left_joins))

    def test_financial_activity_separates_order_headers_items_payments_refunds(self):
        financial_query = self.statements[3]
        group_columns = {
            column.name.lower()
            for column in financial_query.args["group"].find_all(exp.Column)
        }
        self.assertTrue({"activity_family", "activity_status", "currency_code"}.issubset(group_columns))
        branches = union_selects(financial_query.args["from_"].this.this)
        self.assertEqual(len(branches), 4)
        family_sources = {
            next(branch.find_all(exp.Table)).name.lower()
            for branch in branches
        }
        self.assertEqual(family_sources, {"salesorder", "salesorderitem", "payment", "refund"})
        self.assertTrue(any(isinstance(node, exp.Sum) for node in financial_query.walk()))
        self.assertTrue(any(isinstance(node, exp.Count) and node.args.get("big_int") for node in financial_query.walk()))

    def test_fulfillment_union_has_aligned_projection_and_nullable_interval(self):
        fulfillment_query = self.statements[4]
        self.assertIsInstance(fulfillment_query, exp.Union)
        left = fulfillment_query.this.expressions
        right = fulfillment_query.expression.expressions
        self.assertEqual(len(left), len(right))
        self.assertEqual(len(left), 12)
        self.assertEqual(left[7].alias, "responsible_from_customer_id")
        self.assertEqual(right[7].alias, "responsible_from_customer_id")
        self.assertIsInstance(right[7].this, exp.Cast)
        self.assertIsInstance(right[7].this.this, exp.Null)
        self.assertTrue(all(isinstance(query, exp.Select) for query in union_selects(fulfillment_query)))


if __name__ == "__main__":
    unittest.main()
