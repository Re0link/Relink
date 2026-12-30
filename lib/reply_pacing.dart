import 'dart:collection';
import 'dart:math' as math;

class ReplyPacing {
  ReplyPacing(int length)
    : _target = length,
      _position = length.toDouble(),
      _fadeStart = length.toDouble();

  static const interval = .016;
  static const _catchUp = .250;
  static const _revealWithin = .450;
  static const _fade = .200;

  final _arrivals = Queue<({double time, int count})>();
  int _pending = 0;
  double _weightedTime = 0;
  double _clock = 0;
  int _step = 0;
  double _fadeTime = 0;
  double _fadeStart;
  double _rate = 80;
  double _position;
  int _target;

  int get visible => _position.ceil();
  double get front {
    final remaining = (1 - (_clock - _fadeTime) / _fade).clamp(0.0, 1.0);
    return visible - (visible - _fadeStart) * remaining * remaining * remaining;
  }

  bool get active => _position < _target || front < _target;

  void append(int length) {
    final count = length - _target;
    if (count <= 0) return;
    if (!active) {
      _fadeStart = _target.toDouble();
    }
    _target = length;
    _arrivals.addLast((time: _clock, count: count));
    _pending += count;
    _weightedTime += _clock * count;
  }

  void advance(double elapsed) {
    _clock += elapsed;
    final before = visible;
    final previousFront = front;
    final step = ((_clock + 1e-9) / interval).floor();
    if (step == _step) return;
    final elapsedStep = (step - _step) * interval;
    _step = step;
    while (_arrivals.isNotEmpty &&
        _clock - _arrivals.first.time >= _revealWithin) {
      final expired = _arrivals.removeFirst();
      _pending -= expired.count;
      _weightedTime -= expired.time * expired.count;
    }
    final available = _target - _position;
    if (available > 0) {
      final rate = (available / _catchUp).clamp(80.0, 600.0);
      final integrationTime = math.min(elapsedStep, .250);
      _rate += (rate - _rate) * (1 - math.exp(-integrationTime / _catchUp));
      final due =
          _target -
          _pending +
          (_clock * _pending - _weightedTime) / _revealWithin;
      _position = math.min(
        _target.toDouble(),
        math.max(_position + integrationTime * _rate, due),
      );
    }
    if (visible != before) {
      _fadeStart = previousFront;
      _fadeTime = _clock;
    }
  }
}
