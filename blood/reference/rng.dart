/// xorshift32, which both languages compute the same way.
class Rng {
  Rng(int seed) : _state = (seed * 2654435761 + 1) & 0xffffffff;
  int _state;

  int next() {
    var x = _state;
    x ^= (x << 13) & 0xffffffff;
    x ^= x >> 17;
    x ^= (x << 5) & 0xffffffff;
    return _state = x;
  }

  int below(int n) => next() % n;

  /// In [low, high), in 2^-16 steps of the range.
  double between(double low, double high) =>
      low + (high - low) * (next() >> 16) / 65536;
}
