"""Sparse feature encoding compatible with the Go advisor's hybrid index."""

from dataclasses import dataclass
import struct
import unicodedata

_GROUPS = {
    "a": "àáạảãâầấậẩẫăằắặẳẵ",
    "e": "èéẹẻẽêềếệểễ",
    "i": "ìíịỉĩ",
    "o": "òóọỏõôồốộổỗơờớợởỡ",
    "u": "ùúụủũưừứựửữ",
    "y": "ỳýỵỷỹ",
    "d": "đ",
}
_FOLDS = {character: base for base, characters in _GROUPS.items() for character in characters}
_FNV_OFFSET_BASIS = 2166136261
_FNV_PRIME = 16777619
_K1 = struct.unpack("!f", struct.pack("!f", 1.2))[0]
_K1_PLUS_ONE = struct.unpack("!f", struct.pack("!f", 2.2))[0]


@dataclass(frozen=True)
class SparseVector:
    indices: list[int]
    values: list[float]

    @property
    def empty(self) -> bool:
        return not self.indices


def _float32(value: float) -> float:
    return struct.unpack("!f", struct.pack("!f", value))[0]


def fold(text: str) -> str:
    folded = []
    for character in text.lower():
        codepoint = ord(character)
        if 0x0300 <= codepoint <= 0x036F:
            continue
        folded.append(_FOLDS.get(character, character))
    return "".join(folded)


def _is_letter_or_digit(character: str) -> bool:
    category = unicodedata.category(character)
    return category.startswith("L") or category == "Nd"


def tokens(text: str) -> list[str]:
    words = []
    current = []
    for character in fold(text):
        if _is_letter_or_digit(character):
            current.append(character)
        elif current:
            words.append("".join(current))
            current = []
    if current:
        words.append("".join(current))
    return [
        word
        for word in words
        if len(word) != 1 or unicodedata.category(word[0]) == "Nd"
    ]


def _hash(value: str) -> int:
    result = _FNV_OFFSET_BASIS
    for byte in value.encode("utf-8"):
        result ^= byte
        result = (result * _FNV_PRIME) & 0xFFFFFFFF
    return result


def _features(text: str) -> dict[int, int]:
    words = tokens(text)
    counts = {}
    for index, word in enumerate(words):
        word_index = _hash(word)
        counts[word_index] = counts.get(word_index, 0) + 1
        if index + 1 < len(words):
            pair_index = _hash(f"{word}_{words[index + 1]}")
            counts[pair_index] = counts.get(pair_index, 0) + 1
    return counts


def document_vector(text: str) -> SparseVector:
    counts = _features(text)
    indices = sorted(counts)
    values = []
    for index in indices:
        term_frequency = _float32(float(counts[index]))
        numerator = _float32(term_frequency * _K1_PLUS_ONE)
        denominator = _float32(term_frequency + _K1)
        values.append(_float32(numerator / denominator))
    return SparseVector(indices, values)


def query_vector(text: str) -> SparseVector:
    indices = sorted(_features(text))
    return SparseVector(indices, [1.0] * len(indices))