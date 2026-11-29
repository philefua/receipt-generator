/// Matching people's names the way bank statements write them: any order,
/// any case, punctuation or none, spaced-out letters, truncated endings.
///
/// The same person appears as "AIJENOMWEHI PHIL EFUA" and
/// "PHIL EFUA AIJENOMWEHI"; a company appears as "P R I N T I V E R S E LIMI".

/// Upper-case words of [raw]. Letters and digits only. A run of three or more
/// single characters is one spaced-out word ("P R I N T" becomes "PRINT");
/// one or two single letters are initials and stay as they are.
List<String> nameTokens(String? raw) {
  if (raw == null) return const [];
  final words = raw
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9]+'), ' ')
      .trim()
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toList();

  final out = <String>[];
  var i = 0;
  while (i < words.length) {
    if (words[i].length == 1) {
      var j = i;
      while (j < words.length && words[j].length == 1) {
        j++;
      }
      if (j - i >= 3) {
        out.add(words.sublist(i, j).join());
      } else {
        out.addAll(words.sublist(i, j));
      }
      i = j;
    } else {
      out.add(words[i]);
      i++;
    }
  }
  return out;
}

/// Order-free key for a name. Two spellings of the same name give the same
/// key, so it is what saved payee rules are stored under.
String nameKey(String? raw) {
  final tokens = [...nameTokens(raw)]..sort();
  return tokens.join(' ');
}

bool _tokenMatches(String a, String b) {
  if (a == b) return true;
  // A truncated word ("LIMIT" for "LIMITED") matches its full form, but only
  // when it is long enough and covers most of it.
  final shorter = a.length <= b.length ? a : b;
  final longer = a.length <= b.length ? b : a;
  return shorter.length >= 5 &&
      longer.startsWith(shorter) &&
      shorter.length >= longer.length * 0.6;
}

/// True when [a] and [b] are the same name: same number of words, each word
/// paired with a distinct equal (or truncated-equal) word in the other.
bool sameName(String? a, String? b) {
  final ta = nameTokens(a);
  final tb = nameTokens(b).toList();
  if (ta.isEmpty || ta.length != tb.length) return false;
  for (final token in ta) {
    final at = tb.indexWhere((o) => _tokenMatches(token, o));
    if (at < 0) return false;
    tb.removeAt(at);
  }
  return true;
}

/// The owner's own names ("my names" setting).
class NameMatcher {
  final List<String> names;

  const NameMatcher(this.names);

  bool matches(String? candidate) {
    if (candidate == null || candidate.trim().isEmpty) return false;
    return names.any((n) => sameName(n, candidate));
  }
}
