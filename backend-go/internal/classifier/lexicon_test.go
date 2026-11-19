package classifier

import (
	"testing"
)

func TestLexiconScorer(t *testing.T) {
	scorer := NewLexiconScorer()

	t.Run("Clinical Vietnamese Text", func(t *testing.T) {
		text := "Chẩn đoán sốt xuất huyết dựa vào triệu chứng lâm sàng và xét nghiệm công thức máu, chỉ số tiểu cầu giảm, điều trị phác đồ bù dịch."
		score, clin, admin := scorer.Score(text, "vi")
		if score < 0.70 || clin < 4 {
			t.Errorf("expected high clinical score, got score=%f, clin=%d, admin=%d", score, clin, admin)
		}
	})

	t.Run("Administrative Vietnamese Text", func(t *testing.T) {
		text := "Hoạt động công đoàn bệnh viện tổ chức giải thể thao văn nghệ thi đua kỷ niệm nhiệm kỳ đại hội và trao quà từ thiện."
		score, clin, admin := scorer.Score(text, "vi")
		if score > 0.30 || admin < 3 {
			t.Errorf("expected low administrative score, got score=%f, clin=%d, admin=%d", score, clin, admin)
		}
	})

	t.Run("Clinical English Text", func(t *testing.T) {
		text := "Clinical diagnosis of diabetes mellitus requires blood glucose laboratory tests, assessing pathophysiology, symptoms, and pharmacotherapy."
		score, clin, admin := scorer.Score(text, "en")
		if score < 0.70 || clin < 3 {
			t.Errorf("expected high clinical score for English, got score=%f, clin=%d, admin=%d", score, clin, admin)
		}
	})
}
