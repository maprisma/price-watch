/// What is left of Find shops (removed in the simple-first rework): whether a text names a
/// product ([linkNamesProduct], Quick watch's identity check).
library;

import 'domains.dart';
import 'models.dart';

/// Lower-case words of [s] (letters and digits).
List<String> _words(String s) => s.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((t) => t.isNotEmpty).toList();

/// Words that say nothing about a product.
const _filler = {
  'the', 'a', 'an', 'and', 'or', 'for', 'with', 'of', 'in', 'der', 'die', 'das', 'und', 'mit', 'für', 'fur', 'le', 'la',
  'les', 'et', 'de', 'el', 'y', 'con', 'il', 'e', 'di', 'en', 'het', 'een', 'z', 'i', 'w', 'new', 'neu',
};

/// Whether [text] (a link's address and words) names the product [w] is: its GTIN, or its
/// model (+ variant) as whole words, or — with only a title — most of the title's words.
bool linkNamesProduct(String text, Watch w) {
  final words = _words(text);
  if (w.gtin.isNotEmpty && text.contains(w.gtin)) return true;
  bool phrase(String p) {
    final want = _words(p).join();
    if (want.isEmpty) return false;
    for (var i = 0; i < words.length; i++) {
      var j = '';
      for (var k = i; k < words.length && j.length < want.length; k++) {
        j += words[k];
        if (j == want) return true;
      }
    }
    return false;
  }

  // the variant is often left out of a result's words: the product page decides it
  if (w.model.isNotEmpty) return phrase(w.model);
  final title = [for (final t in _words(w.title)) if (!_filler.contains(t)) t];
  if (title.isEmpty) return false;
  // each word whole, or written apart ("C9" in "C 9")
  final hits = title.where(phrase).length;
  return hits >= (title.length * 0.75).ceil();
}
