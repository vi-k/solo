// A path of the explorer: the list of its choices, replayed from scratch.

final class Nondeterminism implements Exception {
  Nondeterminism(this.message);
  final String message;
  @override
  String toString() => 'Nondeterminism: $message';
}

final class Path {
  Path(this.prefix, this.prefixWidths);
  final List<int> prefix;
  final List<int> prefixWidths;
  final choices = <int>[];
  final widths = <int>[];

  /// The first choice of a path given by hand that had no such option.
  String? invalid;

  int choose(int width) {
    if (width <= 1) return 0;
    final i = choices.length;
    var c = 0;
    if (i < prefix.length) {
      // Width 0: a path given by hand, whose widths nobody knows.
      if (prefixWidths[i] != 0 && prefixWidths[i] != width) {
        throw Nondeterminism(
          'choice $i had ${prefixWidths[i]} options, '
          'now $width',
        );
      }
      c = prefix[i];
      // A path given by hand may ask for an option that is not there; the
      // choice is made inside the bodies, where a throw would only fail a
      // job, so it is said at the end instead.
      if (c >= width) {
        invalid ??= 'choice $i is $c, and it has $width options';
        c = 0;
      }
    }
    choices.add(c);
    widths.add(width);
    return c;
  }

  Path? next() {
    for (var i = choices.length - 1; i >= 0; i--) {
      if (choices[i] + 1 < widths[i]) {
        return Path([
          ...choices.sublist(0, i),
          choices[i] + 1,
        ], widths.sublist(0, i + 1));
      }
    }
    return null;
  }
}
