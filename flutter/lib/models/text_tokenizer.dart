/// What the model code needs from a tokenizer. [Qwen3Model2VecTokenizer] and
/// [BpeTokenizer] (Laya multilingual) both fit, so a model can be swapped without touching
/// the code that builds its input.
abstract class TextTokenizer {
  /// Token ids for [text], without post-processor-added special tokens.
  List<int> encode(String text);

  /// The id of the first of these that exists as a special token.
  int? specialId(List<String> names);
}
