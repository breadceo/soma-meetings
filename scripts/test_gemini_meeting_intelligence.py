import unittest

import gemini_meeting_intelligence as g


class BuildRequestTest(unittest.TestCase):
    def test_final_requires_digest_and_raises_output_budget(self):
        body = g.build_request("p", g.DEFAULT_FINAL_MODEL, final=True)["generationConfig"]
        self.assertIn("digest", body["responseJsonSchema"]["required"])
        self.assertEqual(body["maxOutputTokens"], g.FINAL_MAX_OUTPUT_TOKENS)

    def test_live_schema_unchanged(self):
        body = g.build_request("p", g.DEFAULT_LIVE_MODEL)["generationConfig"]
        self.assertIs(body["responseJsonSchema"], g.SUMMARY_SCHEMA)
        self.assertNotIn("digest", g.SUMMARY_SCHEMA["properties"])
        self.assertEqual(body["maxOutputTokens"], 4000)

    def test_truncated_json_reports_finish_reason(self):
        response = {"candidates": [{"finishReason": "MAX_TOKENS", "content": {"parts": [{"text": '{"a": '}]}}]}
        with self.assertRaisesRegex(ValueError, "MAX_TOKENS"):
            g.response_text(response)


if __name__ == "__main__":
    unittest.main()
