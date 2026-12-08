import unittest

from pipeline.sparse_compat import document_vector, fold, query_vector, tokens


class TestSparseCompatibility(unittest.TestCase):
    def test_vietnamese_accents_and_combining_marks_match_go(self):
        self.assertEqual(fold("Điều trị dự phòng"), "dieu tri du phong")
        self.assertEqual(fold("ế"), "e")
        self.assertEqual(fold("ế"), fold("ế"))

    def test_tokens_drop_single_letters_but_keep_digits(self):
        self.assertEqual(tokens("Uống 1 viên, a b mỗi ngày"), ["uong", "1", "vien", "moi", "ngay"])

    def test_query_vectors_have_sorted_unique_fnv_indices(self):
        vector = query_vector("tác dụng phụ")
        self.assertEqual(vector, query_vector("tac dung phu"))
        self.assertEqual(vector.indices, sorted(set(vector.indices)))
        self.assertEqual(vector.values, [1.0] * len(vector.indices))

    def test_fnv_indices_match_go_reference(self):
        self.assertEqual(
            query_vector("dieu tri").indices,
            [1194533932, 2619184862, 4017993202],
        )

    def test_document_weights_increase_with_repetition_and_saturate(self):
        one = document_vector("ngay")
        many = document_vector("ngay ngay ngay ngay ngay ngay")
        one_index = one.indices.index(query_vector("ngay").indices[0])
        many_index = many.indices.index(query_vector("ngay").indices[0])
        self.assertGreater(many.values[many_index], one.values[one_index])
        self.assertLess(many.values[many_index], 2.2)

    def test_empty_text_returns_empty_sparse_vector(self):
        vector = document_vector("  ,. ")
        self.assertEqual(vector.indices, [])
        self.assertEqual(vector.values, [])
        self.assertTrue(vector.empty)


if __name__ == "__main__":
    unittest.main()