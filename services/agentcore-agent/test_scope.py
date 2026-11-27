import unittest

from scope import build_search_arguments


class SearchScopeTests(unittest.TestCase):
    def test_tenant_filter_is_bound_by_runtime_not_tool_arguments(self):
        self.assertEqual(
            build_search_arguments("coastal flood", 5, "coastline-daily"),
            {
                "query": "coastal flood",
                "top_k": 5,
                "filters": {"org_id": "coastline-daily"},
            },
        )

    def test_rejects_missing_tenant(self):
        with self.assertRaisesRegex(ValueError, "trusted org_id"):
            build_search_arguments("coastal flood", 5, "")

    def test_asset_type_is_an_optional_server_bound_filter(self):
        self.assertEqual(
            build_search_arguments("marsh restoration", 5, "coastline-daily", "image")["filters"],
            {"org_id": "coastline-daily", "asset_type": "image"},
        )

    def test_rejects_unsupported_asset_type(self):
        with self.assertRaisesRegex(ValueError, "asset_type"):
            build_search_arguments("query", 5, "coastline-daily", "unknown")

    def test_bounds_result_count(self):
        with self.assertRaisesRegex(ValueError, "between 1 and 20"):
            build_search_arguments("coastal flood", 21, "coastline-daily")


if __name__ == "__main__":
    unittest.main()
